import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:file_picker/file_picker.dart';
import 'package:go_router/go_router.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../../core/constants/app_constants.dart';
import '../../../core/constants/app_routes.dart';
import '../../../core/l10n/app_locale.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/platform/directory_opener.dart';
import '../../../core/services/audio_service_init.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/theme_provider.dart';
import '../../../core/utils/responsive_layout.dart';
import '../application/settings_providers.dart';
import '../application/plugin_providers.dart';
import '../application/update_providers.dart';
import '../../download/data/download_directory.dart';
import '../data/settings_service.dart';
import '../data/update_service.dart';
import 'update_dialog.dart';
import '../../player/application/dynamic_island_lyric_controller.dart';
import '../../player/application/dynamic_island_lyric_sync.dart';
import '../../player/domain/models/dynamic_island_lyric_settings.dart';
import '../../player/presentation/widgets/amll_lyric_player.dart';
import '../../library/application/backup_providers.dart';
import '../../library/application/playlist_providers.dart';
import '../../library/application/recently_played_providers.dart';
import '../../lume_daily/presentation/lume_account_login_page.dart';
import '../../../shared/widgets/coda_glass.dart';

void _persistBool(
  BuildContext context,
  StateProvider<bool> provider,
  bool value,
  Future<void> Function(SettingsService svc) saveFn,
) {
  final container = ProviderScope.containerOf(context);
  container.read(provider.notifier).state = value;
  unawaited(_doPersist(container, saveFn));
}

/// 音效子开关（均衡器/低音增强/环绕/平衡）专用：
/// 原生侧每个效果都要求 `master && enabled`（MainActivity.kt applyEffects），
/// 而总开关"音效增强"默认关闭且藏在另一组设置里，历史上用户只开子开关
/// 会导致效果静默无效。这里在子开关打开时自动联动打开总开关。
void _persistEffectBool(
  BuildContext context,
  StateProvider<bool> provider,
  bool value,
  Future<void> Function(SettingsService svc) saveFn,
) {
  _persistBool(context, provider, value, saveFn);
  if (value) {
    final container = ProviderScope.containerOf(context);
    if (!container.read(audioEffectEnabledProvider)) {
      container.read(audioEffectEnabledProvider.notifier).state = true;
      unawaited(_doPersist(container, (s) => s.setAudioEffectEnabled(true)));
    }
  }
}

void _persistString(
  BuildContext context,
  StateProvider<String> provider,
  String value,
  Future<void> Function(SettingsService svc) saveFn,
) {
  final container = ProviderScope.containerOf(context);
  container.read(provider.notifier).state = value;
  unawaited(_doPersist(container, saveFn));
}

void _persistDouble(
  BuildContext context,
  StateProvider<double> provider,
  double value,
  Future<void> Function(SettingsService svc) saveFn,
) {
  final container = ProviderScope.containerOf(context);
  container.read(provider.notifier).state = value;
  unawaited(_doPersist(container, saveFn));
}

void _persistInt(
  BuildContext context,
  StateProvider<int> provider,
  int value,
  Future<void> Function(SettingsService svc) saveFn,
) {
  final container = ProviderScope.containerOf(context);
  container.read(provider.notifier).state = value;
  unawaited(_doPersist(container, saveFn));
}

Future<void> _doPersist(
  ProviderContainer container,
  Future<void> Function(SettingsService svc) saveFn,
) async {
  try {
    final svc = await container.read(settingsServiceProvider.future);
    await saveFn(svc);
  } catch (_) {}
}

/// AudD 识别兜底配置弹窗：启用开关 + API token（空 = 公开试用 token）。
Future<void> _showAuddTokenDialog(BuildContext context) async {
  final container = ProviderScope.containerOf(context);
  final tokenCtrl = TextEditingController(
    text: container.read(auddTokenProvider),
  );
  var enabled = container.read(auddFallbackProvider);
  await showCodaGlassDialog<void>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setDialogState) => CodaAlertDialog(
        backgroundColor: Colors.transparent,
        elevation: 0,
        title: const Text('AudD 识别兜底'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('启用 AudD 兜底'),
              subtitle: const Text('插件识别失败或指纹模块不可用时，把录音片段上传 AudD 识别'),
              value: enabled,
              onChanged: (v) => setDialogState(() => enabled = v),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: tokenCtrl,
              obscureText: true,
              decoration: const InputDecoration(
                labelText: 'API Token',
                hintText: '留空使用公开试用 token',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () {
              final token = tokenCtrl.text.trim();
              _persistString(
                context,
                auddTokenProvider,
                token,
                (s) => s.setRecognizeAuddToken(token),
              );
              _persistBool(
                context,
                auddFallbackProvider,
                enabled,
                (s) => s.setRecognizeAuddFallback(enabled),
              );
              Navigator.of(ctx).pop();
            },
            child: const Text('保存'),
          ),
        ],
      ),
    ),
  );
  tokenCtrl.dispose();
}

enum SettingsCategory {
  appearance,
  playback,
  musicSource,
  accountLogin,
  storage,
  about,
}

class SettingsPage extends ConsumerStatefulWidget {
  const SettingsPage({super.key});

  @override
  ConsumerState<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends ConsumerState<SettingsPage> {
  SettingsCategory _activeCategory = SettingsCategory.appearance;

  /// 水平滚动控制器：用于点击标签时将选中项自动居中
  final ScrollController _tabScrollController = ScrollController();

  /// 每个标签按钮的 GlobalKey，用于测量位置
  final List<GlobalKey> _tabKeys = List.generate(
    SettingsCategory.values.length,
    (_) => GlobalKey(),
  );

  static const _categoryConfig = {
    SettingsCategory.appearance: (icon: Icons.palette, label: '外观设置'),
    SettingsCategory.playback: (icon: Icons.play_circle, label: '播放设置'),
    SettingsCategory.musicSource: (icon: Icons.music_note, label: '音乐源'),
    SettingsCategory.accountLogin: (
      icon: Icons.account_circle_rounded,
      label: '账号登录',
    ),
    SettingsCategory.storage: (icon: Icons.storage, label: '存储管理'),
    SettingsCategory.about: (icon: Icons.info, label: '关于'),
  };

  @override
  void dispose() {
    _tabScrollController.dispose();
    super.dispose();
  }

  /// 点击标签后，将选中项平滑滚动到可视区域中央
  void _scrollToActiveTab() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_tabScrollController.hasClients) return;

      final index = SettingsCategory.values.indexOf(_activeCategory);
      if (index < 0 || index >= _tabKeys.length) return;

      final key = _tabKeys[index];
      final context = key.currentContext;
      if (context == null) return;

      // 获取标签按钮的位置信息
      final box = context.findRenderObject() as RenderBox?;
      if (box == null) return;

      final buttonCenter = box.localToGlobal(Offset(box.size.width / 2, 0)).dx;
      final viewportWidth = _tabScrollController.position.viewportDimension;
      final currentScroll = _tabScrollController.offset;

      // 计算需要滚动的距离，使按钮居中
      final targetOffset = currentScroll + buttonCenter - viewportWidth / 2;
      final clampedOffset = targetOffset.clamp(
        _tabScrollController.position.minScrollExtent,
        _tabScrollController.position.maxScrollExtent,
      );

      _tabScrollController.animateTo(
        clampedOffset,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeInOut,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = ref.watch(themeColorsProvider);
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            _buildTopGlass(colors),
            Expanded(child: _buildContent(colors)),
          ],
        ),
      ),
    );
  }

  /// 固定在滚动区之外的轻毛玻璃顶栏：标题和分类胶囊共用一层玻璃，
  /// 模糊只作用于其自身区域，不会盖住或裁切下方可滚动的内容。
  Widget _buildTopGlass(ThemeColors colors) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return ClipRRect(
      borderRadius: const BorderRadius.vertical(bottom: Radius.circular(26)),
      child: BackdropFilter(
        filter: ui.ImageFilter.blur(sigmaX: 22, sigmaY: 22),
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                Colors.white.withValues(alpha: isDark ? 0.15 : 0.56),
                Colors.white.withValues(alpha: isDark ? 0.065 : 0.27),
              ],
            ),
            border: Border(
              bottom: BorderSide(
                color: Colors.white.withValues(alpha: isDark ? 0.14 : 0.62),
                width: 0.8,
              ),
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _buildHeader(colors),
              _buildCategoryTabs(colors),
              const SizedBox(height: AppSpacing.xs),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(ThemeColors colors) {
    final isTablet = ResponsiveLayout.isTablet(context);
    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: ResponsiveLayout.horizontalPadding(context),
        vertical: AppSpacing.md,
      ),
      child: Row(
        children: [
          Text(
            context.tr('设置'),
            style: TextStyle(
              fontSize: isTablet ? 30 : 28,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.6,
              color: colors.textPrimary,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCategoryTabs(ThemeColors colors) {
    return SizedBox(
      height: 48,
      child: Stack(
        children: [
          // 标签列表（可横向滚动）
          ListView(
            controller: _tabScrollController,
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
            children: SettingsCategory.values.asMap().entries.map((entry) {
              final index = entry.key;
              final cat = entry.value;
              final config = _categoryConfig[cat]!;
              final isActive = _activeCategory == cat;
              return Padding(
                key: _tabKeys[index],
                padding: const EdgeInsets.only(right: AppSpacing.sm),
                child: Material(
                  color: Colors.transparent,
                  borderRadius: BorderRadius.circular(22),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(22),
                    onTap: () {
                      setState(() {
                        _activeCategory = cat;
                      });
                      _scrollToActiveTab();
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(22),
                        gradient: isActive
                            ? LinearGradient(
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                                colors: [
                                  Color.lerp(
                                    colors.primary,
                                    Colors.white,
                                    0.22,
                                  )!,
                                  colors.primary,
                                ],
                              )
                            : null,
                        color: isActive
                            ? null
                            : (Theme.of(context).brightness == Brightness.dark
                                  ? Colors.white.withValues(alpha: 0.075)
                                  : Colors.white.withValues(alpha: 0.52)),
                        border: Border.all(
                          color: isActive
                              ? Colors.white.withValues(alpha: 0.28)
                              : (Theme.of(context).brightness == Brightness.dark
                                    ? Colors.white.withValues(alpha: 0.13)
                                    : Colors.white.withValues(alpha: 0.88)),
                        ),
                        boxShadow: isActive
                            ? [
                                BoxShadow(
                                  color: colors.primary.withValues(alpha: 0.32),
                                  blurRadius: 14,
                                  spreadRadius: -3,
                                  offset: const Offset(0, 6),
                                ),
                              ]
                            : null,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            config.icon,
                            size: 16,
                            color: isActive
                                ? Colors.white
                                : colors.textSecondary,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            context.tr(config.label),
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: isActive
                                  ? FontWeight.w600
                                  : FontWeight.normal,
                              color: isActive
                                  ? Colors.white
                                  : colors.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
        ],
      ),
    );
  }

  Widget _buildContent(ThemeColors colors) {
    // Only build the active category to avoid constructing all 6 categories
    // (and their heavy providers like plugins, directory scanning, etc.) on
    // first render, which causes a noticeable delay when navigating here.
    final child = _buildContentForCategory(_activeCategory);
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        ResponsiveLayout.horizontalPadding(context),
        AppSpacing.md,
        ResponsiveLayout.horizontalPadding(context),
        MediaQuery.paddingOf(context).bottom + AppSpacing.sm,
      ),
      child: child,
    );
  }

  Widget _buildContentForCategory(SettingsCategory cat) {
    switch (cat) {
      case SettingsCategory.appearance:
        return const _AppearanceContent();
      case SettingsCategory.playback:
        return const _PlaybackContent();
      case SettingsCategory.musicSource:
        return const _MusicSourceContent();
      case SettingsCategory.accountLogin:
        return const LumeAccountLoginContent();
      case SettingsCategory.storage:
        return const _StorageContent();
      case SettingsCategory.about:
        return const _AboutContent();
    }
  }
}

class _SettingGroup extends StatelessWidget {
  final String title;
  final String? subtitle;
  final ThemeColors colors;
  final List<Widget> children;
  const _SettingGroup({
    required this.title,
    this.subtitle,
    required this.colors,
    required this.children,
  });
  @override
  Widget build(BuildContext context) {
    return CodaGlassPanel(
      margin: const EdgeInsets.only(bottom: AppSpacing.lg),
      padding: const EdgeInsets.all(AppSpacing.lg),
      borderRadius: 26,
      shadow: true,
      tintColor: colors.primary,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            context.tr(title),
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w600,
              color: colors.textPrimary,
            ),
          ),
          if (subtitle != null) ...[
            const SizedBox(height: 4),
            Text(
              context.tr(subtitle!),
              style: TextStyle(fontSize: 12, color: colors.textHint),
            ),
          ],
          const SizedBox(height: AppSpacing.md),
          ...children,
        ],
      ),
    );
  }
}

class _SettingRow extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? subtitle;
  final Widget trailing;
  final ThemeColors colors;
  final VoidCallback? onTap;
  const _SettingRow({
    required this.icon,
    required this.title,
    this.subtitle,
    required this.trailing,
    required this.colors,
    this.onTap,
  });
  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
        child: Row(
          children: [
            Icon(icon, size: 20, color: colors.textSecondary),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    context.tr(title),
                    style: TextStyle(fontSize: 14, color: colors.textPrimary),
                  ),
                  if (subtitle != null)
                    Text(
                      context.tr(subtitle!),
                      style: TextStyle(fontSize: 12, color: colors.textHint),
                    ),
                ],
              ),
            ),
            trailing,
          ],
        ),
      ),
    );
  }
}

class _SettingDivider extends StatelessWidget {
  final ThemeColors colors;
  const _SettingDivider({required this.colors});
  @override
  Widget build(BuildContext context) => Divider(
    height: 1,
    indent: 32,
    color: colors.divider.withValues(alpha: 0.5),
  );
}

