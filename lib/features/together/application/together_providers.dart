import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../../lume_sources/data/lume_source_repository.dart';
import '../../player/application/playback_controller.dart';
import '../../player/domain/models/song.dart';
import '../../plugin/application/plugin_providers.dart';
import '../application/together_controller.dart';
import '../domain/room_models.dart';
import '../domain/track_key.dart';
import '../data/lan_discovery.dart';

const String _selfIdPrefsKey = 'lume.together.selfId';
const String _selfNamePrefsKey = 'lume.together.nickname';

/// 本机在房间里的稳定身份（装一次生成一次，重装才变）。
final togetherSelfIdProvider = FutureProvider<String>((ref) async {
  final prefs = await SharedPreferences.getInstance();
  final existing = prefs.getString(_selfIdPrefsKey);
  if (existing != null && existing.isNotEmpty) return existing;
  final id = const Uuid().v4();
  await prefs.setString(_selfIdPrefsKey, id);
  return id;
});

/// 昵称：存在本地，一起听里显示给房主/房客看。
final togetherSelfNameProvider = FutureProvider<String>((ref) async {
  final prefs = await SharedPreferences.getInstance();
  final nickname = prefs.getString(_selfNamePrefsKey)?.trim() ?? '';
  return nickname.isEmpty ? 'Lume 用户' : nickname;
});

Future<void> setTogetherSelfName(String name) async {
  final prefs = await SharedPreferences.getInstance();
  await prefs.setString(_selfNamePrefsKey, name.trim());
}

/// 把房间里的曲目在本地找回来：先查 Lume 规则源，再退回已装的 LX/Ceru 插件。
Future<Song?> resolveRoomTrack(Ref ref, RoomTrack track) async {
  final runtime = await LumeRuleRuntime.ensure();
  final direct = await runtime.findBestMatch(track.title, track.artist);
  if (direct != null) return direct;

  final manager = ref.read(musicSourceManagerProvider);
  final query = track.artist.isEmpty
      ? track.title
      : '${track.title} ${track.artist}';
  final sources = <String>['wy', 'tx', 'kw', 'kg', 'mg'];
  for (final source in sources) {
    try {
      final results = await manager.search(query, sourceId: source, limit: 12);
      if (results.isEmpty) continue;
      final wanted = TrackKey.build(title: track.title, artist: track.artist);
      for (final candidate in results) {
        final key = TrackKey.build(
          title: candidate.title,
          artist: candidate.artist,
        );
        final sameSong = TrackKey.looseEquals(key, wanted);
        final sameLength = track.durationMs <= 0 ||
            TrackDurationMatcher.close(candidate.duration * 1000, track.durationMs);
        if (sameSong && sameLength) return candidate;
      }
      // 退一步：标题完全一致也接受，宁可播错版本也别让房客一片安静。
      for (final candidate in results) {
        if (candidate.title.trim() == track.title.trim()) return candidate;
      }
    } catch (_) {}
  }
  return null;
}

final togetherControllerProvider =
    StateNotifierProvider<TogetherController, TogetherState>((ref) {
  final playback = ref.watch(playbackControllerProvider.notifier);
  final selfId = ref.watch(togetherSelfIdProvider).valueOrNull ?? 'local';
  final selfName = ref.watch(togetherSelfNameProvider).valueOrNull ?? 'Lume 用户';
  return TogetherController(
    playback: playback,
    resolveTrack: (track) => resolveRoomTrack(ref, track),
    selfId: selfId,
    selfName: selfName,
  );
}, name: 'togetherController');

/// 局域网房间扫描（只在「进房」页活着）。
final lanRoomsProvider = StreamProvider.autoDispose<List<DiscoveredRoom>>((ref) {
  final discovery = LanDiscovery();
  ref.onDispose(() => unawaited(discovery.dispose()));
  unawaited(discovery.start().catchError((Object _) {}));
  return discovery.rooms;
});

/// 给「进房」页一个默认端口/地址提示。
final togetherLanHintProvider = Provider<String>((ref) => '47821');
