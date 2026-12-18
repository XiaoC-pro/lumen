import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/theme.dart';
import '../application/lume_source_providers.dart';
import 'widgets/lume_mini_player_bar.dart';
import 'widgets/lume_song_tile.dart';

enum _SortMode { hot, time }

/// 歌手页：歌手资料与曲目镜像网易云，热度/最新两套排序都由网易云接口给，
/// 网易云没有这个歌手时退回多源聚合搜索。
class LumeArtistPage extends ConsumerStatefulWidget {
  const LumeArtistPage({super.key, required this.artist});

  final String artist;

  @override
  ConsumerState<LumeArtistPage> createState() => _LumeArtistPageState();
}

class _LumeArtistPageState extends ConsumerState<LumeArtistPage> {
  _SortMode _sort = _SortMode.hot;

  @override
  Widget build(BuildContext context) {
    final colors = ref.watch(themeColorsProvider);
    final songsAsync = ref.watch(
      lumeArtistSongsProvider((
        artist: widget.artist,
        byTime: _sort == _SortMode.time,
      )),
    );
    final profile = ref.watch(lumeArtistProfileProvider(widget.artist)).valueOrNull;
    return Scaffold(
      backgroundColor: Colors.transparent,
      bottomNavigationBar: const LumeMiniPlayerBar(),
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        iconTheme: IconThemeData(color: colors.textPrimary),
        title: Text(
          profile?.name ?? widget.artist,
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w700,
            color: colors.textPrimary,
          ),
        ),
      ),
      body: songsAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, _) => _Message(
          title: '加载失败',
          detail: '$error',
          colors: colors,
          onRetry: () {
            ref.invalidate(lumeArtistProfileProvider(widget.artist));
            ref.invalidate(
              lumeArtistSongsProvider(
                (artist: widget.artist, byTime: _sort == _SortMode.time),
              ),
            );
          },
        ),
        data: (songs) {
          return ListView.builder(
            padding: const EdgeInsets.only(bottom: 120),
            itemCount: songs.length + 1,
            itemBuilder: (context, index) {
              if (index == 0) {
                return _Header(
                  artist: profile?.name ?? widget.artist,
                  count: songs.isEmpty
                      ? (profile?.songCount ?? 0)
                      : songs.length,
                  cover: profile?.cover ??
                      (songs.isEmpty ? null : songs.first.coverUrl),
                  subtitle: profile == null
                      ? null
                      : '${profile.albumCount} 张专辑 · ${profile.songCount} 首歌',
                  sort: _sort,
                  onSort: (mode) => setState(() => _sort = mode),
                  onPlayAll: () => playLumeList(ref, songs),
                );
              }
              if (index == 1 && songs.isEmpty) {
                return _Message(
                  title: '暂时没找到这个歌手的歌',
                  detail: '网易云和多源聚合都没返回曲目，换个歌手名试试，或者稍后重试。',
                  colors: colors,
                  onRetry: () {
                    ref.invalidate(lumeArtistProfileProvider(widget.artist));
                    ref.invalidate(
                      lumeArtistSongsProvider(
                        (artist: widget.artist,
                            byTime: _sort == _SortMode.time),
                      ),
                    );
                  },
                );
              }
              final song = songs[index - 1];
              return LumeSongTile(
                song: song,
                onTap: () => playLumeList(ref, songs, startIndex: index - 1),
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
    this.subtitle,
  });

  final String artist;
  final int count;
  final String? cover;
  final String? subtitle;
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
                      subtitle ?? '$count 首歌',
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

/// 空态 / 错误态：给一句人话 + 一个重试按钮，别让用户对着空白页发呆。
class _Message extends StatelessWidget {
  const _Message({
    required this.title,
    required this.detail,
    required this.colors,
    required this.onRetry,
  });

  final String title;
  final String detail;
  final ThemeColors colors;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 48, 24, 24),
      child: Column(
        children: [
          Icon(Icons.cloud_off_rounded, size: 40, color: colors.textHint),
          const SizedBox(height: 12),
          Text(
            title,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: colors.textPrimary,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            detail,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12, color: colors.textSecondary),
          ),
          const SizedBox(height: 16),
          FilledButton.tonal(
            onPressed: onRetry,
            child: const Text('重试'),
          ),
        ],
      ),
    );
  }
}

class _SortChip extends StatelessWidget {  const _SortChip({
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