void _showBottomPicker(
  BuildContext context,
  ThemeColors colors,
  String title,
  List<String> options,
  String current,
  ValueChanged<String> onSelected, {
  String? emptyMessage,
}) {
  showCodaGlassSheet(
    context: context,
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
    ),
    builder: (context) {
      final maxHeight = MediaQuery.of(context).size.height * 0.6;
      final emptyText = context.tr(emptyMessage ?? '暂无可选项');
      return SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxHeight),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox(height: AppSpacing.md),
                Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: colors.divider,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                const SizedBox(height: AppSpacing.md),
                Text(
                  context.tr(title),
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: colors.textPrimary,
                  ),
                ),
                const SizedBox(height: AppSpacing.sm),
                if (options.isEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      AppSpacing.lg,
                      AppSpacing.sm,
                      AppSpacing.lg,
                      AppSpacing.lg,
                    ),
                    child: Text(
                      emptyText,
                      style: TextStyle(fontSize: 14, color: colors.textHint),
                      textAlign: TextAlign.center,
                    ),
                  )
                else
                  ...options.map(
                    (o) => ListTile(
                      title: Text(
                        context.tr(o),
                        style: TextStyle(
                          fontSize: 15,
                          color: o == current
                              ? colors.primary
                              : colors.textPrimary,
                          fontWeight: o == current
                              ? FontWeight.w500
                              : FontWeight.normal,
                        ),
                      ),
                      trailing: o == current
                          ? Icon(Icons.check, size: 20, color: colors.primary)
                          : null,
                      onTap: () {
                        onSelected(o);
                        Navigator.pop(context);
                      },
                    ),
                  ),
                const SizedBox(height: AppSpacing.lg),
              ],
            ),
          ),
        ),
      );
    },
  );
}

Color _parseHexColor(String hex) {
  try {
    final code = hex.replaceFirst('#', '');
    return Color(int.parse('FF$code', radix: 16));
  } catch (_) {
    return const Color(0xFF73BCFC);
  }
}

/// 主题模式对应的显示名（选择主题弹窗的选项文案）。
String _themeModeLabel(ThemeMode mode) => switch (mode) {
  ThemeMode.dark => '深色主题',
  ThemeMode.system => '跟随系统',
  ThemeMode.light => '浅色主题',
};

/// 选择主题弹窗的选项文案对应的主题模式。
ThemeMode _themeModeFromLabel(String label) => switch (label) {
  '深色主题' => ThemeMode.dark,
  '跟随系统' => ThemeMode.system,
  _ => ThemeMode.light,
};

/// 歌词语言模式值(follow / zh-CN / zh-TW)对应的显示名。
String _lyricLocaleModeLabel(String mode) {
  switch (mode) {
    case 'zh-CN':
      return '简体中文';
    case 'zh-TW':
      return '繁體中文';
    default:
      return '跟随界面';
  }
}

// ==================== Appearance ====================

class _AppearanceContent extends ConsumerWidget {
  const _AppearanceContent();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 首屏分组同步构建，其余分组延后一帧：外观页仅「灵动岛歌词」一组就有
        // 多项开关与滑块，全部和页面切换挤在同一帧会明显掉帧。
        _SettingsSection(builder: _AppearanceSections.theme, deferred: false),
        _SettingsSection(builder: _AppearanceSections.dynamicIslandLyric),
        _SettingsSection(builder: _AppearanceSections.backgroundMode),
        _SettingsSection(builder: _AppearanceSections.performance),
      ],
    );
  }
}

typedef _SettingsSectionBuilder =
    Widget Function(BuildContext context, WidgetRef ref, ThemeColors colors);

/// 设置页里的一个分组槽位。
///
/// 每个分组单独构建（独立 [Consumer]）：修改某个开关只重建该分组，
/// 而不是整页（外观页里「基础外观」有 4 行开关、「灵动岛歌词」有多个滑块）。
/// [deferred] 的分组会在下一帧才构建，把长页面的首帧构建拆成两帧，
/// 避免进入设置页的那一帧超时掉帧。
class _SettingsSection extends StatefulWidget {
  const _SettingsSection({required this.builder, this.deferred = true});

  final _SettingsSectionBuilder builder;

  /// true：首帧先占位，下一帧再构建真实内容（用于首屏之外的分组）。
  final bool deferred;

  @override
  State<_SettingsSection> createState() => _SettingsSectionState();
}

class _SettingsSectionState extends State<_SettingsSection> {
  late bool _ready = !widget.deferred;

  @override
  void initState() {
    super.initState();
    if (_ready) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() => _ready = true);
    });
  }

  @override
  Widget build(BuildContext context) {
    if (!_ready) return const SizedBox.shrink();
    return RepaintBoundary(
      child: Consumer(
        builder: (context, ref, _) =>
            widget.builder(context, ref, ref.watch(themeColorsProvider)),
      ),
    );
  }
}

/// 外观设置的各个分组（静态方法：由 [_SettingsSection] 单独调度构建）。
abstract final class _AppearanceSections {
  static Widget theme(BuildContext context, WidgetRef ref, ThemeColors colors) {
    final themeMode = ref.watch(themeModeProvider);
    final platformBrightness = ref.watch(platformBrightnessProvider);
    final themeName = _themeModeLabel(themeMode);
    // 跟随系统时把实际生效的亮/暗显示出来（CeruMusic 里只通过开关状态间接体现）
    final themeSubtitle = themeMode == ThemeMode.system
        ? '跟随系统，当前为${isThemeModeLight(themeMode, platformBrightness) ? '浅色' : '深色'}'
        : '选择应用的主题颜色';
    final appLocale = ref.watch(appLocaleProvider);
    final lyricLocaleMode = ref.watch(lyricLocaleModeProvider);
    final primaryHex = ref.watch(themePrimaryColorProvider);
    final presetColors = [
      ('#EC4949', 'Coda 红'),
      ('#1DB954', 'Spotify 绿'),
      ('#6366F1', '靛蓝'),
      ('#3B82F6', '天蓝'),
      ('#EC4899', '粉红'),
      ('#F59E0B', '琥珀'),
      ('#EF4444', '红色'),
      ('#8B5CF6', '紫色'),
      ('#14B8A6', '青绿'),
      ('#F97316', '橙色'),
      ('#06B6D4', '蓝绿'),
    ];
    return _SettingGroup(
      title: '基础外观',
      subtitle: '主题和外观配置',
      colors: colors,
      children: [
        _SettingRow(
          icon: Icons.palette,
          title: '应用主题',
          subtitle: themeSubtitle,
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                context.tr(themeName),
                style: TextStyle(fontSize: 13, color: colors.textHint),
              ),
              const SizedBox(width: 4),
              Icon(Icons.chevron_right, size: 18, color: colors.textHint),
            ],
          ),
          colors: colors,
          onTap: () => _showBottomPicker(
            context,
            colors,
            '选择主题',
            const ['浅色主题', '深色主题', '跟随系统'],
            themeName,
            (v) {
              final container = ProviderScope.containerOf(context);
              final mode = _themeModeFromLabel(v);
              container.read(themeModeProvider.notifier).state = mode;
              unawaited(
                _doPersist(
                  container,
                  (s) => s.setThemeMode(themeModeToPref(mode)),
                ),
              );
            },
          ),
        ),
        _SettingDivider(colors: colors),
        _SettingRow(
          icon: Icons.color_lens,
          title: '主题色',
          subtitle:
              '当前: ${presetColors.firstWhere((c) => c.$1 == primaryHex, orElse: () => (primaryHex, '自定义')).$2}',
          trailing: Container(
            width: 24,
            height: 24,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: _parseHexColor(primaryHex),
              border: Border.all(color: colors.divider, width: 1.5),
            ),
          ),
          colors: colors,
          onTap: () =>
              _showThemeColorPicker(context, colors, presetColors, primaryHex),
        ),
        _SettingDivider(colors: colors),
        _SettingRow(
          icon: Icons.language,
          title: '界面语言',
          subtitle: '选择界面显示语言',
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                context.tr(appLocale.label),
                style: TextStyle(fontSize: 13, color: colors.textHint),
              ),
              const SizedBox(width: 4),
              Icon(Icons.chevron_right, size: 18, color: colors.textHint),
            ],
          ),
          colors: colors,
          onTap: () => _showBottomPicker(
            context,
            colors,
            '界面语言',
            AppLocale.values.map((e) => e.label).toList(),
            appLocale.label,
            (v) {
              final container = ProviderScope.containerOf(context);
              final locale = AppLocale.values.firstWhere(
                (e) => e.label == v,
                orElse: () => AppLocale.zhCn,
              );
              container.read(appLocaleProvider.notifier).state = locale;
              unawaited(
                _doPersist(container, (s) => s.setAppLocale(locale.code)),
              );
            },
          ),
        ),
        _SettingDivider(colors: colors),
        _SettingRow(
          icon: Icons.lyrics,
          title: '歌词语言模式',
          subtitle: '中文歌词的显示语言',
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                context.tr(_lyricLocaleModeLabel(lyricLocaleMode)),
                style: TextStyle(fontSize: 13, color: colors.textHint),
              ),
              const SizedBox(width: 4),
              Icon(Icons.chevron_right, size: 18, color: colors.textHint),
            ],
          ),
          colors: colors,
          onTap: () => _showBottomPicker(
            context,
            colors,
            '歌词语言模式',
            ['跟随界面', '简体中文', '繁體中文'],
            _lyricLocaleModeLabel(lyricLocaleMode),
            (v) {
              final mode = v == '跟随界面'
                  ? 'follow'
                  : (v == '简体中文' ? 'zh-CN' : 'zh-TW');
              _persistString(
                context,
                lyricLocaleModeProvider,
                mode,
                (s) => s.setLyricLocaleMode(mode),
              );
            },
          ),
        ),
      ],
    );
  }

  static void _showThemeColorPicker(
    BuildContext context,
    ThemeColors colors,
    List<(String, String)> presetColors,
    String currentHex,
  ) {
    showCodaGlassSheet(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: colors.divider,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              Text(
                context.tr('选择主题色'),
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: colors.textPrimary,
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              Wrap(
                spacing: 12,
                runSpacing: 12,
                children: presetColors.map((item) {
                  final isSelected = item.$1 == currentHex;
                  return GestureDetector(
                    onTap: () {
                      final container = ProviderScope.containerOf(context);
                      container.read(themePrimaryColorProvider.notifier).state =
                          item.$1;
                      unawaited(
                        _doPersist(
                          container,
                          (s) => s.setThemePrimaryColor(item.$1),
                        ),
                      );
                      Navigator.pop(context);
                    },
                    child: Container(
                      width: 56,
                      height: 56,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: _parseHexColor(item.$1),
                        border: isSelected
                            ? Border.all(color: colors.textPrimary, width: 3)
                            : null,
                        boxShadow: isSelected
                            ? [
                                BoxShadow(
                                  color: _parseHexColor(
                                    item.$1,
                                  ).withValues(alpha: 0.4),
                                  blurRadius: 8,
                                ),
                              ]
                            : null,
                      ),
                      child: isSelected
                          ? const Icon(
                              Icons.check,
                              color: Colors.white,
                              size: 24,
                            )
                          : null,
                    ),
                  );
                }).toList(),
              ),
              const SizedBox(height: AppSpacing.lg),
            ],
          ),
        ),
      ),
    );
  }

  static Widget backgroundMode(
    BuildContext context,
    WidgetRef ref,
    ThemeColors colors,
  ) {
    final bgMode = ref.watch(fullScreenBackgroundModeProvider);
    final modeLabels = {
      FullScreenBackgroundMode.theme: '跟随主题',
      FullScreenBackgroundMode.cover: '封面模糊',
      FullScreenBackgroundMode.dark: '纯黑背景',
    };
    final currentLabel = modeLabels[bgMode] ?? '跟随主题';
    return _SettingGroup(
      title: '全屏播放背景',
      subtitle: '全屏播放页面的背景模式',
      colors: colors,
      children: [
        _SettingRow(
          icon: Icons.wallpaper,
          title: '背景模式',
          subtitle: '当前: $currentLabel',
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                context.tr(currentLabel),
                style: TextStyle(fontSize: 13, color: colors.textHint),
              ),
              const SizedBox(width: 4),
              Icon(Icons.chevron_right, size: 18, color: colors.textHint),
            ],
          ),
          colors: colors,
          onTap: () => _showBottomPicker(
            context,
            colors,
            '背景模式',
            ['跟随主题', '封面模糊', '纯黑背景'],
            currentLabel,
            (v) {
              final map = {
                '跟随主题': FullScreenBackgroundMode.theme,
                '封面模糊': FullScreenBackgroundMode.cover,
                '纯黑背景': FullScreenBackgroundMode.dark,
              };
              final container = ProviderScope.containerOf(context);
              container.read(fullScreenBackgroundModeProvider.notifier).state =
                  map[v] ?? FullScreenBackgroundMode.theme;
              unawaited(
                _doPersist(
                  container,
                  (s) => s.setFullScreenBgMode(
                    v == '纯黑背景' ? 'dark' : (v == '跟随主题' ? 'theme' : 'cover'),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  static Widget performance(
    BuildContext context,
    WidgetRef ref,
    ThemeColors colors,
  ) {
    final jumpLyric = ref.watch(appearanceJumpLyricProvider);
    final bgAnimation = ref.watch(appearanceBgAnimationProvider);
    final routePreload = ref.watch(routePreloadEnabledProvider);
    return _SettingGroup(
      title: '全屏播放-性能优化',
      subtitle: '控制全屏播放器的视觉效果和性能',
      colors: colors,
      children: [
        _SettingRow(
          icon: Icons.animation,
          title: '跳动歌词',
          subtitle: '使用弹簧引擎效果跳动歌词、占用更高的性能',
          trailing: Switch(
            value: jumpLyric,
            onChanged: (v) => _persistBool(
              context,
              appearanceJumpLyricProvider,
              v,
              (s) => s.setAppearanceJumpLyric(v),
            ),
            activeTrackColor: colors.primary.withValues(alpha: 0.3),
            activeThumbColor: colors.primary,
          ),
          colors: colors,
        ),
        _SettingDivider(colors: colors),
        _SettingRow(
          icon: Icons.motion_photos_on,
          title: '背景动画',
          subtitle: '启用布朗运动背景动画、占用更高的性能',
          trailing: Switch(
            value: bgAnimation,
            onChanged: (v) => _persistBool(
              context,
              appearanceBgAnimationProvider,
              v,
              (s) => s.setAppearanceBgAnimation(v),
            ),
            activeTrackColor: colors.primary.withValues(alpha: 0.3),
            activeThumbColor: colors.primary,
          ),
          colors: colors,
        ),
        _SettingDivider(colors: colors),
        _SettingRow(
          icon: Icons.route,
          title: '路由预加载',
          subtitle: '空闲时预加载页面组件，提升页面切换速度',
          trailing: Switch(
            value: routePreload,
            onChanged: (v) {
              _persistBool(
                context,
                routePreloadEnabledProvider,
                v,
                (s) => s.setRoutePreloadEnabled(v),
              );
              if (v) unawaited(AmllLyricPlayerState.prewarm());
            },
            activeTrackColor: colors.primary.withValues(alpha: 0.3),
            activeThumbColor: colors.primary,
          ),
          colors: colors,
        ),
      ],
    );
  }

  static Widget dynamicIslandLyric(
    BuildContext context,
    WidgetRef ref,
    ThemeColors colors,
  ) {
    final s = ref.watch(dynamicIslandLyricSettingsProvider);
    final status = ref.watch(dynamicIslandLyricSyncProvider);
    final needPermission = status.supported && !status.permissionGranted;

    void update(
      DynamicIslandLyricSettings Function(DynamicIslandLyricSettings) fn,
    ) => updateDynamicIslandLyricSettings(ref.read, fn);

    final isIOS = Platform.isIOS;
    final unavailable = isIOS && !status.supported;
    final permissionHint = needPermission
        ? (isIOS ? '当前设备暂不支持画中画歌词' : '需要「在其他应用上层显示」权限，开启时会跳转到授权页')
        : (isIOS
              ? (unavailable
                    ? '当前设备不支持画中画歌词（需要 iOS 16 及以上）'
                    : '开启后在系统画中画窗口中实时显示歌词，可边使用其他应用边查看')
              : '开启后在灵动岛或顶部胶囊中实时显示歌词');

    return _SettingGroup(
      title: isIOS ? '画中画歌词' : '灵动岛歌词',
      subtitle: isIOS
          ? '离开 Lume 后也能在系统画中画窗口中查看同步歌词；字号固定，画框宽度只随可见行数变化，超长单行自动横向滚动'
          : '在屏幕顶部居中的灵动胶囊中显示歌词，点击可展开查看多行',
      colors: colors,
      children: [
        _SettingRow(
          icon: Icons.music_note,
          title: isIOS ? '启用画中画歌词' : '启用灵动岛歌词',
          subtitle: permissionHint,
          trailing: Switch(
            value: unavailable ? false : s.enable,
            onChanged: unavailable
                ? null
                : (v) {
                    final sync = ref.read(
                      dynamicIslandLyricSyncProvider.notifier,
                    );
                    if (v) {
                      unawaited(sync.enableDynamicIslandLyric());
                    } else {
                      unawaited(sync.disableDynamicIslandLyric());
                    }
                  },
            activeTrackColor: colors.primary.withValues(alpha: 0.3),
            activeThumbColor: colors.primary,
          ),
          colors: colors,
        ),
        _SettingDivider(colors: colors),
        _SettingRow(
          icon: Icons.translate,
          title: '显示翻译',
          subtitle: isIOS ? '在当前歌词下方显示翻译（每条译文另占一行，并计入画框宽度）' : '在当前歌词下方显示翻译',
          trailing: Switch(
            value: s.showTranslation,
            onChanged: (v) => update((cur) => cur.copyWith(showTranslation: v)),
            activeTrackColor: colors.primary.withValues(alpha: 0.3),
            activeThumbColor: colors.primary,
          ),
          colors: colors,
        ),
        _SettingDivider(colors: colors),
        _SettingSlider(
          icon: Icons.format_list_numbered,
          title: isIOS ? '画中画显示行数' : '展开显示行数',
          subtitle: isIOS
              ? '画中画最多显示的主歌词行数（1-3）；开启翻译时每条译文另占一行，行数越多画框越宽，字号固定'
              : '点击灵动岛/胶囊展开后最多显示的行数',
          value: s.maxLineNum.toDouble(),
          min: 1,
          max: 3,
          divisions: 2,
          valueLabel: '${s.maxLineNum} 行',
          colors: colors,
          onChanged: (v) =>
              update((cur) => cur.copyWith(maxLineNum: v.round())),
        ),
        if (!isIOS) ...[
          _SettingDivider(colors: colors),
          _SettingSlider(
            icon: Icons.format_size,
            title: '字体大小',
            subtitle: '灵动胶囊内歌词字号',
            value: s.fontSize,
            min: 12,
            max: 22,
            divisions: 10,
            valueLabel: '${s.fontSize.round()}',
            colors: colors,
            onChanged: (v) => update((cur) => cur.copyWith(fontSize: v)),
          ),
        ],
        _SettingDivider(colors: colors),
        _SettingSlider(
          icon: Icons.opacity,
          title: '背景不透明度',
          subtitle: isIOS
              ? '从纯黑（100%）到完全透明（0%），按 1% 调节；实际悬浮效果由系统画中画呈现'
              : '灵动胶囊黑色背景的不透明度',
          value: s.opacityPercent.toDouble(),
          min: 0,
          max: 100,
          divisions: 100,
          valueLabel: '${s.opacityPercent}%',
          colors: colors,
          onChanged: (v) =>
              update((cur) => cur.copyWith(opacityPercent: v.round())),
        ),
        _SettingDivider(colors: colors),
        _SettingRow(
          icon: Icons.colorize,
          title: '已播放颜色',
          subtitle: '当前歌词行的颜色',
          trailing: _colorSwatch(s.playedColor, colors),
          colors: colors,
          onTap: () => _showDynamicIslandColorPicker(
            context,
            colors,
            '已播放颜色',
            _lyricColorPresets,
            s.playedColor,
            (v) => update((cur) => cur.copyWith(playedColor: v)),
          ),
        ),
        _SettingDivider(colors: colors),
        _SettingRow(
          icon: Icons.text_fields,
          title: '未播放颜色',
          subtitle: '非当前歌词行的颜色',
          trailing: _colorSwatch(s.unplayColor, colors),
          colors: colors,
          onTap: () => _showDynamicIslandColorPicker(
            context,
            colors,
            '未播放颜色',
            _lyricColorPresets,
            s.unplayColor,
            (v) => update((cur) => cur.copyWith(unplayColor: v)),
          ),
        ),
      ],
    );
  }
}

/// 带标题、数值与滑块的设置行（滑块独占一行，避免与右侧文字挤在一起）。
class _SettingSlider extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? subtitle;
  final double value;
  final double min;
  final double max;
  final int? divisions;
  final String valueLabel;
  final ValueChanged<double> onChanged;
  final ThemeColors colors;

  const _SettingSlider({
    required this.icon,
    required this.title,
    this.subtitle,
    required this.value,
    required this.min,
    required this.max,
    this.divisions,
    required this.valueLabel,
    required this.onChanged,
    required this.colors,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 20, color: colors.textSecondary),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      context.tr(title),
                      style: TextStyle(fontSize: 14, color: colors.textPrimary),
                    ),
                    if (subtitle != null)
                      Text(
                        context.tr(subtitle!),
                        style: TextStyle(fontSize: 12, color: colors.textHint),
                      ),
                  ],
                ),
              ),
              Text(
                valueLabel,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: colors.primary,
                ),
              ),
            ],
          ),
          Slider(
            value: value.clamp(min, max),
            min: min,
            max: max,
            divisions: divisions,
            onChanged: onChanged,
            activeColor: colors.primary,
            inactiveColor: colors.divider,
          ),
        ],
      ),
    );
  }
}

