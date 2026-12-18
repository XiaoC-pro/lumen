import 'package:flutter/material.dart';
import '../../domain/models/play_mode.dart';
import '../../../../shared/widgets/coda_glass.dart';
import '../../../settings/application/settings_providers.dart';

/// 根据音质标识和时长（秒）估算文件大小
String _estimateSize(String qualityId, int durationSec) {
  if (durationSec <= 0) return '';
  final kbps = <String, int>{
    '128k': 128,
    '192k': 192,
    '320k': 320,
    'flac': 1000,
    'flac24bit': 2000,
    'hires': 3000,
    'atmos': 500,
    'master': 3000,
  };
  final bitrate = kbps[qualityId] ?? 320;
  final sizeBytes = bitrate * 1000 ~/ 8 * durationSec;
  if (sizeBytes < 1024 * 1024) {
    return '${(sizeBytes / 1024).toStringAsFixed(1)}KB';
  }
  return '${(sizeBytes / (1024 * 1024)).toStringAsFixed(2)}MB';
}

class PlayerProgressBar extends StatefulWidget {
  final double progress;
  final Duration position;
  final Duration duration;
  final ValueChanged<double> onSeek;
  final String currentQuality;
  final List<String> availableQualities;
  final ValueChanged<String>? onQualityTap;

  /// 紧凑模式：用于手机横屏等高度受限的场景，压缩内边距。
  final bool compact;

  const PlayerProgressBar({
    super.key,
    required this.progress,
    required this.position,
    required this.duration,
    required this.onSeek,
    this.currentQuality = '320k',
    this.availableQualities = const [],
    this.onQualityTap,
    this.compact = false,
  });

  @override
  State<PlayerProgressBar> createState() => _PlayerProgressBarState();
}

class _PlayerProgressBarState extends State<PlayerProgressBar> {
  bool _isDragging = false;
  double _dragProgress = 0.0;
  final GlobalKey _qualityChipKey = GlobalKey();
  OverlayEntry? _qualityOverlay;

  String _formatDuration(Duration d) {
    final minutes = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final seconds = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$minutes:$seconds';
  }

  double get _displayProgress => _isDragging ? _dragProgress : widget.progress;

  double _getProgress(Offset globalPosition) {
    final box = context.findRenderObject() as RenderBox;
    final local = box.globalToLocal(globalPosition);
    return (local.dx / box.size.width).clamp(0.0, 1.0);
  }

  void _showQualityPicker() {
    final overlayBox =
        Overlay.of(context).context.findRenderObject() as RenderBox;
    // 菜单锚定在音质 chip 上方：横屏/竖屏/平板都跟随按钮位置，
    // 不再用写死的屏幕坐标（旧写法在横屏下会飘到歌词区中间）。
    final chipBox =
        _qualityChipKey.currentContext?.findRenderObject() as RenderBox?;
    if (chipBox != null && chipBox.attached) {
      final chipTopLeft = chipBox.localToGlobal(Offset.zero, ancestor: overlayBox);
      final chipSize = chipBox.size;
      // 估算菜单尺寸，让玻璃菜单底边贴着 chip 上沿、右缘对齐 chip
      // 右缘：菜单出现在 chip 正上方，横屏/竖屏都成立。
      final menuH =
          widget.availableQualities.length * 46.0 + 16.0;
      const menuW = 200.0;
      final bandBottom = (chipTopLeft.dy - 8).clamp(
        menuH,
        overlayBox.size.height,
      );
      final bandTop = bandBottom - menuH;
    final bandRight = chipTopLeft.dx + chipSize.width;
    final bandLeft = (bandRight - menuW).clamp(0.0, overlayBox.size.width);
    _showGlassQualityMenu(
      left: bandLeft,
      top: bandTop,
      width: menuW,
      height: menuH,
    );
    } else {
      // 兜底：chip 尚未布局（极少发生），退回屏幕中下方。
      _showGlassQualityMenu(
        left: overlayBox.size.width / 2 - 100,
        top: overlayBox.size.height - 320,
        width: 200,
        height: widget.availableQualities.length * 46.0 + 16.0,
      );
    }
  }

