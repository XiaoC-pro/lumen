import 'package:flutter_test/flutter_test.dart';
import 'package:mintmusic/features/lume_daily/application/lume_daily_providers.dart';
import 'package:mintmusic/features/lume_daily/data/lume_account_store.dart';
import 'package:mintmusic/features/lume_daily/data/lume_daily_api.dart';

LumeDailyTrack _track({
  required LumeMusicProvider provider,
  required String id,
  required String title,
  List<String> artists = const ['林俊杰'],
  String album = '专辑',
  int duration = 240,
  String? isrc,
}) {
  return LumeDailyTrack(
    provider: provider,
    platformId: id,
    title: title,
    artists: artists,
    album: album,
    duration: duration,
    isrc: isrc,
  );
}

void main() {
  group('mergeLumeDailyTracks', () {
    test('两个平台的同一首歌合并为一条并记录来源', () {
      final merged = mergeLumeDailyTracks([
        _track(
          provider: LumeMusicProvider.qq,
          id: 'qq-mid-1',
          title: '我还想她',
          album: 'JJ陆',
          duration: 241,
          isrc: 'TWA531300000',
        ),
        _track(
          provider: LumeMusicProvider.netease,
          id: '163-1',
          title: '我还想她',
          artists: const ['林俊杰'],
          album: 'JJ陆',
          duration: 240,
          isrc: 'TWA531300000',
        ),
      ]);

      expect(merged, hasLength(1));
      final song = merged.single;
      expect(song.title, '我还想她');
      expect(song.artist, '林俊杰');
      expect(song.source, 'lume:agg');
      expect(
        lumeDailyPlatformsOf(song),
        [LumeMusicProvider.qq, LumeMusicProvider.netease],
      );
      expect(song.lx?['lumeDailyIds'], {
        'qq': 'qq-mid-1',
        'netease': '163-1',
      });
      expect(song.lx?['lumeDailyIsrc'], 'TWA531300000');
    });

    test('歌名大小写、标点与全半角差异不影响合并', () {
      final merged = mergeLumeDailyTracks([
        _track(
          provider: LumeMusicProvider.qq,
          id: 'q1',
          title: 'Hey, JUDE!',
          artists: const ['The Beatles'],
        ),
        _track(
          provider: LumeMusicProvider.netease,
          id: 'n1',
          title: 'ｈｅｙ　ｊｕｄｅ',
          artists: const ['the beatles'],
        ),
      ]);

      expect(merged, hasLength(1));
      expect(merged.single.artist, 'The Beatles');
    });

    test('ISRC 相同即使标题写法不同也合并', () {
      final merged = mergeLumeDailyTracks([
        _track(
          provider: LumeMusicProvider.qq,
          id: 'q1',
          title: 'Original Title',
          isrc: 'tw-a53-13-00000',
        ),
        _track(
          provider: LumeMusicProvider.netease,
          id: 'n1',
          title: '另一个平台的标题',
          artists: const ['不同歌手名'],
          isrc: 'TWA531300000',
        ),
      ]);

      expect(merged, hasLength(1));
      expect(
        lumeDailyPlatformsOf(merged.single),
        [LumeMusicProvider.qq, LumeMusicProvider.netease],
      );
    });

    test('歌名相同但歌手不同的歌曲保持独立', () {
      final merged = mergeLumeDailyTracks([
        _track(
          provider: LumeMusicProvider.qq,
          id: 'q1',
          title: '以后别做朋友',
          artists: const ['周兴哲'],
        ),
        _track(
          provider: LumeMusicProvider.qq,
          id: 'q2',
          title: '以后别做朋友',
          artists: const ['翻唱歌手'],
        ),
        _track(
          provider: LumeMusicProvider.netease,
          id: 'n1',
          title: '以后别做朋友',
          artists: const ['周兴哲'],
        ),
      ]);

      expect(merged, hasLength(2));
      expect(lumeDailyPlatformsOf(merged[0]), [
        LumeMusicProvider.qq,
        LumeMusicProvider.netease,
      ]);
      expect(lumeDailyPlatformsOf(merged[1]), [LumeMusicProvider.qq]);
    });

    test('同一平台重复歌曲同样只保留一条', () {
      final merged = mergeLumeDailyTracks([
        _track(
          provider: LumeMusicProvider.netease,
          id: 'n1',
          title: '认真的雪',
          artists: const ['薛之谦'],
        ),
        _track(
          provider: LumeMusicProvider.netease,
          id: 'n2',
          title: '认真的雪',
          artists: const ['薛之谦'],
        ),
      ]);

      expect(merged, hasLength(1));
      expect(lumeDailyPlatformsOf(merged.single), [LumeMusicProvider.netease]);
      expect(merged.single.lx?['lumeDailyIds'], {'netease': 'n1'});
    });

    test('歌手名带别名或英文后缀时仍能匹配', () {
      final merged = mergeLumeDailyTracks([
        _track(
          provider: LumeMusicProvider.qq,
          id: 'q1',
          title: '泡沫',
          artists: const ['G.E.M. 邓紫棋'],
        ),
        _track(
          provider: LumeMusicProvider.netease,
          id: 'n1',
          title: '泡沫',
          artists: const ['邓紫棋'],
        ),
      ]);

      expect(merged, hasLength(1));
    });
  });

  group('LumeAccountStore cookie helpers', () {
    test('解析 QQ 音乐 UIN 与登录可用性', () {
      final cookies = {
        'uin': 'o0012345678',
        'qm_keyst': 'music-key',
      };
      expect(LumeAccountStore.qqUin(cookies), '12345678');
      expect(LumeAccountStore.qqMusicKey(cookies), 'music-key');
      expect(LumeAccountStore.isUsable(LumeMusicProvider.qq, cookies), isTrue);
      expect(
        LumeAccountStore.isUsable(LumeMusicProvider.qq, {'uin': '123'}),
        isFalse,
      );
    });

    test('网易云音乐 MUSIC_U 即可判定登录', () {
      expect(
        LumeAccountStore.isUsable(
          LumeMusicProvider.netease,
          {'MUSIC_U': 'token', '__csrf': 'csrf'},
        ),
        isTrue,
      );
      expect(
        LumeAccountStore.neteaseCsrf({'__csrf': 'csrf'}),
        'csrf',
      );
      expect(
        LumeAccountStore.isUsable(LumeMusicProvider.netease, const {}),
        isFalse,
      );
    });
  });
}
