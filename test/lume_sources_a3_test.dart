import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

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

  test('网易云外链：搜得到，直链要么能放要么被判死', () async {
    final rule = load('netease-outer.json');
    final songs = await engine.searchSongs(rule, '晴天', limit: 5);
    expect(songs, isNotEmpty);
    final url = await engine.resolvePlayUrl(rule, trackOf(songs.first));
    expect(url, isNotNull);
    final audit = await auditor.audit(
      url!,
      durationSeconds: songs.first.duration,
    );
    // 免费曲给 mp3；VIP/下架曲给 107191 字节的 404 网页 —— 两种都必须被识别。
    expect(
      audit.verdict,
      anyOf(
        LumeStreamVerdict.ok,
        LumeStreamVerdict.snippet,
        LumeStreamVerdict.notAudio,
      ),
      reason: '详情: ${audit.detail} (${audit.bytes} bytes)',
    );
  }, timeout: const Timeout(Duration(seconds: 90)));

  test('QQ 音乐：VIP 试听被 rejectIf 挡掉', () async {
    final rule = load('vkeys-qq.json');
    expect(rule.play.rejectIf, isNotEmpty);
    final songs = await engine.searchSongs(rule, '晴天', limit: 5);
    expect(songs, isNotEmpty);
    final url = await engine.resolvePlayUrl(rule, trackOf(songs.first));
    // 拿不到（被拦）或者拿到真直链，都算对；拿到 25kbps 试听才算错。
    if (url != null) {
      final audit = await auditor.audit(
        url,
        durationSeconds: songs.first.duration,
      );
      expect(audit.verdict, isNot(LumeStreamVerdict.snippet));
    }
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

  test('体检器：30 秒试听会被判 snippet', () async {
    // 用已知的 30 秒片段（iTunes 预览）验证「字节/秒」那套逻辑。
    final rule = load('itunes-cn.json');
    final songs = await engine.searchSongs(rule, '告白气球', limit: 3);
    expect(songs, isNotEmpty);
    final url = await engine.resolvePlayUrl(rule, trackOf(songs.first));
    expect(url, isNotNull);
    final audit = await auditor.audit(
      url!,
      durationSeconds: songs.first.duration,
    );
    expect(audit.verdict, LumeStreamVerdict.snippet, reason: audit.detail);
  }, timeout: const Timeout(Duration(seconds: 90)));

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

  test('网易云官方接口：搜得到且有榜单以外的元数据', () async {
    final rule = load('netease-open.json');
    final tracks = await engine.search(rule, '晴天', limit: 5);
    expect(tracks, isNotEmpty);
    expect(tracks.first.artist, isNotEmpty);
  }, timeout: const Timeout(Duration(seconds: 90)));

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
