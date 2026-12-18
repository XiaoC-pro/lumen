import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/constants/app_routes.dart';
import '../../../core/theme/theme.dart';
import '../../lume_daily/application/lume_daily_providers.dart';
import '../../player/application/playback_controller.dart';
import '../../player/domain/models/song.dart';
import '../application/lume_aggregator.dart';
import '../application/lume_source_providers.dart';
import 'widgets/coda_promo_widgets.dart';
import 'widgets/lume_song_tile.dart';

/// 首页「推荐」：顶部搜索、榜单货架、下面接一份热歌列表。
///
/// 榜单来自规则里的 `charts` 段（网易云 / QQ / 酷狗 / 酷我等榜单源）。
/// 添加了多个榜单源时，下面的列表是「多榜单推荐」：把所有货架的歌按
/// 「歌名+歌手」跨榜单计次，被最多榜单同时收录的 10 首排最前；只添加
/// 了一个榜单源时就和以前一样，直接展示那个榜单。点歌时由聚合器自动
/// 挑一个能用的源播放，界面不暴露源是谁。
class LumeHomePage extends ConsumerWidget {
  const LumeHomePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = ref.watch(themeColorsProvider);
    final charts = ref.watch(lumeChartsProvider);
    final showLumeDaily = ref.watch(lumeHasAccountsProvider);
    final hasMiniPlayer =
        ref.watch(audioServiceReadyProvider) &&
        ref.watch(
          playbackControllerProvider.select(
            (state) => state.currentSong != null,
          ),
        );
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        // AppShell 通过 MediaQuery.padding.bottom 注入悬浮 chrome 的
        // clearance（底栏 82 / 底栏+迷你条 142），必须消费掉，
        // 否则「热门歌手」等内容会被迷你播放条叠住。
        bottom: true,
        child: RefreshIndicator(
          color: colors.primary,
          onRefresh: () async {
            ref.invalidate(lumeChartsProvider);
          },
          child: CustomScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              SliverToBoxAdapter(child: _Header(colors: colors)),
              ..._buildChartsSlivers(
                context,
                ref,
                colors,
                charts,
                showLumeDaily,
              ),
              // AppShell 的 clearance 已由 SafeArea(bottom) 消费，
              // 这里只留一点呼吸空隙。
              SliverToBoxAdapter(
                child: SizedBox(height: hasMiniPlayer ? 12 : 16),
              ),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _buildChartsSlivers(
    BuildContext context,
    WidgetRef ref,
    ThemeColors colors,
    AsyncValue<List<LumeChartShelf>> charts,
    bool showLumeDaily,
  ) {
    return charts.when(
      data: (shelves) =>
          _buildShelves(context, ref, colors, shelves, showLumeDaily),
      loading: () => [
        if (showLumeDaily) ...[
          const SliverToBoxAdapter(child: SizedBox(height: 6)),
          const SliverToBoxAdapter(
            child: _ShelfRow(shelves: [], showLumeDaily: true, loading: true),
          ),
        ],
        const SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.symmetric(vertical: 32),
            child: Center(child: CircularProgressIndicator()),
          ),
        ),
      ],
      error: (error, _) => [
        if (showLumeDaily) ...[
          const SliverToBoxAdapter(child: SizedBox(height: 6)),
          const SliverToBoxAdapter(
            child: _ShelfRow(shelves: [], showLumeDaily: true),
          ),
        ],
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
    );
  }

