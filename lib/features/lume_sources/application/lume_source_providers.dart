import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/lume_artist_alias.dart';
import '../data/lume_artist_catalog.dart';
import '../data/lume_source_catalog.dart';
import '../data/lume_source_repository.dart';
import '../domain/lume_source_rule.dart';
import '../../player/domain/models/song.dart';
import '../../plugin/domain/plugin_types.dart';
import 'lume_aggregator.dart';

const String _mirrorPrefsKey = 'lume.sources.mirror.v1';
const String _autoSyncKey = 'lume.sources.autosync.v1';

/// 规则源列表 + 安装/删除/开关。
class LumeSourcesNotifier
    extends StateNotifier<AsyncValue<List<LumeSourceRule>>> {
  LumeSourcesNotifier() : super(const AsyncValue.loading()) {
    _boot();
  }

  LumeSourceCatalog get _catalog => LumeSourceCatalog();

  String mirror = '';

  Future<void> _boot() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      mirror = prefs.getString(_mirrorPrefsKey) ?? '';
      final runtime = await LumeRuleRuntime.ensure();
      state = AsyncValue.data(runtime.store.rules);
      unawaited(_autoUpdate(prefs));
    } catch (error, stack) {
      state = AsyncValue.error(error, stack);
    }
  }

  /// 源自动更新：每 6 小时静默拉一次默认镜像（或用户填的镜像），失败不打扰。
  Future<void> _autoUpdate(SharedPreferences prefs) async {
    try {
      final last = prefs.getInt(_autoSyncKey) ?? 0;
      final now = DateTime.now().millisecondsSinceEpoch;
      if (now - last < const Duration(hours: 6).inMilliseconds) return;
      final index = await _catalog.fetchIndex(preferredMirror: mirror);
      final rules = await _catalog.fetchRules(index.entries);
      if (rules.isEmpty) return;
      final runtime = await LumeRuleRuntime.ensure();
      final existing = <String, LumeSourceRule>{
        for (final rule in runtime.store.rules) rule.id: rule,
      };
      var changed = false;
      for (final rule in rules) {
        final old = existing[rule.id];
        // 后台只更新用户已经添加的仓库源；不把新源静默塞进列表。
        // 这样用户删除某个源后，它也不会在下次同步时自己回来。
        if (old != null &&
            old.fromCatalog != false &&
            rule.version > old.version) {
          existing[rule.id] = rule.copyWith(
            enabled: old.enabled,
            fromCatalog: true,
          );
          changed = true;
        }
      }
      if (changed) {
        await runtime.store.replaceAll(existing.values.toList(growable: false));
        state = AsyncValue.data(runtime.store.rules);
      }
      await prefs.setInt(_autoSyncKey, now);
    } catch (_) {
      // 静默失败：离线或镜像不可达时保持当前规则。
    }
  }

  Future<void> refresh() async {
    final runtime = await LumeRuleRuntime.ensure();
    state = AsyncValue.data(runtime.store.rules);
  }

  Future<void> setMirror(String value) async {
    mirror = value.trim();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_mirrorPrefsKey, mirror);
  }

  Future<void> setEnabled(LumeSourceRule rule, bool enabled) async {
    final runtime = await LumeRuleRuntime.ensure();
    await runtime.store.setEnabled(rule.id, enabled);
    await refresh();
  }

  Future<void> remove(String id) async {
    final runtime = await LumeRuleRuntime.ensure();
    await runtime.store.remove(id);
    await refresh();
  }

  /// 从一条链接装（GitHub 网页链接也能直接贴，会自动转 raw）。
  Future<LumeSourceRule> addFromUrl(
    String url, {
    bool fromCatalog = false,
  }) async {
    final rule = await _catalog.fetchRuleFromUrl(url);
    if (rule == null) throw Exception('链接内容不是合法的 Lume 规则 JSON');
    final runtime = await LumeRuleRuntime.ensure();
    final installed = fromCatalog
        ? rule.copyWith(fromCatalog: true)
        : _asCustomRule(rule, runtime.store.rules);
    await runtime.store.upsert(installed);
    await refresh();
    return installed;
  }

  /// 直接粘 JSON。
  Future<LumeSourceRule> addFromText(String raw) async {
    final rule = LumeSourceRule.tryParse(raw);
    if (rule == null) throw Exception('不是合法的 Lume 规则 JSON');
    final runtime = await LumeRuleRuntime.ensure();
    final custom = _asCustomRule(rule, runtime.store.rules);
    await runtime.store.upsert(custom);
    await refresh();
    return custom;
  }

  /// 自建规则的名称与 id 全部由本机分配：连续编号「规则1」「规则2」…，
  /// 并把 id 换成 custom- 前缀，避免与仓库规则撞 id 后被误当成可更新源。
  LumeSourceRule _asCustomRule(
    LumeSourceRule parsed,
    List<LumeSourceRule> rules,
  ) {
    final pattern = RegExp(r'^规则(\d+)$');
    var maxIndex = 0;
    for (final rule in rules) {
      final match = pattern.firstMatch(rule.name);
      if (match == null) continue;
      final index = int.tryParse(match.group(1) ?? '') ?? 0;
      if (index > maxIndex) maxIndex = index;
    }
    final next = maxIndex + 1;
    final stamp = DateTime.now().microsecondsSinceEpoch;
    return parsed.copyWith(
      id: 'custom-$stamp-$next',
      name: '规则$next',
      fromCatalog: false,
    );
  }

  /// 从镜像拉整份目录并合并。
  Future<({int added, String mirror})> syncCatalog() async {
    final index = await _catalog.fetchIndex(preferredMirror: mirror);
    final rules = await _catalog.fetchRules(index.entries);
    if (rules.isEmpty) throw Exception('镜像里没有可用规则');
    final runtime = await LumeRuleRuntime.ensure();
    final existing = <String, LumeSourceRule>{
      for (final rule in runtime.store.rules) rule.id: rule,
    };
    var added = 0;
    for (final rule in rules) {
      final old = existing[rule.id];
      if (old == null) {
        added += 1;
        existing[rule.id] = rule.copyWith(fromCatalog: true);
      } else if (old.fromCatalog != false && rule.version >= old.version) {
        existing[rule.id] = rule.copyWith(
          enabled: old.enabled,
          fromCatalog: true,
        );
        added += 1;
      }
    }
    await runtime.store.replaceAll(existing.values.toList(growable: false));
    await refresh();
    return (added: added, mirror: index.mirror);
  }

  /// 按分类从镜像同步（只装某一个类别的源）。
  Future<({int added, String mirror})> syncCatalogCategory(
    LumeSourceCategory category,
  ) async {
    final index = await _catalog.fetchIndex(preferredMirror: mirror);
    final rules = await _catalog.fetchRules(index.entries, category: category);
    if (rules.isEmpty) throw Exception('镜像里没有这个分类的可用规则');
    final runtime = await LumeRuleRuntime.ensure();
    final existing = <String, LumeSourceRule>{
      for (final rule in runtime.store.rules) rule.id: rule,
    };
    var added = 0;
    for (final rule in rules) {
      final old = existing[rule.id];
      if (old == null) {
        added += 1;
        existing[rule.id] = rule.copyWith(fromCatalog: true);
      } else if (old.fromCatalog != false && rule.version >= old.version) {
        existing[rule.id] = rule.copyWith(
          enabled: old.enabled,
          category: rule.category,
          fromCatalog: true,
        );
        added += 1;
      }
    }
    await runtime.store.replaceAll(existing.values.toList(growable: false));
    await refresh();
    return (added: added, mirror: index.mirror);
  }

  /// 从仓库条目拉当前发布的规则并覆盖本地同名源。
  ///
  /// 这是用户显式点击的「更新」：即使版本号没变也重新拉取并覆盖，
  /// 这样仓库同版本修订（热修规则）也能生效；保留本地启用开关。
  Future<LumeSourceRule?> updateEntry(LumeCatalogEntry entry) async {
    final rule = await _catalog.fetchRuleFromUrl(entry.url);
    if (rule == null) throw Exception('拉取 ${entry.name} 失败');
    final runtime = await LumeRuleRuntime.ensure();
    final old = runtime.store.byId(rule.id);
    final refreshed = rule.copyWith(
      enabled: old?.enabled ?? true,
      category: rule.category,
      fromCatalog: true,
    );
    await runtime.store.upsert(refreshed);
    await refresh();
    return refreshed;
  }

  /// 导出当前规则，方便自己建镜像仓库。
  String exportJson() {
    final list = state.valueOrNull ?? const <LumeSourceRule>[];
    return const JsonEncoder.withIndent('  ').convert(
      list
          .map((rule) => rule.toJson(includeLocalState: false))
          .toList(growable: false),
    );
  }
}

