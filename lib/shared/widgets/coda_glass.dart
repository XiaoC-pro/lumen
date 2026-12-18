import 'dart:ui';
import 'package:flutter/material.dart';

/// Coda 玻璃材质（GlassSurface.swift 的 Flutter 近似实现）。
///
/// Coda 在 iOS/macOS 26+ 用原生 glassEffect，旧系统用
/// `ultraThinMaterial + 渐变叠加`；Flutter 侧统一用
/// `BackdropFilter(blur 18) + 白/黑渐变叠加` 近似 LegacyGlassSurface。
///
/// FloatingGlassSurface 阴影：black opacity(dark .22 / light .09)
/// radius 12 y 4，圆角 26 continuous。
class CodaGlassPanel extends StatelessWidget {
  final Widget child;
  final double borderRadius;
  final EdgeInsetsGeometry? padding;
  final EdgeInsetsGeometry? margin;
  final double? width;
  final double? height;

  const CodaGlassPanel({
    super.key,
    required this.child,
    this.borderRadius = 26,
    this.padding,
    this.margin,
    this.width,
    this.height,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      width: width,
      height: height,
      margin: margin,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(borderRadius),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
          child: Container(
            padding: padding,
            decoration: BoxDecoration(
              // ultraThinMaterial 近似：底色 + 高光渐变叠加（faceOpacity）
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: isDark
                    ? [
                        Colors.white.withValues(alpha: 0.10),
                        Colors.white.withValues(alpha: 0.04),
                      ]
                    : [
                        Colors.white.withValues(alpha: 0.72),
                        Colors.white.withValues(alpha: 0.55),
                      ],
              ),
            ),
            child: child,
          ),
        ),
      ),
    );
  }
}

/// FloatingGlassSurface 的阴影装饰（配合任意 child 使用）。
class CodaFloatingShadow extends StatelessWidget {
  final Widget child;
  final double borderRadius;

  const CodaFloatingShadow({
    super.key,
    required this.child,
    this.borderRadius = 26,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(borderRadius),
        boxShadow: [
          BoxShadow(
            color: isDark
                ? Colors.black.withValues(alpha: 0.22)
                : Colors.black.withValues(alpha: 0.09),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: child,
    );
  }
}

/// 玻璃底图标按钮 —— Coda「24pt 命中铁律」：必须给足整个外形命中区，
/// 而不是只有图标笔画可点。
class CodaGlassIconButton extends StatelessWidget {
  final IconData icon;
  final VoidCallback? onTap;
  final double size;
  final Color? iconColor;
  final Color? background;
  final String? tooltip;

  const CodaGlassIconButton({
    super.key,
    required this.icon,
    required this.onTap,
    this.size = 44,
    this.iconColor,
    this.background,
    this.tooltip,
  });

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final Widget button = Material(
      color: background ??
          (isDark
              ? Colors.white.withValues(alpha: 0.10)
              : Colors.white.withValues(alpha: 0.55)),
      shape: const CircleBorder(),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        // 命中铁律：InkWell 铺满整个圆形外形
        onTap: onTap,
        child: SizedBox(
          width: size,
          height: size,
          child: Icon(
            icon,
            size: size * 0.5,
            color: iconColor ?? colors.onSurface,
          ),
        ),
      ),
    );
    if (tooltip != null) {
      return Tooltip(message: tooltip!, child: button);
    }
    return button;
  }
}

/// 全局玻璃弹层入口：所有 bottom sheet 统一走这里（毛玻璃背景 +
/// 透明底），替代默认的实色 bottomSheetTheme。
///
/// 与 showModalBottomSheet 同参；强制 backgroundColor 透明并把
/// builder 的产物包进 CodaGlassPanel。注意调用方 builder 顶层
/// 不要再画实色背景。
Future<T?> showCodaGlassSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool isScrollControlled = false,
  bool isDismissible = true,
  bool enableDrag = true,
  Color? barrierColor,
  String? barrierLabel,
  bool useSafeArea = false,
  RouteSettings? routeSettings,
  AnimationController? transitionAnimationController,
  ShapeBorder? shape,
  BoxConstraints? constraints,
}) {
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: isScrollControlled,
    isDismissible: isDismissible,
    enableDrag: enableDrag,
    useSafeArea: useSafeArea,
    routeSettings: routeSettings,
    transitionAnimationController: transitionAnimationController,
    constraints: constraints,
    backgroundColor: Colors.transparent,
    // 阴影/描边都自己画，去掉默认 elevation 投影底。
    elevation: 0,
    barrierColor: barrierColor ?? Colors.black.withValues(alpha: 0.32),
    barrierLabel: barrierLabel,
    shape: shape,
    builder: (sheetContext) => CodaGlassPanel(
      borderRadius: 28,
      child: builder(sheetContext),
    ),
  );
}

/// 全局玻璃对话框入口：showDialog 的毛玻璃版本。
Future<T?> showCodaGlassDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool barrierDismissible = false,
  Color? barrierColor,
  String? barrierLabel,
  bool useSafeArea = true,
  RouteSettings? routeSettings,
  Offset? anchorPoint,
  TraversalEdgeBehavior? traversalEdgeBehavior,
}) {
  return showDialog<T>(
    context: context,
    barrierDismissible: barrierDismissible,
    barrierColor: barrierColor ?? Colors.black.withValues(alpha: 0.32),
    barrierLabel: barrierLabel,
    useSafeArea: useSafeArea,
    routeSettings: routeSettings,
    anchorPoint: anchorPoint,
    traversalEdgeBehavior: traversalEdgeBehavior,
    builder: (dialogContext) => Center(
      child: CodaFloatingShadow(
        child: CodaGlassPanel(
          borderRadius: 22,
          padding: const EdgeInsets.all(20),
          child: builder(dialogContext),
        ),
      ),
    ),
  );
}
