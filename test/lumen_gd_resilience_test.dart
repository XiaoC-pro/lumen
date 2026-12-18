import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mintmusic/features/lume_sources/data/lume_source_engine.dart';
import 'package:mintmusic/features/lume_sources/domain/lume_source_rule.dart';

class _SequenceAdapter implements HttpClientAdapter {
  _SequenceAdapter(this.statuses);

  final List<int> statuses;
  int calls = 0;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final status = statuses[calls.clamp(0, statuses.length - 1)];
    calls += 1;
    if (status >= 500) {
      return ResponseBody.fromString('busy', status);
    }
    return ResponseBody.fromString(
      jsonEncode({
        'url': 'https://m701.music.126.net/example.flac',
        'br': 3178,
        'size': 85701905,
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

LumeSourceRule _rule() => LumeSourceRule.tryParse(
  jsonEncode({
    'id': 'gd-netease',
    'name': '网易云',
    'version': 6,
    'kind': 'api',
    'qualityMap': {'320k': '320', 'flac': '999'},
    'vars': {'source': 'netease'},
    'search': {
      'url':
          'https://music-api.gdstudio.xyz/api.php?types=search&name={keyword}',
      'fields': {'id': 'url_id', 'title': 'name', 'artist': 'artist'},
    },
    'play': {
      'kind': 'api',
      'url':
          'https://music-api.gdstudio.xyz/api.php?types=url&source={source}&id={id}&br={quality}',
      'fields': {'url': 'url'},
    },
  }),
)!;

void main() {
  test('GD 公共解析接口遇到瞬时 503 后退避重试并保留无损档位', () async {
    final adapter = _SequenceAdapter([503, 503, 200]);
    final dio = Dio(
      BaseOptions(validateStatus: (status) => status != null && status < 500),
    )..httpClientAdapter = adapter;
    final engine = LumeSourceEngine(dio: dio);
    final url = await engine.resolvePlayUrl(
      _rule(),
      const LumeTrack(
        id: '1466520413',
        title: '爆弾魔 (Re-Recording)',
        artist: 'ヨルシカ',
      ),
      quality: 'flac',
    );
    expect(adapter.calls, 3);
    expect(url, 'https://m701.music.126.net/example.flac');
    final request = adapter.calls;
    expect(request, greaterThan(0));
  });

  test('GD 仓库规则声明无损映射且版本可触发客户端更新', () async {
    final raw = await File('docs/lume-sources/gd-netease.json').readAsString();
    final rule = LumeSourceRule.tryParse(raw)!;
    expect(rule.version, greaterThanOrEqualTo(7));
    expect(rule.qualityMap['flac'], '999');
    expect(rule.play.url, contains('br={quality}'));
    expect(rule.search.fields['duration'], 'duration');
    expect(rule.description, contains('慢'));
  });

  test('GD 边缘节点瞬时 521 也会退避重试', () async {
    final adapter = _SequenceAdapter([521, 521, 200]);
    final dio = Dio(
      BaseOptions(validateStatus: (status) => status != null && status < 500),
    )..httpClientAdapter = adapter;
    final engine = LumeSourceEngine(dio: dio);
    final url = await engine.resolvePlayUrl(
      _rule(),
      const LumeTrack(
        id: '1466520413',
        title: '爆弾魔 (Re-Recording)',
        artist: 'ヨルシカ',
      ),
      quality: 'flac',
    );
    expect(adapter.calls, 3);
    expect(url, isNotNull);
  });
}
