import 'package:flutter_test/flutter_test.dart';
import 'package:mintmusic/features/lume_sources/application/lume_aggregator.dart';
import 'package:mintmusic/features/lume_sources/data/lume_source_engine.dart';
import 'package:mintmusic/features/lume_sources/domain/lume_source_rule.dart';

void main() {
  group('LumeAggregator.versionSignature', () {
    test('原版与各版本标签区分', () {
      expect(LumeAggregator.versionSignature('三人游'), '');
      expect(LumeAggregator.versionSignature('三人游 (Live)'), 'live');
      expect(LumeAggregator.versionSignature('三人游（现场版）'), 'live');
      expect(LumeAggregator.versionSignature('三人游 (伴奏)'), 'inst');
      expect(LumeAggregator.versionSignature('三人游 (纯音乐)'), 'inst');
      expect(LumeAggregator.versionSignature('三人游 (cover: 方大同)'), 'cover');
      expect(LumeAggregator.versionSignature('三人游 (翻唱)'), 'cover');
      expect(LumeAggregator.versionSignature('三人游 (DJ版)'), 'remix');
      expect(LumeAggregator.versionSignature('三人游 (Remix)'), 'remix');
      expect(LumeAggregator.versionSignature('三人游 (加速版)'), 'speedup');
      expect(LumeAggregator.versionSignature('三人游伴奏'), 'inst');
      expect(LumeAggregator.versionSignature('三人游现场版'), 'live');
    });

    test('正常歌名里的关键词不误判', () {
      expect(LumeAggregator.versionSignature('Live Forever'), '');
      expect(LumeAggregator.versionSignature('Olive'), '');
      expect(LumeAggregator.versionSignature('Cover Me'), '');
      expect(LumeAggregator.versionSignature('Melody'), '');
    });

    test('baseTitle 去掉版本后缀与括号', () {
      expect(LumeAggregator.baseTitle('三人游 (Live)'), '三人游');
      expect(LumeAggregator.baseTitle('三人游（现场版）'), '三人游');
      expect(LumeAggregator.baseTitle('三人游伴奏'), '三人游');
      expect(LumeAggregator.baseTitle('Melody'), 'melody');
    });
  });

  test('qualityMap 把 flac 映射到源接口参数', () async {
    final rule = LumeSourceRule.fromJson({
      'id': 'quality-test',
      'name': 'quality-test',
      'qualityMap': {'128k': '128', '320k': '320', 'flac': '999'},
      'search': {'url': 'https://example.com/search?q={keyword}'},
      'play': {'kind': 'template', 'url': 'https://example.com/{id}?br={quality}'},
    });
    const track = LumeTrack(id: '42', title: 'test', artist: 'artist');
    final engine = LumeSourceEngine();
    expect(
      await engine.resolvePlayUrl(rule, track, quality: 'flac'),
      'https://example.com/42?br=999',
    );
    expect(
      await engine.resolvePlayUrl(rule, track, quality: '320k'),
      'https://example.com/42?br=320',
    );
  });
}
