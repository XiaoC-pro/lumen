import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/constants/app_routes.dart';
import '../../../core/theme/theme.dart';
import '../../lume_sources/presentation/widgets/lume_mini_player_bar.dart';
import '../../lume_sources/presentation/widgets/lume_song_tile.dart';
import '../application/lume_daily_providers.dart';
import '../data/lume_account_store.dart';

/// 「Lumen 推荐」：把已登录平台的个人每日推荐合并到一份列表。
class LumeDailyPage extends ConsumerWidget {
  const LumeDailyPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = ref.watch(themeColorsProvider);
    final daily = ref.watch(lumeDailyProvider);
    final accounts = ref.watch(lumeAccountsProvider);
    return Scaffold(
      backgroundColor: Colors.transparent,
      bottomNavigationBar: const LumeMiniPlayerBar(),
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        iconTheme: IconThemeData(color: colors.textPrimary),
        title: Text(
          'Lumen 推荐',
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w700,
            color: colors.textPrimary,
          ),
        ),
        actions: [
          IconButton(
            tooltip: '刷新推荐',
            onPressed: () => ref.invalidate(lumeDailyProvider),
            icon: Icon(Icons.refresh_rounded, color: colors.textSecondary),
          ),
        ],
      ),
      body: daily.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, _) => _DailyMessage(
          icon: Icons.error_outline_rounded,
          title: '推荐加载失败',
          message: '$error',
          actionLabel: '重试',
          onAction: () => ref.invalidate(lumeDailyProvider),
        ),
        data: (result) {
          return RefreshIndicator(
            color: colors.primary,
            onRefresh: () async {
              ref.invalidate(lumeDailyProvider);
              try {
                await ref.read(lumeDailyProvider.future);
              } catch (_) {
                // 错误状态由 provider 自身展示。
              }
            },
            child: _buildContent(context, ref, colors, result, accounts),
          );
        },
      ),
    );
  }

  Widget _buildContent(
    BuildContext context,
    WidgetRef ref,
    ThemeColors colors,
    LumeDailyResult result,
    LumeAccountState accounts,
  ) {
    if (result.songs.isEmpty) {
      if (!accounts.hasAny) {
        return _DailyScrollableMessage(
          icon: Icons.person_add_alt_1_rounded,
          title: '登录后查看你的每日推荐',
          message: '在「设置 › 账号登录」中登录 QQ 音乐或网易云音乐，即可在这里看到个人每日推荐。',
          actionLabel: '去登录',
          onAction: () => context.push(AppRoutes.lumeAccountLogin),
        );
      }
      final failedMessages = result.statuses
          .where((status) => !status.ok && status.message != null)
          .map((status) => '${status.provider.label}：${status.message}')
          .join('\n');
      return _DailyScrollableMessage(
        icon: Icons.music_note_rounded,
        title: '今天还没有可用的推荐',
        message: failedMessages.isNotEmpty
            ? failedMessages
            : '已登录平台的个人每日推荐暂时为空，稍后再来看看。',
        actionLabel: '重试',
        onAction: () => ref.invalidate(lumeDailyProvider),
      );
    }

    final songs = result.songs;
    final failedStatuses =
        result.statuses.where((status) => !status.ok).toList();
    return ListView.builder(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.only(bottom: 24),
      itemCount: songs.length + 2 + (failedStatuses.isEmpty ? 0 : 1),
      itemBuilder: (context, index) {
        var current = index;
        if (current == 0) {
          return _DailyHeader(
            result: result,
            onPlayAll: () => playLumeList(ref, songs),
          );
        }
        current -= 1;
        if (failedStatuses.isNotEmpty) {
          if (current == 0) {
            return _StatusBanner(
              statuses: failedStatuses,
              onOpenSettings: () => context.push(AppRoutes.lumeAccountLogin),
            );
          }
          current -= 1;
        }
        if (current == 0) {
          return Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
            child: Text(
              '共 ${songs.length} 首 · 重复歌曲已合并',
              style: TextStyle(fontSize: 12, color: colors.textHint),
            ),
          );
        }
        final songIndex = current - 1;
        final song = songs[songIndex];
        return LumeSongTile(
          song: song,
          index: songIndex,
          showIndex: true,
          badge: _PlatformBadges(platforms: lumeDailyPlatformsOf(song)),
          onTap: () => playLumeList(ref, songs, startIndex: songIndex),
        );
      },
    );
  }
}

class _DailyHeader extends StatelessWidget {
  const _DailyHeader({required this.result, required this.onPlayAll});

