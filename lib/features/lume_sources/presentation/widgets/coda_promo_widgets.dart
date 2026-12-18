import 'package:flutter/material.dart';

import '../../../../core/theme/theme_colors.dart';

/// Coda 风格组件库：渐变精选卡、听歌模式图块墙、榜单集结渐变行。
///
/// 数值对齐 Coda DesignSystem（cover 圆角 22 / panel 20 / PageSlide 曲线
/// 色板取自 Coda 首页「专属精选推荐 / 听歌模式 / 榜单集结」截图）。
abstract final class CodaGradients {
  /// 精选卡渐变色板（topLeading → bottomTrailing）。
  static const List<List<Color>> promo = [
    [Color(0xFF35D07F), Color(0xFFB7E33B)], // 绿→黄绿
    [Color(0xFF2E7BF6), Color(0xFF9B51E0)], // 蓝→紫
    [Color(0xFFFF5F6D), Color(0xFFFF9A62)], // 红→橙
    [Color(0xFF00C6A8), Color(0xFF2E9DF6)], // 青→蓝
    [Color(0xFFB06AB3), Color(0xFFFF6E9C)], // 紫→粉
    [Color(0xFFF7B733), Color(0xFFFC4A1A)], // 黄→红橙
    [Color(0xFF134E5E), Color(0xFF71B280)], // 墨绿→草绿
    [Color(0xFF614385), Color(0xFF516395)], // 深紫→蓝紫
  ];

  /// 听歌模式图块渐变色板。
  static const List<List<Color>> tiles = [
    [Color(0xFF3D8BFF), Color(0xFF2C5BE0)],
    [Color(0xFFE85DA8), Color(0xFFC42B7A)],
    [Color(0xFF00B894), Color(0xFF00997B)],
    [Color(0xFFFF7A45), Color(0xFFE85D2A)],
    [Color(0xFF9B59F6), Color(0xFF7B3FE4)],
    [Color(0xFF22C1C3), Color(0xFF0FA3A5)],
    [Color(0xFFFF5F6D), Color(0xFFE23A44)],
    [Color(0xFF34C759), Color(0xFF24A148)],
    [Color(0xFFFFB347), Color(0xFFE8963B)],
    [Color(0xFF5D9CEC), Color(0xFF4A89DC)],
    [Color(0xFFBC4CFF), Color(0xFF8E44AD)],
    [Color(0xFFFF6B9C), Color(0xFFE84393)],
  ];

  static List<Color> forPromo(int index) => promo[index % promo.length];
  static List<Color> forTile(int index) => tiles[index % tiles.length];

  /// 音源品牌色 → 渐变（榜单集结行）。按名字关键词匹配，未命中走色板轮换。
  static List<Color> forSource(String name, int fallbackIndex) {
    final n = name.toLowerCase();
    if (n.contains('网易云') || n.contains('netease') || n.contains('网易')) {
      return const [Color(0xFFFF4E45), Color(0xFFC20C0C)];
    }
    if (n.contains('qq') || n.contains('企鹅')) {
      return const [Color(0xFF31C27C), Color(0xFF1FA864)];
    }
    if (n.contains('酷狗') || n.contains('kugou')) {
      return const [Color(0xFF2EADFB), Color(0xFF1D7FE0)];
    }
    if (n.contains('酷我') || n.contains('kuwo')) {
      return const [Color(0xFFFFA53C), Color(0xFFF07C00)];
    }
    if (n.contains('咪咕') || n.contains('migu')) {
      return const [Color(0xFF3C7BFF), Color(0xFF2454C9)];
    }
    if (n.contains('汽水') || n.contains('qishui')) {
      return const [Color(0xFF00D2B8), Color(0xFF00A894)];
    }
    if (n.contains('spotify')) {
      return const [Color(0xFF1DB954), Color(0xFF14833C)];
    }
    if (n.contains('apple') || n.contains('苹果')) {
      return const [Color(0xFFFA5C7C), Color(0xFFE8274B)];
    }
    if (n.contains('b站') || n.contains('bili')) {
      return const [Color(0xFFFF7B9C), Color(0xFFFB5673)];
    }
    if (n.contains('joox')) {
      return const [Color(0xFF00D26A), Color(0xFF00A051)];
    }
    final g = forPromo(fallbackIndex);
    return g;
  }
}

