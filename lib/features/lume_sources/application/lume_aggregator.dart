import 'dart:async';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../../../features/player/domain/models/song.dart';
import '../data/lume_artist_alias.dart';
import '../data/lume_artist_catalog.dart';
import '../data/lume_source_engine.dart';
import '../data/lume_source_repository.dart';
import '../data/lume_stream_auditor.dart';
import '../domain/lume_source_rule.dart';

/// 聚合出来的一个「歌手」入口。
class LumeArtistHit {
  const LumeArtistHit({required this.name, this.cover});

  final String name;
  final String? cover;
}

/// 首页推荐的一条货架。
class LumeChartShelf {
  const LumeChartShelf({
    required this.ruleId,
    required this.chartId,
    required this.title,
    required this.songs,
    this.cover,
  });

  final String ruleId;
  final String chartId;
  final String title;
  final String? cover;
  final List<Song> songs;

  String get key => '$ruleId::$chartId';
}

/// 一次播放解析的完整结果：除了能出声的 URL，还带上「实际命中的那个候选源」
/// 的身份（规则、曲目 id、时长）。
///
/// 聚合搜索里同一首歌的不同源可能是不同版本（例如原版 237s、剪辑版 169s、
/// Live 版），最终被选中播放的候选未必是搜索列表上展示的那条。把命中的候选
/// 写回歌曲，歌词兜底、下载歌词、下一次重播才会对着真正在播的版本，而不是
/// 对着搜索页的元数据猜。
class LumePlayResolution {
  const LumePlayResolution({
    required this.url,
    required this.ruleId,
    required this.trackId,
    required this.title,
    required this.artist,
    required this.album,
    required this.duration,
    required this.detail,
    required this.vars,
    required this.partial,
  });

  final String url;
  final String ruleId;
  final String trackId;
  final String title;
  final String artist;
  final String album;
  final int duration;
  final String detail;
  final Map<String, String> vars;
  final bool partial;

  /// 把命中候选的身份与时长合进原歌曲。保留原 id / source / 歌名歌手 / 封面
  /// （展示与队列索引不跳变），只更新 lume 源定位与时长。
  Song mergeInto(Song song) {
    final lx = <String, dynamic>{...?song.lx};
    lx['lumeRuleId'] = ruleId;
    lx['lumeTrackId'] = trackId;
    lx['lumeVars'] = vars;
    if (detail.isNotEmpty) {
      lx['lumeDetail'] = detail;
    } else {
      lx.remove('lumeDetail');
    }
    final nextDuration = duration > 0 ? duration : song.duration;
    return song.copyWith(duration: nextDuration, lx: lx);
  }
}

/// 多源聚合层。
///
/// 职责：
///  1. 搜索时把所有启用的规则并发跑一遍，按「歌名 + 首个歌手」去重，
///     同一首歌只留一条，代表源选历史上响应最快的那条；
///  2. 其余源的同一首歌塞进 `song.lx['lumeAlt']` 当备份；
///  3. 播放解析（[resolve]）先试代表源，失败按延迟顺序换下一个，全挂再
///     用「歌名 歌手」重新聚合搜索一次 —— 用户不用知道源是哪家。
class LumeAggregator {
  LumeAggregator(this._runtime, {LumeStreamAuditor? auditor})
    : _auditor = auditor ?? LumeStreamAuditor();

  final LumeRuleRuntime _runtime;

  /// 直链体检器：挡掉「只有 30 秒试听」和「拿网页冒充音频」的直链。
  final LumeStreamAuditor _auditor;

  LumeStreamAuditor get auditor => _auditor;

  static const String _latencyKey = 'lume.latency.v1';
  static const String _aggSourceId = 'lume:agg';

  final Map<String, int> _latency = <String, int>{};

  /// 每首歌上次实测最快的源（歌名|歌手 → ruleId），下次直接走它。
  final Map<String, String> _fastRule = <String, String>{};
  Future<void>? _latencyLoading;
  SharedPreferences? _prefs;
  LumeArtistCatalog? _coverCatalog;

  LumeArtistCatalog get _catalog => _coverCatalog ??= LumeArtistCatalog();

  int latencyOf(String ruleId) => _latency[ruleId] ?? 600;