final lumeSourcesProvider =
    StateNotifierProvider<
      LumeSourcesNotifier,
      AsyncValue<List<LumeSourceRule>>
    >((ref) => LumeSourcesNotifier());

/// 已启用的规则源数量，搜索页用来决定要不要显示「Lume 源」入口。
final lumeEnabledSourceCountProvider = Provider<int>((ref) {
  final rules = ref.watch(lumeSourcesProvider).valueOrNull ?? const [];
  return rules.where((rule) => rule.enabled).length;
});

/// 给音源选择器用的 `SourceInfo` 列表。
///
/// id 统一带 `lume:` 前缀，`MusicSourceManager` 靠这个前缀把请求路由到规则引擎，
/// 不会和 LX 插件源的 id 撞车。
/// 只有音频源会出现在音源选择器里：搜索/歌词/榜单/歌手页源在各自链路里生效。
final lumeSourceInfosProvider = Provider<List<SourceInfo>>((ref) {
  final rules = ref.watch(lumeSourcesProvider).valueOrNull ?? const [];
  return [
    for (final rule in rules)
      if (rule.enabled && rule.category == LumeSourceCategory.audio)
        SourceInfo(id: rule.sourceId, name: rule.name),
  ];
});

/// 某个分类下的全部规则（管理页按类别分 Tab 展示）。
final lumeSourcesByCategoryProvider =
    Provider.family<List<LumeSourceRule>, LumeSourceCategory>((ref, category) {
      final rules = ref.watch(lumeSourcesProvider).valueOrNull ?? const [];
      return rules.where((rule) => rule.category == category).toList();
    });

