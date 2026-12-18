import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../domain/models/recognize_result.dart';

/// AudD.io 听歌识曲服务。
///
/// 直接把短音频片段以 multipart 上传，不依赖 WebView、WASM 或音乐平台插件。
/// token 为空时使用 AudD 官方试用 token「test」；可在设置里换成自己的 token。
class AuddRecognitionService {
  /// AudD 官方公开试用 token，可在 https://audd.io 申请正式 token 替换。
  static const String trialToken = 'test';

  static const String _endpoint = 'https://api.audd.io/';

  final http.Client _client;
  final String Function() _tokenProvider;
  final bool Function() _fallbackEnabled;

  AuddRecognitionService({
    http.Client? client,
    String Function()? tokenProvider,
    bool Function()? fallbackEnabled,
  }) : _client = client ?? http.Client(),
       _tokenProvider = tokenProvider ?? (() => ''),
       _fallbackEnabled = fallbackEnabled ?? (() => true);

  bool get fallbackEnabled => _fallbackEnabled();

  String get _token {
    final t = _tokenProvider().trim();
    return t.isEmpty ? trialToken : t;
  }

  /// 将 8kHz 单声道 PCM 编码为 WAV（PCM16），供 AudD 上传。
  static Uint8List encodeWav(Float64List pcm, {int sampleRate = 8000}) {
    final dataBytes = pcm.length * 2;
    final wav = Uint8List(44 + dataBytes);
    final data = ByteData.sublistView(wav);
    wav.setAll(0, ascii.encode('RIFF'));
    data.setUint32(4, 36 + dataBytes, Endian.little);
    wav.setAll(8, ascii.encode('WAVEfmt '));
    data.setUint32(16, 16, Endian.little);
    data.setUint16(20, 1, Endian.little); // PCM
    data.setUint16(22, 1, Endian.little); // mono
    data.setUint32(24, sampleRate, Endian.little);
    data.setUint32(28, sampleRate * 2, Endian.little); // byte rate
    data.setUint16(32, 2, Endian.little); // block align
    data.setUint16(34, 16, Endian.little); // bits per sample
    wav.setAll(36, ascii.encode('data'));
    data.setUint32(40, dataBytes, Endian.little);
    // 写进预分配的 Uint8List，避免每个采样点分配临时 List。
    var offset = 44;
    for (var i = 0; i < pcm.length; i++) {
      final sample = pcm[i];
      final safe = sample.isNaN ? 0.0 : sample.clamp(-1.0, 1.0);
      final v = (safe * 32767).round();
      wav[offset++] = v & 0xff;
      wav[offset++] = (v >> 8) & 0xff;
    }
    return wav;
  }

  /// 上传 PCM 片段到 AudD 并解析为 [RecognizeResult] 列表。
  ///
  /// 返回空列表表示 AudD 也没识别出来；抛异常表示网络/服务不可用。
  Future<List<RecognizeResult>> recognizePcm(
    Float64List pcm, {
    int sampleRate = 8000,
  }) async {
    if (!fallbackEnabled) return const [];
    final wav = encodeWav(pcm, sampleRate: sampleRate);
    return _upload(
      http.MultipartRequest('POST', Uri.parse(_endpoint))
        ..fields['api_token'] = _token
        ..fields['return'] = 'apple_music,spotify'
        ..files.add(
          http.MultipartFile.fromBytes('file', wav, filename: 'snippet.wav'),
        ),
    );
  }

  /// 直接上传用户选择的原始音频片段（mp3 / m4a / flac / wav 等）。
  ///
  /// 服务端负责解码；客户端不再按 WAV 头强行解析整份文件。
  Future<List<RecognizeResult>> recognizeFileBytes(
    Uint8List bytes, {
    required String filename,
  }) async {
    if (!fallbackEnabled) return const [];
    return _upload(
      http.MultipartRequest('POST', Uri.parse(_endpoint))
        ..fields['api_token'] = _token
        ..fields['return'] = 'apple_music,spotify'
        ..files.add(
          http.MultipartFile.fromBytes(
            'file',
            bytes,
            filename: filename.isEmpty ? 'snippet.bin' : filename,
          ),
        ),
    );
  }

  Future<List<RecognizeResult>> _upload(http.MultipartRequest request) async {
    debugPrint('[Audd] uploading ${request.files.first.length} bytes');
    final streamed = await _client
        .send(request)
        .timeout(const Duration(seconds: 25));
    final body = await streamed.stream.toBytes().timeout(
      const Duration(seconds: 25),
    );
    if (streamed.statusCode != 200) {
      throw http.ClientException('AudD HTTP ${streamed.statusCode}');
    }
    return parseResponse(utf8.decode(body));
  }

  /// 解析 AudD 响应。
  ///
  /// 成功结构：
  /// ```json
  /// {"status":"success","result":{"artist":"...","title":"...",
  ///  "album":"...","artwork":"...","apple_music":{...}}}
  /// ```
  /// result 为 null 表示未识别到歌曲。
  static List<RecognizeResult> parseResponse(String body) {
    dynamic decoded;
    try {
      decoded = jsonDecode(body);
    } on FormatException catch (e) {
      debugPrint('[Audd] bad json: $e');
      return const [];
    }
    if (decoded is! Map<String, dynamic>) return const [];
    if (decoded['status'] != 'success') return const [];
    final result = decoded['result'];
    if (result is! Map<String, dynamic>) return const [];
    final title = result['title']?.toString().trim() ?? '';
    if (title.isEmpty) return const [];
    final artist = result['artist']?.toString().trim() ?? '';
    final album = result['album']?.toString().trim() ?? '';
    String artwork = result['artwork']?.toString().trim() ?? '';
    if (artwork.isEmpty && result['apple_music'] is Map) {
      final am = result['apple_music'] as Map<String, dynamic>;
      final art = am['artwork'];
      if (art is Map) {
        artwork = art['url']?.toString() ?? '';
      }
      if (artwork.isEmpty) {
        artwork = am['artworkUrl100']?.toString() ?? '';
      }
    }
    if (artwork.isEmpty && result['spotify'] is Map) {
      final spotify = result['spotify'] as Map<String, dynamic>;
      final album = spotify['album'];
      if (album is Map && album['images'] is List) {
        final images = album['images'] as List;
        if (images.isNotEmpty && images.first is Map) {
          artwork = (images.first as Map)['url']?.toString() ?? '';
        }
      }
    }
    return [
      RecognizeResult(
        songmid: 'audd-$title',
        name: title,
        singer: artist,
        albumName: album,
        albumId: '',
        source: 'audd',
        interval: '--/--',
        img: artwork,
        types: const [],
      ),
    ];
  }

  void dispose() {
    _client.close();
  }
}
