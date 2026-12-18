import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/theme.dart';
import '../../../player/application/playback_controller.dart';
import '../../../player/domain/models/song.dart';

/// 圆角封面，没有封面时给个柔和的音符占位。
class LumeCover extends ConsumerWidget {
  const LumeCover({
    super.key,
    required this.url,
    this.size = 52,
    this.radius = 10,
    this.fallbackIcon = Icons.music_note_rounded,
  });

  final String? url;
  final double size;
  final double radius;
  final IconData fallbackIcon;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = ref.watch(themeColorsProvider);
    final placeholder = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: colors.surfaceVariant,
        borderRadius: BorderRadius.circular(radius),
      ),
      child: Icon(
        fallbackIcon,
        size: size * 0.42,
        color: colors.textHint,
      ),
    );
    final value = url ?? '';
    if (value.isEmpty) return placeholder;
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: Image.network(
        value,
        width: size,
        height: size,
        fit: BoxFit.cover,
        errorBuilder: (_, __, ___) => placeholder,
        loadingBuilder: (context, child, progress) =>
            progress == null ? child : placeholder,
      ),
    );
  }
}

ThemeColors ref_colors(BuildContext context) =>
    ProviderScope.containerOf(context, listen: false)
        .read(themeColorsProvider);

/// 一首歌一行：左边封面，中间「歌名 / 歌手」，不显示是哪个源。
class LumeSongTile extends ConsumerWidget {
  const LumeSongTile({
    super.key,
    required this.song,
    required this.onTap,
    this.trailing,
    this.badge,
    this.showIndex,
    this.index,
  });

  final Song song;
  final VoidCallback onTap;
  final Widget? trailing;
  final Widget? badge;
  final bool? showIndex;
  final int? index;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = ref.watch(themeColorsProvider);
    final showIdx = showIndex ?? false;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadius.md),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        child: Row(
          children: [
            if (showIdx)
              SizedBox(
                width: 30,
                child: Text(
                  '${(index ?? 0) + 1}',
                  style: TextStyle(
                    fontSize: 14,
                    color: (index ?? 0) < 3 ? colors.primary : colors.textHint,
                    fontWeight:
                        (index ?? 0) < 3 ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
              ),
            LumeCover(url: song.coverUrl, size: 50),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    song.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 15,
                      height: 1.25,
                      fontWeight: FontWeight.w500,
                      color: colors.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    song.artist,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.3,
                      color: colors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            if (badge != null) ...[
              badge!,
              const SizedBox(width: 4),
            ],
            trailing ??
                IconButton(
                  visualDensity: VisualDensity.compact,
                  icon: Icon(
                    Icons.play_circle_outline_rounded,
                    size: 24,
                    color: colors.textHint,
                  ),
                  onPressed: onTap,
                ),
          ],
        ),
      ),
    );
  }
}

/// 区块标题（左侧色条 + 标题 + 右侧「更多」）。
class LumeSectionHeader extends StatelessWidget {
  const LumeSectionHeader({
    super.key,
    required this.title,
    this.onMore,
    this.moreLabel = '更多',
  });

  final String title;
  final VoidCallback? onMore;
  final String moreLabel;

  @override
  Widget build(BuildContext context) {
    final colors = ref_colors(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 18, 8, 8),
      child: Row(
        children: [
          Container(
            width: 3,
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
              fontWeight: FontWeight.w700,
              color: colors.textPrimary,
            ),
          ),
          const Spacer(),
          if (onMore != null)
            TextButton(
              onPressed: onMore,
              style: TextButton.styleFrom(
                foregroundColor: colors.textSecondary,
                visualDensity: VisualDensity.compact,
              ),
              child: Row(
                children: [
                  Text(moreLabel, style: const TextStyle(fontSize: 13)),
                  const Icon(Icons.chevron_right_rounded, size: 16),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// 播放：把整个列表塞进队列，从第 index 首开始。
void playLumeList(
  WidgetRef ref,
  List<Song> songs, {
  int startIndex = 0,
}) {
  if (songs.isEmpty) return;
  ref.read(playbackControllerProvider.notifier).setQueue(
        songs,
        startIndex: startIndex,
      );
}
