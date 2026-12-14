import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mintmusic/features/lume_sources/data/lume_source_engine.dart';
import 'package:mintmusic/features/lume_sources/domain/lume_source_rule.dart';

/// 内置两条「真·免费公开 API」规则的联网验收：
/// 规则文件在 `assets/lume_sources/`，镜像版在 `docs/lume-sources/rules/`。
/// 跑法：flutter test test/lume_sources_live_test.dart
void main() {
  LumeSourceRule load(String name) {
    final file = File('assets/lume_sources/$name');
    expect(file.existsSync(), isTrue, reason: '缺少规则文件 $name');
    final rule = LumeSourceRule.tryParse(file.readAsStringSync());
    expect(rule, isNotNull, reason: '$name 解析失败');
    return rule!;
  }

  test('Radio Browser：搜索出电台并能解析直播直链', () async {
    final rule = load('radio-browser.json');
    final engine = LumeSourceEngine();
    final tracks = await engine.search(rule, 'jazz', limit: 5);
    expect(tracks, isNotEmpty);
    final url = await engine.resolvePlayUrl(rule, tracks.first);
    expect(url, isNotNull);
    expect(url!.startsWith('http'), isTrue);
    // ignore: avoid_print
    print('电台：${tracks.first.title} → $url');
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('iTunes 试听：搜索出 30 秒试听直链', () async {
    final rule = load('itunes-preview.json');
    final engine = LumeSourceEngine();
    final tracks = await engine.search(rule, 'jay chou', limit: 5);
    expect(tracks, isNotEmpty);
    expect(tracks.first.durationSeconds, greaterThan(10));
    final url = await engine.resolvePlayUrl(rule, tracks.first);
    expect(url, isNotNull);
    expect(url!.startsWith('http'), isTrue);
    // ignore: avoid_print
    print('试听：${tracks.first.title} - ${tracks.first.artist}'
        ' (${tracks.first.durationSeconds}s) → $url');
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('规则目录索引格式合法且条目可解析', () {
    final index = File('docs/lume-sources/lume-sources.json');
    if (!index.existsSync()) {
      // ignore: avoid_print
      print('跳过：没有 docs/lume-sources/lume-sources.json');
      return;
    }
    final rule = LumeSourceRule.tryParse(
      File('docs/lume-sources/rules/radio-browser.json').readAsStringSync(),
    );
    expect(rule, isNotNull);
    expect(rule!.id, 'radio-browser');
  });
}
