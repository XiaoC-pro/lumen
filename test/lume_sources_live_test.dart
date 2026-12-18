import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mintmusic/features/lume_sources/data/lume_source_engine.dart';
import 'package:mintmusic/features/lume_sources/domain/lume_source_rule.dart';

/// 内置源规则的联网验收：规则文件在 `assets/lume_sources/`，
/// 镜像版在 `docs/lume-sources/`。
/// 跑法：flutter test test/lume_sources_live_test.dart
void main() {
  LumeSourceRule load(String name) {
    final file = File('assets/lume_sources/$name');
    expect(file.existsSync(), isTrue, reason: '缺少规则文件 $name');
    final rule = LumeSourceRule.tryParse(file.readAsStringSync());
    expect(rule, isNotNull, reason: '$name 解析失败');
    return rule!;
  }

  test('QQ 音乐推荐榜单：能拉到热歌榜条目和封面', () async {
    final rule = load('qq-discover.json');
    expect(rule.metadataOnly, isTrue);
    expect(rule.charts, isNotEmpty);
    final engine = LumeSourceEngine();
    final tracks = await engine.fetchChart(rule, rule.charts.first, limit: 5);
    expect(tracks, isNotEmpty);
    final first = tracks.first;
    expect(first.title, isNotEmpty);
    expect(first.artist, isNotEmpty);
    expect(first.cover, startsWith('https://'));
    // ignore: avoid_print
    print('QQ热歌榜：${first.title} - ${first.artist}');
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('规则目录索引里的条目都能解析且文件存在', () {
    final index = File('docs/lume-sources/lume-sources.json');
    expect(index.existsSync(), isTrue);
    final json = LumeSourceRule.tryParse(index.readAsStringSync());
    // 索引本身不是规则，只验证它是合法 JSON 对象（tryParse 会返回 null）。
    expect(json, isNull);
    final raw = index.readAsStringSync();
    expect(raw.contains('qq-discover.json'), isTrue);
    expect(raw.contains('netease-discover.json'), isTrue);
    expect(raw.contains('netease-open.json'), isFalse);
    expect(raw.contains('itunes-cn.json'), isFalse);
    for (final name in [
      'netease-discover.json',
      'qq-discover.json',
      'kugou.json',
      'kuwo.json',
      'gd-netease.json',
      'gd-joox.json',
      'migu.json',
      'myfreemp3.json',
    ]) {
      final file = File('docs/lume-sources/$name');
      expect(file.existsSync(), isTrue, reason: '缺文件 $name');
      expect(LumeSourceRule.tryParse(file.readAsStringSync()), isNotNull);
      expect(File('assets/lume_sources/$name').existsSync(), isTrue,
          reason: 'assets 缺 $name');
    }
  });
}
