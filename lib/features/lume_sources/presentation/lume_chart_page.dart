import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/theme.dart';
import '../application/lume_aggregator.dart';
import '../application/lume_source_providers.dart';
import 'widgets/lume_mini_player_bar.dart';
import 'widgets/lume_song_tile.dart';

/// 榜单详情：一条货架的全部歌。
class LumeChartPage extends ConsumerWidget {
  const LumeChartPage({
    super.key,
    required this.ruleId,
    required this.chartId,
    required this.title,
  });

  final String ruleId;
  final String chartId;
  final String title;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = ref.watch(themeColorsProvider);
    final future = ref.watch(
      lumeChartShelfProvider((ruleId: ruleId, chartId: chartId)),
    );
    return Scaffold(
      backgroundColor: colors.background,
      bottomNavigationBar: const LumeMiniPlayerBar(),
      appBar: AppBar(
        backgroundColor: colors.background,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        iconTheme: IconThemeData(color: colors.textPrimary),
        title: Text(
          title,
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w700,
            color: colors.textPrimary,
          ),
        ),
      ),
      body: future.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, _) => Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            '加载失败：$error',
            style: TextStyle(color: colors.textSecondary),
          ),
        ),
        data: (shelf) {
          if (shelf == null || shelf.songs.isEmpty) {
            return Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                '这个榜单暂时拉不到数据。',
                style: TextStyle(color: colors.textSecondary),
              ),
            );
          }
          return ListView.builder(
            padding: const EdgeInsets.only(bottom: 120),
            itemCount: shelf.songs.length + 1,
            itemBuilder: (context, index) {
              if (index == 0) {
                return Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                  child: Row(
                    children: [
                      LumeCover(url: shelf.cover, size: 120, radius: 14),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              shelf.title,
                              style: TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w800,
                                color: colors.textPrimary,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              '${shelf.songs.length} 首 · 每天更新',
                              style: TextStyle(
                                fontSize: 12,
                                color: colors.textSecondary,
                              ),
                            ),
                            const SizedBox(height: 10),
                            FilledButton.icon(
                              onPressed: () =>
                                  playLumeList(ref, shelf.songs),
                              icon: const Icon(Icons.play_arrow_rounded,
                                  size: 18),
                              label: const Text('播放全部'),
                              style: FilledButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                                textStyle: const TextStyle(fontSize: 13),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                );
              }
              final song = shelf.songs[index - 1];
              return LumeSongTile(
                song: song,
                index: index - 1,
                showIndex: true,
                onTap: () =>
                    playLumeList(ref, shelf.songs, startIndex: index - 1),
              );
            },
          );
        },
      ),
    );
  }
}
