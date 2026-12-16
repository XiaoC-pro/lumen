import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../settings/application/settings_providers.dart';
import '../domain/models/dynamic_island_lyric_settings.dart';
import '../domain/models/lyric_line.dart';
import '../domain/models/song.dart';
import 'lyric_controller.dart';
import 'playback_controller.dart';

/// 当前播放进度对应的歌词行下标。
///
/// 播放进度每 200ms 才会推一次，这里把它收敛成一个 int：只有当前行真的
/// 变化时才通知监听者，避免灵动岛每 200ms 重发一次歌词。
final dynamicIslandLyricActiveIndexProvider = Provider<int>((ref) {
  final enabled = ref.watch(
    dynamicIslandLyricSettingsProvider.select((s) => s.enable),
  );
  if (!enabled) return -1;
  final lines = ref.watch(dynamicIslandLyricLinesProvider);
  if (lines.isEmpty) return -1;
  final positionMs = ref.watch(
    playbackControllerProvider.select((s) => s.position.inMilliseconds),
  );
  final index = lines.lastIndexWhere((line) => line.startTimeMs <= positionMs);
  return index < 0 ? 0 : index;
});

/// 灵动岛歌词使用的歌词行。
///
/// 只在开启时订阅 [lyricControllerProvider]，未开启时不额外触发歌词加载。
final dynamicIslandLyricLinesProvider = Provider<List<LyricLine>>((ref) {
  final enabled = ref.watch(
    dynamicIslandLyricSettingsProvider.select((s) => s.enable),
  );
  if (!enabled) return const [];
  final song = ref.watch(
    playbackControllerProvider.select((s) => s.currentSong),
  );
  final lyric = ref.watch(lyricControllerProvider);
  if (!areLyricsReadyForDynamicIsland(song, lyric)) return const [];
  return lyric.lines;
});

/// 判断歌词状态是否可以展示给灵动岛（纯函数，便于测试）。
bool areLyricsReadyForDynamicIsland(Song? song, LyricState lyric) {
  if (song == null) return false;
  if (lyric.isLoading) return false;
  if (lyric.currentSongId != song.id) return false;
  if (lyric.currentSongSource != null &&
      song.source != null &&
      lyric.currentSongSource != song.source) {
    return false;
  }
  return true;
}

typedef ProviderReader = T Function<T>(ProviderListenable<T> provider);

/// 更新灵动岛歌词配置：先更新内存态，再异步落盘。
void updateDynamicIslandLyricSettings(
  ProviderReader read,
  DynamicIslandLyricSettings Function(DynamicIslandLyricSettings current)
  update,
) {
  final current = read(dynamicIslandLyricSettingsProvider);
  final next = update(current);
  if (next == current) return;
  read(dynamicIslandLyricSettingsProvider.notifier).state = next;
  unawaited(_saveDynamicIslandLyricSettings(read, next));
}

Future<void> _saveDynamicIslandLyricSettings(
  ProviderReader read,
  DynamicIslandLyricSettings settings,
) async {
  try {
    final svc = await read(settingsServiceProvider.future);
    await svc.setDynamicIslandLyricSettings(settings.encode());
  } catch (_) {
    // 持久化失败不影响本次会话内的显示。
  }
}
