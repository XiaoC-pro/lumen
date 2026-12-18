import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/l10n/l10n.dart';
import 'package:file_picker/file_picker.dart';
import '../data/audio_processor.dart';
import '../data/audd_recognition_service.dart';
import '../domain/models/recognize_result.dart';
import '../../settings/application/settings_providers.dart';

enum RecognizeStatus {
  idle,
  initializing,
  recording,
  processing,
  uploading,
  success,
  failed,
}

class RecognizeState {
  final RecognizeStatus status;
  final int elapsedSeconds;
  final List<RecognizeResult> results;
  final String? errorMessage;

  const RecognizeState({
    this.status = RecognizeStatus.idle,
    this.elapsedSeconds = 0,
    this.results = const [],
    this.errorMessage,
  });

  RecognizeState copyWith({
    RecognizeStatus? status,
    int? elapsedSeconds,
    List<RecognizeResult>? results,
    String? errorMessage,
  }) {
    return RecognizeState(
      status: status ?? this.status,
      elapsedSeconds: elapsedSeconds ?? this.elapsedSeconds,
      results: results ?? this.results,
      errorMessage: errorMessage ?? this.errorMessage,
    );
  }
}

/// 听歌识曲状态管理。
///
/// 采用「本地录音 → AudD 识别」的直达链路：录音时不再初始化 WebView/WASM
/// 指纹模块，也不会在每次切片时阻塞 UI isolate。录音到 10 秒自动结束，
/// 用户也可以提前点停止；上传成功后立即展示结果。
class RecognizeNotifier extends StateNotifier<RecognizeState> {
  final AudioProcessor _processor = AudioProcessor();
  final AuddRecognitionService _audd;
  Timer? _timer;
  bool _active = false;
  int _session = 0;

  static const int _maxDuration = 10;
  static const int _minDuration = 2;
  static const int _maxFileBytes = 16 * 1024 * 1024;

  RecognizeNotifier({AuddRecognitionService? audd})
    : _audd = audd ?? AuddRecognitionService(),
      super(const RecognizeState());

  bool get isRecording => _active;

  Future<bool> requestPermission() async {
    if (_active) return false;
    try {
      final granted = await _processor.requestPermission().timeout(
        const Duration(seconds: 8),
      );
      if (!granted) {
        state = state.copyWith(
          status: RecognizeStatus.failed,
          errorMessage: tr('需要麦克风权限才能进行识别'),
        );
      }
      return granted;
    } catch (e) {
      debugPrint('[Recognize] permission error: $e');
      state = state.copyWith(
        status: RecognizeStatus.failed,
        errorMessage: tr('请求麦克风权限失败，请稍后重试'),
      );
      return false;
    }
  }

