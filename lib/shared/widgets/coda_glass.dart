import 'dart:ui';
import 'package:flutter/material.dart';

/// Lumen 液态玻璃背景：深空渐变 + 低饱和极光团。
///
/// 玻璃需要「有东西可折射」才会通透。主页面使用透明 Scaffold，由这层
/// 全屏氛围底图提供色彩；面板再做高斯模糊、染色与镜面高光，得到分层
/// 的液态玻璃，而不是单色半透明方块。
class CodaAuroraBackground extends StatelessWidget {
  final Widget? child;

  const CodaAuroraBackground({super.key, this.child});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final primary = theme.colorScheme.primary;
    return ColoredBox(
      color: isDark ? const Color(0xFF06070F) : const Color(0xFFF8F7FF),
      child: Stack(
        fit: StackFit.expand,
        children: [
          // 渐变底：主色轻轻渗入深空，避免大面积死黑或纯白。
          RepaintBoundary(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: isDark
                      ? [
                          Color.lerp(const Color(0xFF070812), primary, 0.12)!,
                          const Color(0xFF0A0D1E),
                          Color.lerp(const Color(0xFF160C26), primary, 0.08)!,
                          const Color(0xFF060812),
                        ]
                      : const [
                          Color(0xFFF9F7FF),
                          Color(0xFFECF5FF),
                          Color(0xFFFFF2F0),
                          Color(0xFFF4F1FF),
                        ],
                  stops: const [0.0, 0.38, 0.74, 1.0],
                ),
              ),
            ),
          ),
          // 四团大半径极光：两团品牌色 + 青蓝 + 紫罗兰，交错铺开。
          Positioned(
            top: -170,
            right: -130,
            child: _AuroraOrb(
              color: primary,
              opacity: isDark ? 0.56 : 0.26,
              size: 500,
            ),
          ),
          Positioned(
            top: 210,
            left: -210,
            child: _AuroraOrb(
              color: const Color(0xFF22D3EE),
              opacity: isDark ? 0.26 : 0.21,
              size: 470,
            ),
          ),
          Positioned(
            bottom: -190,
            right: -110,
            child: _AuroraOrb(
              color: const Color(0xFFA855F7),
              opacity: isDark ? 0.36 : 0.20,
              size: 500,
            ),
          ),
          Positioned(
            bottom: 30,
            left: -170,
            child: _AuroraOrb(
              color: const Color(0xFFFB7185),
              opacity: isDark ? 0.15 : 0.18,
              size: 390,
            ),
          ),
          // 顶部柔光：模拟光线穿过玻璃时的漫反射。
          Positioned.fill(
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Colors.white.withValues(alpha: isDark ? 0.055 : 0.42),
                      Colors.transparent,
                      (isDark ? Colors.black : Colors.white).withValues(
                        alpha: isDark ? 0.16 : 0.10,
                      ),
                    ],
                    stops: const [0.0, 0.34, 1.0],
                  ),
                ),
              ),
            ),
          ),
          if (child != null) child!,
        ],
      ),
    );
  }
}

class _AuroraOrb extends StatelessWidget {
  final Color color;
  final double opacity;
  final double size;

  const _AuroraOrb({
    required this.color,
    required this.opacity,
    required this.size,
  });

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: RadialGradient(
            colors: [
              color.withValues(alpha: opacity),
              color.withValues(alpha: opacity * 0.42),
              color.withValues(alpha: 0),
            ],
            stops: const [0.0, 0.48, 1.0],
          ),
        ),
      ),
    );
  }
}

/// Lumen 浮动液态玻璃面板（Coda FloatingGlassSurface 的增强实现）。
///
/// 染色 + 背景高斯模糊 + 左上镜面高光 + 亮暗渐变描边同时生效。
/// 内部提供透明 Material，InkWell 水波纹可以正常绘制。
class CodaGlassPanel extends StatelessWidget {
  final Widget child;
  final double borderRadius;
  final EdgeInsetsGeometry? padding;
  final EdgeInsetsGeometry? margin;
  final double? width;
  final double? height;
  final double blurSigma;
  final Color? tintColor;
  final bool shadow;