/// 灵动岛歌词可用的颜色预设。
const _lyricColorPresets = <(String, int)>[
  ('经典绿', 0xFF07C556),
  ('薄荷绿', 0xFF1DB954),
  ('天蓝', 0xFF3B82F6),
  ('靛蓝', 0xFF6366F1),
  ('粉红', 0xFFEC4899),
  ('红色', 0xFFEF4444),
  ('琥珀', 0xFFF59E0B),
  ('紫色', 0xFF8B5CF6),
  ('白色', 0xFFFFFFFF),
  ('浅灰', 0xFFBDBDBD),
];

/// 阴影颜色预设（保留给其它设置界面复用）。
const _shadowColorPresets = <(String, int)>[
  ('无阴影', 0x00000000),
  ('淡阴影', 0x66000000),
  ('标准阴影', 0x99000000),
  ('浓阴影', 0xCC000000),
  ('白色描边', 0x99FFFFFF),
  ('主题蓝', 0x993B82F6),
];

Widget _colorSwatch(int argb, ThemeColors colors) {
  final color = Color(argb);
  final isInvisible = (argb & 0xFF000000) == 0;
  return Container(
    width: 24,
    height: 24,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      color: isInvisible ? colors.surfaceVariant : color,
      border: Border.all(color: colors.divider, width: 1.5),
    ),
    child: isInvisible
        ? Icon(Icons.block, size: 14, color: colors.textHint)
        : null,
  );
}

void _showDynamicIslandColorPicker(
  BuildContext context,
  ThemeColors colors,
  String title,
  List<(String, int)> presets,
  int currentArgb,
  ValueChanged<int> onSelected,
) {
  showCodaGlassSheet(
    context: context,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
    ),
    builder: (context) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: colors.divider,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            Text(
              context.tr(title),
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: colors.textPrimary,
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            Wrap(
              spacing: 16,
              runSpacing: 16,
              children: presets.map((item) {
                final isSelected = item.$2 == currentArgb;
                final color = Color(item.$2);
                return GestureDetector(
                  onTap: () {
                    onSelected(item.$2);
                    Navigator.pop(context);
                  },
                  child: SizedBox(
                    width: 64,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 48,
                          height: 48,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: color,
                            border: isSelected
                                ? Border.all(
                                    color: colors.textPrimary,
                                    width: 3,
                                  )
                                : Border.all(color: colors.divider, width: 1.5),
                          ),
                          child: isSelected
                              ? Icon(
                                  Icons.check,
                                  color: color.computeLuminance() > 0.5
                                      ? Colors.black
                                      : Colors.white,
                                  size: 22,
                                )
                              : null,
                        ),
                        const SizedBox(height: 6),
                        Text(
                          context.tr(item.$1),
                          style: TextStyle(
                            fontSize: 11,
                            color: isSelected
                                ? colors.primary
                                : colors.textHint,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                );
              }).toList(),
            ),
            const SizedBox(height: AppSpacing.lg),
          ],
        ),
      ),
    ),
  );
}

// ==================== Playback ====================