/// 远端仓库目录（管理页展示「可添加 / 可更新」用）。
/// 拉取失败时返回空列表，页面显示离线提示。
final lumeRemoteEntriesProvider =
    FutureProvider.autoDispose<List<LumeCatalogEntry>>((ref) async {
      final notifier = ref.watch(lumeSourcesProvider.notifier);
      final index = await LumeSourceCatalog().fetchIndex(
        preferredMirror: notifier.mirror,
      );
      return index.entries;
    });

/// 聚合器：搜索去重、自动换源、榜单。
/// 单个源的体检结果。
class LumeSourceHealth {
  const LumeSourceHealth({
    required this.ok,
    required this.detail,
    required this.millis,
  });

  final bool ok;
  final String detail;
  final int millis;
}

/// 给每个源跑一次真实请求（搜索 + 取播放地址），返回是否可用。
///
/// 公开的音乐接口三天两头挂，用户看到「源都在但都放不了」也没法自查。
/// 这里就用「周杰伦」搜一首、顺手解析播放地址，能不能出直链一目了然。
final lumeSourceHealthProvider = FutureProvider.autoDispose
    .family<LumeSourceHealth, String>((ref, ruleId) async {
      final rules = ref.watch(lumeSourcesProvider).valueOrNull ?? const [];
      LumeSourceRule? rule;
      for (final item in rules) {
        if (item.id == ruleId) {
          rule = item;
          break;
        }
      }
      if (rule == null) {
        return const LumeSourceHealth(ok: false, detail: '规则不存在', millis: 0);
      }
      if (!rule.enabled) {
        return const LumeSourceHealth(ok: false, detail: '已停用', millis: 0);
      }
      final watch = Stopwatch()..start();
      try {
        final engine = (await LumeRuleRuntime.ensure()).engine;
        if (rule.category == LumeSourceCategory.lyric) {
          final result = await engine.fetchLyric(rule, rule.lyric, '周杰伦 晴天');
          if (result == null || (result.lrc.isEmpty && result.tlyric.isEmpty)) {
            return LumeSourceHealth(
              ok: false,
              detail: '搜不到歌词',
              millis: watch.elapsedMilliseconds,
            );
          }
          return LumeSourceHealth(
            ok: true,
            detail: result.tlyric.isEmpty ? '歌词可用' : '歌词+翻译可用',
            millis: watch.elapsedMilliseconds,
          );
        }
        final tracks = await engine.search(rule, '周杰伦', limit: 3);
        if (tracks.isEmpty) {
          return LumeSourceHealth(
            ok: false,
            detail: '搜不到结果',
            millis: watch.elapsedMilliseconds,
          );
        }
        if (rule.metadataOnly) {
          return LumeSourceHealth(
            ok: true,
            detail: '元数据可用（${tracks.length} 条）',
            millis: watch.elapsedMilliseconds,
          );
        }
        for (final track in tracks) {
          final url = await engine.resolvePlayUrl(rule, track);
          if (url != null && url.isNotEmpty) {
            return LumeSourceHealth(
              ok: true,
              detail: '可播放（${track.title}）',
              millis: watch.elapsedMilliseconds,
            );
          }
        }
        return LumeSourceHealth(
          ok: false,
          detail: '搜到歌但没有直链',
          millis: watch.elapsedMilliseconds,
        );
      } catch (error) {
        return LumeSourceHealth(
          ok: false,
          detail: '请求失败：$error',
          millis: watch.elapsedMilliseconds,
        );
      }
    });

