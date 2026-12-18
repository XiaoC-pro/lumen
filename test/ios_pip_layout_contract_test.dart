import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

// These checks guard the native 6.9.2 picture-in-picture contract on hosts
// without Xcode. The macOS release job compiles the same Swift files; this
// test catches accidental returns to fit-to-window scaling, text-driven frame
// width, truncation, or a detached system-host layer.
void main() {
  late String renderer;
  late String handler;

  setUpAll(() {
    renderer = File(
      'ios/Runner/PictureInPictureLyricRenderer.swift',
    ).readAsStringSync();
    handler = File(
      'ios/Runner/PictureInPictureLyricHandler.swift',
    ).readAsStringSync();
  });

  test('native lyric canvas keeps readable fixed point typography', () {
    expect(
      renderer,
      contains('final class PictureInPictureLyricRenderer: UIView'),
    );
    expect(renderer, contains('static let baseFontPt: CGFloat = 12.0'));
    expect(
      renderer,
      contains('static let translationFontScale: CGFloat = 0.70'),
    );
    expect(renderer, contains('UIFont.systemFont('));
    expect(renderer, contains('attributed.draw(at:'));
    expect(renderer, isNot(contains('minimumFont')));
    expect(renderer, isNot(contains('windowScalePercent')));
    expect(renderer, isNot(contains('byTruncatingTail')));
  });

  test('frame width is a pure function of visible row count', () {
    expect(renderer, contains('static let baseWidthPt: CGFloat = 372.0'));
    expect(renderer, contains('static let extraRowWidthPt: CGFloat = 56.0'));
    expect(
      renderer,
      contains(
        'let width = Self.baseWidthPt + CGFloat(max(0, rowCount - 1)) * Self.extraRowWidthPt',
      ),
    );
    expect(renderer, contains('let rowCount = max(1, rows.count)'));
    expect(renderer, contains('width: width,'));
    expect(renderer, isNot(contains('maxTextWidth + inset')));
    expect(renderer, isNot(contains('maxTextWidth + Self.horizontalInsetPt')));
  });

  test('long rows stay on one line and marquee without shrinking', () {
    expect(renderer, contains('paragraph.lineBreakMode = .byClipping'));
    expect(
      renderer,
      contains('static let marqueeSpeedPtPerSecond: CGFloat = 24.0'),
    );
    expect(
      renderer,
      contains(
        'private func marqueeOffset(overflow: CGFloat, at time: CFTimeInterval) -> CGFloat',
      ),
    );
    expect(
      renderer,
      contains('x = inset - marqueeOffset(overflow: overflow, at: now)'),
    );
    expect(renderer, contains('context.clip('));
    expect(renderer, contains('distance - phase * speed'));
    expect(renderer, isNot(contains('fontSize * maxTextWidth')));
  });

  test('marquee advances independently from the sample-buffer clock', () {
    expect(handler, contains('renderer.advance(to: now)'));
    expect(handler, contains('renderer.update('));
    expect(handler, contains('renderer.makeSampleBuffer('));
    expect(handler, isNot(contains('renderer.makeFrame(')));
    expect(
      renderer,
      contains(
        'func makeSampleBuffer(presentationTime: CMTime, pointSize: CGSize) -> CMSampleBuffer?',
      ),
    );
  });

  test(
    'PiP lyrics keep the active line at the top with upcoming lines below',
    () {
      expect(renderer, contains('let end = min(lines.count, active + budget)'));
      expect(renderer, contains('return (active..<end).map { index in'));
      expect(renderer, isNot(contains('var previous = active - 1')));
      expect(renderer, isNot(contains('start = previous')));
      expect(
        renderer,
        contains(
          'let activeOffset = visible.firstIndex(where: { \$0.active }) ?? 0',
        ),
      );
    },
  );

  test('PiP layer and native lyric view fill the system host', () {
    expect(handler, contains('renderedLayer.frame = bounds'));
    expect(handler, contains('lyricCanvas?.frame = bounds'));
    expect(handler, contains('videoCallContentView.addSubview(renderer)'));
    expect(
      handler,
      contains(
        'targetLayer.insertSublayer(displayLayer, below: renderer.layer)',
      ),
    );
    expect(handler, contains('renderer.isHidden = true'));
    expect(
      handler,
      contains('displayLayer.frame = videoCallContentView.bounds'),
    );
    expect(handler, isNot(contains('videoCallContentView.contentSize')));
  });

  test('live row-count changes update preferred size, geometry and CA', () {
    expect(
      handler,
      contains('videoCallContentController.preferredContentSize = size'),
    );
    expect(handler, contains('sourceWidthConstraint?.constant = size.width'));
    expect(handler, contains('sourceHeightConstraint?.constant = size.height'));
    expect(
      handler,
      contains('sourceWidthConstraint?.constant = layoutWindowSize.width'),
    );
    expect(
      handler,
      contains('sourceHeightConstraint?.constant = layoutWindowSize.height'),
    );
    expect(handler, contains('CATransaction.flush()'));
    expect(handler, contains('window.addSubview(videoCallSourceHost)'));
    expect(
      handler,
      isNot(contains('window.insertSubview(videoCallSourceHost, at: 0)')),
    );
  });
}
