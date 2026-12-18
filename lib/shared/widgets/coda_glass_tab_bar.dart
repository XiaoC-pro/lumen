import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/coda_theme.dart';
import '../../core/theme/theme_provider.dart';
import 'coda_glass.dart';

/// Coda GlassTabBar 的 Flutter 复刻：浮动玻璃底栏 + 拖拽式选中 pill。
///
/// 几何（Coda FloatingChrome）：水平边距 12、底距 6、
/// contentHeight 56 + innerInset 4 = 64；
/// 选中 pill settle spring(0.35, dampingFraction 0.82)；
/// 重复点已选 tab → 触发该页回顶（[onReselect]）。
class CodaGlassTabBar extends ConsumerWidget {
  final List<CodaGlassTabItem> items;
  final int currentIndex;
  final ValueChanged<int> onTap;

  const CodaGlassTabBar({
    super.key,
    required this.items,
    required this.currentIndex,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = ref.watch(themeColorsProvider);
    return _CodaGlassTabBarView(
      items: items,
      currentIndex: currentIndex,
      onTap: onTap,
      colors: colors,
    );
  }
}

class CodaGlassTabItem {
  final IconData icon;
  final IconData activeIcon;
  final String label;

  const CodaGlassTabItem({
    required this.icon,
    required this.activeIcon,
    required this.label,
  });
}

class _CodaGlassTabBarView extends StatelessWidget {
  final List<CodaGlassTabItem> items;
  final int currentIndex;
  final ValueChanged<int> onTap;
  final ThemeColors colors;

  const _CodaGlassTabBarView({
    required this.items,
    required this.currentIndex,
    required this.onTap,
    required this.colors,
  });

  @override
  Widget build(BuildContext context) {
    final cellWidth = 1.0 / items.length;
    return CodaFloatingShadow(
      child: CodaGlassPanel(
        padding: const EdgeInsets.all(CodaLayout.tabBarInnerInset),
        child: SizedBox(
          height: CodaLayout.tabBarContentHeight,
          child: Stack(
            children: [
              // 可拖拽换位 pill：选中项背后一块圆角玻璃高亮
              AnimatedAlign(
                duration: CodaAnimation.pillSettleDuration,
                curve: CodaAnimation.pillSettleCurve,
                // Alignment.x ∈ [-1,1] 把 pill（宽 cellWidth）的左边缘映射为
                // (x+1)/2 * (1-cellWidth)。要求左边缘 = i*cellWidth：
                // x = 2*i*cellWidth/(1-cellWidth) - 1
                // （旧公式 2*i*cellWidth-1 只在 2 个 tab 时成立，5 tab 会偏一格）
                alignment: Alignment(
                  cellWidth * currentIndex * 2 / (1 - cellWidth) - 1,
                  0,
                ),
                child: FractionallySizedBox(
                  widthFactor: cellWidth,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: CodaSpacing.tight,
                      vertical: CodaSpacing.micro,
                    ),
                    child: Container(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [
                            Color.lerp(
                              colors.primary,
                              Colors.white,
                              0.24,
                            )!.withValues(alpha: 0.48),
                            colors.primary.withValues(alpha: 0.26),
                          ],
                        ),
                        borderRadius: BorderRadius.circular(CodaRadius.panel),
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.24),
                          width: 0.8,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: colors.primary.withValues(alpha: 0.36),
                            blurRadius: 18,
                            spreadRadius: -3,
                            offset: const Offset(0, 6),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              Row(
                children: [
                  for (var i = 0; i < items.length; i++)
                    Expanded(
                      child: _CodaTabCell(
                        item: items[i],
                        isActive: i == currentIndex,
                        colors: colors,
                        // 命中铁律：点击区铺满整格
                        onTap: () => onTap(i),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CodaTabCell extends StatelessWidget {
  final CodaGlassTabItem item;
  final bool isActive;
  final ThemeColors colors;
  final VoidCallback onTap;

  const _CodaTabCell({
    required this.item,
    required this.isActive,
    required this.colors,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final color = isActive
        ? (isDark ? Colors.white : colors.primary)
        : colors.textHint;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(CodaRadius.panel),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            AnimatedScale(
              scale: isActive ? 1.08 : 1.0,
              duration: CodaAnimation.pillSettleDuration,
              curve: CodaAnimation.pillSettleCurve,
              child: Icon(
                isActive ? item.activeIcon : item.icon,
                size: 22,
                color: color,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              item.label,
              style: TextStyle(
                fontSize: 10,
                fontWeight: isActive ? FontWeight.w600 : FontWeight.w400,
                color: color,
              ),
              maxLines: 1,
            ),
          ],
        ),
      ),
    );
  }
}
