import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/coda_theme.dart';
import '../../../core/theme/theme_provider.dart';
import '../../../shared/widgets/coda_glass.dart';
import '../../../shared/widgets/music_cover_image.dart';
import '../application/playback_controller.dart';
import '../domain/models/song.dart';
import 'widgets/play_queue_sheet.dart';

/// Coda 迷你播放条：悬浮玻璃胶囊（高 52、圆角 26），底部发丝进度条。
///
/// 轻点 → zoom 放大到全屏播放页（Coda GlassTabBar 交互）；
/// title 13.5 semibold / secondary 11.5（Coda PlayerBar 排版）。
class MiniPlayer extends ConsumerWidget {
  const MiniPlayer({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = ref.watch(themeColorsProvider);
    // 音频服务没就绪就别碰播放器 state：release 包里那个 StateError 会渲染成
    // 一整块灰屏，看起来像「页面加载失败」。
    if (!ref.watch(audioServiceReadyProvider)) return const SizedBox.shrink();
    ref.watch(currentSongIdentityProvider);
    final song = ref.read(playbackControllerProvider).currentSong;
    final isPlaying = ref.watch(
      playbackControllerProvider.select((s) => s.isPlaying),
    );
    // 与全屏播放页保持一致：加载中也显示转圈，避免「迷你=暂停、全屏=转圈」的状态不一致。
    final isLoading = ref.watch(
      playbackControllerProvider.select((s) => s.isLoading),
    );
    final controller = ref.read(playbackControllerProvider.notifier);
    if (song == null) return const SizedBox.shrink();

    // 迷你播放条是固定 52px 的紧凑布局，系统大字体/大显示设置会把两行
    // 文字撑高导致 RenderFlex 溢出（底部出现红/黄条纹与红色报错）。
    // 限制文本缩放上限，保证任意字体设置下布局都不会被撑破。
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.2,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => context.push('/player/full'),
        // 命中区域与胶囊轮廓一致：圆角外的透明四角不拦截下层列表的点击。
        // Clip.none 只启用轮廓命中判定，不裁掉阴影的视觉绘制。
        child: ClipPath(
          clipBehavior: Clip.none,
          clipper: _PillHitClipper(CodaRadius.chrome),
          child: CodaFloatingShadow(
            child: CodaGlassPanel(
              child: SizedBox(
                height: CodaLayout.miniPlayerHeight,
                child: Stack(
                  children: [
                    // 底部发丝进度条：贴近胶囊下沿，不占用标题行空间。
                    const Positioned(
                      bottom: 0,
                      left: 0,
                      right: 0,
                      child: _MiniProgressHairline(),
                    ),
                    Row(
                      children: [
                        const SizedBox(width: CodaSpacing.tight + 2),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(
                            CodaRadius.standard,
                          ),
                          child: Container(
                            width: 40,
                            height: 40,
                            color: colors.surfaceVariant,
                            child: _buildCover(colors, song),
                          ),
                        ),
                        const SizedBox(width: CodaSpacing.control),
                        Expanded(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                song.title,
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w600,
                                  color: colors.textPrimary,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              const SizedBox(height: 1),
                              Text(
                                song.artist,
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: colors.textHint,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                          ),
                        ),
                        _MiniControlButton(
                          icon: Icons.skip_previous,
                          iconSize: 20,
                          colors: colors,
                          onPressed: () => controller.previous(),
                        ),
                        _MiniControlButton(
                          icon: isPlaying ? Icons.pause : Icons.play_arrow,
                          iconSize: 24,
                          colors: colors,
                          // 遵循 CeruMusic/Sollin-Music：加载期间禁用按钮，
                          // 避免用户在 URL 获取 / 换源过程中连点导致状态错乱。
                          isLoading: isLoading,
                          onPressed: isLoading
                              ? null
                              : () => controller.togglePlayPause(),
                        ),
                        _MiniControlButton(
                          icon: Icons.skip_next,
                          iconSize: 20,
                          colors: colors,
                          onPressed: () => controller.next(),
                        ),
                        _MiniControlButton(
                          icon: Icons.queue_music,
                          iconSize: 20,
                          colors: colors,
                          // 与全屏播放页相同的播放队列面板，点击直接弹出，无需跳转
                          onPressed: () {
                            showPlayQueueSheet(
                              context,
                              playbackState: ref.read(
                                playbackControllerProvider,
                              ),
                              controller: controller,
                            );
                          },
                        ),
                        const SizedBox(width: CodaSpacing.tight),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildCover(ThemeColors colors, Song song) {
    // 优先使用 coverUrl（精准匹配后的在线封面），再回退到设备本地封面
    if (song.coverUrl != null && song.coverUrl!.isNotEmpty) {
      return MusicCoverImage(
        key: ValueKey('mp_cover_img_${song.id}'),
        url: song.coverUrl,
        fit: BoxFit.cover,
        errorWidget: Icon(Icons.music_note, size: 20, color: colors.primary),
      );
    }
    if (song.mediaStoreId != null) {
      return MusicCoverImage(
        key: ValueKey('mp_cover_img_${song.id}'),
        songId: song.id,
        mediaStoreId: song.mediaStoreId,
        fit: BoxFit.cover,
        errorWidget: Icon(Icons.music_note, size: 20, color: colors.primary),
      );
    }
    return Icon(Icons.music_note, size: 20, color: colors.primary);
  }
}

/// 以胶囊（Stadium）轮廓作为迷你播放器的命中边界。
class _PillHitClipper extends CustomClipper<Path> {
  const _PillHitClipper(this.radius);

  final double radius;

  @override
  Path getClip(Size size) {
    return Path()..addRRect(
      RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(radius)),
    );
  }

  @override
  bool shouldReclip(covariant _PillHitClipper oldClipper) {
    return oldClipper.radius != radius;
  }
}

/// 顶部发丝进度条：独立 Consumer，避免每秒 position 变化重建整个迷你条。
class _MiniProgressHairline extends ConsumerWidget {
  const _MiniProgressHairline();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = ref.watch(themeColorsProvider);
    final position = ref.watch(
      playbackControllerProvider.select((s) => s.position),
    );
    final duration = ref.watch(
      playbackControllerProvider.select((s) => s.actualDuration),
    );
    final ratio = (duration.inMilliseconds > 0)
        ? (position.inMilliseconds / duration.inMilliseconds).clamp(0.0, 1.0)
        : 0.0;
    return LayoutBuilder(
      builder: (context, constraints) {
        return Container(
          height: 2,
          alignment: Alignment.centerLeft,
          child: FractionallySizedBox(
            widthFactor: ratio,
            child: Container(color: colors.primary),
          ),
        );
      },
    );
  }
}

/// 迷你条右侧控制按钮（Coda PlayerTransportButtonStyle：按压 tint 10% 圆底）。
class _MiniControlButton extends StatelessWidget {
  final IconData icon;
  final double iconSize;
  final ThemeColors colors;
  final VoidCallback? onPressed;
  final bool isLoading;

  const _MiniControlButton({
    required this.icon,
    required this.iconSize,
    required this.colors,
    required this.onPressed,
    this.isLoading = false,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 38,
      height: CodaLayout.miniPlayerHeight,
      child: Material(
        color: Colors.transparent,
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          // 命中铁律：按压高亮铺满整个圆底
          onTap: onPressed,
          child: Center(
            child: isLoading
                ? SizedBox(
                    width: iconSize,
                    height: iconSize,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: colors.textPrimary,
                    ),
                  )
                : Icon(icon, size: iconSize, color: colors.textPrimary),
          ),
        ),
      ),
    );
  }
}
