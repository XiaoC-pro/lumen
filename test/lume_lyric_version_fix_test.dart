import 'package:flutter_test/flutter_test.dart';
import 'package:mintmusic/features/lume_sources/application/lume_aggregator.dart';
import 'package:mintmusic/features/player/application/lyric_controller.dart';
import 'package:mintmusic/features/player/domain/models/lyric_line.dart';
import 'package:mintmusic/features/player/domain/models/song.dart';
import 'package:mintmusic/features/player/domain/services/lyric_cache_service.dart';
import 'package:mintmusic/features/player/domain/services/ttml_db_service.dart';
import 'package:mintmusic/features/plugin/application/music_source_manager.dart';

class _FakeManager implements MusicSourceManager {
  _FakeManager(this.handler);

  final Future<LyricResult?> Function(Song song) handler;
  int calls = 0;

  @override
  Future<LyricResult?> getLyricResult(Song song) {
    calls++;
    return handler(song);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Song _song({
  int duration = 237,
  String ruleId = 'gd-netease',
  String trackId = '28029112',
}) {
  return Song(
    id: 'lume:agg:三人游|方大同',
    title: '三人游',
    artist: '方大同',
    album: '橙月',
    duration: duration,
    source: 'lume:agg',
    lx: <String, dynamic>{
      'lumeRuleId': ruleId,
      'lumeTrackId': trackId,
    },
  );
}

void main() {
  test('时长差超过 5 秒判定为不同版本，缺失时长不做判断', () {
    expect(LumeAggregator.durationMismatch(237, 169), isTrue);
    expect(LumeAggregator.durationMismatch(237, 236), isFalse);
    expect(LumeAggregator.durationMismatch(237, 242), isFalse);
    expect(LumeAggregator.durationMismatch(237, 0), isFalse);
    expect(LumeAggregator.durationMismatch(0, 237), isFalse);
  });

  test('播放解析结果把命中候选身份与时长写回歌曲', () {
    const song = Song(
      id: 'group-1',
      title: '三人游 单依纯',
      artist: '单依纯',
      album: '',
      duration: 237,
      source: 'lume:agg',
      lx: {
        'lumeRuleId': 'gd-netease',
        'lumeTrackId': 'old',
        'lumeVars': {'old': '1'},
      },
    );
    const resolution = LumePlayResolution(
      url: 'https://audio.example/raw.flac',
      ruleId: 'kugou',
      trackId: '3e49a10814a13df6cffca16967a8c779',
      title: '三人游',
      artist: '单依纯',
      album: '三人游',
      duration: 119,
      detail: 'hash',
      vars: {'hash': '3e49a10814a13df6cffca16967a8c779'},
      partial: false,
    );

    final merged = resolution.mergeInto(song);
    expect(merged.id, song.id);
    expect(merged.source, 'lume:agg');
    expect(merged.duration, 119);
    expect(merged.lx?['lumeRuleId'], 'kugou');
    expect(merged.lx?['lumeTrackId'], '3e49a10814a13df6cffca16967a8c779');
    expect(merged.lx?['lumeVars'], {'hash': '3e49a10814a13df6cffca16967a8c779'});
    expect(merged.lx?['lumeDetail'], 'hash');
  });

  test('歌词缓存 key 按真实播放身份区分，且旧版 v2 key 已失效', () {
    final a = _song(duration: 237, ruleId: 'gd-netease', trackId: '28029112');
    final b = _song(duration: 169, ruleId: 'kuwo', trackId: '475478481');

    expect(LyricCacheService.keyFor(a), isNot(LyricCacheService.keyFor(b)));
    expect(LyricCacheService.keyFor(a), startsWith('lume-lyric-v3::'));
    expect(LyricCacheService.keyFor(b), startsWith('lume-lyric-v3::'));
    expect(LyricCacheService.keyFor(a), isNot(startsWith('lume-lyric-v2::')));
  });

  test('同一首歌换源到另一个时长版本后，歌词按新身份重新加载', () async {
    final fake = _FakeManager((song) async {
      if (song.duration == 119) {
        return const LyricResult(lrc: '[00:00.00]单依纯 - 三人游');
      }
      return const LyricResult(lrc: '[00:00.00]方大同 - 三人游');
    });
    final controller = LyricController(fake, TtmlDbService());

    final original = _song(duration: 237);
    await controller.loadLyrics(original);
    await controller.loadLyrics(original);
    expect(fake.calls, 1);
    expect(controller.state.lines.first.plainText, '方大同 - 三人游');

    final switched = _song(
      duration: 119,
      ruleId: 'kugou',
      trackId: '3e49a10814a13df6cffca16967a8c779',
    );
    expect(
      LyricController.playbackIdentity(original),
      isNot(LyricController.playbackIdentity(switched)),
    );
    await controller.loadLyrics(switched);
    expect(fake.calls, 2);
    expect(controller.state.lines.first.plainText, '单依纯 - 三人游');
  });
}
