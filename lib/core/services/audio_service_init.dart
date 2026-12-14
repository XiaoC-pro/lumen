import 'package:audio_service/audio_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../features/player/platform/audio_handler.dart';

MusicAudioHandler? _audioHandler;

/// 音频服务是否已经初始化成功。
///
/// `initAudioService()` 失败或超时（比如国产 ROM 上 AudioService 绑定慢）时
/// [_audioHandler] 会一直是 null，此时任何 `ref.read(playbackControllerProvider)`
/// 都会抛 StateError。release 包里这个异常会变成一块灰色空屏，所以 UI 层先用
/// 这个标志判断一下，没就绪就先不画播放器。
bool get isAudioServiceReady => _audioHandler != null;

MusicAudioHandler get audioHandler {
  if (_audioHandler == null) {
    throw StateError('AudioService 未初始化，请先调用 initAudioService()');
  }
  return _audioHandler!;
}

Future<void> initAudioService() async {
  debugPrint('[AudioService] 开始初始化');
  
  _audioHandler = await AudioService.init(
    builder: () => MusicAudioHandler(),
    config: AudioServiceConfig(
      androidNotificationChannelId: 'com.mintmusic.channel.audio',
      androidNotificationChannelName: '音乐播放',
      androidNotificationOngoing: true,
      androidNotificationIcon: 'mipmap/logo',
      androidShowNotificationBadge: false,
      notificationColor: const Color(0xFF1DB954),
    ),
  );
  
  debugPrint('[AudioService] 初始化完成');
}
