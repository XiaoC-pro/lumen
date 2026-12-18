import 'package:flutter_test/flutter_test.dart';
import 'package:mintmusic/features/player/application/dynamic_island_lyric_controller.dart';
import 'package:mintmusic/features/player/application/lyric_controller.dart';
import 'package:mintmusic/features/player/domain/models/dynamic_island_lyric_settings.dart';
import 'package:mintmusic/features/player/domain/models/song.dart';

Song _song({String id = 's1', String source = 'lume:agg'}) => Song(
  id: id,
  title: '不为谁而作的歌',
  artist: '林俊杰',
  album: '',
  duration: 240,
  source: source,
);

void main() {
  group('DynamicIslandLyricSettings', () {
    test('defaults and round-trip encode/decode', () {
      final s = DynamicIslandLyricSettings.defaults;
      expect(s.enable, isFalse);
      expect(s.showTranslation, isTrue);
      expect(s.maxLineNum, 2);
      expect(s.fontSize, 15);
      expect(s.opacityPercent, 92);
      expect(s.windowScalePercent, 100);

      final decoded = DynamicIslandLyricSettings.decode(s.encode());
      expect(decoded, s);
    });

    test('copyWith and decode clamp invalid values', () {
      final decoded = DynamicIslandLyricSettings.decode(
        '{"enable":true,"maxLineNum":99,"fontSize":1,"opacityPercent":500,"windowScalePercent":999}',
      );
      expect(decoded.enable, isTrue);
      expect(decoded.maxLineNum, 3);
      expect(decoded.fontSize, 12);
      expect(decoded.opacityPercent, 100);
      expect(decoded.windowScalePercent, 120);
      expect(decoded.copyWith(maxLineNum: 1).maxLineNum, 1);
    });

    test('transparent background and smaller frame survive persistence', () {
      final decoded = DynamicIslandLyricSettings.decode(
        '{"opacityPercent":0,"windowScalePercent":60}',
      );
      expect(decoded.opacityPercent, 0);
      expect(decoded.opacity, 0);
      expect(decoded.windowScalePercent, 60);
      expect(DynamicIslandLyricSettings.decode(decoded.encode()), decoded);
      expect(decoded.copyWith(windowScalePercent: 10).windowScalePercent, 60);
      expect(decoded.copyWith(opacityPercent: -5).opacityPercent, 0);
    });

    test('fine grained opacity and full frame range survive persistence', () {
      const custom = DynamicIslandLyricSettings(
        opacityPercent: 1,
        windowScalePercent: 119,
        maxLineNum: 1,
        showTranslation: true,
      );
      final decoded = DynamicIslandLyricSettings.decode(custom.encode());
      expect(decoded, custom);
      expect(decoded.opacity, closeTo(0.01, 0.000001));
      expect(decoded.opacityPercent, 1);
      expect(decoded.windowScalePercent, 119);
      expect(decoded.copyWith(opacityPercent: 100).opacity, 1);
      expect(decoded.copyWith(windowScalePercent: 120).windowScalePercent, 120);
      expect(decoded.copyWith(windowScalePercent: 60).windowScalePercent, 60);
    });

    test('legacy showRoman field is ignored and no longer persisted', () {
      final decoded = DynamicIslandLyricSettings.decode(
        '{"enable":true,"showTranslation":false,"showRoman":true}',
      );
      expect(decoded.enable, isTrue);
      expect(decoded.showTranslation, isFalse);
      expect(decoded.toJson().containsKey('showRoman'), isFalse);
      expect(decoded.encode().contains('showRoman'), isFalse);
    });

    test('invalid json falls back to defaults', () {
      expect(
        DynamicIslandLyricSettings.decode('not-json'),
        DynamicIslandLyricSettings.defaults,
      );
      expect(
        DynamicIslandLyricSettings.decode(null),
        DynamicIslandLyricSettings.defaults,
      );
    });
  });

  group('areLyricsReadyForDynamicIsland', () {
    final song = _song();

    test('rejects null song and loading lyric', () {
      expect(areLyricsReadyForDynamicIsland(null, const LyricState()), isFalse);
      expect(
        areLyricsReadyForDynamicIsland(
          song,
          const LyricState(
            isLoading: true,
            currentSongId: 's1',
            currentSongSource: 'lume:agg',
          ),
        ),
        isFalse,
      );
    });

    test('requires matching song id and source', () {
      expect(
        areLyricsReadyForDynamicIsland(
          song,
          const LyricState(currentSongId: 's1', currentSongSource: 'other'),
        ),
        isFalse,
      );
      expect(
        areLyricsReadyForDynamicIsland(
          song,
          const LyricState(currentSongId: 's1', currentSongSource: 'lume:agg'),
        ),
        isTrue,
      );
      expect(
        areLyricsReadyForDynamicIsland(
          song,
          const LyricState(currentSongId: 's2', currentSongSource: 'lume:agg'),
        ),
        isFalse,
      );
    });
  });
}
