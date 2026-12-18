import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mintmusic/features/lume_sources/data/lume_source_engine.dart';
import 'package:mintmusic/features/lume_sources/domain/lume_source_rule.dart';

class _QueueAdapter implements HttpClientAdapter {
  _QueueAdapter(this.responses);

  final List<String> responses;
  final List<RequestOptions> requests = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    final body =
        responses[(requests.length - 1).clamp(0, responses.length - 1)];
    return ResponseBody.fromString(
      body,
      200,
      headers: {
        Headers.contentTypeHeader: ['application/json; charset=utf-8'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

LumeSourceRule _commonsRule() => LumeSourceRule.tryParse(
  File('docs/lume-sources/wikimedia-commons-flac.json').readAsStringSync(),
)!;

void main() {
  test('Wikimedia FLAC 在 HTTP 200 繁忙错误后重试并清理展示标题', () async {
    final adapter = _QueueAdapter([
      jsonEncode({
        'error': {
          'code': 'cirrussearch-too-busy-error',
          'info': 'Search backend is temporarily busy',
        },
      }),
      jsonEncode({
        'query': {
          'search': [
            {
              'pageid': 155111966,
              'title':
                  'File:Schubert - Piano Sonata No. 16 in A minor, D845.flac',
            },
          ],
        },
      }),
      jsonEncode({
        'query': {
          'pages': [
            {
              'imageinfo': [
                {
                  'url':
                      'https://upload.wikimedia.org/wikipedia/commons/example.flac',
                },
              ],
            },
          ],
        },
      }),
    ]);
    final dio = Dio(
      BaseOptions(validateStatus: (status) => status != null && status < 500),
    )..httpClientAdapter = adapter;
    final engine = LumeSourceEngine(dio: dio);
    final rule = _commonsRule();

    final tracks = await engine.search(rule, 'piano');

    expect(adapter.requests, hasLength(2));
    expect(tracks, hasLength(1));
    expect(tracks.single.id, '155111966');
    expect(
      tracks.single.title,
      'Schubert - Piano Sonata No. 16 in A minor, D845',
    );
    expect(adapter.requests.first.uri.host, 'commons.wikimedia.org');
    expect(
      adapter.requests.first.uri.queryParameters['srsearch'],
      contains('filemime:audio/flac'),
    );

    final url = await engine.resolvePlayUrl(
      rule,
      tracks.single,
      quality: 'flac',
    );
    expect(url, 'https://upload.wikimedia.org/wikipedia/commons/example.flac');
    expect(adapter.requests.last.uri.queryParameters['pageids'], '155111966');
    expect(adapter.requests.last.uri.queryParameters['prop'], 'imageinfo');
  });

  test('规则仓库索引包含可独立添加的 Wikimedia 无损音频源', () async {
    final index =
        jsonDecode(
              File('docs/lume-sources/lume-sources.json').readAsStringSync(),
            )
            as Map<String, dynamic>;
    final entries = (index['sources'] as List).cast<Map<String, dynamic>>();
    final entry = entries.singleWhere(
      (item) => item['id'] == 'wikimedia-commons-flac',
    );
    expect(entry['category'], 'audio');
    expect(entry['url'], 'wikimedia-commons-flac.json');
    expect(entry['version'], _commonsRule().version);

    final rule = _commonsRule();
    expect(rule.qualityMap['flac'], isNotEmpty);
    expect(rule.weight, lessThan(25));
    expect(rule.play.kind, PlayKind.api);
  });
}
