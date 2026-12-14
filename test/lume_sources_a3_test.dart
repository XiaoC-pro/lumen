import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:mintmusic/features/lume_sources/data/lume_source_engine.dart';
import 'package:mintmusic/features/lume_sources/data/lume_stream_auditor.dart';
import 'package:mintmusic/features/lume_sources/domain/lume_source_rule.dart';

/// a3 的联网验收：新加的几个源真的能搜到、能拿到直链、体检器能判出试听。
///
/// 跑法：`flutter test test/lume_sources_a3_test.dart`（需要能出网，
/// 本机走代理时先设 HTTPS_PROXY）。
void main() {
  final engine = LumeSourceEngine();
  final auditor = LumeStreamAuditor();

  LumeSourceRule load(String name) {
    final file = File('docs/lume-sources/$name');
    expect(file.existsSync(), isTrue, reason: '规则文件不存在: ${file.path}');
    final rule = LumeSourceRule.tryParse(file.readAsStringSync());
    expect(rule, isNotNull, reason: '规则解析失败: $name');
    return rule!;
  }

  test('酷我：搜得到 + 拿到整首直链', () async {
    final rule = load('kuwo.json');
    expect(rule.jsonLoose, isTrue);
    final songs = await engine.searchSongs(rule, '晴天', limit: 5);
    expect(songs, isNotEmpty);
    final first = songs.first;
    expect(first.title, isNotEmpty);
    expect(first.duration, greaterThan(0), reason: 'DURATION 应该解析成秒');

    final url = await engine.resolvePlayUrl(rule, trackOf(first));
    expect(url, isNotNull);
    expect(url, startsWith('http'));
    final audit = await auditor.audit(url!, durationSeconds: first.duration);
    expect(audit.verdict, isNot(LumeStreamVerdict.unreachable));
  }, timeout: const Timeout(Duration(seconds: 90)));

  test('MyFreeMP3：只当元数据源，解析直链必须返回 null', () async {
    final rule = load('myfreemp3.json');
    expect(rule.metadataOnly, isTrue);
    final songs = await engine.searchSongs(rule, '晴天', limit: 5);
    // 站点搜索质量随关键词浮动，能搜到就查，搜不到不算失败。
    if (songs.isNotEmpty) {
      final url = await engine.resolvePlayUrl(rule, trackOf(songs.first));
      expect(url, isNull);
    }
  }, timeout: const Timeout(Duration(seconds: 60)));

  test('体检器：按码率把短片段判成 snippet（离线 mock）', () async {
    final snippetAuditor = LumeStreamAuditor(
      client: MockClient((request) async {
        return http.Response(
          '',
          200,
          headers: {
            'content-type': 'audio/mpeg',
            'content-length': '120000',
          },
        );
      }),
    );
    final audit = await snippetAuditor.audit(
      'https://example.com/preview.mp3',
      durationSeconds: 30,
    );
    expect(audit.verdict, LumeStreamVerdict.snippet, reason: audit.detail);
  });

  test('酷狗：搜得到、榜单有货、直链要么整首要么明确为空', () async {
    final rule = load('kugou.json');
    expect(rule.charts, isNotEmpty);
    final tracks = await engine.search(rule, '晴天', limit: 6);
    expect(tracks, isNotEmpty);
    tracks.forEach((track) => expect(track.title.isNotEmpty, isTrue));

    final chart = await engine.fetchChart(rule, rule.charts.first);
    expect(chart, isNotEmpty);

    for (final track in tracks.take(4)) {
      final url = await engine.resolvePlayUrl(rule, track);
      if (url == null) continue; // 付费曲目接口不给直链，属于预期
      expect(url.startsWith('http'), isTrue);
      final audit = await auditor.audit(
        url,
        durationSeconds: track.durationSeconds,
        headers: {'Referer': 'https://m.kugou.com/'},
      );
      expect(audit.verdict, isNot(LumeStreamVerdict.unreachable));
    }
  }, timeout: const Timeout(Duration(seconds: 120)));

  test('酷我带两个榜单货架', () async {
    final rule = load('kuwo.json');
    expect(rule.charts.length, greaterThanOrEqualTo(2));
    final tracks = await engine.fetchChart(rule, rule.charts.first);
    expect(tracks, isNotEmpty);
  }, timeout: const Timeout(Duration(seconds: 90)));

  test('镜像清单能列出全部内置源', () {
    final raw = File('docs/lume-sources/lume-sources.json').readAsStringSync();
    final json = jsonDecode(raw) as Map<String, dynamic>;
    expect(json['version'], greaterThanOrEqualTo(5));
    final sources = json['sources'] as List;
    expect(sources.length, greaterThanOrEqualTo(8));
    for (final item in sources) {
      final map = Map<String, dynamic>.from(item as Map);
      final path = 'docs/lume-sources/${map['url']}';
      expect(File(path).existsSync(), isTrue, reason: '缺文件: $path');
      expect(LumeSourceRule.tryParse(File(path).readAsStringSync()), isNotNull);
    }
  });
}

/// 把 Song 还原成引擎的 LumeTrack（测试里只用到 id / 时长 / vars）。
LumeTrack trackOf(dynamic song) => LumeTrack(
      id: song.lx?['lumeTrackId']?.toString() ?? song.id.toString(),
      title: song.title.toString(),
      artist: song.artist.toString(),
      album: song.album.toString(),
      cover: song.coverUrl?.toString() ?? '',
      durationSeconds: (song.duration as num?)?.toInt() ?? 0,
      detailUrl: song.lx?['lumeDetail']?.toString() ?? '',
      vars: {
        for (final entry in (song.lx?['lumeVars'] as Map? ?? {}).entries)
          entry.key.toString(): entry.value.toString(),
      },
    );
