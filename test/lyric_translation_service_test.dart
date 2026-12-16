import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mintmusic/features/player/domain/models/lyric_line.dart';
import 'package:mintmusic/features/player/domain/services/lyric_translation_service.dart';

class _FakeAdapter implements HttpClientAdapter {
  _FakeAdapter(this.handler);

  final Future<ResponseBody> Function(RequestOptions options) handler;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) {
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _jsonResponse(Object data, {int statusCode = 200}) {
  return ResponseBody.fromString(
    jsonEncode(data),
    statusCode,
    headers: {
      Headers.contentTypeHeader: ['application/json; charset=utf-8'],
    },
  );
}

LyricLine _line(String text) {
  return LyricLine(
    startTimeMs: 0,
    endTimeMs: 1000,
    words: [LyricWord(word: text, startTimeMs: 0, endTimeMs: 1000)],
  );
}

void main() {
  test('翻译兜底优先使用必应 Edge 并去重副歌行', () async {
    final requests = <RequestOptions>[];
    final dio = Dio();
    dio.httpClientAdapter = _FakeAdapter((options) async {
      requests.add(options);
      expect(options.method, 'POST');
      expect(options.uri.host, 'edge.microsoft.com');
      expect(options.uri.queryParameters['to'], 'zh-Hans');
      expect(options.uri.queryParameters['isEnterpriseClient'], 'false');
      expect(options.data, ['Hello world', 'How are you?']);
      return _jsonResponse([
        {
          'detectedLanguage': {'language': 'en'},
          'translations': [
            {'text': '你好，世界'},
          ],
        },
        {
          'detectedLanguage': {'language': 'en'},
          'translations': [
            {'text': '你好吗？'},
          ],
        },
      ]);
    });

    final service = LyricTranslationService(dio: dio);
    final result = await service.translateMissing([
      _line('Hello world'),
      _line('How are you?'),
      _line('Hello world'),
    ]);

    expect(result, {0: '你好，世界', 1: '你好吗？', 2: '你好，世界'});
    expect(requests, hasLength(1));
  });

  test('必应失败时回退 MyMemory 并保持逐行对齐', () async {
    final requests = <RequestOptions>[];
    final dio = Dio();
    dio.httpClientAdapter = _FakeAdapter((options) async {
      requests.add(options);
      if (options.uri.host == 'edge.microsoft.com') {
        throw const SocketException('edge unavailable');
      }
      expect(options.uri.host, 'api.mymemory.translated.net');
      expect(options.uri.queryParameters['langpair'], 'Autodetect|zh-CN');
      expect(options.uri.queryParameters['q'], 'Hello world\nHow are you?');
      return _jsonResponse({
        'responseStatus': 200,
        'responseData': {
          'translatedText': '你好，世界\n你好吗？',
          'detectedLanguage': 'en',
        },
        'quotaFinished': false,
      });
    });

    final service = LyricTranslationService(dio: dio);
    final result = await service.translateMissing([
      _line('Hello world'),
      _line('How are you?'),
    ]);

    expect(result, {0: '你好，世界', 1: '你好吗？'});
    expect(requests, hasLength(2));
  });
}
