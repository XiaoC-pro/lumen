import 'dart:async';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../../../features/player/domain/models/song.dart';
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
  Future<void>? _latencyLoading;
  SharedPreferences? _prefs;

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
        final byLatency = latencyOf(_ruleIdOf(a))
            .compareTo(latencyOf(_ruleIdOf(b)));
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

  /// 歌手页：把所有源按歌手名搜一遍，筛出 artist 里含这个名字的歌。
  Future<List<Song>> artistSongs(
    String artist, {
    int perSource = 20,
    int max = 120,
  }) async {
    final name = artist.trim();
    if (name.isEmpty) return const [];
    final songs = await search(name, perSource: perSource, max: max * 2);
    final needle = _normalize(name);
    final filtered = songs.where((song) {
      final fields = _splitArtists(song.artist);
      return fields.any((item) => _normalize(item).contains(needle)) ||
          _normalize(song.artist).contains(needle);
    }).toList();
    return (filtered.isEmpty ? songs : filtered).take(max).toList(growable: false);
  }

  /// 从一批搜索结果里抽出歌手入口（按出现次数排序）。
  List<LumeArtistHit> artistsFrom(List<Song> songs, {int max = 6}) {
    final counts = <String, int>{};
    final covers = <String, String?>{};
    for (final song in songs) {
      for (final name in _splitArtists(song.artist)) {
        if (name.isEmpty) continue;
        counts[name] = (counts[name] ?? 0) + 1;
        covers.putIfAbsent(name, () => song.coverUrl);
      }
    }
    final sorted = counts.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return [
      for (final entry in sorted.take(max))
        LumeArtistHit(name: entry.key, cover: covers[entry.key]),
    ];
  }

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
      final tracks =
          await _runtime.engine.fetchChart(rule, chart, limit: perChart);
      if (tracks.isEmpty) return null;
      final songs =
          tracks.map((track) => _chartSong(rule, track)).toList(growable: false);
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
        'lumeChart': true,
        'lumeChartRule': rule.id,
      },
    );
  }

  // ---------------------------------------------------------------------------
  // 播放解析（自动换源）
  // ---------------------------------------------------------------------------

  Future<String?> resolve(Song song) async {
    _PlayResult? partial;
    final candidates = _candidatesOf(song);
    for (final candidate in candidates) {
      final result = await _play(candidate);
      if (result == null) continue;
      if (!result.partial) return result.url;
      partial ??= result;
    }
    // 榜单歌 / 元数据歌：按歌名+歌手重新聚合搜一次，命中再解析。
    final match = await _runtime.findBestMatch(song.title, song.artist);
    if (match != null) {
      for (final candidate in _candidatesOf(match)) {
        final result = await _play(candidate);
        if (result == null) continue;
        if (!result.partial) return result.url;
        partial ??= result;
      }
    }
    // 实在只有 30 秒试听，也好过什么都没有 —— 交给上层提示「这是试听」。
    return partial?.url;
  }

  Future<_PlayResult?> _play(_LumeCandidate candidate) async {
    final rule = _runtime.store.byId(candidate.ruleId);
    if (rule == null || rule.metadataOnly) return null;
    final watch = Stopwatch()..start();
    try {
      final url = await _runtime.engine
          .resolvePlayUrl(rule, candidate.toTrack())
          .timeout(const Duration(seconds: 12));
      watch.stop();
      if (url == null || url.isEmpty) return null;
      // 解析出来只是第一步：vkeys 的 VIP 曲、网易云外链的 404 页都会走到这里，
      // 体检不过就当这个源没货，继续换下一个。
      final audit = await _auditor.audit(
        url,
        durationSeconds: candidate.duration,
        headers: {
          if (rule.headers['Referer'] != null) 'Referer': rule.headers['Referer']!,
        },
      );
      if (audit.verdict == LumeStreamVerdict.snippet) {
        return _PlayResult(url, partial: true);
      }
      if (!audit.isPlayable) return null;
      await _recordLatency(rule.id, watch.elapsedMilliseconds);
      return _PlayResult(url, partial: false);
    } catch (_) {}
    return null;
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
        list.add(
          _LumeCandidate(
            ruleId: altRule,
            trackId: map['trackId']?.toString() ?? '',
            title: song.title,
            artist: song.artist,
            album: song.album,
            cover: song.coverUrl ?? '',
            duration: song.duration,
            detail: map['detail']?.toString() ?? '',
            vars: _stringMap(map['vars']),
          ),
        );
      }
    }
    // 快源优先；历史延迟相同的保持原本顺序。
    final indexed = list.asMap().entries.toList()
      ..sort((a, b) {
        final byLatency =
            latencyOf(a.value.ruleId).compareTo(latencyOf(b.value.ruleId));
        if (byLatency != 0) return byLatency;
        return a.key.compareTo(b.key);
      });
    return [for (final entry in indexed) entry.value];
  }

  // ---------------------------------------------------------------------------
  // 工具
  // ---------------------------------------------------------------------------

  String _ruleIdOf(Song song) =>
      song.lx?['lumeRuleId']?.toString() ?? '';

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

  static String _normalize(String raw) {
    var text = raw.toLowerCase();
    text = text.replaceAll(RegExp(r'\(.*?\)|\[.*?\]|（.*?）|【.*?】|《|》'), '');
    text = text.replaceAll(
      RegExp(r'(live|remix|伴奏|纯音乐|现场|版|inst\.?|instrumental|demo)$'),
      '',
    );
    text = text.replaceAll(RegExp(r"""[\s\-_·・.,;:"'!?~]"""), '');
    return text.trim();
  }

  static String _dedupeKey(String title, String artist) {
    final firstArtist = _splitArtists(artist).firstOrNull ?? artist;
    return '${_normalize(title)}|${_normalize(firstArtist)}';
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
      (song) => (song.coverUrl ?? '').isNotEmpty,
      orElse: () => candidates.first,
    );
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
      });
    }
    final lx = <String, dynamic>{
      ...?primary.lx,
      if (alts.isNotEmpty) 'lumeAlt': alts,
      'lumeSources': candidates.length,
    };
    return primary.copyWith(lx: lx);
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
  const _PlayResult(this.url, {required this.partial});

  final String url;
  final bool partial;
}