  const CodaGlassPanel({
    super.key,
    required this.child,
    this.borderRadius = 26,
    this.padding,
    this.margin,
    this.width,
    this.height,
    this.blurSigma = 28,
    this.tintColor,
    this.shadow = false,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final tint = tintColor ?? Theme.of(context).colorScheme.primary;
    final borderRadiusValue = BorderRadius.circular(borderRadius);
    final panel = ClipRRect(
      borderRadius: borderRadiusValue,
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: blurSigma, sigmaY: blurSigma),
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: isDark
                  ? [
                      Color.lerp(
                        const Color(0xFF2A3152),
                        tint,
                        0.16,
                      )!.withValues(alpha: 0.58),
                      Color.lerp(
                        const Color(0xFF0C1022),
                        tint,
                        0.08,
                      )!.withValues(alpha: 0.42),
                    ]
                  : [
                      Colors.white.withValues(alpha: 0.84),
                      Color.lerp(
                        Colors.white,
                        tint,
                        0.06,
                      )!.withValues(alpha: 0.64),
                    ],
            ),
            border: Border.all(
              color: isDark
                  ? Colors.white.withValues(alpha: 0.22)
                  : Colors.white.withValues(alpha: 0.92),
              width: 1.1,
            ),
          ),
          child: Stack(
            children: [
              // 左上镜面反光：光打湿玻璃表面的柔光带。
              Positioned(
                top: -78,
                left: -46,
                right: 24,
                child: IgnorePointer(
                  child: Container(
                    height: 118,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(120),
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          Colors.white.withValues(alpha: isDark ? 0.18 : 0.44),
                          Colors.white.withValues(alpha: 0),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              // 左上角一点品牌色折射，让玻璃随主题一起“发光”。
              Positioned(
                top: -54,
                right: -38,
                child: IgnorePointer(
                  child: Container(
                    width: 180,
                    height: 140,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(100),
                      gradient: RadialGradient(
                        colors: [
                          tint.withValues(alpha: isDark ? 0.30 : 0.18),
                          tint.withValues(alpha: 0),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              // 内描边高光：外侧 1px 亮边 + 内侧 1px 柔边，形成玻璃厚度感。
              Positioned.fill(
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(
                        (borderRadius - 0.6).clamp(0, borderRadius).toDouble(),
                      ),
                      border: Border.all(
                        color: Colors.white.withValues(
                          alpha: isDark ? 0.07 : 0.42,
                        ),
                        width: 0.8,
                      ),
                    ),
                  ),
                ),
              ),
              Material(
                type: MaterialType.transparency,
                child: Padding(
                  padding: padding ?? EdgeInsets.zero,
                  child: child,
                ),
              ),
            ],
          ),
        ),
      ),
    );
    return Container(
      width: width,
      height: height,
      margin: margin,
      decoration: BoxDecoration(
        borderRadius: borderRadiusValue,
        boxShadow: shadow
            ? [
                BoxShadow(
                  color: isDark
                      ? Colors.black.withValues(alpha: 0.40)
                      : const Color(0xFF30385C).withValues(alpha: 0.11),
                  blurRadius: 30,
                  spreadRadius: -4,
                  offset: const Offset(0, 14),
                ),
                if (isDark)
                  BoxShadow(
                    color: tint.withValues(alpha: 0.16),
                    blurRadius: 38,
                    spreadRadius: -6,
                    offset: const Offset(0, 10),
                  ),
              ]
            : null,
      ),
      child: panel,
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
    final primary = Theme.of(context).colorScheme.primary;
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(borderRadius),
        boxShadow: [
          BoxShadow(
            color: isDark
                ? Colors.black.withValues(alpha: 0.32)
                : const Color(0xFF29345A).withValues(alpha: 0.13),
            blurRadius: 24,
            spreadRadius: -4,
            offset: const Offset(0, 10),
          ),
          if (isDark)
            BoxShadow(
              color: primary.withValues(alpha: 0.10),
              blurRadius: 32,
              spreadRadius: -8,
              offset: const Offset(0, 8),
            ),
        ],
      ),
      child: child,
    );
  }
}