class _PlaybackContent extends ConsumerWidget {
  const _PlaybackContent();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = ref.watch(themeColorsProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildPlaybackGroup(context, ref, colors),
        _buildEqualizerGroup(context, ref, colors),
        _buildAudioEffectGroup(context, ref, colors),
      ],
    );
  }

  Widget _buildPlaybackGroup(
    BuildContext context,
    WidgetRef ref,
    ThemeColors colors,
  ) {
    final autoQualityDowngrade = ref.watch(autoQualityDowngradeProvider);
    final autoPlay = ref.watch(autoPlayProvider);
    final rememberProgress = ref.watch(rememberProgressProvider);
    final multiAppPlayback = ref.watch(multiAppPlaybackProvider);
    final notificationEnabled = ref.watch(notificationEnabledProvider);
    return _SettingGroup(
      title: '播放设置',
      subtitle: '播放行为和音频输出配置',
      colors: colors,
      children: [
        _SettingRow(
          icon: Icons.trending_down,
          title: '音质自动降级',
          subtitle: '当前音质失败时依次尝试更低音质，再自动换源',
          trailing: Switch(
            value: autoQualityDowngrade,
            onChanged: (v) => _persistBool(
              context,
              autoQualityDowngradeProvider,
              v,
              (s) => s.setAutoQualityDowngrade(v),
            ),
            activeTrackColor: colors.primary.withValues(alpha: 0.3),
            activeThumbColor: colors.primary,
          ),
          colors: colors,
        ),
        _SettingDivider(colors: colors),
        _SettingRow(
          icon: Icons.autorenew,
          title: '自动播放',
          subtitle: '启动时自动继续播放上次歌曲',
          trailing: Switch(
            value: autoPlay,
            onChanged: (v) {
              final container = ProviderScope.containerOf(context);
              container.read(autoPlayProvider.notifier).state = v;
              unawaited(_doPersist(container, (s) => s.setAutoPlay(v)));
            },
            activeTrackColor: colors.primary.withValues(alpha: 0.3),
            activeThumbColor: colors.primary,
          ),
          colors: colors,
        ),
        _SettingDivider(colors: colors),
        _SettingRow(
          icon: Icons.restore,
          title: '记住播放进度',
          subtitle: '退出后再次打开时继续上次进度',
          trailing: Switch(
            value: rememberProgress,
            onChanged: (v) {
              final container = ProviderScope.containerOf(context);
              container.read(rememberProgressProvider.notifier).state = v;
              unawaited(_doPersist(container, (s) => s.setRememberProgress(v)));
            },
            activeTrackColor: colors.primary.withValues(alpha: 0.3),
            activeThumbColor: colors.primary,
          ),
          colors: colors,
        ),
        _SettingDivider(colors: colors),
        _SettingRow(
          icon: Icons.multitrack_audio,
          title: '允许多应用同时播放',
          subtitle: '开启后可与其他应用同时播放声音，如看视频或打游戏时继续听歌',
          trailing: Switch(
            value: multiAppPlayback,
            onChanged: (v) {
              final container = ProviderScope.containerOf(context);
              container.read(multiAppPlaybackProvider.notifier).state = v;
              unawaited(_doPersist(container, (s) => s.setMultiAppPlayback(v)));
              if (isAudioServiceReady) {
                audioHandler.setMultiAppPlayback(v).catchError((Object e) {
                  debugPrint('切换多应用同播失败: $e');
                });
              }
            },
            activeTrackColor: colors.primary.withValues(alpha: 0.3),
            activeThumbColor: colors.primary,
          ),
          colors: colors,
        ),
        _SettingDivider(colors: colors),
        _SettingRow(
          icon: Icons.notifications,
          title: '播放通知',
          subtitle: '显示播放状态通知',
          trailing: Switch(
            value: notificationEnabled,
            onChanged: (v) {
              final container = ProviderScope.containerOf(context);
              container.read(notificationEnabledProvider.notifier).state = v;
              unawaited(
                _doPersist(container, (s) => s.setNotificationEnabled(v)),
              );
            },
            activeTrackColor: colors.primary.withValues(alpha: 0.3),
            activeThumbColor: colors.primary,
          ),
          colors: colors,
        ),
      ],
    );
  }

  Widget _buildEqualizerGroup(
    BuildContext context,
    WidgetRef ref,
    ThemeColors colors,
  ) {
    final equalizerEnabled = ref.watch(equalizerEnabledProvider);
    final eqPreset = ref.watch(equalizerPresetProvider);
    final eqBands = ref.watch(equalizerBandsProvider);
    final customPresets = ref.watch(equalizerCustomPresetsProvider);
    final allPresetNames = <String>[
      ...kBuiltInPresets.map((p) => p.name),
      ...customPresets.map((p) => p['name'] as String),
    ];
    final isCustom = customPresets.any((p) => p['name'] == eqPreset);
    return _SettingGroup(
      title: '音频均衡器',
      subtitle: '调节音频频段增益 (Professional EQ)',
      colors: colors,
      children: [
        _SettingRow(
          icon: Icons.tune,
          title: '均衡器',
          subtitle: equalizerEnabled ? '开启' : '关闭',
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Switch(
                value: equalizerEnabled,
                onChanged: (v) => _persistEffectBool(
                  context,
                  equalizerEnabledProvider,
                  v,
                  (s) => s.setEqualizerEnabled(v),
                ),
                activeTrackColor: colors.primary.withValues(alpha: 0.3),
                activeThumbColor: colors.primary,
              ),
              TextButton(
                onPressed: () => _resetEqualizer(context),
                child: Text(
                  context.tr('重置'),
                  style: TextStyle(fontSize: 12, color: colors.textSecondary),
                ),
              ),
            ],
          ),
          colors: colors,
        ),
        _SettingDivider(colors: colors),
        _SettingRow(
          icon: Icons.graphic_eq,
          title: '均衡器预设',
          subtitle: '选择预设均衡器方案',
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                context.tr(eqPreset),
                style: TextStyle(fontSize: 13, color: colors.textHint),
              ),
              const SizedBox(width: 4),
              Icon(Icons.chevron_right, size: 18, color: colors.textHint),
            ],
          ),
          colors: colors,
          onTap: () => _showBottomPicker(
            context,
            colors,
            '均衡器预设',
            allPresetNames,
            eqPreset,
            (v) => _applyEqPreset(context, v),
          ),
        ),
        _SettingDivider(colors: colors),
        ...List.generate(10, (i) {
          final freq = kEqFrequencies[i];
          final freqLabel = freq >= 1000 ? '${freq ~/ 1000}k' : '$freq';
          return Column(
            children: [
              _SettingRow(
                icon: Icons.equalizer,
                title: '$freqLabel Hz',
                subtitle: '${eqBands[i].toStringAsFixed(1)}dB',
                trailing: SizedBox(
                  width: 120,
                  child: Slider(
                    value: eqBands[i],
                    min: -12,
                    max: 12,
                    divisions: 240,
                    activeColor: colors.primary,
                    onChanged: equalizerEnabled
                        ? (v) {
                            final container = ProviderScope.containerOf(
                              context,
                            );
                            final nb = List<double>.from(eqBands);
                            nb[i] = v;
                            container
                                    .read(equalizerBandsProvider.notifier)
                                    .state =
                                nb;
                            unawaited(
                              _doPersist(
                                container,
                                (s) => s.setEqualizerBands(jsonEncode(nb)),
                              ),
                            );
                          }
                        : null,
                  ),
                ),
                colors: colors,
              ),
              if (i < 9) _SettingDivider(colors: colors),
            ],
          );
        }),
        const SizedBox(height: AppSpacing.sm),
        Row(
          children: [
            Expanded(
              child: OutlinedButton(
                onPressed: () => _showSavePresetDialog(context, colors),
                style: OutlinedButton.styleFrom(
                  foregroundColor: colors.primary,
                  side: BorderSide(color: colors.primary),
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                ),
                child: Text(
                  context.tr('保存预设'),
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 13),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton(
                onPressed: () => _exportEqConfig(context, colors),
                style: OutlinedButton.styleFrom(
                  foregroundColor: colors.textSecondary,
                  side: BorderSide(color: colors.divider),
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                ),
                child: Text(
                  context.tr('导出配置'),
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 13),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton(
                onPressed: () => _importEqConfig(context, colors),
                style: OutlinedButton.styleFrom(
                  foregroundColor: colors.textSecondary,
                  side: BorderSide(color: colors.divider),
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                ),
                child: Text(
                  context.tr('导入配置'),
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 13),
                ),
              ),
            ),
          ],
        ),
        if (isCustom) ...[
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () =>
                      _saveCurrentToPreset(context, eqPreset, eqBands),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: colors.primary,
                    side: BorderSide(color: colors.primary),
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                  ),
                  child: Text(
                    context.tr('保存到当前预设'),
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 13),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton(
                  onPressed: () =>
                      _deletePreset(context, eqPreset, customPresets),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.red,
                    side: const BorderSide(color: Colors.red),
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                  ),
                  child: Text(
                    context.tr('删除预设'),
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 13),
                  ),
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }

  void _applyEqPreset(BuildContext context, String presetName) {
    final container = ProviderScope.containerOf(context);
    for (final p in kBuiltInPresets) {
      if (p.name == presetName) {
        container.read(equalizerBandsProvider.notifier).state =
            List<double>.from(p.gains);
        container.read(equalizerPresetProvider.notifier).state = presetName;
        unawaited(
          _doPersist(container, (s) async {
            await s.setEqualizerPreset(presetName);
            await s.setEqualizerBands(jsonEncode(p.gains));
          }),
        );
        return;
      }
    }
    final customPresets = container.read(equalizerCustomPresetsProvider);
    for (final p in customPresets) {
      if (p['name'] == presetName) {
        final gains = (p['gains'] as List)
            .map((value) => (value as num).toDouble())
            .toList();
        container.read(equalizerBandsProvider.notifier).state =
            List<double>.from(gains);
        container.read(equalizerPresetProvider.notifier).state = presetName;
        unawaited(
          _doPersist(container, (s) async {
            await s.setEqualizerPreset(presetName);
            await s.setEqualizerBands(jsonEncode(gains));
          }),
        );
        return;
      }
    }
  }

  void _resetEqualizer(BuildContext context) {
    final container = ProviderScope.containerOf(context);
    final presetName = container.read(equalizerPresetProvider);
    for (final p in kBuiltInPresets) {
      if (p.name == presetName) {
        container.read(equalizerBandsProvider.notifier).state =
            List<double>.from(p.gains);
        unawaited(
          _doPersist(
            container,
            (s) => s.setEqualizerBands(jsonEncode(p.gains)),
          ),
        );
        return;
      }
    }
    final customPresets = container.read(equalizerCustomPresetsProvider);
    for (final p in customPresets) {
      if (p['name'] == presetName && p['originalGains'] != null) {
        final original = (p['originalGains'] as List)
            .map((value) => (value as num).toDouble())
            .toList();
        container.read(equalizerBandsProvider.notifier).state =
            List<double>.from(original);
        unawaited(
          _doPersist(
            container,
            (s) => s.setEqualizerBands(jsonEncode(original)),
          ),
        );
        return;
      }
    }
    container.read(equalizerBandsProvider.notifier).state = List.filled(
      10,
      0.0,
    );
    unawaited(
      _doPersist(
        container,
        (s) => s.setEqualizerBands(jsonEncode(List.filled(10, 0.0))),
      ),
    );
  }

  void _showSavePresetDialog(BuildContext context, ThemeColors colors) {
    final controller = TextEditingController();
    showCodaGlassDialog(
      context: context,
      builder: (ctx) => CodaAlertDialog(
        backgroundColor: Colors.transparent,
        elevation: 0,
        title: Text(
          context.tr('保存为新预设'),
          style: TextStyle(color: colors.textPrimary),
        ),
        content: TextField(
          controller: controller,
          decoration: InputDecoration(
            hintText: context.tr('输入预设名称'),
            hintStyle: TextStyle(color: colors.textHint),
            enabledBorder: UnderlineInputBorder(
              borderSide: BorderSide(color: colors.divider),
            ),
            focusedBorder: UnderlineInputBorder(
              borderSide: BorderSide(color: colors.primary),
            ),
          ),
          style: TextStyle(color: colors.textPrimary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(
              context.tr('取消'),
              style: TextStyle(color: colors.textHint),
            ),
          ),
          TextButton(
            onPressed: () {
              final name = controller.text.trim();
              if (name.isEmpty) return;
              Navigator.pop(ctx);
              _saveNewPreset(context, name);
            },
            child: Text(
              context.tr('保存'),
              style: TextStyle(color: colors.primary),
            ),
          ),
        ],
      ),
    );
  }

  void _saveNewPreset(BuildContext context, String name) {
    final container = ProviderScope.containerOf(context);
    if (kBuiltInPresets.any((p) => p.name == name)) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(context.tr('"$name" 是内置预设名称')),
          backgroundColor: Colors.orange,
        ),
      );
      return;
    }
    final customPresets = List<Map<String, dynamic>>.from(
      container.read(equalizerCustomPresetsProvider),
    );
    if (customPresets.any((p) => p['name'] == name)) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(context.tr('预设 "$name" 已存在')),
          backgroundColor: Colors.orange,
        ),
      );
      return;
    }
    final currentGains = List<double>.from(
      container.read(equalizerBandsProvider),
    );
    customPresets.add({
      'name': name,
      'gains': currentGains,
      'originalGains': List<double>.from(currentGains),
    });
    container.read(equalizerCustomPresetsProvider.notifier).state =
        customPresets;
    container.read(equalizerPresetProvider.notifier).state = name;
    unawaited(
      _doPersist(container, (s) async {
        await s.setEqualizerCustomPresets(jsonEncode(customPresets));
        await s.setEqualizerPreset(name);
      }),
    );
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(context.tr('预设保存成功')),
        backgroundColor: Colors.green,
      ),
    );
  }

  void _saveCurrentToPreset(
    BuildContext context,
    String presetName,
    List<double> currentBands,
  ) {
    final container = ProviderScope.containerOf(context);
    final customPresets = List<Map<String, dynamic>>.from(
      container.read(equalizerCustomPresetsProvider),
    );
    for (int i = 0; i < customPresets.length; i++) {
      if (customPresets[i]['name'] == presetName) {
        customPresets[i]['gains'] = List<double>.from(currentBands);
        break;
      }
    }
    container.read(equalizerCustomPresetsProvider.notifier).state =
        customPresets;
    unawaited(
      _doPersist(
        container,
        (s) => s.setEqualizerCustomPresets(jsonEncode(customPresets)),
      ),
    );
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(context.tr('已保存当前值到预设 "$presetName"')),
        backgroundColor: Colors.green,
      ),
    );
  }

  void _deletePreset(
    BuildContext context,
    String presetName,
    List<Map<String, dynamic>> customPresets,
  ) {
    showCodaGlassDialog(
      context: context,
      builder: (ctx) => CodaAlertDialog(
        backgroundColor: Colors.transparent,
        elevation: 0,
        title: Text(context.tr('删除预设')),
        content: Text(context.tr('确定要删除预设 "$presetName" 吗？')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(context.tr('取消')),
          ),
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              final container = ProviderScope.containerOf(context);
              final updated = List<Map<String, dynamic>>.from(customPresets)
                ..removeWhere((p) => p['name'] == presetName);
              container.read(equalizerCustomPresetsProvider.notifier).state =
                  updated;
              container.read(equalizerPresetProvider.notifier).state =
                  'Flat(原声)';
              container.read(equalizerBandsProvider.notifier).state =
                  List.filled(10, 0.0);
              unawaited(
                _doPersist(container, (s) async {
                  await s.setEqualizerCustomPresets(jsonEncode(updated));
                  await s.setEqualizerPreset('Flat(原声)');
                  await s.setEqualizerBands(jsonEncode(List.filled(10, 0.0)));
                }),
              );
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(context.tr('预设 "$presetName" 已删除')),
                  backgroundColor: Colors.green,
                ),
              );
            },
            child: Text(
              context.tr('删除'),
              style: const TextStyle(color: Colors.red),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _exportEqConfig(BuildContext context, ThemeColors colors) async {
    try {
      final container = ProviderScope.containerOf(context);
      final data = jsonEncode({
        'presets': kBuiltInPresets.map((p) => p.toJson()).toList(),
        'customPresets': container.read(equalizerCustomPresetsProvider),
        'currentPreset': container.read(equalizerPresetProvider),
        'gains': container.read(equalizerBandsProvider),
        'enabled': container.read(equalizerEnabledProvider),
      });
      final dir = await getApplicationDocumentsDirectory();
      await File('${dir.path}/mintmusic_eq_config.json').writeAsString(data);
      if (context.mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(context.tr('均衡器配置已导出')),
            backgroundColor: colors.primary,
          ),
        );
    } catch (e) {
      if (context.mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(context.tr('导出失败: $e')),
            backgroundColor: Colors.red,
          ),
        );
    }
  }

  Future<void> _importEqConfig(BuildContext context, ThemeColors colors) async {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['json'],
      );
      if (result == null || result.files.isEmpty) return;
      final data =
          jsonDecode(await File(result.files.single.path!).readAsString())
              as Map<String, dynamic>;
      if (!context.mounted) return;
      final container = ProviderScope.containerOf(context);
      if (data['customPresets'] != null) {
        final custom = (data['customPresets'] as List)
            .cast<Map<String, dynamic>>();
        container.read(equalizerCustomPresetsProvider.notifier).state = custom;
        unawaited(
          _doPersist(
            container,
            (s) => s.setEqualizerCustomPresets(jsonEncode(custom)),
          ),
        );
      }
      if (data['enabled'] != null) {
        container.read(equalizerEnabledProvider.notifier).state =
            data['enabled'] as bool;
        unawaited(
          _doPersist(
            container,
            (s) => s.setEqualizerEnabled(data['enabled'] as bool),
          ),
        );
      }
      if (data['gains'] != null) {
        final gains = (data['gains'] as List)
            .map((value) => (value as num).toDouble())
            .toList();
        container.read(equalizerBandsProvider.notifier).state = gains;
        unawaited(
          _doPersist(container, (s) => s.setEqualizerBands(jsonEncode(gains))),
        );
      }
      if (data['currentPreset'] != null) {
        container.read(equalizerPresetProvider.notifier).state =
            data['currentPreset'] as String;
        unawaited(
          _doPersist(
            container,
            (s) => s.setEqualizerPreset(data['currentPreset'] as String),
          ),
        );
      }
      if (context.mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(context.tr('均衡器配置导入成功')),
            backgroundColor: colors.primary,
          ),
        );
    } catch (e) {
      if (context.mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(context.tr('导入失败: $e')),
            backgroundColor: Colors.red,
          ),
        );
    }
  }

  Widget _buildAudioEffectGroup(
    BuildContext context,
    WidgetRef ref,
    ThemeColors colors,
  ) {
    final audioEffect = ref.watch(audioEffectEnabledProvider);
    final bassBoostEnabled = ref.watch(bassBoostEnabledProvider);
    final bassBoostGain = ref.watch(bassBoostGainProvider);
    final bassBoostPreset = ref.watch(bassBoostPresetProvider);
    final surroundEnabled = ref.watch(surroundEnabledProvider);
    final surroundMode = ref.watch(surroundModeProvider);
    final balanceEnabled = ref.watch(balanceEnabledProvider);
    final balanceValue = ref.watch(balanceValueProvider);
    final surroundLabels = {'small': '小房间', 'medium': '中厅堂', 'large': '大教堂'};
    final bassPresetLabels = {'light': '轻度', 'medium': '中度', 'heavy': '重度'};
    return _SettingGroup(
      title: '高级音效处理',
      subtitle: '低音增强、环绕音效、声道平衡',
      colors: colors,
      children: [
        _SettingRow(
          icon: Icons.graphic_eq,
          title: '音效增强',
          subtitle: '启用高级音效处理',
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Switch(
                value: audioEffect,
                onChanged: (v) => _persistBool(
                  context,
                  audioEffectEnabledProvider,
                  v,
                  (s) => s.setAudioEffectEnabled(v),
                ),
                activeTrackColor: colors.primary.withValues(alpha: 0.3),
                activeThumbColor: colors.primary,
              ),
              TextButton(
                onPressed: () => _resetAudioEffects(context),
                child: Text(
                  context.tr('重置全部'),
                  style: TextStyle(fontSize: 12, color: colors.textSecondary),
                ),
              ),
            ],
          ),
          colors: colors,
        ),
        _SettingDivider(colors: colors),
        _SettingRow(
          icon: Icons.speaker,
          title: '低音增强 (Bass Boost)',
          subtitle: bassBoostEnabled
              ? '增益 ${bassBoostGain.toInt()}dB · ${bassPresetLabels[bassBoostPreset] ?? bassBoostPreset}'
              : '关闭',
          trailing: Switch(
            value: bassBoostEnabled,
            onChanged: (v) => _persistEffectBool(
              context,
              bassBoostEnabledProvider,
              v,
              (s) => s.setBassBoostEnabled(v),
            ),
            activeTrackColor: colors.primary.withValues(alpha: 0.3),
            activeThumbColor: colors.primary,
          ),
          colors: colors,
        ),
        if (bassBoostEnabled) ...[
          _SettingDivider(colors: colors),
          _SettingRow(
            icon: Icons.speaker,
            title: '低频增益',
            subtitle: '${bassBoostGain.toInt()}dB',
            trailing: SizedBox(
              width: 120,
              child: Slider(
                value: bassBoostGain,
                min: 0,
                max: 12,
                divisions: 48,
                activeColor: colors.primary,
                onChanged: (v) => _persistDouble(
                  context,
                  bassBoostGainProvider,
                  v,
                  (s) => s.setBassBoostGain(v),
                ),
              ),
            ),
            colors: colors,
          ),
          _SettingDivider(colors: colors),
          _SettingRow(
            icon: Icons.tune,
            title: '低音预设',
            subtitle: '选择低音增强预设',
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  context.tr(
                    bassPresetLabels[bassBoostPreset] ?? bassBoostPreset,
                  ),
                  style: TextStyle(fontSize: 13, color: colors.textHint),
                ),
                const SizedBox(width: 4),
                Icon(Icons.chevron_right, size: 18, color: colors.textHint),
              ],
            ),
            colors: colors,
            onTap: () => _showBottomPicker(
              context,
              colors,
              '低音预设',
              ['轻度', '中度', '重度'],
              bassPresetLabels[bassBoostPreset] ?? '中度',
              (v) {
                final map = {'轻度': 'light', '中度': 'medium', '重度': 'heavy'};
                final gainMap = {'light': 3.0, 'medium': 6.0, 'heavy': 9.0};
                _persistString(
                  context,
                  bassBoostPresetProvider,
                  map[v] ?? 'medium',
                  (s) => s.setBassBoostPreset(map[v] ?? 'medium'),
                );
                _persistDouble(
                  context,
                  bassBoostGainProvider,
                  gainMap[map[v]] ?? 6.0,
                  (s) => s.setBassBoostGain(gainMap[map[v]] ?? 6.0),
                );
              },
            ),
          ),
        ],
        _SettingDivider(colors: colors),
        _SettingRow(
          icon: Icons.surround_sound,
          title: '环绕音效 (Surround)',
          subtitle: surroundEnabled
              ? surroundLabels[surroundMode] ?? surroundMode
              : '关闭',
          trailing: Switch(
            value: surroundEnabled,
            onChanged: (v) => _persistEffectBool(
              context,
              surroundEnabledProvider,
              v,
              (s) => s.setSurroundEnabled(v),
            ),
            activeTrackColor: colors.primary.withValues(alpha: 0.3),
            activeThumbColor: colors.primary,
          ),
          colors: colors,
        ),
        if (surroundEnabled) ...[
          _SettingDivider(colors: colors),
          _SettingRow(
            icon: Icons.surround_sound,
            title: '环境模拟',
            subtitle: '模拟 5.1/7.1 虚拟声场与环境混响',
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  context.tr(surroundLabels[surroundMode] ?? surroundMode),
                  style: TextStyle(fontSize: 13, color: colors.textHint),
                ),
                const SizedBox(width: 4),
                Icon(Icons.chevron_right, size: 18, color: colors.textHint),
              ],
            ),
            colors: colors,
            onTap: () => _showBottomPicker(
              context,
              colors,
              '环绕模式',
              ['小房间', '中厅堂', '大教堂'],
              surroundLabels[surroundMode] ?? '小房间',
              (v) {
                final modeMap = {
                  '小房间': 'small',
                  '中厅堂': 'medium',
                  '大教堂': 'large',
                };
                _persistString(
                  context,
                  surroundModeProvider,
                  modeMap[v] ?? 'small',
                  (s) => s.setSurroundMode(modeMap[v] ?? 'small'),
                );
              },
            ),
          ),
        ],
        _SettingDivider(colors: colors),
        _SettingRow(
          icon: Icons.balance,
          title: '声道平衡 (Balance)',
          subtitle: balanceEnabled
              ? (balanceValue == 0
                    ? '居中'
                    : balanceValue < 0
                    ? '左 ${((-balanceValue) * 100).toInt()}%'
                    : '右 ${(balanceValue * 100).toInt()}%')
              : '关闭',
          trailing: Switch(
            value: balanceEnabled,
            onChanged: (v) => _persistEffectBool(
              context,
              balanceEnabledProvider,
              v,
              (s) => s.setBalanceEnabled(v),
            ),
            activeTrackColor: colors.primary.withValues(alpha: 0.3),
            activeThumbColor: colors.primary,
          ),
          colors: colors,
        ),
        if (balanceEnabled) ...[
          _SettingDivider(colors: colors),
          _SettingRow(
            icon: Icons.balance,
            title: '平衡调节',
            subtitle: balanceValue == 0
                ? '居中'
                : balanceValue < 0
                ? '左 ${((-balanceValue) * 100).toInt()}%'
                : '右 ${(balanceValue * 100).toInt()}%',
            trailing: SizedBox(
              width: 120,
              child: Slider(
                value: balanceValue,
                min: -1,
                max: 1,
                divisions: 40,
                activeColor: colors.primary,
                onChanged: (v) => _persistDouble(
                  context,
                  balanceValueProvider,
                  v,
                  (s) => s.setBalanceValue(v),
                ),
              ),
            ),
            colors: colors,
          ),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  Icons.volume_up,
                  size: 20,
                  color: colors.textSecondary.withValues(
                    alpha: 1 - balanceValue.clamp(0, 1),
                  ),
                ),
                const SizedBox(width: 24),
                Text(
                  '😐',
                  style: TextStyle(fontSize: 20, color: colors.textPrimary),
                ),
                const SizedBox(width: 24),
                Icon(
                  Icons.volume_up,
                  size: 20,
                  color: colors.textSecondary.withValues(
                    alpha: 1 + balanceValue.clamp(-1, 0),
                  ),
                ),
              ],
            ),
          ),
          Center(
            child: TextButton(
              onPressed: () => _persistDouble(
                context,
                balanceValueProvider,
                0.0,
                (s) => s.setBalanceValue(0.0),
              ),
              child: Text(
                context.tr('居中校准'),
                style: TextStyle(fontSize: 12, color: colors.primary),
              ),
            ),
          ),
        ],
      ],
    );
  }

  void _resetAudioEffects(BuildContext context) {
    final container = ProviderScope.containerOf(context);
    container.read(bassBoostEnabledProvider.notifier).state = false;
    container.read(bassBoostGainProvider.notifier).state = 6.0;
    container.read(bassBoostPresetProvider.notifier).state = 'medium';
    container.read(surroundEnabledProvider.notifier).state = false;
    container.read(surroundModeProvider.notifier).state = 'small';
    container.read(balanceEnabledProvider.notifier).state = false;
    container.read(balanceValueProvider.notifier).state = 0.0;
    unawaited(
      _doPersist(container, (s) async {
        await s.setBassBoostEnabled(false);
        await s.setBassBoostGain(6.0);
        await s.setBassBoostPreset('medium');
        await s.setSurroundEnabled(false);
        await s.setSurroundMode('small');
        await s.setBalanceEnabled(false);
        await s.setBalanceValue(0.0);
      }),
    );
  }
}

