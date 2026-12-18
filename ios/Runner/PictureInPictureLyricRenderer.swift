import UIKit
import AVFoundation
import CoreMedia
import CoreVideo

/// Draws the picture-in-picture lyrics as native UIKit content instead of
/// scaling a bitmap to fill the system window.
///
/// 6.9.2 layout contract:
/// - main lyrics are always 12pt and translations 8.4pt; no fit-to-window
///   scaling and no shrink-to-fit path exists;
/// - every visible lyric row is a single line. Short rows are centred, while
///   an overflowing row keeps its font size and marquees horizontally;
/// - the preferred window width is a pure function of the visible row count
///   (main rows plus visible translations): 372pt for one row, +56pt per
///   additional row. Text length never changes the frame width;
/// - the height is the sum of the visible row heights and fixed gaps.
final class PictureInPictureLyricRenderer: UIView {
    struct LyricLine {
        let timeMs: Double
        let text: String
        let translation: String?
    }

    private struct VisibleLine {
        let text: String
        let translation: String?
        let active: Bool
    }

    private struct VisualRow {
        let text: String
        let font: UIFont
        let height: CGFloat
        let width: CGFloat
        let active: Bool
        let isTranslation: Bool
        let gapAfter: CGFloat
    }

    private struct ContentKey: Equatable {
        let texts: [String]
        let translations: [String]
        let maxLineNum: Int
        let showTranslation: Bool
        let placeholder: String
    }

    static let baseFontPt: CGFloat = 12.0
    static let translationFontScale: CGFloat = 0.70
    static let frameDuration = CMTime(value: 1, timescale: 30)
    static let baseWidthPt: CGFloat = 372.0
    static let extraRowWidthPt: CGFloat = 56.0
    static let horizontalInsetPt: CGFloat = 14.0
    static let verticalPaddingPt: CGFloat = 9.0
    static let itemGapPt: CGFloat = 3.0
    static let translationGapPt: CGFloat = 1.0
    static let marqueeSpeedPtPerSecond: CGFloat = 24.0
    static let marqueeStartHold: CFTimeInterval = 0.9
    static let marqueeEndHold: CFTimeInterval = 0.9
    static let backgroundMarginPt: CGFloat = 0.5
    static let cornerRadiusPt: CGFloat = 18.0

