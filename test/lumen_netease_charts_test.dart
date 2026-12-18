import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:mintmusic/features/lume_sources/data/lume_source_engine.dart';
import 'package:mintmusic/features/lume_sources/domain/lume_source_rule.dart';

/// 网易云官方九榜规则：真字段结构、全部歌手投影、官方封面升级 HTTPS。
void main() {
  test('netease-charts 规则文件包含九张官方榜单且只提供元数据', () {
    final raw = File(
      'docs/lume-sources/netease-charts.json',
    ).readAsStringSync();
    final rule = LumeSourceRule.tryParse(raw)!;
    expect(rule.id, 'netease-charts');
    expect(rule.category, LumeSourceCategory.chart);
    expect(rule.metadataOnly, isTrue);
    expect(rule.charts, hasLength(9));
    expect(
      rule.charts.map((chart) => chart.fields['artist']),
      everyElement('artists[*].name'),
    );
    expect(
      rule.charts.map((chart) => chart.fields['duration']),
      everyElement('duration'),
    );
  });

  test('对象数组投影保留全部歌手，网易官方 http 封面升级 https', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    server.listen((request) async {
      request.response.headers.contentType = ContentType.json;
      request.response.write(
        jsonEncode({
          'result': {
            'tracks': [
              {
                'id': 1456890009,
                'name': '罗生门（Follow）',
                'artists': [
                  {'name': '梨冻紧'},
                  {'name': 'Wiz_H张子豪'},
                ],
                'album': {
                  'name': '测试专辑',
                  'picUrl': 'http://p1.music.126.net/cover.jpg',
                },
                'duration': 215729,
              },
              {
                'id': 2,
                'name': '第三方封面',
                'artists': [
                  {'name': '歌手'},
                ],
                'album': {
                  'name': '测试专辑',
                  'picUrl': 'http://cdn.example.test/cover.jpg',
                },
                'duration': 200000,
              },
            ],
          },
        }),
      );
      await request.response.close();
    });

    final local = 'http://127.0.0.1:${server.port}/detail';
    final raw = File('docs/lume-sources/netease-charts.json')
        .readAsStringSync()
        .replaceAll(
          RegExp(r'"url": "https://music\.163\.com/api/playlist/detail[^"]*"'),
          '"url": "$local"',
        );
    final rule = LumeSourceRule.tryParse(raw)!;
    final tracks = await LumeSourceEngine().fetchChart(
      rule,
      rule.charts.first,
      limit: 10,
    );
    expect(tracks, hasLength(2));
    expect(tracks.first.artist, '梨冻紧 / Wiz_H张子豪');
    expect(tracks.first.cover, 'https://p1.music.126.net/cover.jpg');
    expect(tracks.first.durationSeconds, 215);
    expect(tracks[1].cover, 'http://cdn.example.test/cover.jpg');
  });
}