// ==================== Music Source ====================

class _MusicSourceContent extends ConsumerWidget {
  const _MusicSourceContent();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = ref.watch(themeColorsProvider);
    final storedMusicSource = ref.watch(musicSourceProvider);
    final sourceQuality = ref.watch(sourceQualityProvider);
    final globalQuality = ref.watch(globalQualityProvider);
    // 与全屏播放页保持一致：音质列表只取插件声明，插件未声明时不显示音质选项
    final musicSourceManager = ref.watch(musicSourceManagerProvider);
    final pluginSources = ref.watch(pluginSupportedSourcesProvider);
    final pluginInit = ref.watch(pluginInitializedProvider);
    final v2PluginInit = ref.watch(v2PluginInitializedProvider);
    ref.watch(v2RoutingRevisionProvider);
    // 插件尚未初始化完成时列表可能暂时为空，此时不能把已保存的选择误判为失效。
    final pluginsReady = pluginInit.hasValue && v2PluginInit.hasValue;
    final pluginService = ref.read(pluginServiceProvider);
    final v2 = pluginService.v2;
    final v3Service = pluginService.v3;
    String sourceIdForName(String name) {
      if (name.isEmpty) return '';
      for (final source in pluginSources) {
        final displayName = kSourceIdToName[source.id] ?? source.name;
        if (displayName == name || source.name == name) return source.id;
      }
      return kSourceNameToId[name] ?? name;
    }

    // v2 的静态 manifest 会保留已停用插件的平台声明，所以这里按“还有没有
    // 运行中的实现”判断，避免插件关闭后仍保留失效的默认音源。
    bool hasActiveImplementation(String sourceId) {
      if (sourceId.isEmpty) return false;
      // Lume 规则源本身就是实现，不需要插件宿主。
      if (sourceId.startsWith('lume:')) return true;
      if (v2.providerImplementations(sourceId).isNotEmpty) return true;
      if (v3Service.hostsFor(sourceId).isNotEmpty) return true;
      for (final plugin in pluginService.enabledPlugins) {
        for (final source in plugin.sources) {
          if (sourceIdForName(source.name) == sourceId) return true;
        }
      }
      return false;
    }

