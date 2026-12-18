import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/constants/app_routes.dart';
import '../../core/l10n/l10n.dart';
import '../../core/theme/coda_theme.dart';
import '../../core/theme/theme_provider.dart';
import '../../core/utils/responsive_layout.dart';
import '../../features/player/presentation/mini_player.dart';
import '../../features/player/application/playback_controller.dart';
import '../../features/player/application/lyric_controller.dart';
import '../../features/player/domain/services/cover_color_extractor.dart';
import '../../features/download/application/download_providers.dart';
import '../../features/plugin/presentation/plugin_ui_bridge.dart';
import '../../features/settings/application/update_providers.dart';
import '../../features/settings/presentation/update_dialog.dart';
import '../../shared/widgets/coda_glass.dart';
import '../../shared/widgets/coda_glass_tab_bar.dart';

/// Navigation item configuration for sidebar/bottom nav.
class _NavItem {
  final IconData icon;
  final IconData activeIcon;
  final String label;
  final String route;

  const _NavItem({
    required this.icon,
    required this.activeIcon,
    required this.label,
    required this.route,
  });
}

const _navItems = [
  _NavItem(
    icon: Icons.explore_outlined,
    activeIcon: Icons.explore,
    label: '发现',
    route: '/discover',
  ),
  _NavItem(
    icon: Icons.library_music_outlined,
    activeIcon: Icons.library_music,
    label: '歌单',
    route: '/library',
  ),
  _NavItem(
    icon: Icons.folder_outlined,
    activeIcon: Icons.folder,
    label: '本地',
    route: '/local',
  ),
  _NavItem(
    icon: Icons.download_outlined,
    activeIcon: Icons.download,
    label: '下载',
    route: '/download',
  ),
  _NavItem(
    icon: Icons.settings_outlined,
    activeIcon: Icons.settings,
    label: '设置',
    route: '/settings',
  ),
];

class AppShell extends ConsumerStatefulWidget {
  const AppShell({super.key, required this.navigationShell});

