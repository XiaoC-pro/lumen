import 'dart:io';

import 'package:flutter/services.dart';

import '../domain/models/dynamic_island_lyric_settings.dart';
import '../domain/models/lyric_line.dart';

/// 灵动岛 / 画中画歌词的原生通道封装。
///
/// Android：`DynamicIslandLyricOverlayHandler.kt`（顶部胶囊悬浮窗）。
/// iOS：`PictureInPictureLyricHandler.swift` + 原生采样缓冲画中画。
class DynamicIslandLyricOverlay {
  DynamicIslandLyricOverlay._() {
    _channel.setMethodCallHandler(_handleNativeCall);
  }

  static final DynamicIslandLyricOverlay instance =
      DynamicIslandLyricOverlay._();

  static const MethodChannel _channel = MethodChannel(
    'com.mintmusic/dynamic_island_lyric',
  );

  /// 仅移动端提供；iOS 端实际可用性由原生 `checkPermission` 根据系统能力返回。
  bool get supported => Platform.isAndroid || Platform.isIOS;

  /// 兼容旧调用方：Android 胶囊与 iOS 画中画现在都由原生时钟推进。
  bool get usesDartClock => false;

  /// Android 需要悬浮窗授权；iOS 画中画由系统能力决定是否可用，没有额外权限页。
  bool get requiresPermission => Platform.isAndroid;

  /// 画中画窗口中的播放 / 暂停按钮回调。
  void Function(bool playing)? onPlaybackRequested;

  Future<Object?> _handleNativeCall(MethodCall call) async {
    if (call.method == 'onPlaybackRequested') {
      final args = call.arguments;
      if (args is Map) {
        onPlaybackRequested?.call(args['playing'] == true);
      }
    }
    return null;
  }

  Future<bool> checkPermission() async {
    if (!supported) return false;
    try {
      return await _channel.invokeMethod<bool>('checkPermission') ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  Future<void> openPermissionSettings() async {
    if (!supported) return;
    try {
      await _channel.invokeMethod<void>('openPermissionSettings');
    } on PlatformException {
      // 忽略：用户可以在系统设置里手动授权。
    } on MissingPluginException {
      // 忽略
    }
  }

  Future<bool> isShowing() async {
    if (!supported) return false;
    try {
      return await _channel.invokeMethod<bool>('isShowing') ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  Future<bool> show() async {
    if (!supported) return false;
    try {
      return await _channel.invokeMethod<bool>('show') ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  Future<void> hide() async {
    if (!supported) return;
    try {
      await _channel.invokeMethod<void>('hide');
    } on PlatformException {
      // 忽略
    } on MissingPluginException {
      // 忽略
    }
  }

  Future<void> updateConfig(DynamicIslandLyricSettings settings) async {
    if (!supported) return;
    try {
      await _channel.invokeMethod<void>('updateConfig', {
        'maxLineNum': settings.maxLineNum,
        'fontSize': settings.fontSize,
        'opacityPercent': settings.opacityPercent,
        // iOS 6.9.0 retires manual window/font scaling. Keep the legacy key
        // populated (at its neutral value) for Android-era channel parity.
        'windowScalePercent': Platform.isIOS
            ? 100
            : settings.windowScalePercent,
        'playedColor': settings.playedColor,
        'unplayColor': settings.unplayColor,
        'showTranslation': settings.showTranslation,
      });
    } on PlatformException {
      // 忽略
    } on MissingPluginException {
      // 忽略
    }
  }

  Future<void> updateLyric({
    required List<LyricLine> lines,
    required int activeIndex,
    required bool showTranslation,
    required String title,
    required String artist,
  }) async {
    if (!supported) return;
    try {
      await _channel.invokeMethod<void>('updateLyric', {
        'lines': lines
            .map(
              (line) => {
                'time': line.startTimeMs,
                'text': line.plainText.trim(),
                'translation': line.translatedLyric?.trim(),
              },
            )
            .toList(growable: false),
        'activeIndex': activeIndex,
        'showTranslation': showTranslation,
        'title': title,
        'artist': artist,
      });
    } on PlatformException {
      // 忽略
    } on MissingPluginException {
      // 忽略
    }
  }

  Future<void> setPlayState({
    required int positionMs,
    required bool isPlaying,
    double playbackRate = 1.0,
    int durationMs = 0,
    bool discontinuous = false,
  }) async {
    if (!supported) return;
    try {
      await _channel.invokeMethod<void>('setPlayState', {
        'positionMs': positionMs,
        'isPlaying': isPlaying,
        'playbackRate': playbackRate,
        'durationMs': durationMs,
        'discontinuous': discontinuous,
      });
    } on PlatformException {
      // 忽略
    } on MissingPluginException {
      // 忽略
    }
  }
}