    // 音源列表完全由已安装/启用的插件提供；无插件时为空（对齐 CeruMusic）。
    final allSources = <String>[];
    for (final source in pluginSources) {
      final name = kSourceIdToName[source.id] ?? source.name;
      if (name.isNotEmpty && !allSources.contains(name)) allSources.add(name);
    }
    // 插件关闭/卸载后，保存的音源不再可用时清空选择（对齐 CeruMusic 的
    // selectSources 对账：没有可回退的本地音源时置空）。
    final musicSource =
        pluginsReady &&
            storedMusicSource.isNotEmpty &&
            (!allSources.contains(storedMusicSource) ||
                !hasActiveImplementation(sourceIdForName(storedMusicSource)))
        ? ''
        : storedMusicSource;
    if (musicSource != storedMusicSource) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!context.mounted) return;
        final container = ProviderScope.containerOf(context);
        if (container.read(musicSourceProvider) != storedMusicSource) return;
        container.read(musicSourceProvider.notifier).state = musicSource;
        unawaited(_doPersist(container, (s) => s.setMusicSource(musicSource)));
      });
    }
    final currentSourceId = sourceIdForName(musicSource);
    final supportedQualities = musicSourceManager
        .getSupportedQualitiesForSourceId(currentSourceId);
    final savedQuality = sourceQuality[musicSource] ?? '320k';
    final currentQuality = supportedQualities.contains(savedQuality)
        ? savedQuality
        : supportedQualities.isNotEmpty
        ? supportedQualities.last
        : savedQuality;
    final qualityDisplayNames = supportedQualities
        .map((q) => getQualityDisplayName(q))
        .toList();
    // 没有可配置音质时不再伪装成 320k，和 CeruMusic 的空音质面板保持一致。
    final currentQualityDisplay = supportedQualities.isEmpty
        ? '—'
        : getQualityDisplayName(currentQuality);
    final globalQualityDisplay = getQualityDisplayName(globalQuality);
    final musicSourceLabel = musicSource.isEmpty
        ? context.tr('未选择')
        : musicSource;
    final v2Implementations = v2.providerImplementations(currentSourceId);
    final v3Implementations = v3Service.hostsFor(currentSourceId);
    // 「平台实现」需要同时列出 v2 与 v3 插件，同一插件只出现一次。
    final implementationNames = <String, String>{
      for (final h in v2Implementations) h.pluginId: h.manifest.name,
      for (final h in v3Implementations) h.pluginId: h.manifest.name,
    };
    final implementationOwnerId =
        v2.providerOwner(currentSourceId) ??
        v3Service.providerOwner(currentSourceId);
    String implementationName(String id) =>
        implementationNames[id] ?? context.tr('自动');
    final implementationDisplay = implementationName(
      implementationOwnerId ??
          (implementationNames.isNotEmpty
              ? implementationNames.keys.first
              : ''),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _SettingGroup(
          title: '扩展',
          subtitle: '自定义音乐源规则、和朋友一起听',
          colors: colors,
          children: [
            _SettingRow(
              icon: Icons.rule,
              title: '音乐源规则',
              subtitle: '音频 / 搜索 / 歌词 / 榜单 / 歌手页五类源：链接或 JSON 装，镜像整份同步',
              trailing: Icon(
                Icons.chevron_right,
                size: 18,
                color: colors.textHint,
              ),
              colors: colors,
              onTap: () => context.push(AppRoutes.lumeSources),
            ),
            _SettingDivider(colors: colors),
            _SettingRow(
              icon: Icons.music_note_outlined,
              title: '听歌识曲',
              subtitle: '录音或选文件识曲，识别失败自动走 AudD 兜底',
              trailing: Icon(
                Icons.chevron_right,
                size: 18,
                color: colors.textHint,
              ),
              colors: colors,
              onTap: () => context.push(AppRoutes.recognize),
            ),
            _SettingDivider(colors: colors),
            _SettingRow(
              icon: Icons.key_outlined,
              title: 'AudD 兜底 Token',
              subtitle: ref.watch(auddFallbackProvider)
                  ? (ref.watch(auddTokenProvider).isEmpty
                        ? '已启用兜底；未配置 token，使用公开试用 token'
                        : '已启用兜底；使用专属 token')
                  : '已关闭 AudD 兜底',
              trailing: Icon(
                Icons.chevron_right,
                size: 18,
                color: colors.textHint,
              ),
              colors: colors,
              onTap: () => _showAuddTokenDialog(context),
            ),
            _SettingDivider(colors: colors),
            _SettingRow(
              icon: Icons.group,
              title: '一起听',
              subtitle: '局域网 / UU 联机房 / 公网中继同步播放',
              trailing: Icon(
                Icons.chevron_right,
                size: 18,
                color: colors.textHint,
              ),
              colors: colors,
              onTap: () => context.push(AppRoutes.together),
            ),
          ],
        ),
        _SettingGroup(
          title: '音乐源选择',
          subtitle: '选择音乐来源和音质配置',
          colors: colors,
          children: [
            _SettingRow(
              icon: Icons.source,
              title: '默认音源',
              subtitle: '选择默认音乐来源',
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    musicSourceLabel,
                    style: TextStyle(fontSize: 13, color: colors.textHint),
                  ),
                  const SizedBox(width: 4),
                  Icon(Icons.chevron_right, size: 18, color: colors.textHint),
                ],
              ),
              colors: colors,
              onTap: () => _showBottomPicker(
                context,
                colors,
                '选择音源',
                allSources,
                musicSource,
                (v) {
                  final container = ProviderScope.containerOf(context);
                  container.read(musicSourceProvider.notifier).state = v;
                  unawaited(_doPersist(container, (s) => s.setMusicSource(v)));
                },
                emptyMessage: '暂无可用音源',
              ),
            ),
            if (implementationNames.length > 1) ...[
              _SettingDivider(colors: colors),
              _SettingRow(
                icon: Icons.account_tree_outlined,
                title: '平台实现',
                subtitle: context.tr('同一平台由多个插件提供时选择实现'),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 150),
                      child: Text(
                        implementationDisplay,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12, color: colors.textHint),
                      ),
                    ),
                    const SizedBox(width: 4),
                    Icon(Icons.chevron_right, size: 18, color: colors.textHint),
                  ],
                ),
                colors: colors,
                onTap: () => _showBottomPicker(
                  context,
                  colors,
                  '平台实现',
                  [context.tr('自动'), ...implementationNames.values],
                  implementationDisplay,
                  (value) async {
                    final autoLabel = context.tr('自动');
                    String? selected;
                    if (value != autoLabel) {
                      for (final entry in implementationNames.entries) {
                        if (entry.value == value) {
                          selected = entry.key;
                          break;
                        }
                      }
                    }
                    try {
                      // 先清空两代实现，再写入被选中的那一个，避免两个插件同时抢占同一平台。
                      await v2.selectProviderOwner(currentSourceId, null);
                      await v3Service.selectProviderOwner(
                        currentSourceId,
                        null,
                      );
                      if (selected != null) {
                        final isV3 = v3Implementations.any(
                          (h) => h.pluginId == selected,
                        );
                        if (isV3) {
                          await v3Service.selectProviderOwner(
                            currentSourceId,
                            selected,
                          );
                        } else {
                          await v2.selectProviderOwner(
                            currentSourceId,
                            selected,
                          );
                        }
                      }
                      ref.read(v2RoutingRevisionProvider.notifier).state++;
                    } catch (_) {}
                  },
                ),
              ),
            ],
            _SettingDivider(colors: colors),
            _SettingRow(
              icon: Icons.high_quality,
              title: '音质选择',
              subtitle: musicSource.isEmpty
                  ? context.tr('未选择默认音源')
                  : '$musicSourceLabel: $currentQualityDisplay',
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    context.tr(currentQualityDisplay),
                    style: TextStyle(fontSize: 13, color: colors.textHint),
                  ),
                  const SizedBox(width: 4),
                  Icon(Icons.chevron_right, size: 18, color: colors.textHint),
                ],
              ),
              colors: colors,
              onTap: () => _showBottomPicker(
                context,
                colors,
                '$musicSourceLabel 音质',
                qualityDisplayNames,
                currentQualityDisplay,
                (v) {
                  final idx = qualityDisplayNames.indexOf(v);
                  if (idx < 0) return;
                  final qualityId = supportedQualities[idx];
                  final container = ProviderScope.containerOf(context);
                  final updated = Map<String, String>.from(sourceQuality);
                  updated[musicSource] = qualityId;
                  container.read(sourceQualityProvider.notifier).state =
                      updated;
                  unawaited(
                    _doPersist(container, (s) => s.setSourceQuality(updated)),
                  );
                },
                emptyMessage: '所选音源没有提供可配置的音质。',
              ),
            ),
          ],
        ),
        _SettingGroup(
          title: '全局音质',
          subtitle: '一键设置所有音源的音质等级',
          colors: colors,
          children: [
            _SettingRow(
              icon: Icons.tune,
              title: '全局音质',
              subtitle: '应用到所有音源的默认音质',
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    context.tr(globalQualityDisplay),
                    style: TextStyle(fontSize: 13, color: colors.textHint),
                  ),
                  const SizedBox(width: 4),
                  Icon(Icons.chevron_right, size: 18, color: colors.textHint),
                ],
              ),
              colors: colors,
              onTap: () {
                final allQualityIds = <String>{};
                for (final src in allSources) {
                  allQualityIds.addAll(
                    musicSourceManager.getSupportedQualitiesForSourceId(
                      sourceIdForName(src),
                    ),
                  );
                }
                final sortedIds = allQualityIds.toList();
                final sortedNames = sortedIds
                    .map((q) => getQualityDisplayName(q))
                    .toList();
                _showBottomPicker(
                  context,
                  colors,
                  '全局音质',
                  sortedNames,
                  globalQualityDisplay,
                  (v) {
                    final idx = sortedNames.indexOf(v);
                    if (idx < 0) return;
                    final qualityId = sortedIds[idx];
                    final container = ProviderScope.containerOf(context);
                    container.read(globalQualityProvider.notifier).state =
                        qualityId;
                    unawaited(
                      _doPersist(
                        container,
                        (s) => s.setGlobalQuality(qualityId),
                      ),
                    );
                  },
                  emptyMessage: '暂无可配置的音质',
                );
              },
            ),
            _SettingDivider(colors: colors),
            _SettingRow(
              icon: Icons.done_all,
              title: '应用到所有音源',
              subtitle: '将全局音质 "$globalQualityDisplay" 应用到所有音源',
              trailing: OutlinedButton(
                onPressed: () {
                  final container = ProviderScope.containerOf(context);
                  final updated = <String, String>{};
                  for (final src in allSources) {
                    final supported = musicSourceManager
                        .getSupportedQualitiesForSourceId(sourceIdForName(src));
                    if (supported.contains(globalQuality)) {
                      updated[src] = globalQuality;
                    } else {
                      updated[src] = supported.isNotEmpty
                          ? supported.last
                          : '320k';
                    }
                  }
                  container.read(sourceQualityProvider.notifier).state =
                      updated;
                  unawaited(
                    _doPersist(container, (s) => s.setSourceQuality(updated)),
                  );
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        context.tr('已将所有音源音质设置为 $globalQualityDisplay'),
                      ),
                      backgroundColor: colors.primary,
                    ),
                  );
                },
                style: OutlinedButton.styleFrom(
                  foregroundColor: colors.primary,
                  side: BorderSide(color: colors.primary),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 4,
                  ),
                ),
                child: Text(context.tr('应用')),
              ),
              colors: colors,
            ),
          ],
        ),
      ],
    );
  }
}

// ==================== Storage ====================