  Future<void> _ensureLatencyLoaded() {
    return _latencyLoading ??= () async {
      try {
        _prefs = await SharedPreferences.getInstance();
        final raw = _prefs?.getString(_latencyKey);
        if (raw == null || raw.isEmpty) return;
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          decoded.forEach((key, value) {
            final parsed = value is int ? value : int.tryParse('$value');
            if (parsed != null) _latency[key.toString()] = parsed;
          });
        }
      } catch (_) {}
    }();
  }

  Future<void> _recordLatency(String ruleId, int millis) async {
    await _ensureLatencyLoaded();
    final old = _latency[ruleId];
    // 指数滑动平均，防止一次抖动把整条源判死。
    _latency[ruleId] = old == null
        ? millis
        : (old * 0.6 + millis * 0.4).round();
    try {
      await _prefs?.setString(_latencyKey, jsonEncode(_latency));
    } catch (_) {}
  }

  // ---------------------------------------------------------------------------
  // 搜索
  // ---------------------------------------------------------------------------

  Future<List<Song>> search(
    String query, {
    int perSource = 10,
    int max = 40,
  }) async {
    final keyword = query.trim();
    if (keyword.isEmpty) return const [];
    // metadataOnly 的源（网易云榜单/歌手镜像）只供货架与歌手页，不进搜索结果，
    // 免得同一首歌多出一条「点进去还得再换源」的元数据行。
    final rules = _runtime.store.enabledRules
        .where((rule) => !rule.metadataOnly)
        .toList(growable: false);
    if (rules.isEmpty) return const [];

    final lists = await Future.wait([
      for (final rule in rules) _timedSearch(rule, keyword, perSource),
    ]);

    final grouped = <String, _SongGroup>{};
    for (final list in lists) {
      for (final song in list) {
        final key = _dedupeKey(song.title, song.artist);
        final group = grouped.putIfAbsent(key, () => _SongGroup(song));
        group.add(song);
      }
    }
    final result = grouped.values.map((group) => group.toSong()).toList()
      ..sort((a, b) {
        // 先看规则权重（全曲源 > 试听源），再看历史延迟。
        final byWeight = _weightOf(b).compareTo(_weightOf(a));
        if (byWeight != 0) return byWeight;
        final byLatency = latencyOf(
          _ruleIdOf(a),
        ).compareTo(latencyOf(_ruleIdOf(b)));
        if (byLatency != 0) return byLatency;
        return 0;
      });
    return result.take(max).toList(growable: false);
  }

  int _weightOf(Song song) {
    final rule = _runtime.store.byId(_ruleIdOf(song));
    return rule?.weight ?? 0;
  }

  Future<List<Song>> _timedSearch(
    LumeSourceRule rule,
    String keyword,
    int limit,
  ) async {
    final watch = Stopwatch()..start();
    try {
      final songs = await _runtime.engine
          .searchSongs(rule, keyword, limit: limit)
          .timeout(const Duration(seconds: 8));
      watch.stop();
      if (songs.isNotEmpty) {
        await _recordLatency(rule.id, watch.elapsedMilliseconds);
      }
      return songs;
    } catch (_) {
      return const [];
    }
  }

  /// 歌手页：把所有源按歌手名（含中英文别名）搜一遍，筛出 artist 里含这个名字的歌。
  Future<List<Song>> artistSongs(
    String artist, {
    int perSource = 20,
    int max = 120,
  }) async {
    final name = artist.trim();
    if (name.isEmpty) return const [];
    // 「周杰伦」和「Jay Chou」是同一个人：两种写法各搜一遍再合并去重，
    // 否则歌手页永远只显示一半的歌。
    final variants = LumeArtistAliases.variants(name);
    final needles = variants.map(_normalize).toList();
    final buckets = await Future.wait(
      variants.map(
        (variant) => search(variant, perSource: perSource, max: max),
      ),
    );
    final seen = <String>{};
    final merged = <Song>[];
    for (var i = 0; i < buckets.length; i++) {
      final needle = needles[i];
      for (final song in buckets[i]) {
        final fields = _splitArtists(song.artist).map(_normalize).toList();
        final matches =
            fields.any(
              (item) => item.contains(needle) || needle.contains(item),
            ) ||
            _normalize(song.artist).contains(needle);
        if (!matches) continue;
        final key = '${_normalize(song.title)}|${_normalize(song.artist)}';
        if (!seen.add(key)) continue;
        merged.add(song);
        if (merged.length >= max) break;
      }
      if (merged.length >= max) break;
    }
    if (merged.isNotEmpty) return merged;
    // 一个都没匹配上（歌手名写法特别怪）时退回原始搜索结果，不要让页面空掉。
    return (await search(
      name,
      perSource: perSource,
      max: max * 2,
    )).take(max).toList(growable: false);
  }

  /// 从一批搜索结果里抽出歌手入口（按出现次数排序，中英文名已归一）。
  List<LumeArtistHit> artistsFrom(List<Song> songs, {int max = 6}) {
    final counts = <String, int>{};
    final covers = <String, String?>{};
    // 先按「别名表 + 歌名重合度」把人归到一起，再统计。
    final titles = <String, Set<String>>{};
    for (final song in songs) {
      final title = _normalizeTitle(song.title);
      for (final raw in _splitArtists(song.artist)) {
        if (raw.isEmpty) continue;
        final name = LumeArtistAliases.canonical(raw);
        counts[name] = (counts[name] ?? 0) + 1;
        covers.putIfAbsent(name, () => song.coverUrl);
        if (title.isNotEmpty) titles.putIfAbsent(name, () => {}).add(title);
      }
    }
    final parent = <String, String>{for (final name in counts.keys) name: name};
    String find(String name) {
      var root = name;
      while (parent[root] != root) {
        root = parent[root]!;
      }
      while (parent[name] != root) {
        final next = parent[name]!;
        parent[name] = root;
        name = next;
      }
      return root;
    }

    final names = counts.keys.toList();
    for (var i = 0; i < names.length; i++) {
      for (var j = i + 1; j < names.length; j++) {
        final a = titles[names[i]] ?? const <String>{};
        final b = titles[names[j]] ?? const <String>{};
        if (a.isEmpty || b.isEmpty) continue;
        final overlap = a.intersection(b).length;
        final smaller = a.length < b.length ? a.length : b.length;
        if (overlap >= 3 && overlap * 10 >= smaller * 6) {
          final ra = find(names[i]);
          final rb = find(names[j]);
          if (ra != rb) {
            // 歌多的当代表；歌数一样时留中文名（更贴近用户搜索词）。
            final scoreA = counts[ra]! * 2 + (_hasCjk(ra) ? 1 : 0);
            final scoreB = counts[rb]! * 2 + (_hasCjk(rb) ? 1 : 0);
            parent[scoreA >= scoreB ? rb : ra] = scoreA >= scoreB ? ra : rb;
          }
        }
      }
    }

    final merged = <String, int>{};
    final mergedCovers = <String, String?>{};
    for (final name in names) {
      final root = find(name);
      merged[root] = (merged[root] ?? 0) + counts[name]!;
      mergedCovers.putIfAbsent(root, () => covers[name]);
    }
    final sorted = merged.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return [
      for (final entry in sorted.take(max))
        LumeArtistHit(name: entry.key, cover: mergedCovers[entry.key]),
    ];
  }

  /// 给搜索结果补齐封面：搜索接口里不少源（酷狗/酷我）不带封面，
  /// QQ 智能联想也没有 albummid，这里按「歌名 + 歌手」查网易云曲库元数据补上，
  /// 只用于列表展示；拿不到就保持空，交给 UI 显示占位图。
  Future<List<Song>> fillCovers(List<Song> songs, {int max = 30}) async {
    if (songs.isEmpty) return songs;
    final targets = <int>[];
    for (var i = 0; i < songs.length && targets.length < max; i++) {
      if (!isUsableCoverUrl(songs[i].coverUrl)) targets.add(i);
    }
    final out = List<Song>.from(songs);
    if (targets.isEmpty) return out;
    var cursor = 0;
    Future<void> worker() async {
      while (true) {
        final slot = cursor++;
        if (slot >= targets.length) return;
        final index = targets[slot];
        final song = songs[index];
        String? cover;
        try {
          cover = await _catalog
              .coverFor(song.title, artist: song.artist)
              .timeout(const Duration(seconds: 5));
        } catch (_) {
          cover = null;
        }
        if (isUsableCoverUrl(cover)) {
          out[index] = song.copyWith(coverUrl: cover);
        } else if ((song.coverUrl ?? '').isNotEmpty) {
          // 清掉坏链（例如旧的 QQ 规则拼出的空 albummid 地址）。
          out[index] = song.copyWith(coverUrl: '');
        }
      }
    }

    await Future.wait(List.generate(4, (_) => worker()));
    return out;
  }

  /// 搜索页的歌手入口补真实头像（网易云歌手资料），失败保留原封面/占位。
  Future<List<LumeArtistHit>> fillArtistCovers(List<LumeArtistHit> hits) async {
    if (hits.isEmpty) return hits;
    return Future.wait(
      hits.map((hit) async {
        try {
          final profile = await _catalog
              .profile(hit.name)
              .timeout(const Duration(seconds: 4));
          final cover = profile?.cover ?? '';
          if (isUsableCoverUrl(cover)) {
            return LumeArtistHit(name: hit.name, cover: cover);
          }
        } catch (_) {}
        return hit;
      }),
    );
  }

  static bool isUsableCoverUrl(String? url) {
    if (url == null) return false;
    final value = url.trim();
    if (value.isEmpty || !value.startsWith('http')) return false;
    if (RegExp(r'T002R\d+x\d+M000\.jpg$').hasMatch(value)) return false;
    return true;
  }

  /// 聚合去重后，用同组其他候选补齐主候选缺失的时长/封面/专辑。
  /// GD Studio 的搜索接口不返回时长，若它被选为代表源，下游的歌词版本
  /// 过滤就会失效，所以这里从别的源把时长借过来。
  static Song fillMissingMetadata(Song primary, Iterable<Song> candidates) {
    final duration = primary.duration > 0
        ? primary.duration
        : candidates
              .map((song) => song.duration)
              .firstWhere((value) => value > 0, orElse: () => 0);
    final cover = isUsableCoverUrl(primary.coverUrl)
        ? primary.coverUrl
        : candidates
              .map((song) => song.coverUrl)
              .firstWhere(isUsableCoverUrl, orElse: () => '');
    final album = primary.album.isNotEmpty
        ? primary.album
        : candidates
              .map((song) => song.album)
              .firstWhere((value) => value.isNotEmpty, orElse: () => '');
    return primary.copyWith(duration: duration, coverUrl: cover, album: album);
  }

  /// 歌手名匹配打分：
  ///  3 = 完全一致，或合作曲里有一位共同歌手；
  ///  2 = 别名写法互相包含（如「Wiz_H张子豪」与「张子豪」）；
  ///  0 = 对不上。
  /// 别名包含只接受足够长的名字，避免单字把无关歌手匹配上。
  static int artistMatchScore(List<String> have, List<String> want) {
    String norm(String value) => value
        .toLowerCase()
        .replaceAll(RegExp(r'[\s\-_·・.,，。!！?？()（）\[\]【】]'), '');
    final a = have.map(norm).where((item) => item.isNotEmpty).toSet();
    final b = want.map(norm).where((item) => item.isNotEmpty).toSet();
    if (a.isEmpty || b.isEmpty) return 0;
    if (a.length == b.length && a.containsAll(b)) return 3;
    for (final x in a) {
      if (b.contains(x)) return 3;
    }
    for (final x in a) {
      for (final y in b) {
        final shorter = x.length <= y.length ? x : y;
        final longer = x.length <= y.length ? y : x;
        if (shorter.isEmpty) continue;
        final minLength = RegExp(r'[\u4e00-\u9fff]').hasMatch(shorter) ? 2 : 3;
        if (shorter.length >= minLength && longer.contains(shorter)) {
          return 2;
        }
      }
    }
    return 0;
  }

  static String _normalizeTitle(String value) => value.toLowerCase().replaceAll(
    RegExp(r'[\s\-_/（）()【】\[\]·.,，。!！?？"]'),
    '',
  );

  static bool _hasCjk(String value) =>
      value.codeUnits.any((unit) => unit >= 0x4E00 && unit <= 0x9FFF);

  // ---------------------------------------------------------------------------
  // 推荐 / 榜单
  // ---------------------------------------------------------------------------

  Future<List<LumeChartShelf>> charts({int perChart = 12}) async {
    // 首页货架先上「元数据镜像源」（网易云榜单），再按权重排别的源，
    // 这样推荐位永远是网易云的榜单内容，播放仍落到自建音源。
    final all = _runtime.store.enabledRules
        .where((rule) => rule.charts.isNotEmpty)
        .toList();
    final rules = <LumeSourceRule>[
      ...all.where((rule) => rule.metadataOnly),
      ...(all.where((rule) => !rule.metadataOnly).toList()
        ..sort((a, b) => b.weight.compareTo(a.weight))),
    ];
    if (rules.isEmpty) return const [];
    final shelves = <LumeChartShelf>[];
    final futures = <Future<void>>[];
    for (final rule in rules) {
      for (final chart in rule.charts) {
        futures.add(() async {
          try {
            final tracks = await _runtime.engine
                .fetchChart(rule, chart, limit: perChart)
                .timeout(const Duration(seconds: 10));
            if (tracks.isEmpty) return;
            final songs = tracks
                .map((track) => _chartSong(rule, track))
                .toList(growable: false);
            shelves.add(
              LumeChartShelf(
                ruleId: rule.id,
                chartId: chart.id,
                title: chart.title,
                cover: chart.cover.isEmpty
                    ? songs.firstOrNull?.coverUrl
                    : chart.cover,
                songs: songs,
              ),
            );
          } catch (_) {}
        }());
      }
    }
    await Future.wait(futures);
    // 按规则顺序排，保证每次进首页货架顺序一致。
    final order = <String, int>{
      for (var i = 0; i < rules.length; i += 1) rules[i].id: i,
    };
    shelves.sort((a, b) {
      final byRule = (order[a.ruleId] ?? 99).compareTo(order[b.ruleId] ?? 99);
      if (byRule != 0) return byRule;
      return a.chartId.compareTo(b.chartId);
    });
    return shelves;
  }

  /// 单条货架（榜单详情页用）。
  Future<LumeChartShelf?> chart(
    String ruleId,
    String chartId, {
    int perChart = 100,
  }) async {
    final rule = _runtime.store.byId(ruleId);
    if (rule == null) return null;
    RuleChart? chart;
    for (final item in rule.charts) {
      if (item.id == chartId) {
        chart = item;
        break;
      }
    }
    if (chart == null) return null;
    try {
      final tracks = await _runtime.engine.fetchChart(
        rule,
        chart,
        limit: perChart,
      );
      if (tracks.isEmpty) return null;
      final songs = tracks
          .map((track) => _chartSong(rule, track))
          .toList(growable: false);
      return LumeChartShelf(
        ruleId: rule.id,
        chartId: chart.id,
        title: chart.title,
        cover: chart.cover.isEmpty ? songs.first.coverUrl : chart.cover,
        songs: songs,
      );
    } catch (_) {
      return null;
    }
  }

  /// 榜单里的歌只是「元数据」，播放时要靠 [resolve] 重新找可用的源。
  Song _chartSong(LumeSourceRule rule, LumeTrack track) {
    final song = _runtime.engine.toSong(rule, track);
    return song.copyWith(
      id: 'chart_${rule.id}_${track.id}',
      source: _aggSourceId,
      lx: {
        ...?song.lx,
        'lumeChart': true,
        'lumeChartRule': rule.id,
      },
    );
  }

  // ---------------------------------------------------------------------------
  // 播放解析（自动换源）
  // ---------------------------------------------------------------------------

  /// 上次解析成功的那条候选（含源和 trackId），下次重播直接试它，不再全站重搜。
  final Map<String, _LumeCandidate> _fastCandidate = <String, _LumeCandidate>{};

  /// 同名不同版本（剪辑 / DJ / 加速 / 试听）的时长容差，超过即视为不同版本。
  static const int durationToleranceSeconds = 5;

  /// 候选自带的时长与目标时长是否明确对不上。任一方时长未知（<= 0）不算错配，
  /// 交给后续流程判断，避免把不返回时长的源（GD / QQ）直接淘汰。
  static bool durationMismatch(int candidateSeconds, int targetSeconds) {
    if (candidateSeconds <= 0 || targetSeconds <= 0) return false;
    return (candidateSeconds - targetSeconds).abs() > durationToleranceSeconds;
  }

  Future<String?> resolve(Song song, {String quality = '320k'}) async {
    final result = await resolveWithCandidate(song, quality: quality);
    return result?.url;
  }

  /// 与 [resolve] 相同，但返回实际命中的候选源信息（规则 / 曲目 id / 时长），
  /// 供播放层把「真正在播的版本」写回歌曲，用于歌词匹配与后续换源。
  Future<LumePlayResolution?> resolveWithCandidate(
    Song song, {
    String quality = '320k',
  }) async {
    final strict = await _resolveInternal(
      song,
      quality: quality,
      matchDuration: true,
    );
    if (strict != null || song.duration <= 0) return strict;
    // 时长对得上的候选全挂了：放开时长限制兜底，至少保证能播出声。
    return _resolveInternal(song, quality: quality, matchDuration: false);
  }

  Future<LumePlayResolution?> _resolveInternal(
    Song song, {
    required String quality,
    required bool matchDuration,
  }) async {
    final key = _dedupeKey(song.title, song.artist);
    final knownFast = _fastRule[key];
    bool usable(_LumeCandidate candidate) =>
        quality != 'flac' || _supportsLossless(candidate);
    bool allowed(_LumeCandidate candidate) =>
        !matchDuration ||
        (!candidate.legacyMeta &&
            !durationMismatch(candidate.duration, song.duration));
    final candidates = _candidatesOf(
      song,
    ).where(usable).where(allowed).toList();
    // 上次这歌最快的是哪个源，先把那个源排最前、单独试一次，命中就不用惊动其他源。
    if (knownFast != null) {
      final preferred = candidates.where(
        (c) => c.ruleId == knownFast,
      );
      if (preferred.isNotEmpty) {
        final hit = await _play(preferred.first, quality);
        if (hit != null && !hit.partial) return _resolution(hit);
      }
    }
    var result = await _racePlay(candidates, quality);
    if (result != null && !result.partial) {
      _fastRule[key] = result.ruleId;
      return _resolution(result);
    }
    _PlayResult? partial = result?.partial == true ? result : null;

    // 榜单歌 / 元数据歌：上次解析成功的那条候选先试一次。
    final fastCandidate = _fastCandidate[key];
    if (fastCandidate != null &&
        usable(fastCandidate) &&
        allowed(fastCandidate)) {
      final hit = await _play(fastCandidate, quality);
      if (hit != null && !hit.partial) return _resolution(hit);
    }

    // 按歌名+歌手在所有音源里流式匹配：哪个源先搜出匹配就先解析哪个，
    // 放出完整直链立刻返回，不等慢源；所有命中项都竞速，不再死磕最高分那一条。
    result = await _resolveBySearch(
      song,
      key,
      song.artist,
      quality,
      matchDuration: matchDuration,
    );
    if (result == null && song.artist.isNotEmpty) {
      // 「歌名+歌手」被某些源的搜索拆坏了，只搜歌名兜底。
      result = await _resolveBySearch(
        song,
        key,
        '',
        quality,
        matchDuration: matchDuration,
      );
    }
    if (result != null) {
      if (!result.partial) return _resolution(result);
      partial ??= result;
    }
    // 实在只有 30 秒试听，也好过什么都没有 —— 交给上层提示「这是试听」。
    return partial == null ? null : _resolution(partial);
  }

  LumePlayResolution _resolution(_PlayResult result) {
    final candidate = result.candidate;
    return LumePlayResolution(
      url: result.url,
      ruleId: candidate.ruleId,
      trackId: candidate.trackId,
      title: candidate.title,
      artist: candidate.artist,
      album: candidate.album,
      duration: candidate.duration,
      detail: candidate.detail,
      vars: candidate.vars,
      partial: result.partial,
    );
  }

  Future<_PlayResult?> _resolveBySearch(
    Song song,
    String key,
    String artist,
    String quality, {
    bool matchDuration = true,
  }
  ) {
    final completer = Completer<_PlayResult?>();
    _PlayResult? partial;
    final seen = <String>{};
    final queue = <_LumeCandidate>[];
    var running = 0;
    var searching = true;
    var aborted = false;

    void pump() {
      while (!aborted && running < 6 && queue.isNotEmpty) {
        final candidate = queue.removeAt(0);
        running++;
        _play(candidate, quality)
            .then((result) {
              if (result == null) return;
              if (!result.partial) {
                if (!completer.isCompleted) {
                  aborted = true;
                  _fastRule[key] = result.ruleId;
                  _fastCandidate[key] = candidate;
                  completer.complete(result);
                }
              } else {
                partial ??= result;
              }
            })
            .whenComplete(() {
              running--;
              pump();
            });
      }
      if (!searching &&
          running == 0 &&
          queue.isEmpty &&
          !completer.isCompleted) {
        completer.complete(partial);
      }
    }

    unawaited(
      _runtime
          .searchMatchesStream(
            song.title,
            artist,
            matchArtist: song.artist,
            onMatches: (matches) {
              if (aborted) return;
              for (final item in matches.take(4)) {
                for (final candidate in _candidatesOf(item.song)) {
                  if (quality == 'flac' && !_supportsLossless(candidate)) {
                    continue;
                  }
                  if (matchDuration &&
                      (candidate.legacyMeta ||
                          durationMismatch(candidate.duration, song.duration))) {
                    // 同名剪辑 / DJ 版（如 169s 的《三人游》）：和元数据时长
                    // 明确对不上的候选直接跳过，避免播错版本还带回错歌词。
                    continue;
                  }
                  if (seen.add('${candidate.ruleId}|${candidate.trackId}')) {
                    queue.add(candidate);
                  }
                }
              }
              pump();
            },
          )
          .whenComplete(() {
            searching = false;
            pump();
          }),
    );
    return completer.future;
  }

  /// 并发体检多个候选源：谁先给出「完整可播放」的直链就用谁，
  /// 先出的直接返回，不等慢源，用户点下去就能听到声音。
  Future<_PlayResult?> _racePlay(
    List<_LumeCandidate> candidates,
    String quality,
  ) {
    if (candidates.isEmpty) return Future.value(null);
    // 同一次只并发体检前 5 个候选，避免一首歌把全站源都打一遍；
    // 这一批全挂再换下一批，保证排在后面的源也有机会。
    final probe = candidates.length > 5 ? candidates.sublist(0, 5) : candidates;
    final rest = candidates.length > 5
        ? candidates.sublist(5)
        : const <_LumeCandidate>[];
    final completer = Completer<_PlayResult?>();
    var pending = probe.length;
    _PlayResult? partial;
    for (final candidate in probe) {
      _play(candidate, quality)
          .then((result) {
            if (result == null) return;
            if (!result.partial) {
              if (!completer.isCompleted) completer.complete(result);
              return;
            }
            partial ??= result;
          })
          .whenComplete(() {
            pending--;
            if (pending == 0 && !completer.isCompleted) {
              completer.complete(partial);
            }
          });
    }
    return completer.future.then((result) async {
      if (result != null || rest.isEmpty) return result;
      return _racePlay(rest, quality);
    });
  }

  Future<_PlayResult?> _play(_LumeCandidate candidate, String quality) async {
    final rule = _runtime.store.byId(candidate.ruleId);
    if (rule == null || rule.metadataOnly) return null;
    final watch = Stopwatch()..start();
    try {
      final url = await _runtime.engine
          .resolvePlayUrl(rule, candidate.toTrack(), quality: quality)
          .timeout(const Duration(seconds: 12));
      watch.stop();
      if (url == null || url.isEmpty) return null;
      // 解析出来只是第一步：vkeys 的 VIP 曲、网易云外链的 404 页都会走到这里，
      // 体检不过就当这个源没货，继续换下一个。
      final audit = await _auditor.audit(
        url,
        durationSeconds: candidate.duration,
        headers: {
          if (rule.headers['Referer'] != null)
            'Referer': rule.headers['Referer']!,
        },
      );
      if (audit.verdict == LumeStreamVerdict.snippet) {
        return _PlayResult(url, partial: true, candidate: candidate);
      }
      if (!audit.isPlayable) return null;
      await _recordLatency(rule.id, watch.elapsedMilliseconds);
      return _PlayResult(url, partial: false, candidate: candidate);
    } catch (_) {}
    return null;
  }

  bool _supportsLossless(_LumeCandidate candidate) {
    final rule = _runtime.store.byId(candidate.ruleId);
    return rule?.qualityMap.containsKey('flac') ?? false;
  }

  List<_LumeCandidate> _candidatesOf(Song song) {
    final list = <_LumeCandidate>[];
    final ruleId = song.lx?['lumeRuleId']?.toString();
    if (ruleId != null && ruleId.isNotEmpty) {
      list.add(
        _LumeCandidate(
          ruleId: ruleId,
          trackId: song.lx?['lumeTrackId']?.toString() ?? song.id,
          title: song.title,
          artist: song.artist,
          album: song.album,
          cover: song.coverUrl ?? '',
          duration: song.duration,
          detail: song.lx?['lumeDetail']?.toString() ?? '',
          vars: _stringMap(song.lx?['lumeVars']),
        ),
      );
    }
    final alts = song.lx?['lumeAlt'];
    if (alts is List) {
      for (final item in alts) {
        if (item is! Map) continue;
        final map = Map<String, dynamic>.from(item);
        final altRule = map['ruleId']?.toString();
        if (altRule == null || altRule.isEmpty) continue;
        // 旧版本保存的 lumeAlt 没有 duration 字段：这些候选来自老搜索，
        // 版本信息不可信，标记后只在「放开时长限制」的最后兜底里才使用。
        final hasDuration = map.containsKey('duration');
        final altDuration = hasDuration
            ? (int.tryParse(map['duration']?.toString() ?? '') ?? 0)
            : 0;
        list.add(
          _LumeCandidate(
            ruleId: altRule,
            trackId: map['trackId']?.toString() ?? '',
            title: map['title']?.toString() ?? song.title,
            artist: map['artist']?.toString() ?? song.artist,
            album: map['album']?.toString() ?? song.album,
            cover: map['cover']?.toString() ?? song.coverUrl ?? '',
            duration: altDuration,
            detail: map['detail']?.toString() ?? '',
            vars: _stringMap(map['vars']),
            legacyMeta: !hasDuration,
          ),
        );
      }
    }
    // 快源优先；历史延迟相同的保持原本顺序。
    final indexed = list.asMap().entries.toList()
      ..sort((a, b) {
        final byLatency = latencyOf(
          a.value.ruleId,
        ).compareTo(latencyOf(b.value.ruleId));
        if (byLatency != 0) return byLatency;
        return a.key.compareTo(b.key);
      });
    return [for (final entry in indexed) entry.value];
  }

  // ---------------------------------------------------------------------------
  // 工具
  // ---------------------------------------------------------------------------

  String _ruleIdOf(Song song) => song.lx?['lumeRuleId']?.toString() ?? '';

  static Map<String, String> _stringMap(Object? raw) {
    if (raw is! Map) return const {};
    return {
      for (final entry in raw.entries)
        if (entry.value != null) entry.key.toString(): entry.value.toString(),
    };
  }

  static List<String> _splitArtists(String raw) {
    return raw
        .split(RegExp(r'[/、,&;,]|\sfeat\.?\s|\sft\.?\s'))
        .map((item) => item.trim())
        .where((item) => item.isNotEmpty)
        .toList(growable: false);
  }

  static final RegExp _bracketPattern = RegExp(r'[\(\[（【][^\)\]）】]*[\)\]）】]');

  /// 版本标签：原版为空串；Live / 伴奏 / 翻唱 / Remix 等各自成组。
  /// 只扫描括号内、连字符后的后缀和末尾词，避免把 "Live Forever" 这类
  /// 正常歌名误判成 Live 版本。
  static String versionSignature(String raw) {
    var text = raw.toLowerCase().trim();
    text = text
        .replaceAll('（', '(')
        .replaceAll('）', ')')
        .replaceAll('【', '[')
        .replaceAll('】', ']')
        .replaceAll('《', ' ')
        .replaceAll('》', ' ');
    final tags = <String>{};

    void scan(String segment) {
      final s = segment.toLowerCase();
      // 音乐节 / 艺术节 / 巡演 / 音乐会 / 晚会等现场演出也算 Live 版本，
      // 否则「怪物 (2023云思妙想音乐艺术节洛杉矶站)」这类标题会被当成原版，
      // 在歌手页点歌时被竞速抢先播放。
      if (RegExp(
        r'\blive\b|现场|演唱会|综艺|声生不息|音乐现场|'
        r'音乐节|艺术节|音乐艺术节|巡回|巡演|音乐会|音乐盛典|盛典|'
        r'晚会|歌会|演出|\bconcert\b|\bfestival\b|\btour\b|\bshowcase\b',
      ).hasMatch(s)) {
        tags.add('live');
      }
      if (RegExp(
        r'伴奏|纯音乐|无人声|消音|卡拉ok|ktv|karaoke|instrumental|\binst\b|\binst\.',
      ).hasMatch(s)) {
        tags.add('inst');
      }
      if (RegExp(r'\bcover\b|翻唱|翻自|翻版').hasMatch(s)) {
        tags.add('cover');
      }
      if (RegExp(r'\bremix\b|\bdj\b|混音|重混').hasMatch(s)) {
        tags.add('remix');
      }
      if (RegExp(r'\bdemo\b').hasMatch(s)) tags.add('demo');
      if (RegExp(r'加速|\bspeed ?up\b|\bsped up\b').hasMatch(s)) {
        tags.add('speedup');
      }
      if (RegExp(r'降速|\bslow(?:ed)? ?down\b').hasMatch(s)) {
        tags.add('slowed');
      }
      if (RegExp(r'降调|升调|变速|变调').hasMatch(s)) tags.add('pitch');
      if (RegExp(r'试听|片段|剪辑|\bpreview\b|\bsnippet\b').hasMatch(s)) {
        tags.add('preview');
      }
      if (RegExp(r'钢琴版|吉他版|\bpiano version\b|\bguitar version\b').hasMatch(s)) {
        tags.add('arrangement');
      }
    }

    for (final match in _bracketPattern.allMatches(text)) {
      final content = match.group(0) ?? '';
      scan(content.replaceAll(RegExp(r'^[\(\[\（【]|[\)\]\）】]$'), ''));
    }
    final withoutBrackets = text.replaceAll(_bracketPattern, ' ').trim();
    // "歌名 - Live" / "歌名 Live" 这类后缀
    final dashMatch = RegExp(r'\s*[-–—]\s*(.+)$').firstMatch(withoutBrackets);
    if (dashMatch != null) scan(dashMatch.group(1) ?? '');
    final tokens = withoutBrackets
        .split(RegExp(r'\s+'))
        .where((token) => token.isNotEmpty)
        .toList();
    if (tokens.length > 1) scan(tokens.last);
    // 紧贴歌名的中文后缀：三人游伴奏 / 三人游现场版
    final attached = RegExp(
      r'(?:live版|remix版|demo版|伴奏|纯音乐|现场版?|伴奏版?|dj版?|加速版?|降调版?|升调版?|翻唱版?)$',
    ).firstMatch(withoutBrackets);
    if (attached != null) scan(attached.group(0) ?? '');
    final list = tags.toList()..sort();
    return list.join('+');
  }

  /// 用于比较的歌名主体：去掉括号内容、版本后缀和标点。
  static String baseTitle(String raw) {
    var text = raw.toLowerCase();
    text = text.replaceAll(_bracketPattern, ' ');
    final dash = RegExp(r'\s*[-–—]\s*').firstMatch(text);
    if (dash != null) {
      text = text.substring(0, dash.start);
    }
    text = text.replaceAll(
      RegExp(
        r'\s*(?:\blive\b|\bremix\b|\bdemo\b|\binst\.?\b|\binstrumental\b|\bcover\b|\bkaraoke\b|\bktv\b|伴奏|纯音乐|现场版?|伴奏版?|dj版?|加速版?|降调版?|升调版?|翻唱版?)\s*$',
      ),
      '',
    );
    text = text.replaceAll(RegExp(r"""[\s\-_·・.,;:"'!?~《》]"""), '');
    return text.trim();
  }

  static String _normalize(String raw) {
    var text = raw.toLowerCase();
    text = text.replaceAll(RegExp(r"""[\s\-_·・.,;:"'!?~《》()（）]"""), '');
    return text.trim();
  }

  static String _dedupeKey(String title, String artist) {
    final firstArtist = _splitArtists(artist).firstOrNull ?? artist;
    return '${baseTitle(title)}|${versionSignature(title)}|${_normalize(firstArtist)}';
  }
}

