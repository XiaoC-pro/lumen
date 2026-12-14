import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/constants/app_routes.dart';
import '../../../core/theme/theme.dart';
import '../../player/domain/models/song.dart';
import '../application/lume_aggregator.dart';
import '../application/lume_source_providers.dart';
import 'widgets/lume_mini_player_bar.dart';
import 'widgets/lume_song_tile.dart';

/// 首页「推荐」：顶部搜索、榜单货架、下面接一份热歌列表。
///
/// 榜单来自规则里的 `charts` 段（默认是 iTunes 的三个热歌榜），点歌时
/// 由聚合器自动挑一个能用的源播放，界面不暴露源是谁。
class LumeHomePage extends ConsumerWidget {
  const LumeHomePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = ref.watch(themeColorsProvider);
    final charts = ref.watch(lumeChartsProvider);
    return Scaffold(
      backgroundColor: colors.background,
      bottomNavigationBar: const LumeMiniPlayerBar(),
      body: SafeArea(
        bottom: false,
        child: RefreshIndicator(
          color: colors.primary,
          onRefresh: () async {
            ref.invalidate(lumeChartsProvider);
          },
          child: CustomScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              SliverToBoxAdapter(child: _Header(colors: colors)),
              ...charts.when(
                data: (shelves) => _buildShelves(context, ref, colors, shelves),
                loading: () => [
                  const SliverToBoxAdapter(
                    child: Padding(
                      padding: EdgeInsets.symmetric(vertical: 48),
                      child: Center(child: CircularProgressIndicator()),
                    ),
                  ),
                ],
                error: (error, _) => [
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        '榜单加载失败：$error',
                        style: TextStyle(color: colors.textSecondary),
                      ),
                    ),
                  ),
                ],
              ),
              const SliverToBoxAdapter(child: SizedBox(height: 120)),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _buildShelves(
    BuildContext context,
    WidgetRef ref,
    ThemeColors colors,
    List<LumeChartShelf> shelves,
  ) {
    if (shelves.isEmpty) {
      return [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 40, 24, 0),
            child: Text(
              '还没有可用的推荐货架。\n源规则里的 charts 段会出现在这里。',
              style: TextStyle(color: colors.textSecondary, height: 1.6),
            ),
          ),
        ),
      ];
    }
    final first = shelves.first;
    return [
      const SliverToBoxAdapter(child: SizedBox(height: 6)),
      SliverToBoxAdapter(
        child: SizedBox(
          height: 172,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            itemCount: shelves.length,
            separatorBuilder: (_, __) => const SizedBox(width: 12),
            itemBuilder: (context, index) {
              final shelf = shelves[index];
              return _ChartCard(
                shelf: shelf,
                onTap: () => context.push(
                  '${AppRoutes.lumeChart}?rule=${Uri.encodeComponent(shelf.ruleId)}'
                  '&chart=${Uri.encodeComponent(shelf.chartId)}'
                  '&title=${Uri.encodeComponent(shelf.title)}',
                ),
              );
            },
          ),
        ),
      ),
      SliverToBoxAdapter(
        child: LumeSectionHeader(
          title: first.title,
          onMore: () => context.push(
            '${AppRoutes.lumeChart}?rule=${Uri.encodeComponent(first.ruleId)}'
            '&chart=${Uri.encodeComponent(first.chartId)}'
            '&title=${Uri.encodeComponent(first.title)}',
          ),
        ),
      ),
      SliverList.builder(
        itemCount: first.songs.length,
        itemBuilder: (context, index) {
          final song = first.songs[index];
          return LumeSongTile(
            song: song,
            index: index,
            showIndex: true,
            onTap: () => playLumeList(ref, first.songs, startIndex: index),
          );
        },
      ),
      ..._buildArtists(context, colors, first.songs),
    ];
  }

  /// 「热门歌手」横排：从当前榜单里抽去重后的歌手，点进去看这个人的全部歌。
  List<Widget> _buildArtists(
    BuildContext context,
    ThemeColors colors,
    List<Song> songs,
  ) {
    final seen = <String>{};
    final artists = <({String name, String cover})>[];
    for (final song in songs) {
      final name = song.artist.trim();
      if (name.isEmpty) continue;
      final first = name.split(RegExp(r'[/、,&]')).first.trim();
      if (first.isEmpty || !seen.add(first)) continue;
      artists.add((name: first, cover: song.coverUrl ?? ''));
      if (artists.length >= 10) break;
    }
    if (artists.isEmpty) return const [];
    return [
      SliverToBoxAdapter(child: LumeSectionHeader(title: '热门歌手')),
      SliverToBoxAdapter(
        child: SizedBox(
          height: 108,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            itemCount: artists.length,
            separatorBuilder: (_, __) => const SizedBox(width: 14),
            itemBuilder: (context, index) {
              final artist = artists[index];
              return GestureDetector(
                onTap: () => context.push(
                  '${AppRoutes.lumeArtist}/${Uri.encodeComponent(artist.name)}',
                ),
                child: SizedBox(
                  width: 68,
                  child: Column(
                    children: [
                      ClipOval(
                        child: LumeCover(
                          url: artist.cover,
                          size: 62,
                          radius: 31,
                          fallbackIcon: Icons.person_rounded,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        artist.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 12,
                          color: colors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ),
    ];
  }
}

class _Header extends ConsumerWidget {
  const _Header({required this.colors});

  final ThemeColors colors;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                '推荐',
                style: TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.w800,
                  color: colors.textPrimary,
                ),
              ),
              const Spacer(),
              IconButton(
                onPressed: () => context.push(AppRoutes.together),
                icon: Icon(
                  Icons.people_alt_outlined,
                  size: 22,
                  color: colors.textSecondary,
                ),
                tooltip: '一起听',
              ),
            ],
          ),
          const SizedBox(height: 6),
          GestureDetector(
            onTap: () => context.push(AppRoutes.lumeSearch),
            child: Container(
              height: 40,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(
                color: colors.surfaceVariant,
                borderRadius: BorderRadius.circular(AppRadius.full),
              ),
              child: Row(
                children: [
                  Icon(Icons.search_rounded, size: 19, color: colors.textHint),
                  const SizedBox(width: 8),
                  Text(
                    '搜索歌曲、歌手',
                    style: TextStyle(fontSize: 14, color: colors.textHint),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ChartCard extends ConsumerWidget {
  const _ChartCard({required this.shelf, required this.onTap});

  final LumeChartShelf shelf;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = ref.watch(themeColorsProvider);
    return GestureDetector(
      onTap: onTap,
      child: SizedBox(
        width: 122,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Stack(
              children: [
                LumeCover(url: shelf.cover, size: 122, radius: 14),
                Positioned(
                  right: 6,
                  bottom: 6,
                  child: Container(
                    padding: const EdgeInsets.all(4),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.45),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      Icons.play_arrow_rounded,
                      size: 16,
                      color: Colors.white,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              shelf.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: colors.textPrimary,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              '${shelf.songs.length} 首',
              style: TextStyle(fontSize: 11, color: colors.textHint),
            ),
          ],
        ),
      ),
    );
  }
}