class _StorageContent extends ConsumerWidget {
  const _StorageContent();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = ref.watch(themeColorsProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildBackupGroup(context, ref, colors),
        _buildDirectoryGroup(context, ref, colors),
        _buildCacheGroup(context, ref, colors),
        _buildFilenameGroup(context, ref, colors),
        _buildTagWriteGroup(context, ref, colors),
      ],
    );
  }

  Widget _buildBackupGroup(
    BuildContext context,
    WidgetRef ref,
    ThemeColors colors,
  ) {
    final backupDir = ref.watch(backupDirProvider);
    return _SettingGroup(
      title: '备份与恢复',
      subtitle: '备份我的歌单（含我的收藏）与播放历史',
      colors: colors,
      children: [
        Text(
          context.tr('备份文件包含所有本地歌单（含我的收藏）和播放历史；插件账号歌单需在插件中重新登录同步。'),
          style: TextStyle(fontSize: 12, color: colors.textHint),
        ),
        const SizedBox(height: AppSpacing.md),
        Text(
          context.tr('备份目录'),
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w600,
            color: colors.textPrimary,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          context.tr('备份文件将保存到此目录，可自行更改'),
          style: TextStyle(fontSize: 12, color: colors.textHint),
        ),
        const SizedBox(height: 8),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: colors.background,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: colors.divider.withValues(alpha: 0.3)),
          ),
          child: Text(
            backupDir.isEmpty ? context.tr('未设置') : backupDir,
            style: TextStyle(fontSize: 13, color: colors.textPrimary),
            overflow: TextOverflow.ellipsis,
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: OutlinedButton(
                onPressed: () async {
                  try {
                    final result = await FilePicker.platform.getDirectoryPath();
                    if (result != null && context.mounted) {
                      final container = ProviderScope.containerOf(context);
                      container.read(backupDirProvider.notifier).state = result;
                      unawaited(
                        _doPersist(container, (s) => s.setBackupDir(result)),
                      );
                    }
                  } catch (_) {}
                },
                style: OutlinedButton.styleFrom(
                  foregroundColor: colors.primary,
                  side: BorderSide(color: colors.primary),
                ),
                child: Text(context.tr('选择目录')),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton(
                onPressed: () => unawaited(_openDirectory(context, backupDir)),
                style: OutlinedButton.styleFrom(
                  foregroundColor: colors.textSecondary,
                  side: BorderSide(color: colors.divider),
                ),
                child: Text(context.tr('打开目录')),
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.md),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () => _backupData(context, ref, colors),
                icon: const Icon(Icons.backup, size: 18),
                label: Text(context.tr('备份')),
                style: OutlinedButton.styleFrom(
                  foregroundColor: colors.primary,
                  side: BorderSide(color: colors.primary),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () => _restoreData(context, ref, colors),
                icon: const Icon(Icons.restore, size: 18),
                label: Text(context.tr('恢复')),
                style: OutlinedButton.styleFrom(
                  foregroundColor: colors.textSecondary,
                  side: BorderSide(color: colors.divider),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Future<void> _backupData(
    BuildContext context,
    WidgetRef ref,
    ThemeColors colors,
  ) async {
    try {
      final file = await ref
          .read(backupServiceProvider)
          .exportToFile(directory: ref.read(backupDirProvider));
      if (!context.mounted) return;
      final shareText = context.tr('薄荷音乐备份文件');
      await _showBackupSuccessDialog(context, colors, file, shareText);
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(context.tr('备份失败：$e')),
          backgroundColor: Colors.red,
        ),
      );
    }
  }

  Future<void> _showBackupSuccessDialog(
    BuildContext context,
    ThemeColors colors,
    File file,
    String shareText,
  ) async {
    await showCodaGlassDialog<void>(
      context: context,
      // 点击弹窗外空白区域或按返回键均可关闭，分享只是可选操作。
      barrierDismissible: true,
      builder: (ctx) => CodaAlertDialog(
        backgroundColor: Colors.transparent,
        elevation: 0,
        title: Row(
          children: [
            const Icon(Icons.check_circle, color: Colors.green, size: 22),
            const SizedBox(width: 8),
            Text(ctx.tr('备份成功'), style: TextStyle(color: colors.textPrimary)),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              ctx.tr('备份文件已保存到：'),
              style: TextStyle(fontSize: 13, color: colors.textSecondary),
            ),
            const SizedBox(height: 6),
            Text(
              file.path,
              style: TextStyle(fontSize: 12, color: colors.primary),
            ),
            const SizedBox(height: 10),
            Text(
              ctx.tr('点击空白处或按返回键可关闭提示；如需另存，可点击分享。'),
              style: TextStyle(fontSize: 12, color: colors.textHint),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(
              ctx.tr('关闭'),
              style: TextStyle(color: colors.textSecondary),
            ),
          ),
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              unawaited(Share.shareXFiles([XFile(file.path)], text: shareText));
            },
            child: Text(ctx.tr('分享')),
          ),
        ],
      ),
    );
  }

  Future<void> _restoreData(
    BuildContext context,
    WidgetRef ref,
    ThemeColors colors,
  ) async {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['json'],
      );
      if (result == null || result.files.isEmpty) return;
      final path = result.files.single.path;
      if (path == null) return;

      final backup = await ref.read(backupServiceProvider).readFile(path);
      if (!context.mounted) return;

      final overwrite = await _showRestoreModeDialog(
        context,
        colors,
        backup.playlists.length,
        backup.history.length,
      );
      if (overwrite == null || !context.mounted) return;

      final summary = await ref
          .read(backupServiceProvider)
          .restore(backup, overwrite: overwrite);

      if (!context.mounted) return;
      final container = ProviderScope.containerOf(context);
      container.invalidate(playlistsProvider);
      container.invalidate(recentlyPlayedProvider);

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            context.tr(
              '恢复完成（${overwrite ? '覆盖' : '合并'}）：${summary.playlistCount} 个歌单，'
              '${summary.historyCount} 条播放历史',
            ),
          ),
          backgroundColor: colors.primary,
        ),
      );
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(context.tr('恢复失败：$e')),
          backgroundColor: Colors.red,
        ),
      );
    }
  }

  Future<bool?> _showRestoreModeDialog(
    BuildContext context,
    ThemeColors colors,
    int playlistCount,
    int historyCount,
  ) {
    return showCodaGlassDialog<bool>(
      context: context,
      builder: (ctx) => CodaAlertDialog(
        backgroundColor: Colors.transparent,
        elevation: 0,
        title: Text(
          ctx.tr('选择恢复方式'),
          style: TextStyle(color: colors.textPrimary),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              ctx.tr('备份包含 $playlistCount 个歌单、$historyCount 条播放历史。'),
              style: TextStyle(fontSize: 13, color: colors.textSecondary),
            ),
            const SizedBox(height: 12),
            Text(
              ctx.tr('合并（推荐）：保留现有数据，补充备份中缺少的歌单、歌曲和历史记录。'),
              style: TextStyle(fontSize: 13, color: colors.textSecondary),
            ),
            const SizedBox(height: 8),
            Text(
              ctx.tr('覆盖：用备份内容替换当前所有歌单和播放历史，当前数据将丢失。'),
              style: TextStyle(fontSize: 13, color: colors.textSecondary),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(ctx.tr('取消'), style: TextStyle(color: colors.textHint)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(
              ctx.tr('覆盖'),
              style: const TextStyle(color: Colors.red),
            ),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, false),
            style: ElevatedButton.styleFrom(
              backgroundColor: colors.primary,
              foregroundColor: colors.textOnPrimary,
            ),
            child: Text(ctx.tr('合并（推荐）')),
          ),
        ],
      ),
    );
  }

  Widget _buildDirectoryGroup(
    BuildContext context,
    WidgetRef ref,
    ThemeColors colors,
  ) {
    final downloadDir = ref.watch(downloadDirProvider);
    final cacheDir = ref.watch(cacheDirProvider);
    final wifiOnly = ref.watch(wifiOnlyDownloadProvider);
    final downloadDirSize = ref.watch(downloadDirSizeProvider);
    final cacheDirSize = ref.watch(cacheDirSizeProvider);
    return _SettingGroup(
      title: '存储目录配置',
      subtitle: '缓存和下载目录设置',
      colors: colors,
      children: [
        Text(
          context.tr('缓存目录'),
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w600,
            color: colors.textPrimary,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          context.tr('用于存储歌曲缓存文件，提高播放速度'),
          style: TextStyle(fontSize: 12, color: colors.textHint),
        ),
        const SizedBox(height: 8),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: colors.background,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: colors.divider.withValues(alpha: 0.3)),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  cacheDir.isEmpty ? context.tr('未设置') : cacheDir,
                  style: TextStyle(fontSize: 13, color: colors.textPrimary),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: colors.primary.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: colors.primary.withValues(alpha: 0.3),
                  ),
                ),
                child: cacheDirSize.when(
                  data: (s) => Text(
                    s,
                    style: TextStyle(fontSize: 11, color: colors.primary),
                  ),
                  loading: () => Text(
                    '...',
                    style: TextStyle(fontSize: 11, color: colors.textHint),
                  ),
                  error: (e, st) => Text(
                    '0 B',
                    style: TextStyle(fontSize: 11, color: colors.textHint),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: OutlinedButton(
                onPressed: () async {
                  try {
                    final result = await FilePicker.platform.getDirectoryPath();
                    if (result != null && context.mounted) {
                      final container = ProviderScope.containerOf(context);
                      container.read(cacheDirProvider.notifier).state = result;
                      unawaited(
                        _doPersist(container, (s) => s.setCacheDir(result)),
                      );
                    }
                  } catch (_) {}
                },
                style: OutlinedButton.styleFrom(
                  foregroundColor: colors.primary,
                  side: BorderSide(color: colors.primary),
                ),
                child: Text(context.tr('选择目录')),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton(
                onPressed: () => unawaited(_openDirectory(context, cacheDir)),
                style: OutlinedButton.styleFrom(
                  foregroundColor: colors.textSecondary,
                  side: BorderSide(color: colors.divider),
                ),
                child: Text(context.tr('打开目录')),
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.md),
        Text(
          context.tr('下载目录'),
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w600,
            color: colors.textPrimary,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          context.tr('用于存储下载的音乐文件'),
          style: TextStyle(fontSize: 12, color: colors.textHint),
        ),
        const SizedBox(height: 8),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: colors.background,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: colors.divider.withValues(alpha: 0.3)),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  downloadDir,
                  style: TextStyle(fontSize: 13, color: colors.textPrimary),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: Colors.green.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: Colors.green.withValues(alpha: 0.3),
                  ),
                ),
                child: downloadDirSize.when(
                  data: (s) => Text(
                    s,
                    style: TextStyle(fontSize: 11, color: Colors.green),
                  ),
                  loading: () => Text(
                    '...',
                    style: TextStyle(fontSize: 11, color: colors.textHint),
                  ),
                  error: (e, st) => Text(
                    '0 B',
                    style: TextStyle(fontSize: 11, color: colors.textHint),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: OutlinedButton(
                onPressed: () async {
                  try {
                    final result = await FilePicker.platform.getDirectoryPath();
                    if (result != null && context.mounted) {
                      final container = ProviderScope.containerOf(context);
                      container.read(downloadDirProvider.notifier).state =
                          result;
                      unawaited(
                        _doPersist(container, (s) => s.setDownloadDir(result)),
                      );
                    }
                  } catch (_) {}
                },
                style: OutlinedButton.styleFrom(
                  foregroundColor: colors.primary,
                  side: BorderSide(color: colors.primary),
                ),
                child: Text(context.tr('选择目录')),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton(
                onPressed: () =>
                    unawaited(_openDirectory(context, downloadDir)),
                style: OutlinedButton.styleFrom(
                  foregroundColor: colors.textSecondary,
                  side: BorderSide(color: colors.divider),
                ),
                child: Text(context.tr('打开目录')),
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.md),
        Row(
          children: [
            Expanded(
              child: OutlinedButton(
                onPressed: () => _resetDirectories(context),
                style: OutlinedButton.styleFrom(
                  foregroundColor: colors.textSecondary,
                  side: BorderSide(color: colors.divider),
                ),
                child: Text(context.tr('重置为默认')),
              ),
            ),
          ],
        ),
        _SettingDivider(colors: colors),
        _SettingRow(
          icon: Icons.wifi,
          title: '仅WiFi下载',
          subtitle: '仅在WiFi网络下下载',
          trailing: Switch(
            value: wifiOnly,
            onChanged: (v) {
              final container = ProviderScope.containerOf(context);
              container.read(wifiOnlyDownloadProvider.notifier).state = v;
              unawaited(_doPersist(container, (s) => s.setWifiOnlyDownload(v)));
            },
            activeTrackColor: colors.primary.withValues(alpha: 0.3),
            activeThumbColor: colors.primary,
          ),
          colors: colors,
        ),
      ],
    );
  }

  Future<void> _openDirectory(BuildContext context, String path) async {
    if (path.isEmpty) return;
    final opened = await DirectoryOpener.open(path);
    if (opened || !context.mounted) return;
    // 原生/系统无法唤起时至少给出明确反馈，并把路径复制出去。
    await Clipboard.setData(ClipboardData(text: path));
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(context.tr('无法打开目录，路径已复制：$path')),
        backgroundColor: Colors.orange,
      ),
    );
  }

  void _resetDirectories(BuildContext context) {
    showCodaGlassDialog(
      context: context,
      builder: (ctx) => CodaAlertDialog(
        backgroundColor: Colors.transparent,
        elevation: 0,
        title: Text(
          context.tr('重置目录设置'),
          style: TextStyle(color: text_primary(context)),
        ),
        content: Text(
          context.tr('确定要重置为默认目录吗？这将清除当前的自定义目录设置。'),
          style: TextStyle(color: text_secondary(context)),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(
              context.tr('取消'),
              style: TextStyle(color: text_hint(context)),
            ),
          ),
          TextButton(
            onPressed: () async {
              Navigator.pop(ctx);
              final container = ProviderScope.containerOf(context);
              final svc = await container.read(settingsServiceProvider.future);
              final defaultDownload = await defaultDownloadDir();
              final tempDir = await getTemporaryDirectory();
              container.read(downloadDirProvider.notifier).state =
                  defaultDownload;
              container.read(cacheDirProvider.notifier).state = tempDir.path;
              unawaited(
                _doPersist(container, (s) async {
                  await s.setDownloadDir(defaultDownload);
                  await s.setCacheDir(tempDir.path);
                }),
              );
              if (context.mounted)
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(context.tr('已重置为默认目录')),
                    backgroundColor: Theme.of(context).primaryColor,
                  ),
                );
            },
            child: Text(
              context.tr('确定重置'),
              style: TextStyle(color: Theme.of(context).primaryColor),
            ),
          ),
        ],
      ),
    );
  }

  ThemeColors colors_surface(BuildContext context) => ref_watch_colors(context);
  Color text_primary(BuildContext context) =>
      ref_watch_colors(context).textPrimary;
  Color text_secondary(BuildContext context) =>
      ref_watch_colors(context).textSecondary;
  Color text_hint(BuildContext context) => ref_watch_colors(context).textHint;
  ThemeColors ref_watch_colors(BuildContext context) =>
      ProviderScope.containerOf(context).read(themeColorsProvider);

  Widget _buildCacheGroup(
    BuildContext context,
    WidgetRef ref,
    ThemeColors colors,
  ) {
    final cacheSize = ref.watch(cacheSizeProvider);
    final autoCache = ref.watch(autoCacheMusicProvider);
    return _SettingGroup(
      title: '本地歌曲缓存配置',
      subtitle: '缓存管理和存储设置',
      colors: colors,
      children: [
        Row(
          children: [
            Text(
              context.tr('已有歌曲缓存大小：'),
              style: TextStyle(fontSize: 13, color: colors.textSecondary),
            ),
            Text(
              cacheSize,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: colors.primary,
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.md),
        SizedBox(
          width: double.infinity,
          child: ElevatedButton(
            onPressed: () => _showClearCacheDialog(context, colors),
            style: ElevatedButton.styleFrom(
              backgroundColor: colors.surface,
              foregroundColor: colors.textPrimary,
              side: BorderSide(color: colors.divider),
              padding: const EdgeInsets.symmetric(vertical: 12),
            ),
            child: Text(context.tr('清除本地缓存')),
          ),
        ),
        _SettingDivider(colors: colors),
        _SettingRow(
          icon: Icons.cached,
          title: '自动缓存音乐',
          subtitle: '播放时自动读取/写入缓存，加速后续播放',
          trailing: Switch(
            value: autoCache,
            onChanged: (v) => _persistBool(
              context,
              autoCacheMusicProvider,
              v,
              (s) => s.setAutoCacheMusic(v),
            ),
            activeTrackColor: colors.primary.withValues(alpha: 0.3),
            activeThumbColor: colors.primary,
          ),
          colors: colors,
        ),
      ],
    );
  }

  void _showClearCacheDialog(BuildContext context, ThemeColors colors) {
    showCodaGlassDialog(
      context: context,
      builder: (ctx) => CodaAlertDialog(
        backgroundColor: Colors.transparent,
        elevation: 0,
        title: Text(
          context.tr('清除缓存'),
          style: TextStyle(color: colors.textPrimary),
        ),
        content: Text(
          context.tr('确定要清除所有缓存吗？这将删除临时文件和播放历史。'),
          style: TextStyle(color: colors.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(
              context.tr('取消'),
              style: TextStyle(color: colors.textHint),
            ),
          ),
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              _clearCache(context);
            },
            child: Text(
              context.tr('确定'),
              style: TextStyle(color: colors.primary),
            ),
          ),
        ],
      ),
    );
  }

  void _clearCache(BuildContext context) async {
    try {
      final container = ProviderScope.containerOf(context);
      final svc = await container.read(settingsServiceProvider.future);
      await svc.clearCache();
      container.read(cacheSizeProvider.notifier).state = '0 MB';
    } catch (_) {}
  }

  Widget _buildFilenameGroup(
    BuildContext context,
    WidgetRef ref,
    ThemeColors colors,
  ) {
    final filenameTemplate = ref.watch(filenameTemplateProvider);
    final preview = filenameTemplate
        .replaceAll('%t', '半岛铁盒')
        .replaceAll('%s', '周杰伦')
        .replaceAll('%a', '八度空间')
        .replaceAll('%u', 'tx')
        .replaceAll('%q', 'master')
        .replaceAll('%d', '2026-01-01');
    return _SettingGroup(
      title: '下载文件名格式设置',
      subtitle: '选择下载歌曲时要保存的文件名格式',
      colors: colors,
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 8,
          children: [
            _buildTemplateTag(colors, '%t', context.tr('歌曲名称')),
            _buildTemplateTag(colors, '%s', context.tr('歌手')),
            _buildTemplateTag(colors, '%a', context.tr('专辑')),
            _buildTemplateTag(colors, '%u', context.tr('平台')),
            _buildTemplateTag(colors, '%q', context.tr('音质')),
            _buildTemplateTag(colors, '%d', context.tr('日期')),
          ],
        ),
        const SizedBox(height: AppSpacing.md),
        TextField(
          controller: TextEditingController(text: filenameTemplate),
          onChanged: (v) {
            final container = ProviderScope.containerOf(context);
            container.read(filenameTemplateProvider.notifier).state = v.isEmpty
                ? '%t - %s'
                : v;
            unawaited(
              _doPersist(
                container,
                (s) => s.setFilenameTemplate(v.isEmpty ? '%t - %s' : v),
              ),
            );
          },
          style: TextStyle(fontSize: 14, color: colors.textPrimary),
          decoration: InputDecoration(
            hintText: context.tr('文件名格式'),
            hintStyle: TextStyle(color: colors.textHint),
            filled: true,
            fillColor: colors.background,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: BorderSide(color: colors.divider),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: BorderSide(color: colors.divider),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: BorderSide(color: colors.primary),
            ),
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 12,
              vertical: 10,
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.sm),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: colors.background,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: colors.divider.withValues(alpha: 0.3)),
          ),
          child: Row(
            children: [
              Text(
                context.tr('预览：'),
                style: TextStyle(fontSize: 13, color: colors.textSecondary),
              ),
              Expanded(
                child: Text(
                  preview,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: colors.textPrimary,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildTemplateTag(ThemeColors colors, String tag, String label) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: colors.primary.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: colors.primary.withValues(alpha: 0.3)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            tag,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: colors.primary,
            ),
          ),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(fontSize: 11, color: colors.textSecondary),
          ),
        ],
      ),
    );
  }

  Widget _buildTagWriteGroup(
    BuildContext context,
    WidgetRef ref,
    ThemeColors colors,
  ) {
    final basicInfo = ref.watch(tagWriteBasicInfoProvider);
    final cover = ref.watch(tagWriteCoverProvider);
    final lyrics = ref.watch(tagWriteLyricsProvider);
    final downloadLyrics = ref.watch(tagWriteDownloadLyricsProvider);
    final lyricFormat = ref.watch(tagWriteLyricFormatProvider);
    final enabledList = <String>[
      if (basicInfo) '基础信息',
      if (cover) '封面',
      if (lyrics) '歌词',
      if (downloadLyrics) '单独下载歌词',
    ];
    final statusText = enabledList.isNotEmpty
        ? enabledList.join('、')
        : '未选择任何选项';
    return _SettingGroup(
      title: '下载标签写入设置',
      subtitle: '选择下载歌曲时要写入的标签信息',
      colors: colors,
      children: [
        _buildTagCheckbox(
          context,
          ref,
          colors,
          Icons.info_outline,
          '基础信息',
          '包括歌曲标题、艺术家、专辑名称等基本信息',
          tagWriteBasicInfoProvider,
          (s, v) => s.setTagWriteBasicInfo(v),
        ),
        _SettingDivider(colors: colors),
        _buildTagCheckbox(
          context,
          ref,
          colors,
          Icons.image,
          '封面',
          '将专辑封面嵌入到音频文件中',
          tagWriteCoverProvider,
          (s, v) => s.setTagWriteCover(v),
        ),
        _SettingDivider(colors: colors),
        _buildTagCheckbox(
          context,
          ref,
          colors,
          Icons.lyrics,
          '歌词信息',
          '将歌词信息写入音频文件的元信息中',
          tagWriteLyricsProvider,
          (s, v) => s.setTagWriteLyrics(v),
        ),
        _SettingDivider(colors: colors),
        _buildTagCheckbox(
          context,
          ref,
          colors,
          Icons.download,
          '单独下载歌词文件',
          '在下载歌曲的同时，在相同目录下保存一个独立的LRC歌词文件',
          tagWriteDownloadLyricsProvider,
          (s, v) => s.setTagWriteDownloadLyrics(v),
        ),
        _SettingDivider(colors: colors),
        _SettingRow(
          icon: Icons.format_align_left,
          title: '歌词格式',
          subtitle: '选择写入或下载的歌词格式',
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _buildLyricFormatChip(
                context,
                colors,
                '标准LRC',
                'lrc',
                lyricFormat,
              ),
              const SizedBox(width: 8),
              _buildLyricFormatChip(
                context,
                colors,
                '逐字歌词',
                'word-by-word',
                lyricFormat,
              ),
            ],
          ),
          colors: colors,
        ),
        const SizedBox(height: AppSpacing.sm),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: colors.background,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: colors.divider.withValues(alpha: 0.3)),
          ),
          child: Row(
            children: [
              Text(
                context.tr('当前配置：'),
                style: TextStyle(fontSize: 13, color: colors.textSecondary),
              ),
              Expanded(
                child: Text(
                  context.tr(statusText),
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: colors.textPrimary,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildTagCheckbox(
    BuildContext context,
    WidgetRef ref,
    ThemeColors colors,
    IconData icon,
    String title,
    String desc,
    StateProvider<bool> provider,
    Future<void> Function(SettingsService, bool) saveFn,
  ) {
    final value = ref.watch(provider);
    return _SettingRow(
      icon: icon,
      title: title,
      subtitle: desc,
      trailing: Checkbox(
        value: value,
        onChanged: (v) {
          final newVal = v ?? false;
          final container = ProviderScope.containerOf(context);
          container.read(provider.notifier).state = newVal;
          unawaited(_doPersist(container, (s) => saveFn(s, newVal)));
        },
        activeColor: colors.primary,
      ),
      colors: colors,
    );
  }

  Widget _buildLyricFormatChip(
    BuildContext context,
    ThemeColors colors,
    String label,
    String value,
    String currentValue,
  ) {
    final isActive = currentValue == value;
    return GestureDetector(
      onTap: () => _persistString(
        context,
        tagWriteLyricFormatProvider,
        value,
        (s) => s.setTagWriteLyricFormat(value),
      ),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: isActive ? colors.primary : colors.background,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: isActive ? colors.primary : colors.divider),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w500,
            color: isActive ? Colors.white : colors.textSecondary,
          ),
        ),
      ),
    );
  }
}

