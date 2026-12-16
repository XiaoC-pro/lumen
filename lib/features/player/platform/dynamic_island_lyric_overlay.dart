import 'dart:io';

import 'package:flutter/services.dart';

import '../domain/models/dynamic_island_lyric_settings.dart';
import '../domain/models/lyric_line.dart';

/// 灵动岛歌词的原生通道封装。
///
/// Android：`DynamicIslandLyricOverlayHandler.kt`（顶部胶囊悬浮窗）。
/// iOS：`DynamicIslandLyricHandler.swift` + ActivityKit Live Activity。
class DynamicIslandLyricOverlay {
  DynamicIslandLyricOverlay._();

  static final DynamicIslandLyricOverlay instance =
      DynamicIslandLyricOverlay._();

  static const MethodChannel _channel = MethodChannel(
    'com.mintmusic/dynamic_island_lyric',
  );

  /// 2025 年以后的设备均支持灵动岛 / 适配布局；仅移动端提供。
  bool get supported => Platform.isAndroid || Platform.isIOS;

  /// iOS 的 Live Activity 由 Dart 侧计算当前歌词行；Android 由原生时钟自行推进。
  bool get usesDartClock => Platform.isIOS;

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
        'playedColor': settings.playedColor,
        'unplayColor': settings.unplayColor,
        'showTranslation': settings.showTranslation,
        'showRoman': settings.showRoman,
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
    required bool showRoman,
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
                'roman': line.romanLyric?.trim(),
              },
            )
            .toList(growable: false),
        'activeIndex': activeIndex,
        'showTranslation': showTranslation,
        'showRoman': showRoman,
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
  }) async {
    if (!supported) return;
    try {
      await _channel.invokeMethod<void>('setPlayState', {
        'positionMs': positionMs,
        'isPlaying': isPlaying,
      });
    } on PlatformException {
      // 忽略
    } on MissingPluginException {
      // 忽略
    }
  }
}