  /// 毛玻璃音质菜单：替代 showMenu 实色弹层（Coda 玻璃质感统一）。
  void _showGlassQualityMenu({
    required double left,
    required double top,
    required double width,
    required double height,
  }) {
    _removeQualityOverlay();
    void select(String? q) {
      _removeQualityOverlay();
      if (q != null && q != widget.currentQuality) {
        widget.onQualityTap?.call(q);
      }
    }

    _qualityOverlay = OverlayEntry(
      builder: (overlayContext) => Stack(
        children: [
          // 点击菜单外任意区域关闭。
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => select(null),
            ),
          ),
          Positioned(
            left: left,
            top: top,
            width: width,
            child: CodaFloatingShadow(
              child: CodaGlassPanel(
                borderRadius: 16,
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Material(
                  type: MaterialType.transparency,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final q in widget.availableQualities)
                        InkWell(
                          onTap: () => select(q),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 9,
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        getQualityDisplayName(q),
                                        style: TextStyle(
                                          fontSize: 13,
                                          color: q == widget.currentQuality
                                              ? Colors.white
                                              : Colors.white
                                                  .withValues(alpha: 0.7),
                                          fontWeight:
                                              q == widget.currentQuality
                                                  ? FontWeight.w600
                                                  : FontWeight.normal,
                                        ),
                                      ),
                                      if (_estimateSize(
                                            q,
                                            widget.duration.inSeconds,
                                          ).isNotEmpty)
                                        Text(
                                          _estimateSize(
                                            q,
                                            widget.duration.inSeconds,
                                          ),
                                          style: TextStyle(
                                            fontSize: 10,
                                            color: Colors.white
                                                .withValues(alpha: 0.4),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                                if (q == widget.currentQuality)
                                  const Icon(
                                    Icons.check,
                                    size: 14,
                                    color: Colors.white,
                                  ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
    Overlay.of(context).insert(_qualityOverlay!);
  }

  void _removeQualityOverlay() {
    _qualityOverlay?.remove();
    _qualityOverlay = null;
  }

  @override
  void dispose() {
    _removeQualityOverlay();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final compact = widget.compact;
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: compact ? 8 : 32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          GestureDetector(
            onTapDown: (d) {
              final p = _getProgress(d.globalPosition);
              widget.onSeek(p);
            },
            onPanStart: (d) {
              setState(() {
                _isDragging = true;
                _dragProgress = _getProgress(d.globalPosition);
              });
            },
            onPanUpdate: (d) {
              setState(() {
                _dragProgress = _getProgress(d.globalPosition);
              });
            },
            onPanEnd: (_) {
              widget.onSeek(_dragProgress);
              setState(() {
                _isDragging = false;
              });
            },
            behavior: HitTestBehavior.opaque,
            child: Container(
              padding: EdgeInsets.symmetric(vertical: compact ? 4 : 12),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final barWidth = constraints.maxWidth;
                  final progressWidth = barWidth * _displayProgress;
                  final barHeight = compact ? 4.0 : 6.0;
                  return Stack(
                    clipBehavior: Clip.none,
                    children: [
                      SizedBox(
                        height: barHeight,
                        child: Container(
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.2),
                            borderRadius: BorderRadius.circular(3),
                          ),
                        ),
                      ),
                      SizedBox(
                        height: barHeight,
                        child: Container(
                          width: progressWidth,
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(3),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.white.withValues(alpha: 0.3),
                                blurRadius: 10,
                              ),
                            ],
                          ),
                        ),
                      ),
                      if (_isDragging)
                        Positioned(
                          left: progressWidth - 6,
                          top: -3,
                          child: Container(
                            width: 12,
                            height: 12,
                            decoration: const BoxDecoration(
                              color: Colors.white,
                              shape: BoxShape.circle,
                              boxShadow: [
                                BoxShadow(color: Colors.white24, blurRadius: 4),
                              ],
                            ),
                          ),
                        ),
                    ],
                  );
                },
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2),
            child: Row(
              children: [
                Text(
                  _formatDuration(
                    _isDragging
                        ? Duration(
                            milliseconds:
                                (widget.duration.inMilliseconds * _dragProgress)
                                    .round(),
                          )
                        : widget.position,
                  ),
                  style: TextStyle(
                    fontSize: compact ? 11 : 12,
                    color: Colors.white.withValues(alpha: 0.6),
                    fontWeight: FontWeight.w500,
                    letterSpacing: 1,
                  ),
                ),
                const Spacer(),
                if (widget.availableQualities.isNotEmpty)
                  GestureDetector(
                    onTap: _showQualityPicker,
                    key: _qualityChipKey,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        getQualityDisplayName(widget.currentQuality),
                        style: TextStyle(
                          fontSize: 11,
                          color: Colors.white.withValues(alpha: 0.8),
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ),
                const Spacer(),
                Text(
                  _formatDuration(widget.duration),
                  style: TextStyle(
                    fontSize: compact ? 11 : 12,
                    color: Colors.white.withValues(alpha: 0.6),
                    fontWeight: FontWeight.w500,
                    letterSpacing: 1,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class PlaybackControlRow extends StatelessWidget {
  final bool isPlaying;
  final bool isLoading;
  final PlayMode playMode;
  final VoidCallback onPlayPause;
  final VoidCallback onPrevious;
  final VoidCallback onNext;
  final VoidCallback onCycleMode;
  final VoidCallback onQueue;

  /// 紧凑模式：用于手机横屏等高度受限的场景，缩小按钮与内边距。
  final bool compact;

  const PlaybackControlRow({
    super.key,
    required this.isPlaying,
    required this.isLoading,
    required this.playMode,
    required this.onPlayPause,
    required this.onPrevious,
    required this.onNext,
    required this.onCycleMode,
    required this.onQueue,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    final compact = this.compact;
    final modeButton = _ControlButton(
      icon: _playModeIcon,
      size: compact ? 20 : 20,
      boxSize: compact ? 40 : 48,
      onPressed: onCycleMode,
    );
    final previousButton = _ControlButton(
      icon: Icons.skip_previous,
      size: compact ? 24 : 24,
      boxSize: compact ? 40 : 48,
      onPressed: onPrevious,
    );
    final playButton = _PlayPauseButton(
      isPlaying: isPlaying,
      isLoading: isLoading,
      compact: compact,
      onPressed: onPlayPause,
    );
    final nextButton = _ControlButton(
      icon: Icons.skip_next,
      size: compact ? 24 : 24,
      boxSize: compact ? 40 : 48,
      onPressed: onNext,
    );
    final queueButton = _ControlButton(
      icon: Icons.queue_music,
      size: compact ? 22 : 22,
      boxSize: compact ? 40 : 48,
      onPressed: onQueue,
    );

    if (compact) {
      // 紧凑模式：固定小间距居中排列，不再均分整行（手机横屏空间有限）。
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            modeButton,
            const SizedBox(width: 10),
            previousButton,
            const SizedBox(width: 6),
            playButton,
            const SizedBox(width: 6),
            nextButton,
            const SizedBox(width: 10),
            queueButton,
          ],
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 32),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          modeButton,
          previousButton,
          playButton,
          nextButton,
          queueButton,
        ],
      ),
    );
  }

  IconData get _playModeIcon {
    switch (playMode) {
      case PlayMode.singleLoop:
        return Icons.repeat_one;
      case PlayMode.shuffle:
        return Icons.shuffle;
      case PlayMode.listLoop:
        return Icons.repeat;
    }
  }
}

class _ControlButton extends StatelessWidget {
  final IconData icon;
  final double size;
  final double boxSize;
  final VoidCallback onPressed;

  const _ControlButton({
    required this.icon,
    required this.size,
    required this.onPressed,
    this.boxSize = 48,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: boxSize,
      height: boxSize,
      child: IconButton(
        onPressed: onPressed,
        icon: Icon(icon, size: size),
        color: Colors.white.withValues(alpha: 0.7),
        padding: EdgeInsets.zero,
        style: IconButton.styleFrom(
          hoverColor: Colors.white.withValues(alpha: 0.1),
        ),
      ),
    );
  }
}

class _PlayPauseButton extends StatelessWidget {
  final bool isPlaying;
  final bool isLoading;
  final bool compact;
  final VoidCallback onPressed;

  const _PlayPauseButton({
    required this.isPlaying,
    required this.isLoading,
    required this.onPressed,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    final diameter = compact ? 54.0 : 64.0;
    return GestureDetector(
      // 遵循 CeruMusic/Sollin-Music：加载期间禁用按钮，避免连点
      onTap: isLoading ? null : onPressed,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        width: diameter,
        height: diameter,
        decoration: BoxDecoration(
          color: Colors.white,
          shape: BoxShape.circle,
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.3),
              blurRadius: 16,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: isLoading
            ? Center(
                child: SizedBox(
                  width: compact ? 20 : 24,
                  height: compact ? 20 : 24,
                  child: const CircularProgressIndicator(
                    strokeWidth: 2.5,
                    color: Colors.black,
                  ),
                ),
              )
            : Icon(
                isPlaying ? Icons.pause : Icons.play_arrow,
                size: compact ? 26 : 32,
                color: Colors.black,
              ),
      ),
    );
  }
}