  List<Widget> _buildShelves(
    BuildContext context,
    WidgetRef ref,
    ThemeColors colors,
    List<LumeChartShelf> shelves,
    bool showLumeDaily,
  ) {
    if (shelves.isEmpty) {
      return [
        if (showLumeDaily) ...[
          const SliverToBoxAdapter(child: SizedBox(height: 6)),
          const SliverToBoxAdapter(
            child: _ShelfRow(shelves: [], showLumeDaily: true),
          ),
        ],
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 28, 24, 0),
            child: Text(
              '还没有可用的推荐榜单。\n前往「扩展 → 音乐源规则 → 榜单源」添加榜单源。',
              style: TextStyle(color: colors.textSecondary, height: 1.6),
            ),
          ),
        ),
      ];
    }
    final first = shelves.first;
    // 按榜单「源」而不是按单个榜单计数：只添加一个源时（哪怕该源自带
    // 热歌/新歌/飙升多个榜），仍只展示一个榜单的 10 首；添加了两个及
    // 以上源时，才跨全部已启用的榜单统计出现次数，生成「多榜单推荐」。
    final sourceCount = shelves.map((shelf) => shelf.ruleId).toSet().length;
    final List<Song> listSongs;
    final String sectionTitle;
    if (sourceCount > 1) {
      listSongs = _mergedTopSongs(shelves, 10);
      sectionTitle = '多榜单推荐';
    } else {
      listSongs = first.songs.take(10).toList(growable: false);
      sectionTitle = first.title;
    }
    return [
      const SliverToBoxAdapter(child: SizedBox(height: 6)),
      // Coda 三段式：专属精选推荐 → 听歌模式 → 榜单集结。
      ..._buildPromoSection(context, colors, shelves, showLumeDaily),
      ..._buildModeSection(context, colors, showLumeDaily),
      ..._buildChartIndexSection(context, colors, shelves),
      SliverToBoxAdapter(
        child: CodaSectionHeader(title: sectionTitle, colors: colors),
      ),
      SliverList.builder(
        itemCount: listSongs.length,
        itemBuilder: (context, index) {
          final song = listSongs[index];
          return LumeSongTile(
            song: song,
            index: index,
            showIndex: true,
            onTap: () => playLumeList(ref, listSongs, startIndex: index),
          );
        },
      ),
      ..._buildArtists(context, colors, listSongs),
    ];
  }

  /// 多榜单推荐：按「歌名+歌手」在每个货架内去重后跨货架计次，
  /// 被最多榜单同时收录的歌排前面；并列时按先出现的货架优先。
  List<Song> _mergedTopSongs(List<LumeChartShelf> shelves, int limit) {
    final counts = <String, int>{};
    final firstSeen = <String, int>{};
    final representative = <String, Song>{};
    var seq = 0;
    for (final shelf in shelves) {
      final seenInShelf = <String>{};
      for (final song in shelf.songs) {
        final key =
            '${song.title.trim().toLowerCase()}|${song.artist.trim().toLowerCase()}';
        if (key == '|' || !seenInShelf.add(key)) continue;
        counts[key] = (counts[key] ?? 0) + 1;
        firstSeen.putIfAbsent(key, () => seq++);
        representative.putIfAbsent(key, () => song);
      }
    }
    final ranked = counts.keys.toList()
      ..sort((a, b) {
        final byCount = counts[b]!.compareTo(counts[a]!);
        if (byCount != 0) return byCount;
        return firstSeen[a]!.compareTo(firstSeen[b]!);
      });
    return [for (final key in ranked.take(limit)) representative[key]!];
  }

  /// 「专属精选推荐」：Lumen 日推大卡 + 每个榜单一张渐变大卡。
  List<Widget> _buildPromoSection(
    BuildContext context,
    ThemeColors colors,
    List<LumeChartShelf> shelves,
    bool showLumeDaily,
  ) {
    return [
      SliverToBoxAdapter(
        child: CodaSectionHeader(title: '专属精选推荐', colors: colors),
      ),
      SliverToBoxAdapter(
        child: SizedBox(
          height: 200,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 20),
            itemCount: (showLumeDaily ? 1 : 0) + shelves.length,
            separatorBuilder: (_, __) => const SizedBox(width: 14),
            itemBuilder: (context, index) {
              final lumeOffset = showLumeDaily ? 1 : 0;
              if (showLumeDaily && index == 0) {
                final endColor = Color.lerp(
                  colors.primary,
                  const Color(0xFF8E7CFF),
                  0.55,
                )!;
                return CodaPromoCard(
                  gradient: [colors.primary, endColor],
                  caption: '来自已登录账号',
                  title: '每日推荐',
                  description: '根据你的听歌口味\n每天 6:00 刷新',
                  onTap: () => context.push(AppRoutes.lumeDaily),
                );
              }
              final shelf = shelves[index - lumeOffset];
              final desc = shelf.songs
                  .take(2)
                  .map((s) => '${s.title} · ${s.artist}')
                  .join('\n');
              return CodaPromoCard(
                gradient: CodaGradients.forPromo(index - lumeOffset),
                caption: '榜单精选',
                title: shelf.title,
                description: desc,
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
    ];
  }

  /// 「听歌模式」：真实功能入口的渐变图块墙。
  List<Widget> _buildModeSection(
    BuildContext context,
    ThemeColors colors,
    bool showLumeDaily,
  ) {
    final tiles =
        <({String label, IconData icon, String route, int colorIndex})>[
          if (showLumeDaily)
            (
              label: 'Lumen推荐',
              icon: Icons.auto_awesome_rounded,
              route: AppRoutes.lumeDaily,
              colorIndex: 0,
            ),
          (
            label: '识曲',
            icon: Icons.graphic_eq_rounded,
            route: AppRoutes.recognize,
            colorIndex: 2,
          ),
          (
            label: '一起听',
            icon: Icons.groups_rounded,
            route: AppRoutes.together,
            colorIndex: 1,
          ),
          (
            label: '本地音乐',
            icon: Icons.library_music_rounded,
            route: AppRoutes.local,
            colorIndex: 3,
          ),
          (
            label: '下载管理',
            icon: Icons.download_rounded,
            route: AppRoutes.download,
            colorIndex: 5,
          ),
          (
            label: '最近播放',
            icon: Icons.history_rounded,
            route: AppRoutes.recentlyPlayed,
            colorIndex: 4,
          ),
          (
            label: '我的音乐库',
            icon: Icons.queue_music_rounded,
            route: AppRoutes.library,
            colorIndex: 6,
          ),
          (
            label: '音源管理',
            icon: Icons.extension_rounded,
            route: AppRoutes.lumeSources,
            colorIndex: 8,
          ),
        ];
    return [
      SliverToBoxAdapter(
        child: CodaSectionHeader(title: '听歌模式', colors: colors),
      ),
      SliverToBoxAdapter(
        child: SizedBox(
          height: 84,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 20),
            itemCount: tiles.length,
            separatorBuilder: (_, __) => const SizedBox(width: 10),
            itemBuilder: (context, index) {
              final tile = tiles[index];
              return CodaModeTile(
                gradient: CodaGradients.forTile(tile.colorIndex),
                icon: tile.icon,
                label: tile.label,
                colors: colors,
                onTap: () => context.push(tile.route),
              );
            },
          ),
        ),
      ),
    ];
  }

  /// 「榜单集结」：每个榜单一行品牌渐变行。
  List<Widget> _buildChartIndexSection(
    BuildContext context,
    ThemeColors colors,
    List<LumeChartShelf> shelves,
  ) {
    return [
      SliverToBoxAdapter(
        child: CodaSectionHeader(title: '榜单集结', colors: colors),
      ),
      SliverToBoxAdapter(
        child: Column(
          children: [
            for (var i = 0; i < shelves.length; i++)
              CodaSourceRow(
                gradient: CodaGradients.forSource(shelves[i].title, i),
                title: shelves[i].title,
                subtitle: shelves[i].songs.isEmpty
                    ? '点击查看完整榜单'
                    : shelves[i].songs
                          .take(2)
                          .map((s) => '${s.title} - ${s.artist}')
                          .join(' / '),
                onTap: () => context.push(
                  '${AppRoutes.lumeChart}?rule=${Uri.encodeComponent(shelves[i].ruleId)}'
                  '&chart=${Uri.encodeComponent(shelves[i].chartId)}'
                  '&title=${Uri.encodeComponent(shelves[i].title)}',
                ),
              ),
          ],
        ),
      ),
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

/// 榜单横排：登录后「Lumen 推荐」固定在最左侧。
class _ShelfRow extends StatelessWidget {
  const _ShelfRow({
    required this.shelves,
    required this.showLumeDaily,
    this.loading = false,
  });

  final List<LumeChartShelf> shelves;
  final bool showLumeDaily;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final lumeCount = showLumeDaily ? 1 : 0;
    final itemCount = lumeCount + shelves.length + (loading ? 1 : 0);
    if (itemCount == 0) return const SizedBox.shrink();
    return SizedBox(
      height: 172,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: itemCount,
        separatorBuilder: (_, __) => const SizedBox(width: 12),
        itemBuilder: (context, index) {
          if (showLumeDaily && index == 0) {
            return const _LumeDailyCard();
          }
          final shelfIndex = index - lumeCount;
          if (shelfIndex >= shelves.length) {
            return const _ChartLoadingCard();
          }
          final shelf = shelves[shelfIndex];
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
    );
  }
}

class _LumeDailyCard extends ConsumerWidget {
  const _LumeDailyCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = ref.watch(themeColorsProvider);
    final endColor = Color.lerp(colors.primary, const Color(0xFF8E7CFF), 0.55)!;
    return GestureDetector(
      onTap: () => context.push(AppRoutes.lumeDaily),
      child: SizedBox(
        width: 122,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 122,
              height: 122,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(14),
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [colors.primary, endColor],
                ),
              ),
              child: Stack(
                children: [
                  Positioned(
                    right: -8,
                    bottom: -10,
                    child: Icon(
                      Icons.music_note_rounded,
                      size: 82,
                      color: Colors.white.withValues(alpha: 0.16),
                    ),
                  ),
                  const Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.auto_awesome_rounded,
                          size: 38,
                          color: Colors.white,
                        ),
                        SizedBox(height: 8),
                        Text(
                          '每日推荐',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: Colors.white,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Lumen 推荐',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: colors.textPrimary,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              '来自已登录账号',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11, color: colors.textHint),
            ),
          ],
        ),
      ),
    );
  }
}

class _ChartLoadingCard extends ConsumerWidget {
  const _ChartLoadingCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = ref.watch(themeColorsProvider);
    return SizedBox(
      width: 122,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 122,
            height: 122,
            decoration: BoxDecoration(
              color: colors.surfaceVariant,
              borderRadius: BorderRadius.circular(14),
            ),
            child: const Center(
              child: SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ),
          ),
        ],
      ),
    );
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
              Expanded(
                child: GestureDetector(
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
                        Icon(
                          Icons.search_rounded,
                          size: 19,
                          color: colors.textHint,
                        ),
                        const SizedBox(width: 8),
                        Text(
                          '搜索歌曲、歌手',
                          style: TextStyle(
                            fontSize: 14,
                            color: colors.textHint,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 4),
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
          const SizedBox(height: 10),
          Text(
            '推荐',
            style: TextStyle(
              fontSize: 24,
              fontWeight: FontWeight.w800,
              color: colors.textPrimary,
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