/// Coda 分区标题：左侧 accent 竖条 + 粗体标题（对应截图「听歌模式」样式）。
class CodaSectionHeader extends StatelessWidget {
  const CodaSectionHeader({
    required this.title,
    required this.colors,
    this.trailing,
    this.padding = const EdgeInsets.fromLTRB(20, 24, 20, 12),
    super.key,
  });

  final String title;
  final ThemeColors colors;
  final Widget? trailing;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: padding,
      child: Row(
        children: [
          Container(
            width: 4,
            height: 16,
            decoration: BoxDecoration(
              color: colors.primary,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            title,
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w800,
              color: colors.textPrimary,
              letterSpacing: 0.2,
            ),
          ),
          const Spacer(),
          if (trailing != null) trailing!,
        ],
      ),
    );
  }
}

/// 专属精选推荐渐变方卡（对应 Coda 首页每日推荐卡）。
/// 尺寸 150×150，圆角 22（Coda cover radius），左上角音源名、
/// 左上对齐的大标题、底部两行简介。标题与来源形成紧凑的文字组，
/// 不留出居中的大块空洞。
class CodaPromoCard extends StatelessWidget {
  const CodaPromoCard({
    required this.gradient,
    required this.caption,
    required this.title,
    this.description,
    this.onTap,
    super.key,
  });

  final List<Color> gradient;
  final String caption;
  final String title;
  final String? description;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 150,
        height: 150,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(22),
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: gradient,
          ),
          boxShadow: [
            BoxShadow(
              color: gradient.last.withValues(alpha: 0.35),
              blurRadius: 14,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: Stack(
          children: [
            Positioned(
              right: -10,
              bottom: -12,
              child: Icon(
                Icons.music_note_rounded,
                size: 80,
                color: Colors.white.withValues(alpha: 0.14),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        Icons.sensors_rounded,
                        size: 12,
                        color: Colors.white.withValues(alpha: 0.85),
                      ),
                      const SizedBox(width: 4),
                      Flexible(
                        child: Text(
                          caption,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 10,
                            color: Colors.white.withValues(alpha: 0.85),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 21,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                        letterSpacing: 1,
                      ),
                    ),
                  ),
                  const Spacer(),
                  SizedBox(
                    height: 24,
                    child: Text(
                      description ?? '',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 9,
                        height: 1.3,
                        color: Colors.white.withValues(alpha: 0.72),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 听歌模式渐变胶囊卡：由外层等分宽度，图标与标签收在圆角矩形内部。
class CodaModeTile extends StatelessWidget {
  const CodaModeTile({
    required this.gradient,
    required this.icon,
    required this.label,
    required this.colors,
    this.onTap,
    super.key,
  });

  final List<Color> gradient;
  final IconData icon;
  final String label;
  final ThemeColors colors;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        height: 68,
        constraints: const BoxConstraints(minWidth: 0),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: gradient,
          ),
          boxShadow: [
            BoxShadow(
              color: gradient.last.withValues(alpha: 0.32),
              blurRadius: 14,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 24, color: Colors.white),
                const SizedBox(width: 7),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                      letterSpacing: 0.2,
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
}

/// 榜单集结渐变行（整行品牌渐变 + 品牌圆标 + 标题/副标题 + chevron）。
class CodaSourceRow extends StatelessWidget {
  const CodaSourceRow({
    required this.gradient,
    required this.title,
    required this.subtitle,
    this.leadingIcon,
    this.leadingAsset,
    this.onTap,
    super.key,
  });

  final List<Color> gradient;
  final String title;
  final String subtitle;
  final IconData? leadingIcon;
  final Widget? leadingAsset;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          height: 56,
          margin: const EdgeInsets.only(bottom: 10),
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            gradient: LinearGradient(
              begin: Alignment.centerLeft,
              end: Alignment.centerRight,
              colors: gradient,
            ),
            boxShadow: [
              BoxShadow(
                color: gradient.last.withValues(alpha: 0.28),
                blurRadius: 10,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: Colors.white.withValues(alpha: 0.92),
                ),
                child: Center(
                  child:
                      leadingAsset ??
                      Icon(
                        leadingIcon ?? Icons.queue_music_rounded,
                        size: 20,
                        color: gradient.last,
                      ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 10.5,
                        color: Colors.white.withValues(alpha: 0.8),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              const Icon(Icons.chevron_right, size: 20, color: Colors.white),
            ],
          ),
        ),
      ),
    );
  }
}
