import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/l10n.dart';
import '../../settings/application/settings_providers.dart';
import '../domain/models/dynamic_island_lyric_settings.dart';
import '../domain/models/lyric_line.dart';
import '../domain/models/song.dart';
import '../platform/dynamic_island_lyric_overlay.dart';
import 'dynamic_island_lyric_controller.dart';
import 'lyric_controller.dart';
import 'playback_controller.dart';

/// 灵动岛歌词的运行状态。
class DynamicIslandLyricStatus {
  const DynamicIslandLyricStatus({
    this.supported = false,
    this.permissionGranted = false,
    this.overlayShowing = false,
  });

  final bool supported;
  final bool permissionGranted;
  final bool overlayShowing;

  bool get usingNativeOverlay =>
      supported && permissionGranted && overlayShowing;

  DynamicIslandLyricStatus copyWith({
    bool? supported,
    bool? permissionGranted,
    bool? overlayShowing,
  }) {
    return DynamicIslandLyricStatus(
      supported: supported ?? this.supported,
      permissionGranted: permissionGranted ?? this.permissionGranted,
      overlayShowing: overlayShowing ?? this.overlayShowing,
    );
  }
}

/// 把「设置 + 播放状态 + 歌词」同步到 Android 悬浮胶囊 / iOS Live Activity。
class DynamicIslandLyricSyncController
    extends StateNotifier<DynamicIslandLyricStatus>
    with WidgetsBindingObserver {
  DynamicIslandLyricSyncController(this._ref)
    : super(const DynamicIslandLyricStatus()) {
    WidgetsBinding.instance.addObserver(this);
    unawaited(_bootstrap());
  }

  final Ref _ref;
  final DynamicIslandLyricOverlay _overlay = DynamicIslandLyricOverlay.instance;

  String? _lastLyricSignature;
  int _lastPushedIndex = -1;
  bool _pendingEnable = false;
  Timer? _syncTimer;
  int _lastObservedPositionMs = -1;
  String? _lyricLoadingSongId;
  DateTime? _lyricLoadingSince;
  bool _syncing = false;

  Future<void> _bootstrap() async {
    if (!_overlay.supported) {
      state = const DynamicIslandLyricStatus(supported: false);
      return;
    }
    await refreshPermission();
  }

  @override
  void dispose() {
    _stopSyncTimer();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(refreshPermission());
    }
  }

  Future<void> refreshPermission() async {
    if (!_overlay.supported) return;
    final granted = await _overlay.checkPermission();
    if (!mounted) return;
    state = state.copyWith(supported: true, permissionGranted: granted);
    if (!granted) {
      await _overlay.hide();
      _stopSyncTimer();
      if (mounted) state = state.copyWith(overlayShowing: false);
      return;
    }
    if (_pendingEnable) {
      _pendingEnable = false;
      _setEnable(true);
    }
    await syncVisibility();
  }

  Future<void> requestPermission() => _overlay.openPermissionSettings();

  /// 开启灵动岛歌词：先取权限，拿到权限后才真正开启。
  Future<void> enableDynamicIslandLyric() async {
    if (!_overlay.supported) {
      _setEnable(true);
      return;
    }
    if (await _overlay.checkPermission()) {
      _setEnable(true);
      await refreshPermission();
      return;
    }
    _pendingEnable = true;
    await _overlay.openPermissionSettings();
  }

  Future<void> disableDynamicIslandLyric() async {
    _pendingEnable = false;
    _setEnable(false);
  }

  void _setEnable(bool value) {
    updateDynamicIslandLyricSettings(
      _ref.read,
      (s) => s.copyWith(enable: value),
    );
  }

  void onSettingsChanged(
    DynamicIslandLyricSettings? previous,
    DynamicIslandLyricSettings next,
  ) {
    if (previous?.enable != next.enable) {
      unawaited(syncVisibility());
      return;
    }
    if (!state.usingNativeOverlay) return;
    final visibilityChanged =
        previous?.showTranslation != next.showTranslation ||
        previous?.showRoman != next.showRoman ||
        previous?.maxLineNum != next.maxLineNum;
    unawaited(_applyConfigAndMaybeLyric(next, visibilityChanged));
  }

  Future<void> _applyConfigAndMaybeLyric(
    DynamicIslandLyricSettings settings,
    bool visibilityChanged,
  ) async {
    await _overlay.updateConfig(settings);
    if (visibilityChanged) {
      await pushLyric(force: true);
    }
  }

  void onSongChanged() {
    _lastLyricSignature = null;
    _lastPushedIndex = -1;
    _lastObservedPositionMs = -1;
    ensureLyricsLoaded();
    unawaited(syncVisibility());
  }

  void onLyricChanged() {
    ensureLyricsLoaded();
    unawaited(pushLyric(force: true));
  }

  /// iOS 的 Live Activity 当前行由 Dart 侧计算，行变化时立刻刷新。
  void onActiveLineChanged() {
    if (!state.usingNativeOverlay || !_overlay.usesDartClock) return;
    unawaited(pushLyric(force: true));
  }

  void ensureLyricsLoaded() {
    if (!_ref.read(dynamicIslandLyricSettingsProvider).enable) return;
    final song = _ref.read(playbackControllerProvider).currentSong;
    if (song == null) return;
    final lyric = _ref.read(lyricControllerProvider);

    if (lyric.isLoading) {
      if (_lyricLoadingSongId != song.id) {
        _lyricLoadingSongId = song.id;
        _lyricLoadingSince = DateTime.now();
        return;
      }
      final since = _lyricLoadingSince;
      if (since == null ||
          DateTime.now().difference(since) < _lyricStuckTimeout) {
        return;
      }
    } else if (lyric.currentSongId == song.id) {
      _lyricLoadingSongId = null;
      _lyricLoadingSince = null;
      return;
    }

    _lyricLoadingSongId = song.id;
    _lyricLoadingSince = DateTime.now();
    unawaited(_ref.read(lyricControllerProvider.notifier).loadLyrics(song));
  }

  static const Duration _lyricStuckTimeout = Duration(seconds: 20);

  Future<void> syncVisibility() async {
    final settings = _ref.read(dynamicIslandLyricSettingsProvider);
    final song = _ref.read(playbackControllerProvider).currentSong;

    if (!settings.enable || song == null) {
      await _overlay.hide();
      _stopSyncTimer();
      if (mounted) state = state.copyWith(overlayShowing: false);
      _lastLyricSignature = null;
      return;
    }

    ensureLyricsLoaded();

    if (!_overlay.supported || !state.permissionGranted) {
      _stopSyncTimer();
      if (mounted) state = state.copyWith(overlayShowing: false);
      return;
    }

    final shown = await _overlay.show();
    if (!mounted) return;
    state = state.copyWith(overlayShowing: shown);
    if (!shown) {
      _stopSyncTimer();
      return;
    }

    await _overlay.updateConfig(settings);
    await pushLyric(force: true);
    await pushPlayState(force: true);
    _startSyncTimer();
  }

  Future<void> pushPlayState({bool force = false}) async {
    if (!state.usingNativeOverlay) return;
    final playback = _ref.read(playbackControllerProvider);
    final positionMs = playback.position.inMilliseconds;
    if (!force && positionMs == _lastObservedPositionMs) return;
    _lastObservedPositionMs = positionMs;
    await _overlay.setPlayState(
      positionMs: positionMs,
      isPlaying: playback.isPlaying,
    );
  }

  void _startSyncTimer() {
    _syncTimer?.cancel();
    _syncTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      unawaited(_periodicSync());
    });
  }

  void _stopSyncTimer() {
    _syncTimer?.cancel();
    _syncTimer = null;
  }

  Future<void> _periodicSync() async {
    if (!mounted || !state.usingNativeOverlay) return;
    if (_syncing) return;
    _syncing = true;
    try {
      ensureLyricsLoaded();
      await pushLyric();
      await pushPlayState();
    } finally {
      _syncing = false;
    }
  }

  Future<void> pushLyric({bool force = false}) async {
    if (!state.usingNativeOverlay) return;
    final playback = _ref.read(playbackControllerProvider);
    final song = playback.currentSong;
    if (song == null) return;

    final settings = _ref.read(dynamicIslandLyricSettingsProvider);
    final lines = _ref.read(dynamicIslandLyricLinesProvider);
    final ready = areLyricsReadyForDynamicIsland(
      song,
      _ref.read(lyricControllerProvider),
    );

    final signature =
        '${song.id}#${ready ? 1 : 0}#${lines.length}#'
        '${identityHashCode(lines)}#${settings.showTranslation}'
        '#${settings.showRoman}';
    if (!force && signature == _lastLyricSignature) return;
    _lastLyricSignature = signature;

    final payload = switch ((ready, lines.isEmpty)) {
      (false, _) => <LyricLine>[_placeholderLine(_loadingText(song))],
      (true, true) => <LyricLine>[_placeholderLine(tr('暂无歌词'))],
      (true, false) => lines,
    };

    final index = _ref.read(dynamicIslandLyricActiveIndexProvider);
    _lastPushedIndex = index < 0 ? 0 : index.clamp(0, payload.length - 1);
    await _overlay.updateLyric(
      lines: payload,
      activeIndex: _lastPushedIndex,
      showTranslation: settings.showTranslation,
      showRoman: settings.showRoman,
      title: song.title,
      artist: song.artist,
    );
    _lastObservedPositionMs = -1;
    await pushPlayState(force: true);
  }

  String _loadingText(Song song) {
    final title = song.title.trim();
    return title.isEmpty ? tr('歌词加载中') : title;
  }

  static LyricLine _placeholderLine(String text) => LyricLine(
    startTimeMs: 0,
    endTimeMs: 0,
    words: [LyricWord(word: text, startTimeMs: 0, endTimeMs: 0)],
  );
}

final dynamicIslandLyricSyncProvider =
    StateNotifierProvider<
      DynamicIslandLyricSyncController,
      DynamicIslandLyricStatus
    >((ref) {
      final controller = DynamicIslandLyricSyncController(ref);

      ref.listen(dynamicIslandLyricSettingsProvider, (previous, next) {
        controller.onSettingsChanged(previous, next);
      });
      ref.listen(playbackControllerProvider.select((s) => s.currentSong), (
        _,
        _,
      ) {
        controller.onSongChanged();
      });
      ref.listen(dynamicIslandLyricLinesProvider, (_, _) {
        controller.onLyricChanged();
      });
      ref.listen(dynamicIslandLyricActiveIndexProvider, (_, _) {
        controller.onActiveLineChanged();
      });
      ref.listen(playbackControllerProvider.select((s) => s.isPlaying), (_, _) {
        unawaited(controller.pushPlayState(force: true));
      });
      return controller;
    });