/// 玻璃底图标按钮 —— Coda「24pt 命中铁律」：必须给足整个外形命中区，
/// 而不是只有图标笔画可点。圆面同样带折射模糊、边缘高光与染色。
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
    final Widget button = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.26 : 0.10),
            blurRadius: 16,
            spreadRadius: -4,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: ClipOval(
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 22, sigmaY: 22),
          child: DecoratedBox(
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: background,
              gradient: background == null
                  ? LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: isDark
                          ? [
                              Colors.white.withValues(alpha: 0.22),
                              colors.primary.withValues(alpha: 0.14),
                            ]
                          : [
                              Colors.white.withValues(alpha: 0.88),
                              colors.primary.withValues(alpha: 0.12),
                            ],
                    )
                  : null,
              border: Border.all(
                color: Colors.white.withValues(alpha: isDark ? 0.24 : 0.82),
                width: 1,
              ),
            ),
            child: Material(
              color: Colors.transparent,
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
                    size: size * 0.46,
                    color:
                        iconColor ?? (isDark ? Colors.white : colors.onSurface),
                  ),
                ),
              ),
            ),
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

/// 主操作按钮：高光渐变 + 柔和彩色投影，命中区不小于 44。
class CodaPrimaryButton extends StatelessWidget {
  final String label;
  final IconData? icon;
  final VoidCallback? onTap;
  final double height;
  final bool expand;

  const CodaPrimaryButton({
    super.key,
    required this.label,
    this.icon,
    required this.onTap,
    this.height = 46,
    this.expand = false,
  });

