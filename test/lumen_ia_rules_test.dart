import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mintmusic/features/lume_sources/data/lume_source_engine.dart';
import 'package:mintmusic/features/lume_sources/domain/lume_source_rule.dart';

class _IaAdapter implements HttpClientAdapter {
  final List<RequestOptions> requests = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    if (requests.length == 1) {
      return ResponseBody.fromString(
        jsonEncode({
          'response': {
            'numFound': 1,
            'docs': [
              {
                'identifier': 'rachelnomilaura',
                'title': 'Rachael & Nomi & Laura',
                'creator': ['Rachael', 'Nomi', 'Laura'],
              },
            ],
          },
        }),
        200,
        headers: {
          Headers.contentTypeHeader: ['application/json; charset=utf-8'],
        },
      );
    }
    return ResponseBody.fromString(
      '<a href="rachel%26nomi%26laura.flac">FLAC</a>',
      200,
      headers: {
        Headers.contentTypeHeader: ['text/html; charset=utf-8'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  test('Internet Archive 规则可搜索开放 FLAC 录音并从下载页解析原文件', () async {
    final rule = LumeSourceRule.tryParse(
      File('docs/lume-sources/internet-archive-flac.json').readAsStringSync(),
    )!;
    final adapter = _IaAdapter();
    final engine = LumeSourceEngine(
      dio: Dio(
        BaseOptions(validateStatus: (status) => status != null && status < 500),
      )..httpClientAdapter = adapter,
    );

    final tracks = await engine.search(rule, 'piano');
    expect(tracks, hasLength(1));
    expect(tracks.single.id, 'rachelnomilaura');
    expect(tracks.single.artist, 'Rachael / Nomi / Laura');
    expect(adapter.requests.first.uri.query, contains('format:FLAC'));
    expect(
      adapter.requests.first.uri.query,
      contains('collection:opensource_audio'),
    );

    final url = await engine.resolvePlayUrl(
      rule,
      tracks.single,
      quality: 'flac',
    );
    expect(
      url,
      'https://archive.org/download/rachelnomilaura/rachel%26nomi%26laura.flac',
    );
  });

  test('规则仓库索引包含可独立添加的 Internet Archive 无损音频源', () {
    final index =
        jsonDecode(
              File('docs/lume-sources/lume-sources.json').readAsStringSync(),
            )
            as Map<String, dynamic>;
    final entries = (index['sources'] as List).cast<Map<String, dynamic>>();
    final entry = entries.singleWhere(
      (item) => item['id'] == 'internet-archive-flac',
    );
    final rule = LumeSourceRule.tryParse(
      File('docs/lume-sources/internet-archive-flac.json').readAsStringSync(),
    )!;
    expect(entry['category'], 'audio');
    expect(entry['url'], 'internet-archive-flac.json');
    expect(entry['version'], rule.version);
    expect(rule.qualityMap['flac'], isNotEmpty);
    expect(rule.weight, lessThan(25));
    expect(rule.play.kind, PlayKind.regex);
  });
}
