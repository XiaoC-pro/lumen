import 'dart:async';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../../player/domain/models/song.dart';
import '../application/lume_aggregator.dart';
import '../domain/lume_source_rule.dart';
import 'lume_source_engine.dart';

/// 规则源的本地仓库：规则 JSON 存在 SharedPreferences 里。
/// 应用不内置任何规则源（合规要求）：用户自己在「音乐源规则」页
/// 填镜像地址从仓库整份拉取，或用「+链接」装单条规则。
class LumeSourceStore {
  LumeSourceStore(this._prefs, this._rules);

  // v1 曾在首启从 assets/lume_sources 播种内置规则；因合规要求 v2 起改为
  // 空仓库起步，key 换名让所有老用户也拿到干净的空状态。
  static const String _storageKey = 'lume.sources.v2';

  final SharedPreferences _prefs;
  final List<LumeSourceRule> _rules;

  List<LumeSourceRule> get rules => List.unmodifiable(_rules);

  List<LumeSourceRule> get enabledRules =>
      _rules.where((rule) => rule.enabled).toList(growable: false);

  /// 某个分类下的全部规则（含停用的，管理页按分类展示用）。
  List<LumeSourceRule> rulesInCategory(LumeSourceCategory category) =>
      _rules.where((rule) => rule.category == category).toList(growable: false);

  /// 某个分类下已启用的规则。
  List<LumeSourceRule> enabledRulesInCategory(LumeSourceCategory category) =>
      _rules
          .where((rule) => rule.enabled && rule.category == category)
          .toList(growable: false);

  static Future<LumeSourceStore> load() async {
    final prefs = await SharedPreferences.getInstance();
    final rules = <LumeSourceRule>[];
    final raw = prefs.getString(_storageKey);
    if (raw != null && raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          for (final item in decoded) {
            if (item is Map) {
              try {
                rules.add(
                  LumeSourceRule.fromJson(Map<String, dynamic>.from(item)),
                );
              } catch (_) {}
            }
          }
        }
      } catch (_) {}
    }
    final store = LumeSourceStore(prefs, _dedupe(rules));
    return store;
  }

  static List<LumeSourceRule> _dedupe(List<LumeSourceRule> input) {
    final byId = <String, LumeSourceRule>{};
    for (final rule in input) {
      byId[rule.id] = rule;
    }
    return byId.values.toList(growable: true);
  }

  Future<void> persist() async {
    final payload = _rules.map((rule) => rule.toJson()).toList(growable: false);
    await _prefs.setString(_storageKey, jsonEncode(payload));
  }

  Future<void> upsert(LumeSourceRule rule) async {
    final index = _rules.indexWhere((item) => item.id == rule.id);
    if (index >= 0) {
      _rules[index] = rule;
    } else {
      _rules.add(rule);
    }
    await persist();
  }

  Future<void> remove(String id) async {
    _rules.removeWhere((rule) => rule.id == id);
    await persist();
  }

  Future<void> setEnabled(String id, bool enabled) async {
    final index = _rules.indexWhere((rule) => rule.id == id);
    if (index < 0) return;
    _rules[index] = _rules[index].copyWith(enabled: enabled);
    await persist();
  }

  Future<void> replaceAll(List<LumeSourceRule> rules) async {
    _rules
      ..clear()
      ..addAll(_dedupe(rules));
    await persist();
  }

  LumeSourceRule? byId(String id) {
    for (final rule in _rules) {
      if (rule.id == id) return rule;
    }
    return null;
  }

}

/// 规则源的全局运行时。
///
/// 为什么不挂进 Riverpod：搜索/播放的主链路在 `MusicSourceManager` 这种普通类里，
/// 它拿不到 ref。用一个懒初始化的单例最省事，UI 那边依然可以走 provider 监听。
class LumeRuleRuntime {
  LumeRuleRuntime._(this.store, this.engine);

  static LumeRuleRuntime? _instance;
  static Future<LumeRuleRuntime>? _loading;

  final LumeSourceStore store;
  final LumeSourceEngine engine;

  /// 多源聚合：去重、选源、自动换源、榜单。
  late final LumeAggregator aggregator = LumeAggregator(this);

  static LumeRuleRuntime? get instanceOrNull => _instance;