class _SongGroup {
  _SongGroup(this.first);

  final Song first;
  final List<Song> candidates = <Song>[];

  void add(Song song) {
    candidates.add(song);
  }

  Song toSong() {
    // 代表：优先带封面的那条（候选顺序即规则启用顺序，稳定）。
    final primary = candidates.firstWhere(
      (song) => LumeAggregator.isUsableCoverUrl(song.coverUrl),
      orElse: () => candidates.first,
    );
    // 补齐主候选缺失的元数据：例如 GD 聚合源不返回时长，若代表源选了它，
    // 歌词兜底就拿不到时长过滤（会选到 Live/缩短版的词）。从其他候选里借。
    final chosen = LumeAggregator.fillMissingMetadata(primary, candidates);
    final alts = <Map<String, dynamic>>[];
    for (final song in candidates) {
      if (identical(song, primary)) continue;
      final ruleId = song.lx?['lumeRuleId']?.toString() ?? '';
      if (ruleId.isEmpty) continue;
      alts.add({
        'ruleId': ruleId,
        'trackId': song.lx?['lumeTrackId']?.toString() ?? song.id,
        'vars': song.lx?['lumeVars'] ?? const <String, String>{},
        if ((song.lx?['lumeDetail']?.toString() ?? '').isNotEmpty)
          'detail': song.lx!['lumeDetail'],
        // 候选自己的版本信息：解析时用来淘汰同名不同时长的错版，
        // 并让上层把实际播放版本的身份同步给歌词检索。
        'duration': song.duration,
        'title': song.title,
        'artist': song.artist,
        if (song.album.isNotEmpty) 'album': song.album,
        if (song.coverUrl != null && song.coverUrl!.isNotEmpty)
          'cover': song.coverUrl,
      });
    }
    final lx = <String, dynamic>{
      ...?primary.lx,
      if (alts.isNotEmpty) 'lumeAlt': alts,
      'lumeSources': candidates.length,
    };
    return chosen.copyWith(lx: lx);
  }
}

class _LumeCandidate {
  const _LumeCandidate({
    required this.ruleId,
    required this.trackId,
    required this.title,
    required this.artist,
    required this.album,
    required this.cover,
    required this.duration,
    required this.detail,
    required this.vars,
    this.legacyMeta = false,
  });

  final String ruleId;
  final String trackId;
  final String title;
  final String artist;
  final String album;
  final String cover;
  final int duration;
  final String detail;
  final Map<String, String> vars;

  /// 来自旧版本缓存的候选（lumeAlt 缺少 duration 字段）：默认不可信，
  /// 严格时长过滤阶段不让它参与竞速。
  final bool legacyMeta;

  LumeTrack toTrack() => LumeTrack(
    id: trackId,
    title: title,
    artist: artist,
    album: album,
    cover: cover,
    durationSeconds: duration,
    detailUrl: detail,
    vars: vars,
  );
}

/// 一次播放解析的结果。[partial] 为 true 表示体检判定「只有试听片段」。
class _PlayResult {
  const _PlayResult(this.url, {required this.partial, required this.candidate});

  final String url;
  final bool partial;
  final _LumeCandidate candidate;

  String get ruleId => candidate.ruleId;
}
