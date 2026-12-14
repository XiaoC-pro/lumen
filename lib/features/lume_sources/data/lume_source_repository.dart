import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart' show AssetManifest, rootBundle;
import 'package:shared_preferences/shared_preferences.dart';

import '../../player/domain/models/song.dart';
import '../application/lume_aggregator.dart';
import '../domain/lume_source_rule.dart';
import 'lume_source_engine.dart';

/// 规则源的本地仓库：规则 JSON 存在 SharedPreferences 里，首次启动从内置
/// assets 播种一份（和 Kazumi 预置规则包一个意思）。
class LumeSourceStore {
  LumeSourceStore(this._prefs, this._rules);

  static const String _storageKey = 'lume.sources.v1';
  static const String _seededKey = 'lume.sources.seeded.v1';

  final SharedPreferences _prefs;
  final List<LumeSourceRule> _rules;

  List<LumeSourceRule> get rules => List.unmodifiable(_rules);

  List<LumeSourceRule> get enabledRules =>
      _rules.where((rule) => rule.enabled).toList(growable: false);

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
    final seeded = prefs.getBool(_seededKey) ?? false;    // 第一次启动：全部播种；之后每次启动：只补「新版才加进来的内置源」，
    // 用户改过的启用状态和自建源都不动。
    var added = false;
    final builtins = await _loadBuiltinRules();
    if (!seeded) {
      rules.addAll(builtins);
      await prefs.setBool(_seededKey, true);
      added = true;
    } else {
      final existing = rules.map((rule) => rule.id).toSet();
      for (final rule in builtins) {
        if (existing.contains(rule.id)) continue;
        rules.add(rule);
        added = true;
      }
    }
    // 老版本内置过官方直链源（网易云官方 outer、iTunes 试听），听歌改用
    // 酷我/酷狗这些非官方音源后，首次升级时把它们关掉一次；之后用户手动
    // 再打开就保持用户的选择。
    const deprecatedOfficialIds = <String>{
      'netease-open',
      'netease-outer',
      'itunes-cn',
    };
    const migratedKey = 'lume.sources.officialOff.v1';
    if (!(prefs.getBool(migratedKey) ?? false)) {
      for (var i = 0; i < rules.length; i++) {
        if (deprecatedOfficialIds.contains(rules[i].id) && rules[i].enabled) {
          rules[i] = rules[i].copyWith(enabled: false);
          added = true;
        }
      }
      await prefs.setBool(migratedKey, true);
    }
    final store = LumeSourceStore(prefs, _dedupe(rules));
    if (added) await store.persist();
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

  static Future<List<LumeSourceRule>> _loadBuiltinRules() async {
    final rules = <LumeSourceRule>[];
    try {
      final manifest = await AssetManifest.loadFromAssetBundle(rootBundle);
      final paths = manifest
          .listAssets()
          .where((path) =>
              path.startsWith('assets/lume_sources/') && path.endsWith('.json'))
          .toList()
        ..sort();
      for (final path in paths) {
        final raw = await rootBundle.loadString(path);
        final rule = LumeSourceRule.tryParse(raw);
        if (rule != null) rules.add(rule);
      }
    } catch (_) {}
    return rules;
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
    return _loading ??= LumeSourceStore.load().then((store) {
      final runtime = LumeRuleRuntime._(store, LumeSourceEngine());
      _instance = runtime;
      return runtime;
    }).whenComplete(() => _loading = null);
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
  Future<String?> resolvePlayUrl(Song song) async {
    return aggregator.resolve(song);
  }

  /// 一起听解析房间曲目用：所有启用的规则并发搜一遍，取最像的那条。
  Future<Song?> findBestMatch(
    String title,
    String artist, {
    int limit = 8,
  }) async {
    // 只拿能给直链的源来比对；metadataOnly 的元数据源不参与（它的歌还是要走这些源放）。
    final rules = store.enabledRules
        .where((rule) => !rule.metadataOnly)
        .toList(growable: false);
    if (rules.isEmpty) return null;
    final keyword = artist.isEmpty ? title : '$title $artist';
    final futures = rules.map(
      (rule) => engine
          .searchSongs(rule, keyword, limit: limit)
          .catchError((Object _) => const <Song>[]),
    );
    final results = await Future.wait(futures);
    Song? best;
    var bestScore = 0;
    for (final list in results) {
      for (final song in list) {
        final score = _score(song, title, artist);
        if (score > bestScore) {
          bestScore = score;
          best = song;
        }
      }
    }
    return bestScore >= 2 ? best : null;
  }

  int _score(Song song, String title, String artist) {
    var score = 0;
    final songTitle = song.title.toLowerCase().replaceAll(RegExp(r'\s+'), '');
    final want = title.toLowerCase().replaceAll(RegExp(r'\s+'), '');
    if (songTitle == want) {
      score += 3;
    } else if (songTitle.contains(want) || want.contains(songTitle)) {
      score += 2;
    }
    if (artist.isNotEmpty && song.artist.contains(artist)) score += 2;
    return score;
  }

  LumeSourceRule? _ruleOf(String sourceId) {
    final id = sourceId.startsWith(LumeSourceRule.idPrefix)
        ? sourceId.substring(LumeSourceRule.idPrefix.length)
        : sourceId;
    return store.byId(id);
  }

  Future<void> reloadFromStore() async {}
}
