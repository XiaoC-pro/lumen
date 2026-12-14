import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/theme.dart';
import '../../../features/player/domain/models/song.dart';
import '../application/lume_source_providers.dart';
import 'widgets/lume_mini_player_bar.dart';
import 'widgets/lume_song_tile.dart';

enum _SortMode { hot, time }

/// 歌手页：这个歌手在所有源里的歌，按热度或时间排。
class LumeArtistPage extends ConsumerStatefulWidget {
  const LumeArtistPage({super.key, required this.artist});

  final String artist;

  @override
  ConsumerState<LumeArtistPage> createState() => _LumeArtistPageState();
}

class _LumeArtistPageState extends ConsumerState<LumeArtistPage> {
  _SortMode _sort = _SortMode.hot;

  List<Song> _sorted(List<Song> songs) {
    final list = [...songs];
    if (_sort == _SortMode.hot) {
      list.sort((a, b) {
        final ha = (a.lx?['lumeSources'] as int?) ?? 1;
        final hb = (b.lx?['lumeSources'] as int?) ?? 1;
        return hb.compareTo(ha);
      });
    } else {
      list.sort((a, b) {
        final ya = a.year ?? 0;
        final yb = b.year ?? 0;
        if (ya != yb) return yb.compareTo(ya);
        return 0;
      });
    }
    return list;
  }

  @override
  Widget build(BuildContext context) {
    final colors = ref.watch(themeColorsProvider);
    final songsAsync = ref.watch(lumeArtistSongsProvider(widget.artist));
    return Scaffold(
      backgroundColor: colors.background,
      bottomNavigationBar: const LumeMiniPlayerBar(),
      appBar: AppBar(
        backgroundColor: colors.background,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        iconTheme: IconThemeData(color: colors.textPrimary),
        title: Text(
          widget.artist,
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w700,
            color: colors.textPrimary,
          ),
        ),
      ),
      body: songsAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, _) => Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            '加载失败：$error',
            style: TextStyle(color: colors.textSecondary),
          ),
        ),
        data: (songs) {
          final list = _sorted(songs);
          return ListView.builder(
            padding: const EdgeInsets.only(bottom: 120),
            itemCount: list.length + 1,
            itemBuilder: (context, index) {
              if (index == 0) {
                return _Header(
                  artist: widget.artist,
                  count: list.length,
                  cover: list.isEmpty ? null : list.first.coverUrl,
                  sort: _sort,
                  onSort: (mode) => setState(() => _sort = mode),
                  onPlayAll: () => playLumeList(ref, list),
                );
              }
              final song = list[index - 1];
              return LumeSongTile(
                song: song,
                onTap: () => playLumeList(ref, list, startIndex: index - 1),
              );
            },
          );
        },
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({
    required this.artist,
    required this.count,
    required this.cover,
    required this.sort,
    required this.onSort,
    required this.onPlayAll,
  });

  final String artist;
  final int count;
  final String? cover;
  final _SortMode sort;
  final ValueChanged<_SortMode> onSort;
  final VoidCallback onPlayAll;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
          child: Row(
            children: [
              ClipOval(child: LumeCover(url: cover, size: 88, radius: 44)),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      artist,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                        color: ref_colors(context).textPrimary,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '$count 首歌',
                      style: TextStyle(
                        fontSize: 12,
                        color: ref_colors(context).textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: [
              _SortChip(
                label: '热度',
                active: sort == _SortMode.hot,
                onTap: () => onSort(_SortMode.hot),
              ),
              const SizedBox(width: 8),
              _SortChip(
                label: '时间',
                active: sort == _SortMode.time,
                onTap: () => onSort(_SortMode.time),
              ),
              const Spacer(),
              FilledButton.icon(
                onPressed: count == 0 ? null : onPlayAll,
                icon: const Icon(Icons.play_arrow_rounded, size: 18),
                label: const Text('播放全部'),
                style: FilledButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  textStyle: const TextStyle(fontSize: 13),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
      ],
    );
  }
}

class _SortChip extends StatelessWidget {
  const _SortChip({
    required this.label,
    required this.active,
    required this.onTap,
  });

  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = ref_colors(context);
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        decoration: BoxDecoration(
          color: active ? colors.primary.withValues(alpha: 0.14) : colors.surfaceVariant,
          borderRadius: BorderRadius.circular(AppRadius.full),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 13,
            fontWeight: active ? FontWeight.w600 : FontWeight.w400,
            color: active ? colors.primary : colors.textSecondary,
          ),
        ),
      ),
    );
  }
}