  /// 立即开始录音。初始化不再等待任何重型模块。
  Future<void> startRecording() async {
    if (_active) return;
    _active = true;
    final session = ++_session;
    _timer?.cancel();
    _timer = null;
    state = state.copyWith(
      status: RecognizeStatus.initializing,
      elapsedSeconds: 0,
      results: [],
      errorMessage: null,
    );

    try {
      await _processor.startRecording().timeout(const Duration(seconds: 8));
      if (!_active || session != _session) {
        await _safeStopRecording();
        return;
      }

      // 录音开始后再设置一次倒计时，避免原生初始化较慢时首个计时点偏晚。
      _timer?.cancel();
      _timer = null;
      state = state.copyWith(status: RecognizeStatus.recording);
      final watch = Stopwatch()..start();
      _timer?.cancel();
      _timer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!_active || session != _session) return;
        final elapsed = watch.elapsed.inSeconds > _maxDuration
            ? _maxDuration
            : watch.elapsed.inSeconds;
        state = state.copyWith(elapsedSeconds: elapsed);
        if (elapsed >= _maxDuration) {
          _timer?.cancel();
          _timer = null;
          unawaited(stopAndRecognize());
        }
      });
    } catch (e) {
      debugPrint('[Recognize] startRecording failed: $e');
      if (session == _session) {
        _active = false;
        unawaited(_safeStopRecording());
        state = state.copyWith(
          status: RecognizeStatus.failed,
          errorMessage: tr('启动录音失败，请检查麦克风是否被占用'),
        );
      }
    }
  }

  /// 停止录音并把一段完整的 PCM 交给 AudD。
  Future<void> stopAndRecognize() async {
    if (!_active) return;
    _active = false;
    final session = _session;
    _timer?.cancel();
    _timer = null;
    state = state.copyWith(status: RecognizeStatus.processing);

    try {
      await _processor.stopRecording().timeout(const Duration(seconds: 4));
    } catch (e) {
      debugPrint('[Recognize] stop recorder error: $e');
    }
    if (session != _session) return;

    final pcm = _processor.getPcm8kFromBuffer(maxSeconds: _maxDuration);
    final seconds = pcm.length / 8000.0;
    if (seconds < _minDuration) {
      state = state.copyWith(
        status: RecognizeStatus.failed,
        errorMessage: tr('录音时间过短，请靠近音源再试'),
      );
      return;
    }

    state = state.copyWith(status: RecognizeStatus.uploading);
    try {
      final results = await _audd
          .recognizePcm(pcm)
          .timeout(const Duration(seconds: 28));
      if (session != _session) return;
      if (results.isNotEmpty) {
        state = state.copyWith(
          status: RecognizeStatus.success,
          results: results,
        );
      } else {
        state = state.copyWith(
          status: RecognizeStatus.failed,
          errorMessage: tr('未能识别到歌曲，请靠近音源或换一段副歌重试'),
        );
      }
    } on TimeoutException {
      if (session == _session) {
        state = state.copyWith(
          status: RecognizeStatus.failed,
          errorMessage: tr('识别请求超时，请检查网络后重试'),
        );
      }
    } catch (e) {
      debugPrint('[Recognize] request failed: $e');
      if (session == _session) {
        state = state.copyWith(
          status: RecognizeStatus.failed,
          errorMessage: tr('识别失败，请检查网络或稍后重试'),
        );
      }
    }
  }

  /// 选择音频文件后直接上传，服务端兼容 MP3 / M4A / FLAC / WAV 等格式。
  Future<void> recognizeFromFile() async {
    if (_active) return;
    final session = ++_session;
    try {
      final picked = await FilePicker.platform.pickFiles(
        type: FileType.audio,
        allowMultiple: false,
        withData: false,
      );
      if (picked == null || picked.files.isEmpty) return;
      final file = picked.files.first;
      if (file.size > _maxFileBytes) {
        if (session == _session) {
          state = state.copyWith(
            status: RecognizeStatus.failed,
            errorMessage: tr('文件过大，请选择 16MB 以内的音频片段'),
          );
        }
        return;
      }
      final path = file.path;
      if (path == null || path.isEmpty) {
        if (session == _session) {
          state = state.copyWith(
            status: RecognizeStatus.failed,
            errorMessage: tr('读取音频文件失败'),
          );
        }
        return;
      }
      if (session != _session) return;
      state = state.copyWith(
        status: RecognizeStatus.processing,
        elapsedSeconds: 0,
        results: [],
        errorMessage: null,
      );
      final bytes = await File(path).readAsBytes();
      if (session != _session) return;
      if (bytes.isEmpty) {
        state = state.copyWith(
          status: RecognizeStatus.failed,
          errorMessage: tr('音频文件为空'),
        );
        return;
      }
      state = state.copyWith(status: RecognizeStatus.uploading);
      final results = await _audd
          .recognizeFileBytes(bytes, filename: file.name)
          .timeout(const Duration(seconds: 32));
      if (session != _session) return;
      if (results.isNotEmpty) {
        state = state.copyWith(
          status: RecognizeStatus.success,
          results: results,
        );
      } else {
        state = state.copyWith(
          status: RecognizeStatus.failed,
          errorMessage: tr('未能识别到歌曲，请换一段清晰的音频片段重试'),
        );
      }
    } on TimeoutException {
      if (session == _session) {
        state = state.copyWith(
          status: RecognizeStatus.failed,
          errorMessage: tr('识别请求超时，请检查网络后重试'),
        );
      }
    } catch (e) {
      debugPrint('[Recognize] file recognition failed: $e');
      if (session == _session) {
        state = state.copyWith(
          status: RecognizeStatus.failed,
          errorMessage: tr('识别失败，请检查网络或稍后重试'),
        );
      }
    }
  }

  Future<void> cancelRecording() async {
    _session++;
    _active = false;
    _timer?.cancel();
    _timer = null;
    await _safeStopRecording();
    state = const RecognizeState();
  }

  Future<void> _safeStopRecording() async {
    try {
      await _processor.stopRecording().timeout(const Duration(seconds: 4));
    } catch (e) {
      debugPrint('[Recognize] stop recorder error: $e');
    }
  }

  void backToInitial() {
    _session++;
    _active = false;
    _timer?.cancel();
    _timer = null;
    state = const RecognizeState();
  }

  @override
  void dispose() {
    _session++;
    _active = false;
    _timer?.cancel();
    _timer = null;
    _processor.dispose();
    _audd.dispose();
    super.dispose();
  }
}

final recognizeProvider =
    StateNotifierProvider<RecognizeNotifier, RecognizeState>((ref) {
      return RecognizeNotifier(
        audd: AuddRecognitionService(
          tokenProvider: () => ref.read(auddTokenProvider),
          fallbackEnabled: () => ref.read(auddFallbackProvider),
        ),
      );
    });