  static Future<LumeRuleRuntime> ensure() {
    final ready = _instance;
    if (ready != null) return Future.value(ready);
    return _loading ??= LumeSourceStore.load()
        .then((store) {
          final runtime = LumeRuleRuntime._(store, LumeSourceEngine());
          _instance = runtime;
          return runtime;
        })
        .whenComplete(() => _loading = null);
  }

  /// 供 `MusicSourceManager.search` 调用：`sourceId` 形如 `lume:gdstudio`。
  Future<List<Song>> search(
    String sourceId,
    String keyword, {
    int page = 1,
    int limit = 30,
  }) async {
    final rule = _ruleOf(sourceId);
    if (rule == null) return const [];
    return engine.searchSongs(rule, keyword, page: page, limit: limit);
  }

  /// 供 `MusicSourceManager` / `MusicSearchService` 调用。
  Future<String?> resolvePlayUrl(Song song, {String quality = '320k'}) async {
    return aggregator.resolve(song, quality: quality);
  }

  /// 与 [resolvePlayUrl] 相同，但带上实际命中候选的身份（规则 / 曲目 id /
  /// 时长），播放层用它把真正在播的版本写回歌曲，保证歌词顺手能对上。
  Future<LumePlayResolution?> resolvePlayWithCandidate(
    Song song, {
    String quality = '320k',
  }) async {
    return aggregator.resolveWithCandidate(song, quality: quality);
  }

  /// 一起听解析房间曲目用：所有启用的规则并发搜一遍，取最像的那条。
  Future<Song?> findBestMatch(
    String title,
    String artist, {
    int limit = 8,
  }) async {
    final matches = await findMatches(title, artist, limit: limit, max: 1);
    return matches.isEmpty ? null : matches.first;
  }

  /// 在所有启用规则里找「同名（尽量同歌手）」的曲目，按匹配分从高到低返回。
  ///
  /// [findBestMatch] 只取第一条，但榜单歌没有自带源规则，第一条未必放得了
  /// （例如酷狗命中却是付费曲），所以自动换源需要拿一整批匹配去竞速。
  Future<List<Song>> findMatches(
    String title,
    String artist, {
    int limit = 8,
    int max = 24,
  }) async {
    // 只拿音频源来比对：给直链、进播放解析是音频源的职责，
    // 搜索/歌词/榜单/歌手页源不参与换源竞速。
    final rules = store.enabledRules
        .where(
          (rule) =>
              rule.category == LumeSourceCategory.audio && !rule.metadataOnly,
        )
        .toList(growable: false);
    if (rules.isEmpty) return const [];
    final keyword = searchKeyword(title, artist);
    final futures = rules.map(
      (rule) => engine
          .searchSongs(rule, keyword, limit: limit)
          .catchError((Object _) => const <Song>[]),
    );
    final results = await Future.wait(futures);
    final scored = <({Song song, int score})>[];
    for (final list in results) {
      for (final song in list) {
        final score = _score(song, title, artist);
        if (score >= 3) scored.add((song: song, score: score));
      }
    }
    scored.sort((a, b) => b.score.compareTo(a.score));
    // 同一源内同一首歌只留一条（不同规则下同一首歌都保留，它们是不同直链）。
    final seen = <String>{};
    final out = <Song>[];
    for (final item in scored) {
      final ruleId = item.song.lx?['lumeRuleId']?.toString() ?? '';
      final trackId = item.song.lx?['lumeTrackId']?.toString() ?? item.song.id;
      if (!seen.add('$ruleId|$trackId')) continue;
      out.add(item.song);
      if (out.length >= max) break;
    }
    return out;
  }

  /// 流式匹配：每个源一搜完就立即把该源的匹配项回调出来（按匹配分排序），
  /// 调用方不用等最慢的源（GD 镜像常要 10 秒以上）才拿到结果。
  Future<void> searchMatchesStream(
    String title,
    String artist, {
    int limit = 8,
    String? matchArtist,
    void Function(List<({Song song, int score})> matches)? onMatches,
  }) async {
    final rules = store.enabledRules
        .where(
          (rule) =>
              rule.category == LumeSourceCategory.audio && !rule.metadataOnly,
        )
        .toList(growable: false);
    if (rules.isEmpty) return;
    final keyword = searchKeyword(title, artist);
    final scoreArtist = matchArtist ?? artist;
    await Future.wait(
      rules.map((rule) async {
        try {
          final list = await engine.searchSongs(rule, keyword, limit: limit);
          final scored = <({Song song, int score})>[];
          for (final song in list) {
            final score = _score(song, title, scoreArtist);
            if (score >= 3) scored.add((song: song, score: score));
          }
          if (scored.isEmpty) return;
          scored.sort((a, b) => b.score.compareTo(a.score));
          onMatches?.call(scored);
        } catch (_) {}
      }),
    );
  }

