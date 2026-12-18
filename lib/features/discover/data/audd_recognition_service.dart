import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../../settings/application/settings_providers.dart';
import '../domain/models/recognize_result.dart';

/// AudD.io 识别兜底服务。
///
/// AudD 接收 15 秒左右的音频片段（multipart 上传），返回 artist/title/album
/// 等元数据。它不依赖音频指纹 WASM，所以在 AFP 初始化失败或插件识别无果时
/// 作为兜底路径。
///
/// token 为空时使用 AudD 官方公开试用 token「test-token」（有配额限制，
/// 可在设置里换成自己的付费 token）。
class AuddRecognitionService {
  /// AudD 官方公开试用 token，可在 https://audd.io 申请正式 token 替换。
  static const String trialToken = 'test-token';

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
    final header = BytesBuilder();
    void le32(int v) => header.add([
          v & 0xff,
          (v >> 8) & 0xff,
          (v >> 16) & 0xff,
          (v >> 24) & 0xff,
        ]);
    void le16(int v) => header.add([v & 0xff, (v >> 8) & 0xff]);
    header.add(utf8.encode('RIFF'));
    le32(36 + dataBytes);
    header.add(utf8.encode('WAVE'));
    header.add(utf8.encode('fmt '));
    le32(16);
    le16(1); // PCM
    le16(1); // mono
    le32(sampleRate);
    le32(sampleRate * 2); // byte rate
    le16(2); // block align
    le16(16); // bits per sample
    header.add(utf8.encode('data'));
    le32(dataBytes);
    final body = BytesBuilder();
    body.add(header.takeBytes());
    for (final sample in pcm) {
      final clamped = sample.clamp(-1.0, 1.0);
      final v = (clamped * 32767).round();
      body.add([v & 0xff, (v >> 8) & 0xff]);
    }
    return body.takeBytes();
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
    final request = http.MultipartRequest('POST', Uri.parse(_endpoint))
      ..fields['api_token'] = _token
      ..fields['return'] = 'apple_music,spotify'
      ..files.add(
        http.MultipartFile.fromBytes(
          'file',
          wav,
          filename: 'snippet.wav',
        ),
      );
    debugPrint('[Audd] uploading ${wav.length} bytes, token=${_token}');
    final streamed = await _client
        .send(request)
        .timeout(const Duration(seconds: 20));
    final body = await streamed.stream
        .toBytes()
        .timeout(const Duration(seconds: 20));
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
    if (decoded['status'] != 'success') {
      debugPrint('[Audd] status=${decoded['status']} err=${decoded['error']}');
      return const [];
    }
    final result = decoded['result'];
    if (result is! Map<String, dynamic>) return const [];
    final title = result['title']?.toString().trim() ?? '';
    if (title.isEmpty) return const [];
    final artist = result['artist']?.toString().trim() ?? '';
    final album = result['album']?.toString().trim() ?? '';
    String artwork = result['artwork']?.toString().trim() ?? '';
    if (artwork.isEmpty && result['apple_music'] is Map) {
      final am = result['apple_music'] as Map<String, dynamic>;
      artwork = am['artworkUrl100']?.toString() ?? '';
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
