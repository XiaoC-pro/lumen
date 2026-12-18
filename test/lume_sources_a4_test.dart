import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:mintmusic/features/lume_sources/data/lume_artist_catalog.dart';
import 'package:mintmusic/features/lume_sources/data/lume_source_engine.dart';
import 'package:mintmusic/features/lume_sources/domain/lume_source_rule.dart';

/// a4 的验收：首页榜单与歌手页镜像网易云（metadataOnly），播放仍走自建音源。
///
/// 跑法：`flutter test test/lume_sources_a4_test.dart`（联网用例需要出网，
/// 本机走代理时先设 HTTPS_PROXY）。
void main() {
  final engine = LumeSourceEngine();

  LumeSourceRule load(String name) {
    final file = File('docs/lume-sources/$name');
    expect(file.existsSync(), isTrue, reason: '规则文件不存在: ${file.path}');
    final rule = LumeSourceRule.tryParse(file.readAsStringSync());
    expect(rule, isNotNull, reason: '规则解析失败: $name');
    return rule!;
  }

  test('netease-discover：可播放 + 四个榜单 + 聚合全部歌手', () {
    final rule = load('netease-discover.json');
    expect(rule.id, 'netease-discover');
    expect(rule.metadataOnly, isFalse);
    expect(rule.play.kind.name, 'template');
    expect(rule.play.url, contains('music.163.com/song/media/outer/url'));
    expect(rule.charts.length, greaterThanOrEqualTo(4));
    final ids = rule.charts.map((chart) => chart.id).toList();
    expect(ids, contains('netease-hot'));
    expect(ids, contains('netease-new'));
    expect(ids, contains('netease-soar'));
    expect(ids, contains('netease-original'));
    for (final chart in rule.charts) {
      expect(chart.items, 'result.tracks');
      expect(
        chart.fields['artist'],
        'artists[*].name',
        reason: 'playlist/detail 的曲目用 artists[]，应保留全部歌手署名',
      );
    }

    // App 自 v1.0.1 起不再内置规则：镜像文件在 docs/lume-sources/。
    final mirror = File('docs/lume-sources/netease-discover.json');
    expect(mirror.existsSync(), isTrue, reason: '镜像规则缺失');
    final fromMirror = jsonDecode(mirror.readAsStringSync()) as Map;
    expect(fromMirror['id'], 'netease-discover');
    expect(fromMirror['version'], 3);
  });

  test('索引：netease-charts 在前、各规则文件齐全且版本持续递增', () {
    final index = File('docs/lume-sources/lume-sources.json');
    final decoded =
        jsonDecode(index.readAsStringSync()) as Map<String, dynamic>;
    expect(decoded['version'], greaterThanOrEqualTo(16));
    final sources = (decoded['sources'] as List).cast<Map>();
    expect(sources.first['url'], 'netease-charts.json');
    expect(
      sources.map((source) => source['url']),
      containsAll(['netease-discover.json', 'qq-discover.json']),
    );
    // v12 起每条索引带 id 与 category：管理页按它对账出「更新」角标。
    for (final source in sources) {
      expect(source['id'], isNotEmpty, reason: '${source['url']} 缺 id');
      expect(
        source['category'],
        isIn(LumeSourceCategory.values.map((c) => c.wireName)),
        reason: '${source['url']} 的 category 非法',
      );
    }
    for (final source in sources) {
      final file = File('docs/lume-sources/${source['url']}');
      expect(file.existsSync(), isTrue, reason: '索引里的 ${source['url']} 不存在');
      // App 不再内置规则，只要求镜像文件齐全。
    }
    expect(sources.length, greaterThanOrEqualTo(26));
    // 官方直链源已经移出默认目录，听歌走非官方音源。
    expect(decoded.toString().contains('netease-open.json'), isFalse);
    expect(decoded.toString().contains('itunes-cn.json'), isFalse);
  });

  test('qq-discover：metadataOnly + 5 个榜单 + 封面模板可用', () {
    final rule = load('qq-discover.json');
    expect(rule.id, 'qq-discover');
    expect(rule.metadataOnly, isTrue);
    expect(rule.charts.length, 5);
    final ids = rule.charts.map((chart) => chart.id).toList();
    expect(
      ids,
      containsAll(['qq-hot', 'qq-new', 'qq-soar', 'qq-pop', 'qq-rap']),
    );
    for (final chart in rule.charts) {
      expect(chart.items, 'songlist');
      expect(chart.fields['id'], 'data.songmid');
      expect(chart.fields['title'], 'data.songname');
      expect(chart.fields['cover'], 'data.albummid');
    }
    expect(rule.coverTemplate, contains('{cover}'));

    final mirror = File('docs/lume-sources/qq-discover.json');
    expect(mirror.existsSync(), isTrue, reason: '镜像规则缺失');
    final fromMirror = jsonDecode(mirror.readAsStringSync()) as Map;
    expect(fromMirror['id'], 'qq-discover');
  });

  test('歌手目录：解析网易云 search/top-song 响应（离线 mock）', () async {
    final client = MockClient((request) async {
      final path = request.url.path;
      if (path.contains('/api/search/get')) {
        return http.Response(
          jsonEncode({
            'result': {
              'artists': [
                {
                  'id': 6452,
                  'name': '周杰伦',
                  'picUrl': 'https://p1.music.126.net/jay.jpg',
                  'albumSize': 46,
                  'musicSize': 591,
                },
              ],
            },
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }
      if (path.contains('/api/v1/artist/songs')) {
        final byTime = request.url.queryParameters['order'] == 'time';
        return http.Response(
          jsonEncode({
            'code': 200,
            'total': 1,
            'songs': [
              {
                'id': byTime ? 9001 : 8001,
                'name': byTime ? '最新那首' : '最热那首',
                'ar': [
                  {'id': 6452, 'name': '周杰伦'},
                ],
                'al': {
                  'name': '专辑',
                  'picUrl': 'https://p1.music.126.net/al.jpg',
                },
                'dt': 245000,
                'pop': byTime ? 60 : 100,
              },
            ],
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }
      return http.Response('{}', 404);
    });

    final catalog = LumeArtistCatalog(client: client);
    final profile = await catalog.profile('周杰伦');
    expect(profile, isNotNull);
    expect(profile!.hasId, isTrue);
    expect(profile.albumCount, 46);

    final hot = await catalog.songs('周杰伦', profile: profile);
    expect(hot, hasLength(1));
    expect(hot.first.title, '最热那首');
    expect(hot.first.duration, 245, reason: 'dt 是毫秒，要转成秒');
    expect(hot.first.lx?['lumeRuleId'], LumeArtistCatalog.ruleId);
    expect(hot.first.lx?['lumeSources'], 100);

    final latest = await catalog.songs(
      '周杰伦',
      order: LumeArtistOrder.time,
      profile: profile,
    );
    expect(latest.first.title, '最新那首');
  });

  test('歌手目录：网易云查不到就返回空（交给聚合搜索兜底）', () async {
    final client = MockClient((request) async {
      return http.Response(
        jsonEncode({
          'result': {'artists': <Object>[]},
        }),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    });
    final catalog = LumeArtistCatalog(client: client);
    expect(await catalog.profile('不存在的歌手'), isNull);
    expect(await catalog.songs('不存在的歌手'), isEmpty);
  });

  test('联网：网易云热歌榜能拉到条目', () async {
    final rule = load('netease-discover.json');
    final chart = rule.charts.firstWhere((item) => item.id == 'netease-hot');
    final tracks = await engine.fetchChart(rule, chart, limit: 8);
    expect(tracks, isNotEmpty);
    final first = tracks.first;
    expect(first.title, isNotEmpty);
    expect(first.artist, isNotEmpty);
    expect(first.id, isNotEmpty);
  }, timeout: const Timeout(Duration(seconds: 90)));

  test('联网：歌手页热度/最新两套排序都能出歌', () async {
    final catalog = LumeArtistCatalog();
    final profile = await catalog.profile('周杰伦');
    expect(profile, isNotNull);
    expect(profile!.hasId, isTrue);

    final hot = await catalog.songs('周杰伦', profile: profile, limit: 20);
    expect(hot, isNotEmpty);
    expect(hot.first.artist, contains('周杰伦'));

    final latest = await catalog.songs(
      '周杰伦',
      order: LumeArtistOrder.time,
      profile: profile,
      limit: 20,
    );
    expect(latest, isNotEmpty);
    expect(latest.first.id, isNot(hot.first.id), reason: '两种排序结果不应该一样');
  }, timeout: const Timeout(Duration(seconds: 120)));

  test('仓库：酷狗/酷我榜单有真实 charts，QQ/酷狗/酷我歌手页可独立启用', () {
    final kugouChart = load('kugou-chart.json');
    expect(kugouChart.category, LumeSourceCategory.chart);
    expect(kugouChart.metadataOnly, isTrue);
    expect(kugouChart.charts.length, 5);
    for (final chart in kugouChart.charts) {
      expect(chart.items, 'data.info');
      expect(chart.fields['duration'], 'duration');
      expect(chart.url, contains('rankid='));
    }

    final kuwoChart = load('kuwo-chart.json');
    expect(kuwoChart.category, LumeSourceCategory.chart);
    expect(kuwoChart.charts.length, 4);
    for (final chart in kuwoChart.charts) {
      expect(chart.items, 'musiclist');
      expect(chart.fields['duration'], 'song_duration');
    }

    for (final id in ['qq-artist', 'kugou-artist', 'kuwo-artist']) {
      final rule = load('$id.json');
      expect(rule.category, LumeSourceCategory.artist);
      expect(rule.metadataOnly, isTrue);
      expect(rule.search.url, contains('{keyword}'));
      expect(rule.search.items, isNotEmpty);
    }
  });
}