  /// 搜索关键词：去掉歌名/歌手里的纯别名括号（如「レプリカント (复制人)」的
  /// 「复制人」、「ヨルシカ (Yorushika)」的「Yorushika」），否则 QQ 音乐
  /// 智能联想这类把整串当关键词的接口会直接返回空；Live / Remix 等版本标签
  /// 以及 feat. 合作信息保留，避免搜错版本。多歌手之间的 `/`、`、`、`,` 等
  /// 分隔符换成空格。
  static String searchKeyword(String title, String artist) {
    final cleanTitle = _stripAliasBrackets(title);
    final cleaned = _stripAliasBrackets(artist)
        .replaceAll(RegExp(r'[/、,，;；&×|]+'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    return cleaned.isEmpty ? cleanTitle : '$cleanTitle $cleaned';
  }

  static final RegExp _bracketPattern = RegExp(r'[\(\[（【][^\)\]）】]*[\)\]）】]');
  static final RegExp _collabPattern = RegExp(
    r'\b(?:feat\.?|ft\.?|with|vs\.?)\b',
    caseSensitive: false,
  );

  static String _stripAliasBrackets(String value) {
    final stripped = value
        .replaceAllMapped(_bracketPattern, (match) {
          final raw = match.group(0) ?? '';
          final inner = raw.length > 2 ? raw.substring(1, raw.length - 1) : '';
          final keep =
              LumeAggregator.versionSignature('x ($inner)').isNotEmpty ||
              _collabPattern.hasMatch(inner);
          return keep ? ' $raw ' : ' ';
        })
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    return stripped.isEmpty ? value.trim() : stripped;
  }

  static String _norm(String value) =>
      value.toLowerCase().replaceAll(RegExp(r'\s+'), '');

  static final RegExp _artistSplit = RegExp(
    r'\s*(?:/|、|,|，|;|；|&|×|\+|\|)\s*|\s+(?:feat\.?|ft\.?|with|vs\.?)\s+',
    caseSensitive: false,
  );

  static List<String> _artistTokens(String value) => value
      .split(_artistSplit)
      .map(_norm)
      .where((item) => item.isNotEmpty)
      .toList(growable: false);

  int _score(Song song, String title, String artist) {
    // 版本必须一致：原版不匹配 Live / 伴奏 / 翻唱 / Remix 等变体，
    // 变体之间也各自比较，避免把「三人游 (Live)」当成原版播放。
    final wantVersion = LumeAggregator.versionSignature(title);
    final songVersion = LumeAggregator.versionSignature(song.title);
    if (wantVersion != songVersion) return 0;
    final songTitle = _norm(LumeAggregator.baseTitle(song.title));
    final want = _norm(LumeAggregator.baseTitle(title));
    if (want.isEmpty || songTitle.isEmpty) return 0;
    var score = 0;
    if (songTitle == want) {
      score += 3;
    } else if (want.isNotEmpty &&
        (songTitle.contains(want) || want.contains(songTitle))) {
      score += 2;
    } else {
      // 歌名对不上就不是同一首歌（同歌手的其他歌不能当候选）。
      return 0;
    }
    final wantTokens = _artistTokens(artist);
    if (wantTokens.isEmpty) return score;
    final artistScore = LumeAggregator.artistMatchScore(
      _artistTokens(song.artist),
      wantTokens,
    );
    if (artistScore == 0) return 0;
    return score + artistScore;
  }

  LumeSourceRule? _ruleOf(String sourceId) {
    final id = sourceId.startsWith(LumeSourceRule.idPrefix)
        ? sourceId.substring(LumeSourceRule.idPrefix.length)
        : sourceId;
    return store.byId(id);
  }

  Future<void> reloadFromStore() async {}
}
