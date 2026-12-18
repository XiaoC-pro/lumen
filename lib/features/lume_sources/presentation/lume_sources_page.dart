import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../shared/widgets/coda_glass.dart';
import '../data/lume_source_catalog.dart';
import '../application/lume_source_providers.dart';
import '../domain/lume_source_rule.dart';

/// 音乐源规则管理页。
///
/// 和 Kazumi 的「规则管理」是一个思路：规则是数据不是代码，贴一条链接就能装，
/// 也能从一个镜像仓库整份同步过来；自己改了规则导出成 JSON，扔进 GitHub 就是
/// 一个新的镜像源。
class LumeSourcesPage extends ConsumerStatefulWidget {
  const LumeSourcesPage({super.key});

  @override
  ConsumerState<LumeSourcesPage> createState() => _LumeSourcesPageState();
}

class _LumeSourcesPageState extends ConsumerState<LumeSourcesPage>
    with SingleTickerProviderStateMixin {
  final TextEditingController _mirrorController = TextEditingController();

  bool _busy = false;
  String? _status;

  /// 分类 Tab：0=全部，1..5 对应五类源。
  late final TabController _tab = TabController(length: 6, vsync: this)
    ..addListener(_onTabChanged);
  int _tabIndex = 0;

  void _onTabChanged() {
    if (mounted && _tab.indexIsChanging == false) {
      setState(() => _tabIndex = _tab.index);
    }
  }

  @override
  void initState() {
    super.initState();
    final notifier = ref.read(lumeSourcesProvider.notifier);
    _mirrorController.text = notifier.mirror;
  }

  @override
  void dispose() {
    _mirrorController.dispose();
    _tab.dispose();
    super.dispose();
  }

  Future<void> _run(Future<String?> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _status = null;
    });
    try {
      final message = await action();
      if (mounted) setState(() => _status = message);
    } catch (error) {
      if (mounted) setState(() => _status = '失败：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final rulesAsync = ref.watch(lumeSourcesProvider);
    final notifier = ref.read(lumeSourcesProvider.notifier);
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            // 与设置页一致的清洁标题栏：大标题 + 分类胶囊共用下沉毛玻璃，
            // 它占据 Column 的独立高度，下方列表不会与顶栏重叠。
            ClipRRect(
              borderRadius: const BorderRadius.vertical(
                bottom: Radius.circular(26),
              ),
              child: BackdropFilter(
                filter: ui.ImageFilter.blur(sigmaX: 22, sigmaY: 22),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Colors.white.withValues(
                          alpha: theme.brightness == Brightness.dark
                              ? 0.15
                              : 0.56,
                        ),
                        Colors.white.withValues(
                          alpha: theme.brightness == Brightness.dark
                              ? 0.065
                              : 0.27,
                        ),
                      ],
                    ),
                    border: Border(
                      bottom: BorderSide(
                        color: Colors.white.withValues(
                          alpha: theme.brightness == Brightness.dark
                              ? 0.14
                              : 0.62,
                        ),
                        width: 0.8,
                      ),
                    ),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(12, 8, 16, 4),
                        child: Row(
                          children: [
                            IconButton(
                              onPressed: () => Navigator.of(context).maybePop(),
                              tooltip: '返回',
                              icon: const Icon(
                                Icons.arrow_back_ios_new_rounded,
                                size: 21,
                              ),
                              style: IconButton.styleFrom(
                                padding: EdgeInsets.zero,
                                minimumSize: const Size(40, 40),
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                            ),
                            const SizedBox(width: 4),
                            Expanded(
                              child: Text(
                                '音乐源规则',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 28,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: -0.6,
                                  color: theme.colorScheme.onSurface,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      SizedBox(
                        height: 44,
                        child: ListView(
                          scrollDirection: Axis.horizontal,
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          children: [
                            for (var i = 0; i < _categoryLabels.length; i++)
                              Padding(
                                padding: const EdgeInsets.only(right: 8),
                                child: _categoryPill(
                                  theme,
                                  _categoryLabels[i],
                                  _tabIndex == i,
                                  () {
                                    _tab.animateTo(i);
                                    setState(() => _tabIndex = i);
                                  },
                                ),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 6),
                    ],
                  ),
                ),
              ),
            ),
            Expanded(
              child: ListView(
                padding: EdgeInsets.fromLTRB(
                  16,
                  8,
                  16,
                  MediaQuery.paddingOf(context).bottom + 32,
                ),
                children: [
                  if (_busy) const LinearProgressIndicator(),
                  if (_status != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Text(
                        _status!,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.primary,
                        ),
                      ),
                    ),
                  _buildActionBar(context, theme, notifier),
                  const SizedBox(height: 8),
                  CodaGlassPanel(
                    margin: const EdgeInsets.only(bottom: 10),
                    borderRadius: 24,
                    shadow: true,
                    child: Theme(
                      data: theme.copyWith(dividerColor: Colors.transparent),
                      child: ExpansionTile(
                        tilePadding: const EdgeInsets.symmetric(horizontal: 14),
                        childrenPadding: const EdgeInsets.fromLTRB(
                          14,
                          0,
                          14,
                          14,
                        ),
                        shape: const Border(),
                        collapsedShape: const Border(),
                        leading: const Icon(
                          Icons.cloud_sync_outlined,
                          size: 21,
                        ),
                        title: Text(
                          '镜像同步',
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        children: [
                          TextField(
                            controller: _mirrorController,
                            decoration: const InputDecoration(
                              labelText: '镜像地址（lume-sources.json）',
                              hintText:
                                  'https://cdn.jsdelivr.net/gh/你的名字/lume-sources@main/lume-sources.json',
                              isDense: true,
                              border: OutlineInputBorder(),
                            ),
                          ),
                          const SizedBox(height: 10),
                          Row(
                            children: [
                              FilledButton.tonalIcon(
                                onPressed: _busy
                                    ? null
                                    : () => _run(() async {
                                        await notifier.setMirror(
                                          _mirrorController.text,
                                        );
                                        final result = await notifier
                                            .syncCatalog();
                                        return '已从 ${result.mirror} 同步 ${result.added} 条规则';
                                      }),
                                icon: const Icon(
                                  Icons.cloud_download,
                                  size: 18,
                                ),
                                label: const Text('同步目录'),
                              ),
                              const SizedBox(width: 8),
                              TextButton.icon(
                                onPressed: _busy
                                    ? null
                                    : () => _addFromJson(context),
                                icon: const Icon(Icons.code, size: 18),
                                label: const Text('粘贴 JSON'),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                  rulesAsync.when(
                    data: (rules) {
                      final selectedCategory = _tabIndex == 0
                          ? null
                          : LumeSourceCategory.values[_tabIndex - 1];
                      final visible = selectedCategory == null
                          ? rules
                          : rules
                                .where(
                                  (rule) => rule.category == selectedCategory,
                                )
                                .toList();
                      if (visible.isEmpty) {
                        return Padding(
                          padding: const EdgeInsets.symmetric(vertical: 24),
                          child: Text(
                            selectedCategory == null
                                ? '还没有任何规则。点右上角的「+链接」装一条，或者在上面同步内置镜像。'
                                : '这个分类下还没有源，可以在下面的「仓库可添加」里装。',
                            style: theme.textTheme.bodySmall,
                          ),
                        );
                      }
                      return Column(
                        children: [
                          for (final rule in visible)
                            CodaGlassPanel(
                              margin: const EdgeInsets.only(bottom: 10),
                              borderRadius: 24,
                              shadow: true,
                              child: Padding(
                                padding: const EdgeInsets.fromLTRB(12, 8, 6, 8),
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.center,
                                  children: [
                                    Container(
                                      width: 36,
                                      height: 36,
                                      decoration: BoxDecoration(
                                        color:
                                            (rule.enabled
                                                    ? theme.colorScheme.primary
                                                    : theme.colorScheme.outline)
                                                .withValues(alpha: 0.12),
                                        borderRadius: BorderRadius.circular(12),
                                      ),
                                      child: Icon(
                                        rule.kind == RuleKind.html
                                            ? Icons.web_rounded
                                            : Icons.api_rounded,
                                        size: 19,
                                        color: rule.enabled
                                            ? theme.colorScheme.primary
                                            : theme.colorScheme.outline,
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Column(
                                        mainAxisSize: MainAxisSize.min,
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            rule.name,
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                            style: theme.textTheme.titleSmall
                                                ?.copyWith(
                                                  fontSize: 15,
                                                  fontWeight: FontWeight.w600,
                                                  height: 1.22,
                                                ),
                                          ),
                                          const SizedBox(height: 2),
                                          Row(
                                            children: [
                                              Flexible(
                                                child: Text(
                                                  '${rule.category.label} · v${rule.version}',
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: theme
                                                      .textTheme
                                                      .bodySmall
                                                      ?.copyWith(
                                                        color: theme
                                                            .colorScheme
                                                            .onSurfaceVariant,
                                                        fontSize: 11.5,
                                                      ),
                                                ),
                                              ),
                                              if (_updateBadge(
                                                    rule,
                                                    entriesAsync,
                                                  )
                                                  case final Widget badge)
                                                badge,
                                            ],
                                          ),
                                        ],
                                      ),
                                    ),
                                    Switch(
                                      value: rule.enabled,
                                      onChanged: _busy
                                          ? null
                                          : (value) => _run(() async {
                                              await notifier.setEnabled(
                                                rule,
                                                value,
                                              );
                                              return '${rule.name} 已${value ? '启用' : '停用'}';
                                            }),
                                    ),
                                    IconButton(
                                      tooltip: '删除',
                                      onPressed: _busy
                                          ? null
                                          : () => _run(() async {
                                              await notifier.remove(rule.id);
                                              return '已删除 ${rule.name}';
                                            }),
                                      style: IconButton.styleFrom(
                                        padding: EdgeInsets.zero,
                                        minimumSize: const Size(36, 40),
                                        tapTargetSize:
                                            MaterialTapTargetSize.shrinkWrap,
                                        visualDensity: VisualDensity.compact,
                                      ),
                                      icon: const Icon(
                                        Icons.delete_outline_rounded,
                                        size: 21,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                        ],
                      );
                    },
                    loading: () => const Padding(
                      padding: EdgeInsets.symmetric(vertical: 24),
                      child: LinearProgressIndicator(),
                    ),
                    error: (error, _) => Text('规则加载失败：$error'),
                  ),
                  _availableSection(context, theme, rulesAsync, entriesAsync),
                  const SizedBox(height: 8),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  static const _categoryLabels = ['全部', '音频源', '搜索源', '歌词源', '榜单源', '歌手页源'];

  Widget _categoryPill(
    ThemeData theme,
    String label,
    bool active,
    VoidCallback onTap,
  ) {
    final primary = theme.colorScheme.primary;
    final isDark = theme.brightness == Brightness.dark;
    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(22),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(22),
            gradient: active
                ? LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [Color.lerp(primary, Colors.white, 0.22)!, primary],
                  )
                : null,
            color: active
                ? null
                : Colors.white.withValues(alpha: isDark ? 0.075 : 0.52),
            border: Border.all(
              color: active
                  ? Colors.white.withValues(alpha: 0.28)
                  : Colors.white.withValues(alpha: isDark ? 0.13 : 0.88),
            ),
            boxShadow: active
                ? [
                    BoxShadow(
                      color: primary.withValues(alpha: 0.32),
                      blurRadius: 14,
                      spreadRadius: -3,
                      offset: const Offset(0, 6),
                    ),
                  ]
                : null,
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 13,
              fontWeight: active ? FontWeight.w700 : FontWeight.w500,
              color: active ? Colors.white : theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildActionBar(
    BuildContext context,
    ThemeData theme,
    LumeSourcesNotifier notifier,
  ) {
    final isDark = theme.brightness == Brightness.dark;
    Widget actionButton({
      required IconData icon,
      required String label,
      required VoidCallback? onTap,
      bool prominent = false,
    }) {
      final foreground = onTap == null
          ? theme.colorScheme.outline
          : prominent
          ? theme.colorScheme.primary
          : theme.colorScheme.onSurface;
      return Expanded(
        child: SizedBox(
          height: 40,
          child: Material(
            color: prominent
                ? theme.colorScheme.primary.withValues(
                    alpha: isDark ? 0.2 : 0.13,
                  )
                : Colors.white.withValues(alpha: isDark ? 0.09 : 0.46),
            borderRadius: BorderRadius.circular(20),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onTap,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(icon, size: 17, color: foreground),
                  const SizedBox(width: 4),
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: foreground,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return CodaGlassPanel(
      margin: const EdgeInsets.only(bottom: 2),
      borderRadius: 26,
      shadow: true,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 8, 6, 8),
        child: Row(
          children: [
            actionButton(
              icon: Icons.sync_rounded,
              label: '添加/更新',
              prominent: true,
              onTap: _busy ? null : _updateAll,
            ),
            const SizedBox(width: 6),
            actionButton(
              icon: Icons.add_link_rounded,
              label: '添加自己的源',
              onTap: _busy ? null : () => _showAddOwnSource(context),
            ),
            const SizedBox(width: 2),
            IconButton(
              tooltip: '更多操作',
              onPressed: _busy
                  ? null
                  : () => _showMoreActions(context, notifier),
              style: IconButton.styleFrom(
                padding: EdgeInsets.zero,
                minimumSize: const Size(36, 36),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              icon: const Icon(Icons.more_horiz_rounded, size: 22),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showAddOwnSource(BuildContext context) async {
    final action = await showCodaGlassSheet<String>(
      context: context,
      builder: (sheetContext) => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 14, 12, 10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                dense: true,
                leading: const Icon(Icons.add_link_rounded),
                title: const Text('从链接添加'),
                onTap: () => Navigator.of(sheetContext).pop('url'),
              ),
              ListTile(
                dense: true,
                leading: const Icon(Icons.code_rounded),
                title: const Text('粘贴规则 JSON'),
                onTap: () => Navigator.of(sheetContext).pop('json'),
              ),
            ],
          ),
        ),
      ),
    );
    if (!context.mounted) return;
    if (action == 'url') {
      await _addFromUrl(context);
    } else if (action == 'json') {
      await _addFromJson(context);
    }
  }

  Future<void> _showMoreActions(
    BuildContext context,
    LumeSourcesNotifier notifier,
  ) async {
    final action = await showCodaGlassSheet<String>(
      context: context,
      builder: (sheetContext) => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 18, 12, 14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.monitor_heart_outlined),
                title: const Text('源体检'),
                subtitle: const Text('逐个源运行真实请求，查看可用性'),
                onTap: () => Navigator.of(sheetContext).pop('health'),
              ),
              ListTile(
                leading: const Icon(Icons.ios_share_rounded),
                title: const Text('导出规则 JSON'),
                subtitle: const Text('复制后可发布成自定义镜像'),
                onTap: () => Navigator.of(sheetContext).pop('export'),
              ),
            ],
          ),
        ),
      ),
    );
    if (!context.mounted) return;
    if (action == 'health') {
      await _checkAll(context);
    } else if (action == 'export') {
      await _showExport(context, notifier.exportJson());
    }
  }

  /// 远端目录（本地缓存型 FutureProvider；镜像同步后 autoDispose 会重拉）。
  AsyncValue<List<LumeCatalogEntry>> get entriesAsync =>
      ref.watch(lumeRemoteEntriesProvider);

  LumeCatalogEntry? _remoteEntryFor(
    LumeSourceRule rule,
    List<LumeCatalogEntry> entries,
  ) {
    for (final entry in entries) {
      if (entry.id == rule.id) return entry;
    }
    return null;
  }

  /// 仓库来源的规则始终提供「更新」，与版本号是否落后无关。
  ///
  /// 自建规则显式标记为 false，不显示更新；旧版持久化的 null 规则
  /// 在在线目录中命中的视为仓库源，完成无痛迁移。
  Widget? _updateBadge(
    LumeSourceRule rule,
    AsyncValue<List<LumeCatalogEntry>> entriesAsync,
  ) {
    final entries = entriesAsync.valueOrNull ?? const <LumeCatalogEntry>[];
    final entry = _remoteEntryFor(rule, entries);
    final managed =
        rule.fromCatalog == true || (rule.fromCatalog == null && entry != null);
    if (!managed) return null;
    return TextButton(
      onPressed: _busy || entry == null ? null : () => _updateOne(entry),
      style: TextButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 6),
        minimumSize: const Size(0, 22),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        visualDensity: VisualDensity.compact,
        textStyle: const TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          height: 1.1,
        ),
      ),
      child: const Text('更新'),
    );
  }

  /// 仓库里还没装的源：按当前 Tab 分类展示，一键装上。
  Widget _availableSection(
    BuildContext context,
    ThemeData theme,
    AsyncValue<List<LumeSourceRule>> rulesAsync,
    AsyncValue<List<LumeCatalogEntry>> entriesAsync,
  ) {
    final entries = entriesAsync.valueOrNull;
    final rules = rulesAsync.valueOrNull ?? const <LumeSourceRule>[];
    if (entriesAsync.isLoading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 16),
        child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
      );
    }
    if (entriesAsync.hasError || entries == null || entries.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Text(
          entriesAsync.hasError ? '仓库目录拉取失败，可稍后再试' : '仓库目录为空',
          style: theme.textTheme.bodySmall,
        ),
      );
    }
    final installed = rules.map((rule) => rule.id).toSet();
    final selectedCategory = _tabIndex == 0
        ? null
        : LumeSourceCategory.values[_tabIndex - 1];
    final available = [
      for (final entry in entries)
        if (!installed.contains(entry.id))
          if (selectedCategory == null || entry.category == selectedCategory)
            entry,
    ];
    if (available.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 8),
        Text('仓库可添加', style: theme.textTheme.titleSmall),
        const SizedBox(height: 4),
        for (final entry in available)
          CodaGlassPanel(
            margin: const EdgeInsets.only(bottom: 8),
            borderRadius: 22,
            child: ListTile(
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 10,
                vertical: 2,
              ),
              dense: true,
              leading: const Icon(Icons.inventory_2_outlined),
              title: Text(entry.name),
              subtitle: Text(
                '${entry.category.label} · v${entry.version}'
                '${entry.author.isEmpty ? '' : ' · ${entry.author}'}',
                style: theme.textTheme.bodySmall,
              ),
              trailing: TextButton(
                onPressed: _busy
                    ? null
                    : () => _run(() async {
                        await ref
                            .read(lumeSourcesProvider.notifier)
                            .addFromUrl(entry.url, fromCatalog: true);
                        return '已添加 ${entry.name}';
                      }),
                child: const Text('添加'),
              ),
            ),
          ),
      ],
    );
  }

  Future<void> _updateOne(LumeCatalogEntry entry) async {
    await _run(() async {
      final result = await ref
          .read(lumeSourcesProvider.notifier)
          .updateEntry(entry);
      return result == null ? '${entry.name} 已是最新' : '已更新 ${entry.name}';
    });
  }

  /// 一键添加/更新：按当前分类拉取仓库条目，未安装的装上，已安装的刷新，
  /// 自建规则永远不参与。
  Future<void> _updateAll() async {
    await _run(() async {
      final notifier = ref.read(lumeSourcesProvider.notifier);
      final entries = await ref.read(lumeRemoteEntriesProvider.future);
      final selectedCategory = _tabIndex == 0
          ? null
          : LumeSourceCategory.values[_tabIndex - 1];
      final local = {
        for (final rule
            in ref.read(lumeSourcesProvider).valueOrNull ??
                const <LumeSourceRule>[])
          rule.id: rule,
      };
      var added = 0;
      var updated = 0;
      final failed = <String>[];
      for (final entry in entries) {
        if (entry.id.isEmpty) continue;
        if (selectedCategory != null && entry.category != selectedCategory) {
          continue;
        }
        final old = local[entry.id];
        if (old?.fromCatalog == false) continue; // 自建规则不参与仓库更新
        try {
          final result = await notifier.updateEntry(entry);
          if (result != null) {
            if (old == null) {
              added += 1;
            } else {
              updated += 1;
            }
          }
        } catch (_) {
          failed.add(entry.name);
        }
      }
      final note = failed.isEmpty ? '' : '，失败：${failed.join('、')}';
      if (added == 0 && updated == 0) {
        return failed.isEmpty ? '仓库里没有新的源' : '仓库源同步失败$note';
      }
      return '已添加 $added 个、更新 $updated 个仓库源$note';
    });
  }

  /// 体检：对每个源跑一次「搜索 + 解析播放地址」，让用户直接看到哪些源还能用。
  Future<void> _checkAll(BuildContext context) async {
    final rules =
        ref.read(lumeSourcesProvider).valueOrNull ?? const <LumeSourceRule>[];
    if (rules.isEmpty) return;
    final results = <String, LumeSourceHealth>{};
    var index = 0;
    var started = false;
    await showCodaGlassDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) {
          if (!started) {
            started = true;
            // 对话框首帧之后再开跑，避免在 build 里 setState。
            WidgetsBinding.instance.addPostFrameCallback((_) async {
              for (final rule in rules) {
                final health = await ref.read(
                  lumeSourceHealthProvider(rule.id).future,
                );
                results[rule.id] = health;
                index++;
                if (dialogContext.mounted) setDialogState(() {});
              }
            });
          }
          final theme = Theme.of(context);
          return CodaAlertDialog(
            backgroundColor: Colors.transparent,
            elevation: 0,
            title: Text('源体检 ${index}/${rules.length}'),
            content: SizedBox(
              width: double.maxFinite,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final rule in rules)
                      ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: _healthIcon(results[rule.id], theme),
                        title: Text(rule.name),
                        subtitle: Text(
                          results[rule.id] == null
                              ? '检测中…'
                              : '${results[rule.id]!.detail}'
                                    ' · ${results[rule.id]!.millis}ms',
                          style: theme.textTheme.bodySmall,
                        ),
                      ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(),
                child: Text(index >= rules.length ? '关闭' : '后台继续'),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _healthIcon(LumeSourceHealth? health, ThemeData theme) {
    if (health == null) {
      return const SizedBox(
        width: 20,
        height: 20,
        child: CircularProgressIndicator(strokeWidth: 2),
      );
    }
    return Icon(
      health.ok ? Icons.check_circle : Icons.error_outline,
      color: health.ok ? theme.colorScheme.primary : theme.colorScheme.error,
    );
  }

  Future<void> _addFromUrl(BuildContext context) async {
    final url = await _askText(
      context,
      title: '从链接添加规则',
      hint: 'https://github.com/you/rules/blob/main/my-source.json',
      helper: 'GitHub 网页链接会自动转成 raw 地址；gitee 同理。',
    );
    if (url == null || url.trim().isEmpty) return;
    await _run(() async {
      final rule = await ref
          .read(lumeSourcesProvider.notifier)
          .addFromUrl(url.trim());
      return '已添加 ${rule.name}';
    });
  }

  Future<void> _addFromJson(BuildContext context) async {
    final text = await _askText(
      context,
      title: '粘贴规则 JSON',
      hint: '{ "id": "my-source", ... }',
      maxLines: 12,
    );
    if (text == null || text.trim().isEmpty) return;
    await _run(() async {
      final rule = await ref
          .read(lumeSourcesProvider.notifier)
          .addFromText(text.trim());
      return '已添加 ${rule.name}';
    });
  }

  Future<void> _showExport(BuildContext context, String json) async {
    await showCodaGlassDialog<void>(
      context: context,
      builder: (context) => CodaAlertDialog(
        backgroundColor: Colors.transparent,
        elevation: 0,
        title: const Text('规则导出'),
        content: SizedBox(
          width: double.maxFinite,
          child: SingleChildScrollView(
            child: SelectableText(
              json,
              style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: json));
              if (context.mounted) Navigator.of(context).pop();
              if (mounted) setState(() => _status = '已复制到剪贴板');
            },
            child: const Text('复制'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
  }

  Future<String?> _askText(
    BuildContext context, {
    required String title,
    String hint = '',
    String helper = '',
    int maxLines = 1,
  }) {
    final controller = TextEditingController();
    return showCodaGlassDialog<String>(
      context: context,
      builder: (context) => CodaAlertDialog(
        backgroundColor: Colors.transparent,
        elevation: 0,
        title: Text(title),
        content: TextField(
          controller: controller,
          maxLines: maxLines,
          minLines: 1,
          autofocus: true,
          decoration: InputDecoration(hintText: hint, helperText: helper),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(controller.text),
            child: const Text('确定'),
          ),
        ],
      ),
    );
  }
}