    private var rows: [VisualRow] = []
    private var preferredSize: CGSize = .zero
    private var opacityPercent = 90
    private var playedColor: UInt32 = 0xFFFFFFFF
    private var unplayColor: UInt32 = 0xFF8E8E93
    private var contentKey: ContentKey?
    private var scrollClock: CFTimeInterval = 0
    private var now: CFTimeInterval = 0
    private var lastBoundsSize: CGSize = .zero

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        isUserInteractionEnabled = false
        clipsToBounds = true
        contentMode = .redraw
        layer.isOpaque = false
        layer.backgroundColor = UIColor.clear.cgColor
    }

    required init?(coder: NSCoder) {
        fatalError("PictureInPictureLyricRenderer is created in code")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if bounds.size != lastBoundsSize {
            lastBoundsSize = bounds.size
            setNeedsDisplay()
        }
    }

    /// Updates the presented lyric state and returns the row-count-driven
    /// preferred size for the system PiP window. `opacityPercent` and colours
    /// only affect drawing; text changes restart the marquee at its leading
    /// edge. Active-line colour changes do not restart it.
    @discardableResult
    func update(
        lines: [LyricLine],
        activeIndex: Int,
        maxLineNum: Int,
        opacityPercent: Int,
        playedColor: UInt32,
        unplayColor: UInt32,
        showTranslation: Bool,
        placeholder: String
    ) -> CGSize {
        let budget = max(1, min(3, maxLineNum))
        let active = lines.isEmpty ? 0 : max(0, min(activeIndex, lines.count - 1))
        let visible = selectVisibleLines(
            lines: lines,
            active: active,
            budget: budget,
            showTranslation: showTranslation,
            placeholder: placeholder
        )
        let activeOffset = visible.firstIndex(where: { $0.active }) ?? 0
        self.rows = buildRows(visible: visible, activeOffset: activeOffset)
        self.opacityPercent = max(0, min(100, opacityPercent))
        self.playedColor = playedColor
        self.unplayColor = unplayColor

        let rowCount = max(1, rows.count)
        let width = Self.baseWidthPt + CGFloat(max(0, rowCount - 1)) * Self.extraRowWidthPt
        let contentHeight = rows.reduce(CGFloat(0)) { $0 + $1.height + $1.gapAfter }
        preferredSize = CGSize(
            width: width,
            height: max(1, ceil(contentHeight + Self.verticalPaddingPt * 2))
        )

        let key = ContentKey(
            texts: visible.map { $0.text },
            translations: visible.map { $0.translation ?? "" },
            maxLineNum: budget,
            showTranslation: showTranslation,
            placeholder: placeholder
        )
        if key != contentKey {
            contentKey = key
            scrollClock = now
        }
        setNeedsDisplay()
        return preferredSize
    }

    /// Advances the marquee clock. Called by the handler's 30 Hz timer, also
    /// while playback is paused, so long static lyrics remain readable.
    func advance(to hostTime: CFTimeInterval) {
        if now == 0 {
            scrollClock = hostTime
        }
        now = hostTime
        if marqueeActive {
            setNeedsDisplay()
        }
    }

    private var marqueeActive: Bool {
        let width = bounds.width > 1 ? bounds.width : preferredSize.width
        let availableWidth = max(1, width - Self.horizontalInsetPt * 2)
        return rows.contains { $0.width > availableWidth + 0.5 }
    }

    private func selectVisibleLines(
        lines: [LyricLine],
        active: Int,
        budget: Int,
        showTranslation: Bool,
        placeholder: String
    ) -> [VisibleLine] {
        if lines.isEmpty {
            return [VisibleLine(text: placeholder, translation: nil, active: true)]
        }

        func normalizedTranslation(_ index: Int) -> String? {
            guard showTranslation else { return nil }
            guard let raw = lines[index].translation else { return nil }
            let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            return value.isEmpty ? nil : value
        }

        var remaining = budget - 1
        var start = active
        var end = active + 1
        var previous = active - 1
        while remaining > 0 && previous >= 0 {
            start = previous
            previous -= 1
            remaining -= 1
        }

        var next = end
        while remaining > 0 && next < lines.count {
            end = next + 1
            next += 1
            remaining -= 1
        }

        return (start..<end).map { index in
            let raw = lines[index].text
            return VisibleLine(
                text: raw.isEmpty ? "♪" : raw,
                translation: normalizedTranslation(index),
                active: index == active
            )
        }
    }

    private func buildRows(visible: [VisibleLine], activeOffset: Int) -> [VisualRow] {
        var result: [VisualRow] = []
        let mainSize = Self.baseFontPt
        let translationSize = mainSize * Self.translationFontScale

        for (index, item) in visible.enumerated() {
            let isActive = index == activeOffset
            let mainFont = UIFont.systemFont(
                ofSize: mainSize,
                weight: isActive ? .semibold : .regular
            )
            let mainHeight = ceil(mainFont.lineHeight) + 2
            let mainWidth = ceil(
                (item.text as NSString).size(withAttributes: [.font: mainFont]).width
            )
            let hasTranslation = item.translation != nil
            let isLastItem = index == visible.count - 1
            let mainGap: CGFloat
            if hasTranslation {
                mainGap = Self.translationGapPt
            } else if isLastItem {
                mainGap = 0
            } else {
                mainGap = Self.itemGapPt
            }
            result.append(
                VisualRow(
                    text: item.text,
                    font: mainFont,
                    height: mainHeight,
                    width: mainWidth,
                    active: isActive,
                    isTranslation: false,
                    gapAfter: mainGap
                )
            )

            if let translation = item.translation {
                let translationFont = UIFont.systemFont(ofSize: translationSize, weight: .regular)
                let translationHeight = ceil(translationFont.lineHeight) + 2
                let translationWidth = ceil(
                    (translation as NSString).size(withAttributes: [.font: translationFont]).width
                )
                result.append(
                    VisualRow(
                        text: translation,
                        font: translationFont,
                        height: translationHeight,
                        width: translationWidth,
                        active: isActive,
                        isTranslation: true,
                        gapAfter: isLastItem ? 0 : Self.itemGapPt
                    )
                )
            }
        }
        return result
    }

    override func draw(_ rect: CGRect) {
        guard !rows.isEmpty, bounds.width > 0, bounds.height > 0 else { return }
        guard let context = UIGraphicsGetCurrentContext() else { return }

        let backgroundAlpha = CGFloat(max(0, min(100, opacityPercent))) / 100.0
        if backgroundAlpha > 0 {
            let backgroundRect = bounds.insetBy(
                dx: Self.backgroundMarginPt,
                dy: Self.backgroundMarginPt
            )
            let radius = min(Self.cornerRadiusPt, max(0, backgroundRect.height / 2))
            context.saveGState()
            context.setFillColor(UIColor.black.withAlphaComponent(backgroundAlpha).cgColor)
            context.addPath(UIBezierPath(roundedRect: backgroundRect, cornerRadius: radius).cgPath)
            context.fillPath()
            context.restoreGState()
        }

        let inset = Self.horizontalInsetPt
        let availableWidth = max(1, bounds.width - inset * 2)
        let totalHeight = rows.reduce(CGFloat(0)) { $0 + $1.height + $1.gapAfter }
        var y = max(Self.verticalPaddingPt * 0.5, (bounds.height - totalHeight) / 2)
        let played = Self.color(fromARGB: playedColor)
        let unplayed = Self.color(fromARGB: unplayColor)

        for row in rows {
            let baseColor = row.active ? played : unplayed
            let textColor = row.isTranslation
                ? baseColor.withAlphaComponent(baseColor.cgColor.alpha * 0.84)
                : baseColor
            let paragraph = NSMutableParagraphStyle()
            paragraph.alignment = .left
            paragraph.lineBreakMode = .byClipping
            let attributed = NSAttributedString(
                string: row.text,
                attributes: [
                    .font: row.font,
                    .foregroundColor: textColor,
                    .paragraphStyle: paragraph,
                ]
            )

            let overflow = max(0, row.width - availableWidth)
            let x: CGFloat
            if overflow > 0.5 {
                x = inset - marqueeOffset(overflow: overflow, at: now)
            } else {
                x = (bounds.width - row.width) / 2
            }

            context.saveGState()
            context.clip(
                to: CGRect(
                    x: inset,
                    y: y,
                    width: availableWidth,
                    height: row.height + 2
                )
            )
            attributed.draw(at: CGPoint(x: x, y: y))
            context.restoreGState()
            y += row.height + row.gapAfter
        }
    }

    /// Smooth ping-pong marquee: hold at the leading edge, scroll left until
    /// the trailing edge is visible, hold, then scroll back. It never changes
    /// the font or asks the system PiP window to expand for a long sentence.
    private func marqueeOffset(overflow: CGFloat, at time: CFTimeInterval) -> CGFloat {
        let distance = Double(max(0, overflow))
        let speed = Double(Self.marqueeSpeedPtPerSecond)
        guard distance > 0, speed > 0 else { return 0 }
        let travel = distance / speed
        let startHold = Self.marqueeStartHold
        let endHold = Self.marqueeEndHold
        let cycle = startHold + travel + endHold + travel
        guard cycle > 0 else { return 0 }
        let elapsed = max(0, time - scrollClock)
        var phase = elapsed.truncatingRemainder(dividingBy: cycle)
        if phase < startHold {
            return 0
        }
        phase -= startHold
        if phase < travel {
            return CGFloat(min(distance, phase * speed))
        }
        phase -= travel
        if phase < endHold {
            return CGFloat(distance)
        }
        phase -= endHold
        return CGFloat(max(0, distance - phase * speed))
    }

    private static func color(fromARGB value: UInt32) -> UIColor {
        let alpha = CGFloat((value >> 24) & 0xFF) / 255.0
        let red = CGFloat((value >> 16) & 0xFF) / 255.0
        let green = CGFloat((value >> 8) & 0xFF) / 255.0
        let blue = CGFloat(value & 0xFF) / 255.0
        return UIColor(red: red, green: green, blue: blue, alpha: alpha == 0 ? 1.0 : alpha)
    }

    /// A transparent sample buffer keeps the video-call PiP route alive and
    /// supplies AVKit's readiness signal. All visible lyric pixels are drawn
    /// by the native view above, so UIKit's point typography never gets scaled
    /// when iOS rounds or clamps the outer window.
    func makeSampleBuffer(presentationTime: CMTime, pointSize: CGSize) -> CMSampleBuffer? {
        let width = max(1, Int(pointSize.width.rounded()))
        let height = max(1, Int(pointSize.height.rounded()))
        let attributes: [CFString: Any] = [
            kCVPixelBufferCGImageCompatibilityKey: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey: true,
            kCVPixelBufferMetalCompatibilityKey: true,
            kCVPixelBufferIOSurfacePropertiesKey: [:] as [CFString: Any],
        ]
        var pixelBuffer: CVPixelBuffer?
        let createStatus = CVPixelBufferCreate(
            kCFAllocatorDefault,
            width,
            height,
            kCVPixelFormatType_32BGRA,
            attributes as CFDictionary,
            &pixelBuffer
        )
        guard createStatus == kCVReturnSuccess, let buffer = pixelBuffer else { return nil }
        let lockStatus = CVPixelBufferLockBaseAddress(buffer, [])
        guard lockStatus == kCVReturnSuccess, let baseAddress = CVPixelBufferGetBaseAddress(buffer) else {
            return nil
        }
        memset(baseAddress, 0, CVPixelBufferGetBytesPerRow(buffer) * height)
        CVPixelBufferUnlockBaseAddress(buffer, [])

        var formatDescription: CMVideoFormatDescription?
        let formatStatus = CMVideoFormatDescriptionCreateForImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: buffer,
            formatDescriptionOut: &formatDescription
        )
        guard formatStatus == noErr, let format = formatDescription else { return nil }
        var timing = CMSampleTimingInfo(
            duration: Self.frameDuration,
            presentationTimeStamp: presentationTime,
            decodeTimeStamp: .invalid
        )
        var sampleBuffer: CMSampleBuffer?
        let sampleStatus = CMSampleBufferCreateReadyWithImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: buffer,
            formatDescription: format,
            sampleTiming: &timing,
            sampleBufferOut: &sampleBuffer
        )
        guard sampleStatus == noErr else { return nil }
        return sampleBuffer
    }
}
