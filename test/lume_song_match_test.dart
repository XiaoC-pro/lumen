import 'package:flutter_test/flutter_test.dart';
import 'package:mintmusic/features/lume_sources/application/lume_aggregator.dart';
import 'package:mintmusic/features/lume_sources/data/lume_source_repository.dart';
import 'package:mintmusic/features/lume_sources/data/lume_source_engine.dart';
import 'package:mintmusic/features/lume_sources/domain/lume_source_rule.dart';
import 'package:mintmusic/features/player/domain/models/song.dart';
import 'package:mintmusic/features/together/domain/track_key.dart';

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

    test('音乐节/巡演/演唱会等现场演出标题识别为 live 版本', () {
      expect(LumeAggregator.versionSignature('怪物 (2023云思妙想音乐艺术节洛杉矶站)'), 'live');
      expect(
        LumeAggregator.versionSignature(
          '怪物 (YOASOBI 5th ANNIVERSARY DOME LIVE 2024 “超現実”)',
        ),
        'live',
      );
      expect(LumeAggregator.versionSignature('怪物'), '');
      expect(LumeAggregator.versionSignature('Monster'), '');
    });

    test('baseTitle 去掉版本后缀与括号', () {
      expect(LumeAggregator.baseTitle('三人游 (Live)'), '三人游');
      expect(LumeAggregator.baseTitle('三人游（现场版）'), '三人游');
      expect(LumeAggregator.baseTitle('三人游伴奏'), '三人游');
      expect(LumeAggregator.baseTitle('Melody'), 'melody');
    });
  });

  group('版本变体与翻译括号（Re-Recording 误合并回归）', () {
    test('重录/重制/Acoustic/Edit 识别为版本变体', () {
      expect(LumeAggregator.versionSignature('爆弾魔 (Re-Recording)'), 'rerecord');
      expect(LumeAggregator.versionSignature('爆弾魔（重录版）'), 'rerecord');
      expect(LumeAggregator.versionSignature('光辉岁月 (Remastered)'), 'rerecord');
      expect(LumeAggregator.versionSignature('Shape of You (Acoustic)'), 'acoustic');
      expect(LumeAggregator.versionSignature('Faded (Radio Edit)'), 'edit');
    });

    test('版本变体不与原版共用去重键', () {
      expect(
        LumeAggregator.versionSignature('爆弾魔 (Re-Recording)'),
        isNot(LumeAggregator.versionSignature('爆弾魔')),
      );
    });

    test('翻译括号保留为歌曲身份的一部分', () {
      expect(LumeAggregator.versionSignature('夜に駆ける（向夜晚奔去）'), '');
      expect(LumeAggregator.baseTitle('夜に駆ける（向夜晚奔去）'), '夜に駆ける向夜晚奔去');
      expect(LumeAggregator.baseTitle('夜に駆ける'), '夜に駆ける');
    });

    test('TrackKey v2：版本括号剥掉、翻译括号保留', () {
      expect(
        TrackKey.build(title: '三人游 (Live)', artist: '方大同'),
        TrackKey.build(title: '三人游', artist: '方大同'),
      );
      expect(
        TrackKey.build(title: '夜に駆ける', artist: 'YOASOBI'),
        isNot(TrackKey.build(title: '夜に駆ける（向夜晚奔去）', artist: 'YOASOBI')),
      );
    });
  });

  test('qualityMap 把 flac 映射到源接口参数', () async {
    final rule = LumeSourceRule.fromJson({
      'id': 'quality-test',
      'name': 'quality-test',
      'qualityMap': {'128k': '128', '320k': '320', 'flac': '999'},
      'search': {'url': 'https://example.com/search?q={keyword}'},
      'play': {
        'kind': 'template',
        'url': 'https://example.com/{id}?br={quality}',
      },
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

  group('LumeRuleRuntime.searchKeyword', () {
    test('去掉歌名与歌手里的纯别名括号', () {
      expect(
        LumeRuleRuntime.searchKeyword('レプリカント (复制人)', 'ヨルシカ (Yorushika)'),
        'レプリカント ヨルシカ',
      );
      expect(LumeRuleRuntime.searchKeyword('NAME', '綴'), 'NAME 綴');
    });

    test('保留版本标签与合作信息', () {
      expect(
        LumeRuleRuntime.searchKeyword('三人游 (Live)', '方大同'),
        '三人游 (Live) 方大同',
      );
      expect(
        LumeRuleRuntime.searchKeyword('歌 (feat. 某人)', '歌手 (别名)'),
        '歌 (feat. 某人) 歌手',
      );
    });

    test('多歌手分隔符与多余空格清理', () {
      expect(LumeRuleRuntime.searchKeyword('歌  (原版)', '甲 / 乙, 丙'), '歌 甲 乙 丙');
    });
  });

  group('LumeAggregator.fillMissingMetadata', () {
    const primary = Song(
      id: 'gd:28029112',
      title: '三人游',
      artist: '方大同',
      album: '',
      duration: 0,
      coverUrl: 'https://pic.example/cover.jpg',
    );
    const alt1 = Song(
      id: 'kugou:abc',
      title: '三人游',
      artist: '方大同',
      album: '橙月',
      duration: 0,
    );
    const alt2 = Song(
      id: 'kugou:def',
      title: '三人游',
      artist: '方大同',
      album: '',
      duration: 237,
    );

    test('主候选缺时长/专辑时从同组其他源补齐', () {
      final merged = LumeAggregator.fillMissingMetadata(primary, [
        primary,
        alt1,
        alt2,
      ]);
      expect(merged.duration, 237);
      expect(merged.album, '橙月');
      expect(merged.coverUrl, 'https://pic.example/cover.jpg');
    });

    test('主候选已有有效值时不覆盖', () {
      const full = Song(
        id: 'x',
        title: '三人游',
        artist: '方大同',
        album: '橙月',
        duration: 237,
        coverUrl: 'https://pic.example/good.jpg',
      );
      final merged = LumeAggregator.fillMissingMetadata(full, [
        full,
        const Song(
          id: 'y',
          title: '三人游',
          artist: '方大同',
          album: '其它',
          duration: 300,
          coverUrl: 'https://pic.example/other.jpg',
        ),
      ]);
      expect(merged.duration, 237);
      expect(merged.album, '橙月');
      expect(merged.coverUrl, 'https://pic.example/good.jpg');
    });
  });

  group('LumeAggregator.artistMatchScore', () {
    test('完全一致与合作曲里的共同歌手算命中', () {
      expect(LumeAggregator.artistMatchScore(['单依纯'], ['单依纯']), 3);
      expect(LumeAggregator.artistMatchScore(['梨冻紧'], ['梨冻紧', 'Wiz_H张子豪']), 3);
    });

    test('别名写法互相包含算命中（罗生门 QQ 版歌手叫张子豪）', () {
      expect(
        LumeAggregator.artistMatchScore(['Wiz_H张子豪'], ['张子豪']),
        greaterThan(0),
      );
      expect(
        LumeAggregator.artistMatchScore(['张子豪'], ['Wiz_H张子豪']),
        greaterThan(0),
      );
    });

    test('无关歌手和过短片段不命中', () {
      expect(LumeAggregator.artistMatchScore(['周杰伦'], ['林俊杰']), 0);
      expect(LumeAggregator.artistMatchScore(['张子豪'], ['张']), 0);
      expect(LumeAggregator.artistMatchScore(['张子豪'], ['李宗盛']), 0);
    });
  });
}