// ==================== About ====================

class _AboutContent extends ConsumerStatefulWidget {
  const _AboutContent();

  @override
  ConsumerState<_AboutContent> createState() => _AboutContentState();
}

class _AboutContentState extends ConsumerState<_AboutContent> {
  bool _checkingUpdate = false;

  @override
  Widget build(BuildContext context) {
    final colors = ref.watch(themeColorsProvider);
    final versionAsync = ref.watch(appVersionProvider);
    final autoUpdate = ref.watch(autoUpdateProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildAppHeader(context, ref, colors, versionAsync),
        _buildVersionGroup(context, ref, colors, versionAsync, autoUpdate),
        _buildTechStackGroup(colors),
        _buildLegalGroup(colors),
        _buildContactGroup(context, colors),
      ],
    );
  }

  /// 手动检查更新：拉取 GitHub 最新 release，有新版弹窗提示，否则提示已最新。
  Future<void> _checkForUpdate(BuildContext context) async {
    if (_checkingUpdate) return;
    setState(() => _checkingUpdate = true);
    final service = ref.read(updateServiceProvider);
    final info = await service.fetchLatestRelease();
    if (!context.mounted) return;
    setState(() => _checkingUpdate = false);
    final colors = ref.read(themeColorsProvider);

    if (info == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(context.tr('检查更新失败，请稍后重试')),
          backgroundColor: colors.error,
        ),
      );
      return;
    }
    final currentVersion = await ref.read(appVersionProvider.future);
    if (!context.mounted) return;
    if (!UpdateService.isNewerVersion(info.version, currentVersion)) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(context.tr('已是最新版本')),
          backgroundColor: colors.primary,
        ),
      );
      return;
    }
    await showUpdateDialog(context, info);
  }

  Widget _buildAppHeader(
    BuildContext context,
    WidgetRef ref,
    ThemeColors colors,
    AsyncValue<String> versionAsync,
  ) {
    return _SettingGroup(
      title: '应用信息',
      colors: colors,
      children: [
        Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(16),
              child: Image.asset(
                'assets/images/LumenLogo.png',
                width: 64,
                height: 64,
                fit: BoxFit.cover,
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        'Lumen',
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w700,
                          color: colors.textPrimary,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: colors.primary.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: colors.primary.withValues(alpha: 0.3),
                          ),
                        ),
                        child: versionAsync.when(
                          data: (v) => Text(
                            'v$v',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: colors.primary,
                            ),
                          ),
                          loading: () => Text(
                            '...',
                            style: TextStyle(
                              fontSize: 11,
                              color: colors.textHint,
                            ),
                          ),
                          error: (e, st) => Text(
                            'v${AppConstants.appVersion}',
                            style: TextStyle(
                              fontSize: 11,
                              color: colors.textHint,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    context.tr('开源免费音乐播放器'),
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: colors.primary,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    context.tr(
                      'Lumen 是一款音乐播放器，支持 iOS 与 Android，'
                      '内置可镜像的源规则、「听歌识曲」与「一起听」局域网房间。',
                    ),
                    style: TextStyle(
                      fontSize: 13,
                      color: colors.textSecondary,
                      height: 1.5,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildVersionGroup(
    BuildContext context,
    WidgetRef ref,
    ThemeColors colors,
    AsyncValue<String> versionAsync,
    bool autoUpdate,
  ) {
    return _SettingGroup(
      title: '版本信息',
      subtitle: '应用版本和更新设置',
      colors: colors,
      children: [
        _SettingRow(
          icon: Icons.info_outline,
          title: '应用版本',
          subtitle: '当前安装的版本',
          trailing: versionAsync.when(
            data: (v) => Text(
              'v$v',
              style: TextStyle(fontSize: 13, color: colors.textHint),
            ),
            loading: () => const SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            error: (e, st) => Text(
              'v${AppConstants.appVersion}',
              style: TextStyle(fontSize: 13, color: colors.textHint),
            ),
          ),
          colors: colors,
        ),
        _SettingDivider(colors: colors),
        _SettingRow(
          icon: Icons.update,
          title: '启动时检查更新',
          subtitle: '应用启动时自动检查新版本',
          trailing: Switch(
            value: autoUpdate,
            onChanged: (v) => _persistBool(
              context,
              autoUpdateProvider,
              v,
              (s) => s.setAutoUpdate(v),
            ),
            activeTrackColor: colors.primary.withValues(alpha: 0.3),
            activeThumbColor: colors.primary,
          ),
          colors: colors,
        ),
        _SettingDivider(colors: colors),
        _SettingRow(
          icon: Icons.refresh,
          title: '检查更新',
          subtitle: '手动检查是否有新版本',
          trailing: _checkingUpdate
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Icon(Icons.chevron_right, size: 18, color: colors.textHint),
          colors: colors,
          onTap: _checkingUpdate ? null : () => _checkForUpdate(context),
        ),
      ],
    );
  }

  Widget _buildTechStackGroup(ThemeColors colors) {
    final techItems = [
      ('Flutter', '跨平台UI框架'),
      ('Dart', '高效编程语言'),
      ('Riverpod', '状态管理工具'),
      ('Just Audio', '音频播放引擎'),
      ('Isar', '本地数据库'),
      ('Go Router', '路由导航框架'),
    ];
    return _SettingGroup(
      title: '技术栈',
      subtitle: 'Lumen 基于这些技术构建',
      colors: colors,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: techItems.map((item) {
            return Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: colors.background,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: colors.divider.withValues(alpha: 0.5),
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    item.$1,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: colors.textPrimary,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    context.tr(item.$2),
                    style: TextStyle(fontSize: 12, color: colors.textSecondary),
                  ),
                ],
              ),
            );
          }).toList(),
        ),
      ],
    );
  }

  Widget _buildLegalGroup(ThemeColors colors) {
    return _SettingGroup(
      title: '关于 Lumen',
      subtitle: '项目说明',
      colors: colors,
      children: [
        _buildLegalItem(
          colors,
          '开源项目',
          'Lumen 是独立开发的音乐播放器；同时参考了 Kazumi 的规则镜像机制与「一起听」实现思路。',
        ),
        const SizedBox(height: 12),
        _buildLegalItem(
          colors,
          '源规则',
          '榜单、搜索与音频元数据来自「音乐源规则」仓库及第三方公开接口，音频源 / 搜索源 / 歌词源 / 推荐榜单源 / 歌手页源可分别添加、更新与删除，并支持添加自定义源。',
        ),
        const SizedBox(height: 12),
        _buildLegalItem(
          colors,
          '无损音源',
          '音频源规则支持 flac 无损直链采样；播放页音质胶囊会在可用档位间切换，未命中无损源时按原顺序回退到标准音质。',
        ),
        const SizedBox(height: 12),
        _buildLegalItem(
          colors,
          '一起听',
          '「一起听」支持浏览器房间链接（自建中继）与局域网直连（同一 Wi-Fi 或 UU 联机房），项目本身不托管房间数据。「听歌识曲」将录音片段交给你配置的识别服务处理。',
        ),
      ],
    );
  }

  Widget _buildLegalItem(ThemeColors colors, String title, String content) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colors.background,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: colors.divider.withValues(alpha: 0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            context.tr(title),
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: colors.textPrimary,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            context.tr(content),
            style: TextStyle(
              fontSize: 12,
              color: colors.textSecondary,
              height: 1.5,
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _openUrl(BuildContext context, String url) async {
    final uri = Uri.parse(url);
    final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!ok && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(context.tr('无法打开链接: $url')),
          backgroundColor: Colors.red,
        ),
      );
    }
  }

  Widget _buildContactGroup(BuildContext context, ThemeColors colors) {
    return _SettingGroup(
      title: '项目链接',
      subtitle: '问题反馈与源代码',
      colors: colors,
      children: [
        _SettingRow(
          icon: Icons.forum,
          title: '问题反馈',
          subtitle: '提交 Bug 或功能建议',
          trailing: Icon(Icons.open_in_new, size: 18, color: colors.textHint),
          colors: colors,
          onTap: () =>
              _openUrl(context, 'https://github.com/XiaoC-pro/lumen/issues'),
        ),
        _SettingDivider(colors: colors),
        _SettingRow(
          icon: Icons.language,
          title: '项目主页',
          subtitle: 'release 版本与更新说明',
          trailing: Icon(Icons.open_in_new, size: 18, color: colors.textHint),
          colors: colors,
          onTap: () =>
              _openUrl(context, 'https://github.com/XiaoC-pro/lumen/releases'),
        ),
        _SettingDivider(colors: colors),
        _SettingRow(
          icon: Icons.code,
          title: '开源仓库',
          subtitle: '查看源代码',
          trailing: Icon(Icons.open_in_new, size: 18, color: colors.textHint),
          colors: colors,
          onTap: () => _openUrl(context, 'https://github.com/XiaoC-pro/lumen'),
        ),
      ],
    );
  }
}
