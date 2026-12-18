import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mintmusic/features/lume_sources/data/lume_source_engine.dart';
import 'package:mintmusic/features/lume_sources/domain/lume_source_rule.dart';

class _QijieyaAdapter implements HttpClientAdapter {
  final List<RequestOptions> requests = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return ResponseBody.fromString(
      jsonEncode({
        'result': {
          'songs': [
            {
              'id': 1466520413,
              'name': '爆弾魔 (Re-Recording)',
              'duration': 215729,
              'artists': [
                {'name': 'ヨルシカ'},
              ],
              'album': {
                'name': '盗作',
                'picUrl': 'https://p1.music.126.net/example.jpg',
              },
            },
          ],
        },
        'code': 200,
      }),
      200,
      headers: {
        Headers.contentTypeHeader: ['application/json; charset=utf-8'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  test('祈杰 Meting 规则按网易云曲目 ID 解析 320K 与 FLAC，不把临时 CDN 写死', () async {
    final rule = LumeSourceRule.tryParse(
      File('docs/lume-sources/qijieya-meting.json').readAsStringSync(),
    )!;
    final adapter = _QijieyaAdapter();
    final engine = LumeSourceEngine(
      dio: Dio(
        BaseOptions(validateStatus: (status) => status != null && status < 500),
      )..httpClientAdapter = adapter,
    );

    final tracks = await engine.search(rule, '爆弾魔 Re-Recording ヨルシカ');
    expect(adapter.requests, hasLength(1));
    expect(adapter.requests.single.uri.host, 'music.163.com');
    expect(tracks, hasLength(1));
    expect(tracks.single.id, '1466520413');
    expect(tracks.single.title, '爆弾魔 (Re-Recording)');
    expect(tracks.single.artist, 'ヨルシカ');
    expect(tracks.single.album, '盗作');
    expect(tracks.single.durationSeconds, 215);

    final flac = await engine.resolvePlayUrl(
      rule,
      tracks.single,
      quality: 'flac',
    );
    expect(
      flac,
      'https://api.qijieya.cn/meting/?type=url&id=1466520413&server=netease&br=2000',
    );
    final kbps320 = await engine.resolvePlayUrl(
      rule,
      tracks.single,
      quality: '320k',
    );
    expect(kbps320, contains('br=320'));
    expect(kbps320, isNot(contains('music.126.net')));
    // 模板直链交由解析服务每次签发新的 CDN 地址，不需要额外 GET。
    expect(adapter.requests, hasLength(1));
  });

  test('规则仓库索引包含可独立添加的祈杰无损音频源且版本已递增', () {
    final index =
        jsonDecode(
              File('docs/lume-sources/lume-sources.json').readAsStringSync(),
            )
            as Map<String, dynamic>;
    expect(index['version'], greaterThanOrEqualTo(20));
    final entries = (index['sources'] as List).cast<Map<String, dynamic>>();
    final entry = entries.singleWhere((item) => item['id'] == 'qijieya-meting');
    final rule = LumeSourceRule.tryParse(
      File('docs/lume-sources/qijieya-meting.json').readAsStringSync(),
    )!;
    expect(rule.category, LumeSourceCategory.audio);
    expect(rule.metadataOnly, isFalse);
    expect(entry['category'], 'audio');
    expect(entry['url'], 'qijieya-meting.json');
    expect(entry['version'], rule.version);
    expect(entry['name'], rule.name);
    expect(rule.qualityMap['flac'], '2000');
    expect(rule.qualityMap['320k'], '320');
    expect(rule.play.kind, PlayKind.template);
    expect(rule.play.url, contains('br={quality}'));
    expect(rule.search.fields['id'], 'id');
    expect(rule.weight, greaterThan(40));
  });
}