final lumeAggregatorProvider = FutureProvider<LumeAggregator>((ref) async {
  final runtime = await LumeRuleRuntime.ensure();
  return runtime.aggregator;
});

/// 首页推荐货架。
final lumeChartsProvider = FutureProvider<List<LumeChartShelf>>((ref) async {
  // 规则增删/启停后会重建货架。
  ref.watch(lumeSourcesProvider);
  final aggregator = await ref.watch(lumeAggregatorProvider.future);
  return aggregator.charts();
});

/// 歌手页曲目。
/// 歌手页数据来源：优先镜像网易云（歌手信息 + 热度/最新两套排序），
/// 网易云查不到这个歌手时退回多源聚合搜索（这样小众歌手也有歌可听）。
final lumeArtistCatalogProvider = Provider<LumeArtistCatalog>((ref) {
  return LumeArtistCatalog();
});

/// 歌手资料（头像、专辑数、歌曲数），拿不到就返回 null。
final lumeArtistProfileProvider =
    FutureProvider.family<LumeArtistProfile?, String>((ref, artist) async {
      ref.watch(lumeSourcesProvider);
      final runtime = await LumeRuleRuntime.ensure();
      final enabled = runtime.store
          .enabledRulesInCategory(LumeSourceCategory.artist)
          .map((rule) => rule.id)
          .toSet();
      if (!enabled.contains('netease-artist')) return null;
      return ref
          .watch(lumeArtistCatalogProvider)
          .profile(LumeArtistAliases.canonical(artist));
    });

/// 歌手页曲目。
///
/// 只使用用户已启用的歌手页源：网易云优先走官方歌手目录（热度/最新排序），
/// 再把 QQ、酷狗、酷我等其它已启用的歌手页源结果按歌名版本+歌手合并进来。
/// 网易云目录失败时由聚合搜索兜底；一个歌手页源都没启用时页面为空并提示添加。
final lumeArtistSongsProvider =
    FutureProvider.family<List<Song>, ({String artist, bool byTime})>((
      ref,
      key,
    ) async {
      ref.watch(lumeSourcesProvider);
      final runtime = await LumeRuleRuntime.ensure();
      final enabledArtistSources = runtime.store
          .enabledRulesInCategory(LumeSourceCategory.artist)
          .map((rule) => rule.id)
          .toSet();
      if (enabledArtistSources.isEmpty) return const [];
      final catalog = ref.watch(lumeArtistCatalogProvider);
      LumeArtistProfile? profile;
      try {
        profile = await ref.watch(lumeArtistProfileProvider(key.artist).future);
      } catch (_) {
        profile = null;
      }
      var catalogSongs = const <Song>[];
      if (enabledArtistSources.contains('netease-artist') &&
          profile != null &&
          profile.hasId) {
        try {
          catalogSongs = await catalog.songs(
            key.artist,
            order: key.byTime ? LumeArtistOrder.time : LumeArtistOrder.hot,
            profile: profile,
          );
        } catch (_) {
          // 走下面的聚合兜底。
        }
      }
      final hasOtherSources = enabledArtistSources.any(
        (id) => id != 'netease-artist',
      );
      if (!hasOtherSources && catalogSongs.isNotEmpty) return catalogSongs;
      final aggregator = await ref.watch(lumeAggregatorProvider.future);
      final fallback = await aggregator.fillCovers(
        await aggregator.artistSongs(
          LumeArtistAliases.canonical(key.artist),
          preferred: catalogSongs,
        ),
      );
      if (!key.byTime) return fallback;
      final list = [...fallback]
        ..sort((a, b) => (b.year ?? 0).compareTo(a.year ?? 0));
      return list;
    });

/// 单条榜单货架详情。
final lumeChartShelfProvider = FutureProvider.autoDispose
    .family<LumeChartShelf?, ({String ruleId, String chartId})>((
      ref,
      key,
    ) async {
      final aggregator = await ref.watch(lumeAggregatorProvider.future);
      return aggregator.chart(key.ruleId, key.chartId);
    });
