import 'package:flutter/material.dart';

import '../../core/theme/coda_theme.dart';
import '../widgets/music_cover_image.dart';
import '../../features/player/domain/models/song.dart';

/// Coda Cover Flow（PhoneCoverFlow / CoverFlowView 的 Flutter 近似实现）。
///
/// iPhone 横屏下列表页切全画布封面流：中央封面正对观众、其余侧转，
/// 下方倒影（reflectionRatio 0.42）+ CoverFlowTicker 字幕。
///
/// 性能注意：只在 [CodaCoverFlow.enabled]（手机横屏）时挂载；
/// 封面用 MusicCoverImage 的内存缓存（key 复用普通列表已解码的图）。
class CodaCoverFlow extends StatefulWidget {
  /// 手机横屏才启用；竖屏/宽窗由调用方走普通列表。
  final bool enabled;

  final List<Song> songs;

  /// 当前正在播放的歌曲（居中定位用）。
  final Song? currentSong;

  /// 初始定位到该下标的歌曲（进入页面时）。
  final int initialIndex;

  final ValueChanged<Song> onTapSong;

  /// 播放状态回调：返回歌曲是否正在播放（Ticker 高亮用）。
  final bool Function(Song song)? isPlaying;

  const CodaCoverFlow({
    super.key,
    required this.enabled,
    required this.songs,
    required this.currentSong,
    required this.initialIndex,
    required this.onTapSong,
    this.isPlaying,
  });

  @override
  State<CodaCoverFlow> createState() => _CodaCoverFlowState();
}

class _CodaCoverFlowState extends State<CodaCoverFlow> {
  late final PageController _controller;

  @override
  void initState() {
    super.initState();
    _controller = PageController(
      viewportFraction: 0.42,
      initialPage: widget.initialIndex.clamp(0, widget.songs.isEmpty ? 0 : widget.songs.length - 1),
    );
  }

  @override
  void didUpdateWidget(covariant CodaCoverFlow oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 切歌时自动居中到正在播放的歌曲（Coda 行为：当前曲目始终可见）。
    final song = widget.currentSong;
    if (song != null && song.id != oldWidget.currentSong?.id) {
      final index = widget.songs.indexWhere((s) => s.id == song.id);
      if (index >= 0 && _controller.hasClients) {
        _controller.animateToPage(
          index,
          duration: CodaAnimation.standardDuration,
          curve: Curves.easeOutCubic,
        );
      }
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled || widget.songs.isEmpty) {
      return const SizedBox.expand();
    }
    return PageView.builder(
      controller: _controller,
      itemCount: widget.songs.length,
      // Coda：页面切换用 PageSlide 同族曲线（时长在 PageView 内置）。
      padEnds: true,
      itemBuilder: (context, index) {
        return AnimatedBuilder(
          animation: _controller,
          builder: (context, _) {
            // 与页面中心的距离：0 = 正中央，1 = 相邻页
            double delta = 0;
            if (_controller.hasClients && _controller.position.haveDimensions) {
              delta = (_controller.page ?? _controller.initialPage.toDouble()) - index;
            } else {
              delta = (_controller.initialPage - index).toDouble();
            }
            final isCenter = delta.abs() < 0.5;
            return _CoverFlowItem(
              song: widget.songs[index],
              delta: delta.clamp(-1.6, 1.6),
              isCenter: isCenter,
              isPlaying: widget.isPlaying?.call(widget.songs[index]) ?? false,
              onTap: () => widget.onTapSong(widget.songs[index]),
            );
          },
        );
      },
    );
  }
}

class _CoverFlowItem extends StatelessWidget {
  final Song song;
  final double delta;
  final bool isCenter;
  final bool isPlaying;
  final VoidCallback onTap;

  const _CoverFlowItem({
    required this.song,
    required this.delta,
    required this.isCenter,
    required this.isPlaying,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    // 侧转角度：中央 0°，相邻 ±22°（Coda CoverFlow 侧转近似）
    final angle = -delta * 0.38;
    final scale = 1.0 - (delta.abs() * 0.14).clamp(0.0, 0.28);

    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // ── 正面封面 ──
          Transform(
            alignment: Alignment.center,
            transform: Matrix4.identity()
              ..setEntry(3, 2, 0.0016) // perspective
              ..rotateY(angle)
              ..scale(scale, scale),
            child: GestureDetector(
              onTap: onTap,
              child: AspectRatio(
                aspectRatio: 1,
                child: Container(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(CodaRadius.cover),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: isCenter ? 0.35 : 0.18),
                        blurRadius: isCenter ? 24 : 12,
                        offset: const Offset(0, 8),
                      ),
                    ],
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: _buildCover(),
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
          // ── CoverFlowTicker 字幕 ──
          SizedBox(
            width: 220,
            child: Column(
              children: [
                Text(
                  song.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: isCenter ? 15 : 13,
                    fontWeight: isCenter ? FontWeight.w600 : FontWeight.w400,
                    color: isPlaying
                        ? Colors.white
                        : Colors.white.withValues(alpha: isCenter ? 0.9 : 0.5),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  song.artist,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 12,
                    color: Colors.white.withValues(alpha: isCenter ? 0.6 : 0.35),
                  ),
                ),
              ],
            ),
          ),
          // ── 倒影（reflectionRatio 0.42）──
          const SizedBox(height: 8),
          Transform(
            alignment: Alignment.center,
            transform: Matrix4.identity()
              ..setEntry(3, 2, 0.0016)
              ..rotateY(angle)
              ..scale(scale, scale),
            child: Opacity(
              // 倒影亮度随距离衰减
              opacity: (0.22 - delta.abs() * 0.08).clamp(0.0, 0.22),
              child: SizedBox(
                width: 180,
                height: 180 * 0.42,
                child: ShaderMask(
                  shaderCallback: (bounds) => const LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Colors.white, Colors.transparent],
                  ).createShader(bounds),
                  blendMode: BlendMode.dstIn,
                  child: Transform.flip(
                    flipY: true,
                    child: _buildCover(reflection: true),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCover({bool reflection = false}) {
    final url = song.coverUrl;
    if (url != null && url.isNotEmpty) {
      return MusicCoverImage(
        url: url,
        fit: BoxFit.cover,
        width: double.infinity,
        height: double.infinity,
        cacheWidth: reflection ? 256 : 512,
        cacheHeight: reflection ? 256 : 512,
        filterQuality: FilterQuality.medium,
      );
    }
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          colors: [Color(0xFFF85B5B), Color(0xFFC92929)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: const Icon(Icons.music_note, size: 56, color: Colors.white24),
    );
  }
}
