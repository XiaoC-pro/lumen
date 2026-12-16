import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mintmusic/features/lume_sources/data/lume_qq_rescue.dart';
import 'package:mintmusic/features/player/domain/models/song.dart';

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

ResponseBody _jsonResponse(Object data) {
  return ResponseBody.fromString(
    jsonEncode(data),
    200,
    headers: {
      Headers.contentTypeHeader: ['application/json; charset=utf-8'],
    },
  );
}

void main() {
  test('QQ 兜底按歌名和歌手选出 mid 并解析播放地址', () async {
    final requestedPaths = <String>[];
    final dio = Dio();
    dio.httpClientAdapter = _FakeAdapter((options) async {
      requestedPaths.add(options.uri.path);
      if (options.uri.host == 'c.y.qq.com') {
        return _jsonResponse({
          'data': {
            'song': {
              'itemlist': [
                {
                  'mid': 'wrong',
                  'name': '晴天',
                  'singer': [
                    {'name': '其他歌手'},
                  ],
                },
                {
                  'mid': 'right',
                  'name': '晴天',
                  'singer': [
                    {'name': '周杰伦'},
                  ],
                },
              ],
            },
          },
        });
      }
      expect(options.uri.queryParameters['mid'], 'right');
      return _jsonResponse({
        'code': 200,
        'music_url': 'https://example.com/song.m4a',
      });
    });

    final rescue = LumeQqRescue(dio: dio);
    final result = await rescue.resolve(
      const Song(id: 'x', title: '晴天', artist: '周杰伦', album: '', duration: 269),
    );

    expect(result, isNotNull);
    expect(result!.ruleId, 'qq');
    expect(result.trackId, 'right');
    expect(result.url, 'https://example.com/song.m4a');
    expect(result.partial, isFalse);
    expect(requestedPaths, hasLength(3));
  });

  test('QQ 兜底拒绝非正常响应的播放地址', () async {
    final dio = Dio();
    dio.httpClientAdapter = _FakeAdapter((options) async {
      if (options.uri.host == 'c.y.qq.com') {
        return _jsonResponse({
          'data': {
            'song': {
              'itemlist': [
                {
                  'mid': 'right',
                  'name': '晴天',
                  'singer': [
                    {'name': '周杰伦'},
                  ],
                },
              ],
            },
          },
        });
      }
      return _jsonResponse({'code': 200, 'music_url': ''});
    });

    final rescue = LumeQqRescue(dio: dio);
    final result = await rescue.resolve(
      const Song(id: 'x', title: '晴天', artist: '周杰伦', album: '', duration: 269),
    );

    expect(result, isNull);
  });
}
