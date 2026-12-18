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

/// 把「设置 + 播放状态 + 歌词」同步到 Android 悬浮胶囊 / iOS 画中画歌词。
class DynamicIslandLyricSyncController
    extends StateNotifier<DynamicIslandLyricStatus>
    with WidgetsBindingObserver {
  DynamicIslandLyricSyncController(this._ref)
    : super(const DynamicIslandLyricStatus()) {
    _overlay.onPlaybackRequested = _nativePlaybackHandler;
    WidgetsBinding.instance.addObserver(this);
    unawaited(_bootstrap());
  }

  final Ref _ref;
  final DynamicIslandLyricOverlay _overlay = DynamicIslandLyricOverlay.instance;
  late final void Function(bool playing) _nativePlaybackHandler =
      _handleNativePlaybackRequest;

  String? _lastLyricSignature;
  int _lastPushedIndex = -1;
  bool _pendingEnable = false;
  Timer? _syncTimer;
  int _lastObservedPositionMs = -1;
  bool? _lastObservedIsPlaying;
  double? _lastObservedRate;
  int? _lastObservedDurationMs;
  int? _lastPositionSampleMs;
  DateTime? _lastPositionSampleAt;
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
    if (_overlay.onPlaybackRequested == _nativePlaybackHandler) {
      _overlay.onPlaybackRequested = null;
    }
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  double _currentPlaybackRate() {
    return _ref.read(playbackSpeedProvider).clamp(0.1, 4.0).toDouble();
  }

  void _handleNativePlaybackRequest(bool playing) {
    if (!mounted) return;
    final playback = _ref.read(playbackControllerProvider);
    if (playback.isPlaying == playing) return;
    final notifier = _ref.read(playbackControllerProvider.notifier);
    if (playing) {
      unawaited(notifier.play());
    } else {
      unawaited(notifier.pause());
    }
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
    if (!granted && !_overlay.requiresPermission) {
      // iOS：checkPermission 返回的是系统画中画能力，而不是待授权状态。
      await _overlay.hide();
      _stopSyncTimer();
      if (mounted) {
        state = state.copyWith(
          supported: false,
          permissionGranted: false,
          overlayShowing: false,
        );
      }
      return;
    }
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
    final granted = await _overlay.checkPermission();
    if (!mounted) return;
    if (granted) {
      state = state.copyWith(supported: true, permissionGranted: true);
      _setEnable(true);
      return;
    }
    if (!_overlay.requiresPermission) {
      state = state.copyWith(supported: false, permissionGranted: false);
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
    _lastObservedIsPlaying = null;
    _lastObservedRate = null;
    _lastObservedDurationMs = null;
    _lastPositionSampleMs = null;
    _lastPositionSampleAt = null;
    ensureLyricsLoaded();
    unawaited(syncVisibility());
  }

  void onLyricChanged() {
    ensureLyricsLoaded();
    unawaited(pushLyric(force: true));
  }

  /// 旧版 iOS Live Activity 的钩子；画中画歌词由原生时钟自行推进并高亮当前行。
  void onActiveLineChanged() {
    if (!state.usingNativeOverlay || !_overlay.usesDartClock) return;
    unawaited(pushLyric(force: true));
  }

  /// 检测进度条拖动、循环回到开头等不连续跳变并立即校时。
  void onPlaybackPositionChanged() {
    if (!state.usingNativeOverlay) return;
    final playback = _ref.read(playbackControllerProvider);
    final positionMs = playback.position.inMilliseconds;
    final now = DateTime.now();
    final previousMs = _lastPositionSampleMs;
    final previousAt = _lastPositionSampleAt;
    _lastPositionSampleMs = positionMs;
    _lastPositionSampleAt = now;
    if (previousMs == null || previousAt == null) return;

    final deltaMs = positionMs - previousMs;
    final elapsedMs = now.difference(previousAt).inMilliseconds;
    final advancing = playback.isPlaying && !playback.isLoading;
    final expectedDeltaMs = advancing
        ? elapsedMs * _currentPlaybackRate()
        : 0.0;
    final driftMs = (deltaMs - expectedDeltaMs).abs();
    final seekedWhilePlaying = advancing && driftMs > 450;
    final pausedPositionChanged = !playback.isPlaying && deltaMs != 0;
    if (seekedWhilePlaying || pausedPositionChanged) {
      unawaited(pushPlayState(force: true, discontinuous: true));
    }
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
    await pushPlayState(force: true, discontinuous: true);
    _startSyncTimer();
  }

  Future<void> pushPlayState({
    bool force = false,
    bool discontinuous = false,
  }) async {
    if (!state.usingNativeOverlay) return;
    final playback = _ref.read(playbackControllerProvider);
    final positionMs = playback.position.inMilliseconds;
    final isPlaying = playback.isPlaying;
    final playbackRate = _currentPlaybackRate();
    final durationMs = playback.duration.inMilliseconds;
    if (!force &&
        positionMs == _lastObservedPositionMs &&
        isPlaying == _lastObservedIsPlaying &&
        playbackRate == _lastObservedRate &&
        durationMs == _lastObservedDurationMs) {
      return;
    }
    _lastObservedPositionMs = positionMs;
    _lastObservedIsPlaying = isPlaying;
    _lastObservedRate = playbackRate;
    _lastObservedDurationMs = durationMs;
    await _overlay.setPlayState(
      positionMs: positionMs,
      isPlaying: isPlaying,
      playbackRate: playbackRate,
      durationMs: durationMs,
      discontinuous: discontinuous,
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
        '${identityHashCode(lines)}#${settings.showTranslation}';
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
      ref.listen(playbackControllerProvider.select((s) => s.position), (_, _) {
        controller.onPlaybackPositionChanged();
      });
      ref.listen(playbackSpeedProvider, (_, _) {
        unawaited(controller.pushPlayState(force: true));
      });
      return controller;
    });