  @override
  Widget build(BuildContext context) {
    final primary = Theme.of(context).colorScheme.primary;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final disabled = onTap == null;
    final button = Opacity(
      opacity: disabled ? 0.42 : 1,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color.lerp(primary, Colors.white, 0.22)!, primary],
          ),
          boxShadow: [
            BoxShadow(
              color: primary.withValues(alpha: isDark ? 0.38 : 0.28),
              blurRadius: 18,
              spreadRadius: -3,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(18),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: SizedBox(
              height: height,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 18),
                child: Row(
                  mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    if (icon != null) ...[
                      Icon(icon, size: 19, color: Colors.white),
                      const SizedBox(width: 7),
                    ],
                    Flexible(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.1,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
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
    elevation: 0,
    barrierColor: barrierColor ?? Colors.black.withValues(alpha: 0.38),
    barrierLabel: barrierLabel,
    shape: shape,
    builder: (sheetContext) => Padding(
      padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
      child: CodaFloatingShadow(
        borderRadius: 28,
        child: CodaGlassPanel(
          borderRadius: 28,
          tintColor: Theme.of(sheetContext).colorScheme.primary,
          child: builder(sheetContext),
        ),
      ),
    ),
  );
}

/// 紧凑型提示内容：只负责排版标题、内容和操作按钮，不创建自己的
/// Material / Dialog 尺寸层。外层 [showCodaGlassDialog] 的玻璃会严格
/// 包住它的实际内容，而不是包住一个铺满屏幕的 AlertDialog 外壳。
///
/// API 与常用 AlertDialog 参数保持一致；背景、阴影和圆角由玻璃负责。
class CodaAlertDialog extends StatelessWidget {
  const CodaAlertDialog({
    super.key,
    this.title,
    this.titlePadding,
    this.content,
    this.contentPadding,
    this.actions,
    this.actionsPadding,
    this.actionsAlignment,
    this.actionsOverflowAlignment,
    this.actionsOverflowDirection,
    this.actionsOverflowButtonSpacing,
    this.backgroundColor,
    this.elevation,
    this.surfaceTintColor,
    this.shadowColor,
    this.shape,
    this.alignment,
    this.insetPadding,
    this.icon,
    this.iconColor,
    this.scrollable = false,
    this.semanticLabel,
    this.clipBehavior,
  });

  final Widget? title;
  final EdgeInsetsGeometry? titlePadding;
  final Widget? content;
  final EdgeInsetsGeometry? contentPadding;
  final List<Widget>? actions;
  final EdgeInsetsGeometry? actionsPadding;
  final MainAxisAlignment? actionsAlignment;
  final OverflowBarAlignment? actionsOverflowAlignment;
  final VerticalDirection? actionsOverflowDirection;
  final double? actionsOverflowButtonSpacing;
  final Color? backgroundColor;
  final double? elevation;
  final Color? surfaceTintColor;
  final Color? shadowColor;
  final ShapeBorder? shape;
  final AlignmentGeometry? alignment;
  final EdgeInsetsGeometry? insetPadding;
  final Widget? icon;
  final Color? iconColor;
  final bool scrollable;
  final String? semanticLabel;
  final Clip? clipBehavior;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final media = MediaQuery.of(context);
    final maxHeight = ((media.size.height - media.viewInsets.bottom) * 0.68)
        .clamp(200.0, 580.0)
        .toDouble();
    final titleWidget = title == null
        ? null
        : DefaultTextStyle(
            style: (theme.textTheme.headlineSmall ?? const TextStyle())
                .copyWith(
                  fontSize: 21,
                  fontWeight: FontWeight.w700,
                  color: colors.onSurface,
                ),
            child: title!,
          );
    final contentWidget = content == null
        ? null
        : DefaultTextStyle(
            style: (theme.textTheme.bodyMedium ?? const TextStyle()).copyWith(
              color: colors.onSurfaceVariant,
              height: 1.45,
            ),
            child: content!,
          );
    final actionButtons = actions ?? const <Widget>[];
    final actionRow = actionButtons.isEmpty
        ? null
        : Padding(
            padding: actionsPadding ?? const EdgeInsets.only(top: 16),
            child: OverflowBar(
              alignment: actionsAlignment ?? MainAxisAlignment.end,
              overflowAlignment:
                  actionsOverflowAlignment ?? OverflowBarAlignment.end,
              overflowDirection:
                  actionsOverflowDirection ?? VerticalDirection.down,
              spacing: actionsOverflowButtonSpacing ?? 8,
              overflowSpacing: actionsOverflowButtonSpacing ?? 8,
              children: actionButtons,
            ),
          );
    final header = <Widget>[
      if (titleWidget != null)
        Padding(
          padding: titlePadding ?? const EdgeInsets.only(bottom: 12),
          child: titleWidget,
        ),
      if (icon != null)
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: IconTheme(
            data: IconThemeData(color: iconColor, size: 24),
            child: icon!,
          ),
        ),
      if (contentWidget != null)
        Padding(
          padding: contentPadding ?? EdgeInsets.zero,
          child: contentWidget,
        ),
    ];
    if (scrollable) {
      return ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: header,
                ),
              ),
            ),
            if (actionRow != null) actionRow,
          ],
        ),
      );
    }
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ...header.take(header.length - (contentWidget == null ? 0 : 1)),
          if (contentWidget != null)
            Flexible(fit: FlexFit.loose, child: contentWidget),
          if (actionRow != null) actionRow,
        ],
      ),
    );
  }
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
    barrierColor: barrierColor ?? Colors.black.withValues(alpha: 0.40),
    barrierLabel: barrierLabel,
    useSafeArea: useSafeArea,
    routeSettings: routeSettings,
    anchorPoint: anchorPoint,
    traversalEdgeBehavior: traversalEdgeBehavior,
    builder: (dialogContext) {
      final media = MediaQuery.of(dialogContext);
      final maxDialogWidth = (media.size.width - 64)
          .clamp(260.0, 420.0)
          .toDouble();
      return Center(
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            24,
            24,
            24,
            24 + media.viewInsets.bottom,
          ),
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: maxDialogWidth),
            child: CodaFloatingShadow(
              borderRadius: 24,
              child: CodaGlassPanel(
                borderRadius: 24,
                padding: const EdgeInsets.all(20),
                child: builder(dialogContext),
              ),
            ),
          ),
        ),
      );
    },
  );
}
