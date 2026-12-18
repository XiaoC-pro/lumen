import 'package:flutter_test/flutter_test.dart';

import 'package:mintmusic/features/player/presentation/widgets/amll_lyric_player.dart';

void main() {
  group('歌词锚点按播放倍速推进', () {
    test('1x 倍速按真实时间推进', () {
      expect(
        extrapolateLyricPositionMs(
          anchorPositionMs: 1000,
          anchorWallMs: 10000,
          nowMs: 12000,
        ),
        3000,
      );
    });

    test('1.5x 倍速时歌词位置按 1.5 倍推进', () {
      expect(
        extrapolateLyricPositionMs(
          anchorPositionMs: 5000,
          anchorWallMs: 10000,
          nowMs: 12000,
          playbackSpeed: 1.5,
        ),
        8000,
      );
    });

    test('0.75x 倍速时歌词位置按 0.75 倍推进', () {
      expect(
        extrapolateLyricPositionMs(
          anchorPositionMs: 5000,
          anchorWallMs: 10000,
          nowMs: 14000,
          playbackSpeed: 0.75,
        ),
        8000,
      );
    });

    test('时钟回退时不产生负增量', () {
      expect(
        extrapolateLyricPositionMs(
          anchorPositionMs: 5000,
          anchorWallMs: 10000,
          nowMs: 9000,
          playbackSpeed: 1.25,
        ),
        5000,
      );
    });
  });
}