  final StatefulNavigationShell navigationShell;

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ref.read(playbackControllerProvider.notifier).onMessage =
          _showPlaybackMessage;
    });
    // 启动时自动检查更新（需开启「启动时检查更新」开关）
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final info = await runStartupUpdateCheck(ref);
      if (info != null && mounted) {
        await showUpdateDialog(context, info);
      }
    });
  }

  void _showPlaybackMessage(String message, {Color? backgroundColor}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: backgroundColor ?? Colors.grey[800],
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 2),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<DownloadNotification?>(downloadNotificationProvider, (
      prev,
      next,
    ) {
      if (next != null && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(next.message),
            backgroundColor: next.backgroundColor ?? Colors.grey[800],
            behavior: SnackBarBehavior.floating,
            duration: const Duration(seconds: 2),
          ),
        );
      }
    });
    final colors = ref.watch(themeColorsProvider);
    // 预热封面主色调：歌曲切换时就在后台 isolate 计算并缓存，
    // 用户再打开全屏播放页/歌词页时颜色已就绪，冷启动不出现
    // 「先默认色再换主题色」的跳变。
    ref.watch(currentCoverColorProvider);

    // 预热歌词控制器（ CeruMusic 的「起播即加载歌词」）：
    // lyricControllerProvider 是懒创建的，若等到用户打开歌词页才创建，
    // 首次播放的歌词请求会被推迟整个导航阶段，表现为「打开歌词页才开始加载」。
    // 这里在 AppShell 常驻期间 watch 它的 notifier（notifier 实例恒定，不随
    // state 变化触发重建），使其内部的切歌监听从启动起就生效：setQueue 一
    // 设置 currentSong，歌词即与音频 URL / 封面并行开始加载。
    ref.watch(lyricControllerProvider.notifier);
    final isSettingsPage = widget.navigationShell.currentIndex == 4;
    final showSidebar = ResponsiveLayout.shouldShowSidebar(context);

    if (showSidebar) {
      return _buildTabletLayout(colors, isSettingsPage);
    }
    return _buildPhoneLayout(colors, isSettingsPage);
  }

  /// 内容页底部 clearance（Coda FloatingChrome）：
  /// 仅底栏 70；底栏+迷你条 130。两者均指实际占用的外部间距，
  /// 不包含系统安全区，也不附加额外空白。
  Widget _withBottomClearance({
    required BuildContext context,
    required Widget child,
    required double clearance,
  }) {
    final mq = MediaQuery.of(context);
    return MediaQuery(
      data: mq.copyWith(padding: mq.padding.copyWith(bottom: clearance)),
      child: RepaintBoundary(child: child),
    );
  }

  /// Phone layout: Coda 浮动玻璃 chrome（玻璃底栏 + 悬浮迷你条）。
  Widget _buildPhoneLayout(ThemeColors colors, bool isSettingsPage) {
    final isLandscape = ResponsiveLayout.isLandscape(context);
    final bottomInset = MediaQuery.viewPaddingOf(context).bottom;
    final audioReady = ref.watch(audioServiceReadyProvider);
    final hasSong =
        audioReady &&
        ref.watch(
          playbackControllerProvider.select((s) => s.currentSong != null),
        );

    if (isLandscape) {
      return _buildPhoneLandscapeLayout(colors, isSettingsPage);
    }

    final showMiniPlayer = hasSong && !isSettingsPage;
    // 清障严格等于此页真正渲染的 chrome 盒高：迷你条可见 130，否则 70。
    final clearance =
        (showMiniPlayer
            ? CodaLayout.fullChromeClearance
            : CodaLayout.tabBarClearance) +
        bottomInset;
    final tabBottom = CodaLayout.chromeBottomMargin + bottomInset;

    return Scaffold(
      backgroundColor: Colors.transparent,
      extendBody: true,
      body: Stack(
        children: [
          _withBottomClearance(
            context: context,
            clearance: clearance,
            child: widget.navigationShell,
          ),
          // 听歌识曲悬浮入口：挂在迷你播放条上方右侧，全页面可见
          if (!isSettingsPage)
            Positioned(
              right: 14,
              bottom: clearance + 6,
              child: RepaintBoundary(
                child: CodaGlassIconButton(
                  icon: Icons.mic,
                  onTap: () => context.push(AppRoutes.recognize),
                  tooltip: context.tr('听歌识曲'),
                ),
              ),
            ),
          if (showMiniPlayer)
            Positioned(
              left: CodaLayout.chromeHorizontalMargin,
              right: CodaLayout.chromeHorizontalMargin,
              bottom:
                  tabBottom +
                  CodaLayout.tabBarHeight +
                  CodaLayout.chromeBarSpacing,
              child: RepaintBoundary(child: const MiniPlayer()),
            ),
          Positioned(
            left: CodaLayout.chromeHorizontalMargin,
            right: CodaLayout.chromeHorizontalMargin,
            bottom: tabBottom,
            child: RepaintBoundary(
              child: CodaGlassTabBar(
                items: [
                  for (final item in _navItems)
                    CodaGlassTabItem(
                      icon: item.icon,
                      activeIcon: item.activeIcon,
                      label: context.tr(item.label),
                    ),
                ],
                currentIndex: widget.navigationShell.currentIndex,
                onTap: (index) => widget.navigationShell.goBranch(
                  index,
                  // Coda：重复点已选 tab → 触发该页回顶（回到分支根）
                  initialLocation: index == widget.navigationShell.currentIndex,
                ),
              ),
            ),
          ),
          const PluginUiBridge(),
        ],
      ),
    );
  }

  /// 手机横屏：Coda LandscapeChromeBar 取代底部栏 ——
  /// 高 52、底距 12、左快捷胶囊 + 中央迷你播放条（58%）+ 右快捷胶囊。
  Widget _buildPhoneLandscapeLayout(ThemeColors colors, bool isSettingsPage) {
    final bottomInset = MediaQuery.viewPaddingOf(context).bottom;
    final audioReady = ref.watch(audioServiceReadyProvider);
    final hasSong =
        audioReady &&
        ref.watch(
          playbackControllerProvider.select((s) => s.currentSong != null),
        );

    return Scaffold(
      backgroundColor: Colors.transparent,
      extendBody: true,
      body: Stack(
        children: [
          _withBottomClearance(
            context: context,
            clearance: CodaLayout.landscapeBarClearance + bottomInset,
            child: widget.navigationShell,
          ),
          if (hasSong && !isSettingsPage)
            Positioned(
              left: 0,
              right: 0,
              bottom:
                  bottomInset +
                  CodaLayout.landscapeBarBottomMargin +
                  CodaLayout.landscapeBarHeight,
              child: RepaintBoundary(child: const MiniPlayer()),
            ),
          Positioned(
            left: 0,
            right: 0,
            bottom: bottomInset + CodaLayout.landscapeBarBottomMargin,
            child: _LandscapeChromeBar(
              colors: colors,
              currentIndex: widget.navigationShell.currentIndex,
              hasSong: hasSong,
              onGoBranch: (index) => widget.navigationShell.goBranch(
                index,
                initialLocation: index == widget.navigationShell.currentIndex,
              ),
            ),
          ),
          const PluginUiBridge(),
        ],
      ),
    );
  }

  /// Tablet layout: Coda 侧栏（宽 332）+ 内容区。
  Widget _buildTabletLayout(ThemeColors colors, bool isSettingsPage) {
    final currentIndex = widget.navigationShell.currentIndex;
    final isLandscape = ResponsiveLayout.isLandscape(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final audioReady = ref.watch(audioServiceReadyProvider);
    final hasSong =
        audioReady &&
        ref.watch(
          playbackControllerProvider.select((s) => s.currentSong != null),
        );
    final bottomInset = MediaQuery.viewPaddingOf(context).bottom;
    final showMiniPlayer = hasSong && !isSettingsPage;
    final clearance =
        (showMiniPlayer
            ? CodaLayout.fullChromeClearance
            : CodaLayout.tabBarClearance) +
        bottomInset;

    return Scaffold(
      backgroundColor: Colors.transparent,
      extendBody: true,
      body: Row(
        children: [
          // ── Sidebar（Coda SidebarView：outerInset 8 / hitSize 44 / 分组）──
          Container(
            width: isLandscape ? CodaLayout.sidebarWidth : 72,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: isDark
                    ? [
                        Colors.white.withValues(alpha: 0.10),
                        colors.primary.withValues(alpha: 0.06),
                      ]
                    : [
                        Colors.white.withValues(alpha: 0.70),
                        colors.primary.withValues(alpha: 0.06),
                      ],
              ),
              border: Border(
                right: BorderSide(
                  color: Colors.white.withValues(alpha: isDark ? 0.12 : 0.7),
                  width: 1,
                ),
              ),
            ),
            child: SafeArea(
              child: Column(
                children: [
                  // Logo / App title
                  if (isLandscape)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
                      child: Row(
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(8),
                            child: Image.asset(
                              'assets/images/MintMusicLogo.png',
                              width: 32,
                              height: 32,
                              fit: BoxFit.cover,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Text(
                            'Lumen',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.bold,
                              color: colors.textPrimary,
                            ),
                          ),
                        ],
                      ),
                    )
                  else
                    Padding(
                      padding: const EdgeInsets.only(top: 12, bottom: 24),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: Image.asset(
                          'assets/images/MintMusicLogo.png',
                          width: 36,
                          height: 36,
                          fit: BoxFit.cover,
                        ),
                      ),
                    ),

                  // Navigation items（音乐组）
                  Expanded(
                    child: ListView.builder(
                      padding: EdgeInsets.symmetric(
                        horizontal: isLandscape ? 8 : 6,
                        vertical: 4,
                      ),
                      itemCount: _navItems.length,
                      itemBuilder: (context, index) {
                        final item = _navItems[index];
                        final isActive = index == currentIndex;
                        return _SidebarNavItem(
                          item: item,
                          isActive: isActive,
                          isExpanded: isLandscape,
                          colors: colors,
                          onTap: () => widget.navigationShell.goBranch(
                            index,
                            initialLocation: isActive,
                          ),
                        );
                      },
                    ),
                  ),
                  // 听歌识曲入口（非分支路由，直接 push）
                  _SidebarNavItem(
                    item: const _NavItem(
                      icon: Icons.mic_none,
                      activeIcon: Icons.mic,
                      label: '识曲',
                      route: AppRoutes.recognize,
                    ),
                    isActive: false,
                    isExpanded: isLandscape,
                    colors: colors,
                    onTap: () => context.push(AppRoutes.recognize),
                  ),
                ],
              ),
            ),
          ),

          // ── Content area ─────────────────────────────────────────
          Expanded(
            child: Stack(
              children: [
                _withBottomClearance(
                  context: context,
                  clearance: clearance,
                  child: widget.navigationShell,
                ),
                if (showMiniPlayer)
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom:
                        bottomInset +
                        CodaLayout.chromeBottomMargin +
                        CodaLayout.tabBarHeight +
                        CodaLayout.chromeBarSpacing,
                    child: RepaintBoundary(child: const MiniPlayer()),
                  ),
                const PluginUiBridge(),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 手机横屏快捷条：左快捷胶囊 + 中央迷你播放条占位 + 右快捷胶囊。
///
/// 快捷项宽 clamp 46–68（Coda LandscapeChromeBar）。
class _LandscapeChromeBar extends StatelessWidget {
  final ThemeColors colors;
  final int currentIndex;
  final bool hasSong;
  final ValueChanged<int> onGoBranch;

  const _LandscapeChromeBar({
    required this.colors,
    required this.currentIndex,
    required this.hasSong,
    required this.onGoBranch,
  });

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final sideInset = mq.padding.left > 24
        ? CodaLayout.landscapeBarSideInsetNotch
        : CodaLayout.landscapeBarSideInset;

    return Padding(
      padding: EdgeInsets.symmetric(horizontal: sideInset),
      child: SizedBox(
        height: CodaLayout.landscapeBarHeight,
        child: Row(
          children: [
            _shortcut(context, 0, Icons.explore, '发现'),
            const SizedBox(width: CodaLayout.landscapeBarSpacing),
            _shortcut(context, 1, Icons.library_music, '歌单'),
            const Spacer(),
            _shortcut(context, 2, Icons.folder, '本地'),
            const SizedBox(width: CodaLayout.landscapeBarSpacing),
            _shortcut(context, 3, Icons.download, '下载'),
            const SizedBox(width: CodaLayout.landscapeBarSpacing),
            _shortcut(context, 4, Icons.settings, '设置'),
          ],
        ),
      ),
    );
  }

  Widget _shortcut(
    BuildContext context,
    int index,
    IconData icon,
    String label,
  ) {
    final isActive = index == currentIndex;
    final color = isActive ? colors.primary : colors.textSecondary;
    return _LandscapeShortcut(
      icon: icon,
      label: label,
      color: color,
      active: isActive,
      colors: colors,
      onTap: () => onGoBranch(index),
    );
  }
}

class _LandscapeShortcut extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;
  final bool active;
  final ThemeColors colors;
  final VoidCallback onTap;

  const _LandscapeShortcut({
    required this.icon,
    required this.label,
    required this.color,
    required this.active,
    required this.colors,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: active
          ? colors.primary.withValues(alpha: 0.14)
          : (Theme.of(context).brightness == Brightness.dark
                ? Colors.white.withValues(alpha: 0.10)
                : Colors.white.withValues(alpha: 0.55)),
      borderRadius: BorderRadius.circular(CodaRadius.panel),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        // 命中铁律：命中区铺满整个胶囊外形
        onTap: onTap,
        child: Container(
          height: CodaLayout.landscapeBarHeight,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 20, color: color),
              const SizedBox(width: 4),
              Text(
                label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: active ? FontWeight.w600 : FontWeight.w400,
                  color: color,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Sidebar navigation item widget（Coda：hitSize 44、hover/按压高亮 r8）。
class _SidebarNavItem extends StatelessWidget {
  final _NavItem item;
  final bool isActive;
  final bool isExpanded;
  final ThemeColors colors;
  final VoidCallback onTap;

  const _SidebarNavItem({
    required this.item,
    required this.isActive,
    required this.isExpanded,
    required this.colors,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      child: Material(
        color: isActive
            ? colors.primary.withValues(alpha: 0.12)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(CodaRadius.standard),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Container(
            constraints: const BoxConstraints(minHeight: 44),
            padding: EdgeInsets.symmetric(
              horizontal: isExpanded ? 16 : 0,
              vertical: 12,
            ),
            child: Row(
              mainAxisAlignment: isExpanded
                  ? MainAxisAlignment.start
                  : MainAxisAlignment.center,
              children: [
                Icon(
                  isActive ? item.activeIcon : item.icon,
                  size: 22,
                  color: isActive ? colors.primary : colors.textSecondary,
                ),
                if (isExpanded) ...[
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      context.tr(item.label),
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: isActive
                            ? FontWeight.w600
                            : FontWeight.w400,
                        color: isActive ? colors.primary : colors.textSecondary,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