  final LumeDailyResult result;
  final VoidCallback onPlayAll;

  @override
  Widget build(BuildContext context) {
    final colors = ProviderScope.containerOf(context, listen: false)
        .read(themeColorsProvider);
    final now = DateTime.now();
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            colors.primary.withValues(alpha: 0.32),
            colors.surface,
          ],
        ),
      ),
      child: Row(
        children: [
          Container(
            width: 52,
            height: 52,
            decoration: BoxDecoration(
              color: colors.primary.withValues(alpha: 0.18),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Icon(
              Icons.auto_awesome_rounded,
              color: colors.primary,
              size: 28,
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${now.month} 月 ${now.day} 日的推荐',
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    color: colors.textPrimary,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '来自你已登录平台的个人每日推荐',
                  style: TextStyle(fontSize: 12, color: colors.textSecondary),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          FilledButton.icon(
            onPressed: onPlayAll,
            icon: const Icon(Icons.play_arrow_rounded, size: 18),
            label: const Text('播放'),
            style: FilledButton.styleFrom(
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              textStyle: const TextStyle(fontSize: 13),
            ),
          ),
        ],
      ),
    );
  }
}

class _StatusBanner extends StatelessWidget {
  const _StatusBanner({required this.statuses, required this.onOpenSettings});

  final List<LumeDailyStatus> statuses;
  final VoidCallback onOpenSettings;

  @override
  Widget build(BuildContext context) {
    final themeColors = ProviderScope.containerOf(context, listen: false)
        .read(themeColorsProvider);
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 4, 16, 6),
      padding: const EdgeInsets.fromLTRB(12, 10, 6, 10),
      decoration: BoxDecoration(
        color: themeColors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: themeColors.divider.withValues(alpha: 0.5),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            Icons.info_outline_rounded,
            size: 18,
            color: themeColors.textSecondary,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final status in statuses)
                  Text(
                    '${status.provider.label}：${status.message ?? '获取失败'}',
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.45,
                      color: themeColors.textSecondary,
                    ),
                  ),
              ],
            ),
          ),
          TextButton(
            onPressed: onOpenSettings,
            style: TextButton.styleFrom(
              visualDensity: VisualDensity.compact,
              foregroundColor: themeColors.primary,
            ),
            child: const Text('账号登录'),
          ),
        ],
      ),
    );
  }
}

class _PlatformBadges extends StatelessWidget {
  const _PlatformBadges({required this.platforms});

  final List<LumeMusicProvider> platforms;

  @override
  Widget build(BuildContext context) {
    if (platforms.isEmpty) return const SizedBox.shrink();
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < platforms.length; i++) ...[
          if (i > 0) const SizedBox(width: 4),
          _PlatformBadge(provider: platforms[i]),
        ],
      ],
    );
  }
}

class _PlatformBadge extends StatelessWidget {
  const _PlatformBadge({required this.provider});

  final LumeMusicProvider provider;

  @override
  Widget build(BuildContext context) {
    final accent = provider == LumeMusicProvider.qq
        ? const Color(0xFF31C27C)
        : const Color(0xFFE60026);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        provider.shortLabel,
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w700,
          color: accent,
        ),
      ),
    );
  }
}

class _DailyScrollableMessage extends StatelessWidget {
  const _DailyScrollableMessage({
    required this.icon,
    required this.title,
    required this.message,
    required this.actionLabel,
    required this.onAction,
  });

  final IconData icon;
  final String title;
  final String message;
  final String actionLabel;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) => SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: constraints.maxHeight),
          child: _DailyMessage(
            icon: icon,
            title: title,
            message: message,
            actionLabel: actionLabel,
            onAction: onAction,
          ),
        ),
      ),
    );
  }
}

class _DailyMessage extends StatelessWidget {
  const _DailyMessage({
    required this.icon,
    required this.title,
    required this.message,
    required this.actionLabel,
    required this.onAction,
  });

  final IconData icon;
  final String title;
  final String message;
  final String actionLabel;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) {
    final colors = ProviderScope.containerOf(context, listen: false)
        .read(themeColorsProvider);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 52, color: colors.textHint),
            const SizedBox(height: 16),
            Text(
              title,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w700,
                color: colors.textPrimary,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              message,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13,
                height: 1.55,
                color: colors.textSecondary,
              ),
            ),
            const SizedBox(height: 18),
            FilledButton(
              onPressed: onAction,
              child: Text(actionLabel),
            ),
          ],
        ),
      ),
    );
  }
}
