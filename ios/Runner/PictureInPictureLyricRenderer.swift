import UIKit
import AVFoundation
import CoreMedia
import CoreVideo

/// Renders the visible lyric rows into a transparent BGRA sample buffer.
///
/// The output is content-sized instead of using a fixed 3:1 canvas:
/// - `maxLineNum` is the number of visible main lyric lines; with translation
///   enabled, each visible translation adds one more visual row;
/// - width follows the longest visible main/translation row, height follows
///   every actual row (so one translated line naturally occupies two rows);
/// - the font scales with the PiP frame and shrinks only when a very long
///   line would otherwise overflow the maximum width.
/// The handler feeds `windowSize` back to the system PiP controller so the
/// actual floating window tracks the rendered frame.
final class PictureInPictureLyricRenderer {
    static let frameRate: Int32 = 30
    static let frameDuration = CMTime(value: 1, timescale: frameRate)

    /// Previous backing canvas was 960x320 for a 300x100pt PiP window.
    private static let pixelsPerPoint: CGFloat = 3.2
    private static let baseFontPx: CGFloat = 51.2 // 16pt at 100%.
    private static let horizontalInsetPx: CGFloat = 26
    private static let itemGapPx: CGFloat = 12
    private static let translationGapPx: CGFloat = 3
    private static let minWidthPx: CGFloat = 384 // 120pt at 100%.
    private static let maxWidthPx: CGFloat = 960 // 300pt at 100%.
    private static let minHeightPx: CGFloat = 92 // one lyric row at 100%.

    struct LyricLine {
        let timeMs: Double
        let text: String
        let translation: String?
    }

    struct Frame {
        let sampleBuffer: CMSampleBuffer
        let windowSize: CGSize
    }

    private struct VisibleLine {
        let text: String
        let translation: String?
        let active: Bool
    }

    private struct Signature: Equatable {
        let texts: [String]
        let translations: [String]
        let activeOffset: Int
        let maxLineNum: Int
        let windowScalePercent: Int
        let opacityPercent: Int
        let playedColor: UInt32
        let unplayColor: UInt32
        let showTranslation: Bool
        let placeholder: String
    }

    private struct Row {
        let main: NSAttributedString
        let mainHeight: CGFloat
        let translation: NSAttributedString?
        let translationHeight: CGFloat
    }

    private struct BuiltRows {
        let rows: [Row]
        let totalHeight: CGFloat
        let maxTextWidth: CGFloat
    }

    private var cachedSignature: Signature?
    private var cachedImage: CGImage?
    private var cachedWindowSize: CGSize = .zero

    /// Builds one sample buffer and returns the exact PiP window size matching it.
    func makeFrame(
        presentationTime: CMTime,
        lines: [LyricLine],
        activeIndex: Int,
        maxLineNum: Int,
        opacityPercent: Int,
        playedColor: UInt32,
        unplayColor: UInt32,
        showTranslation: Bool,
        placeholder: String,
        windowScalePercent: Int
    ) -> Frame? {
        let budget = max(1, min(3, maxLineNum))
        let scalePercent = max(60, min(120, windowScalePercent))
        let active = lines.isEmpty ? 0 : max(0, min(activeIndex, lines.count - 1))
        let visible = selectVisibleLines(
            lines: lines,
            active: active,
            budget: budget,
            showTranslation: showTranslation,
            placeholder: placeholder
        )
        let activeOffset = visible.firstIndex(where: { $0.active }) ?? 0
        let signature = Signature(
            texts: visible.map { $0.text },
            translations: visible.map { $0.translation ?? "" },
            activeOffset: activeOffset,
            maxLineNum: budget,
            windowScalePercent: scalePercent,
            opacityPercent: opacityPercent,
            playedColor: playedColor,
            unplayColor: unplayColor,
            showTranslation: showTranslation,
            placeholder: placeholder
        )

        let image: CGImage?
        let windowSize: CGSize
        if let cachedSignature = cachedSignature,
           cachedSignature == signature,
           let cachedImage = cachedImage {
            image = cachedImage
            windowSize = cachedWindowSize
        } else {
            guard let built = drawImage(
                visible: visible,
                activeOffset: activeOffset,
                scalePercent: scalePercent,
                opacityPercent: opacityPercent,
                playedColor: playedColor,
                unplayColor: unplayColor
            ) else { return nil }
            image = built.image
            windowSize = built.windowSize
            cachedSignature = signature
            cachedImage = built.image
            cachedWindowSize = windowSize
        }
        guard let renderedImage = image,
              let sampleBuffer = makeSampleBuffer(from: renderedImage, presentationTime: presentationTime) else {
            return nil
        }
        return Frame(sampleBuffer: sampleBuffer, windowSize: windowSize)
    }

    /// Selects up to `budget` main lyric lines around the active lyric. When
    /// translations are enabled, every selected line keeps its translation as
    /// an additional visual row; disabling translations removes those rows.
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

    private func buildRows(
        visible: [VisibleLine],
        fontSize: CGFloat,
        scale: CGFloat
    ) -> BuiltRows {
        let itemGap = Self.itemGapPx * scale
        let translationGap = Self.translationGapPx * scale
        let translationSize = fontSize * 0.70
        var rows: [Row] = []
        var totalHeight: CGFloat = 0
        var maxTextWidth: CGFloat = 0

        for (index, item) in visible.enumerated() {
            let mainFont = UIFont.systemFont(
                ofSize: fontSize,
                weight: item.active ? .semibold : .regular
            )
            let mainHeight = ceil(mainFont.lineHeight) + 2
            let mainColor = item.active ? UIColor.white : UIColor(white: 0.68, alpha: 1.0)
            let mainWidth = ceil(
                (item.text as NSString).size(withAttributes: [.font: mainFont]).width
            )
            maxTextWidth = max(maxTextWidth, mainWidth)
            let main = Self.attributedString(
                item.text,
                font: mainFont,
                color: mainColor,
                lineHeight: mainHeight
            )

            var translationString: NSAttributedString?
            var translationHeight: CGFloat = 0
            if let translation = item.translation {
                let translationFont = UIFont.systemFont(ofSize: translationSize, weight: .regular)
                translationHeight = ceil(translationFont.lineHeight) + 2
                let translationColor = mainColor.withAlphaComponent(mainColor.cgColor.alpha * 0.84)
                let translationWidth = ceil(
                    (translation as NSString).size(withAttributes: [.font: translationFont]).width
                )
                maxTextWidth = max(maxTextWidth, translationWidth)
                translationString = Self.attributedString(
                    translation,
                    font: translationFont,
                    color: translationColor,
                    lineHeight: translationHeight
                )
            }

            rows.append(
                Row(
                    main: main,
                    mainHeight: mainHeight,
                    translation: translationString,
                    translationHeight: translationHeight
                )
            )
            totalHeight += mainHeight
            if translationString != nil {
                totalHeight += translationGap + translationHeight
            }
            if index != visible.count - 1 {
                totalHeight += itemGap
            }
        }
        return BuiltRows(rows: rows, totalHeight: totalHeight, maxTextWidth: maxTextWidth)
    }

    private func drawImage(
        visible: [VisibleLine],
        activeOffset: Int,
        scalePercent: Int,
        opacityPercent: Int,
        playedColor: UInt32,
        unplayColor: UInt32
    ) -> (image: CGImage, windowSize: CGSize)? {
        let scale = CGFloat(scalePercent) / 100.0
        let inset = Self.horizontalInsetPx * scale
        let maxWidth = Self.maxWidthPx * scale
        let minWidth = Self.minWidthPx * scale
        let maxTextWidth = max(1, maxWidth - inset * 2)

        var fontSize = Self.baseFontPx * scale
        let preferredMinimumFont = Self.baseFontPx * scale * 0.68
        let absoluteMinimumFont: CGFloat = 28.8 // 9pt
        let minimumFont = max(absoluteMinimumFont, preferredMinimumFont)

        var built = buildRows(visible: visible, fontSize: fontSize, scale: scale)
        if built.maxTextWidth > maxTextWidth && built.maxTextWidth > 0 {
            fontSize = max(minimumFont, fontSize * maxTextWidth / built.maxTextWidth * 0.995)
            built = buildRows(visible: visible, fontSize: fontSize, scale: scale)
        }

        let width = max(minWidth, min(maxWidth, ceil(built.maxTextWidth + inset * 2)))
        let height = max(Self.minHeightPx * scale, ceil(built.totalHeight))
        let pixelWidth = Int(width.rounded())
        let pixelHeight = Int(height.rounded())
        guard pixelWidth > 0, pixelHeight > 0 else { return nil }

        let played = Self.color(fromARGB: playedColor)
        let unplayed = Self.color(fromARGB: unplayColor)
        let backgroundAlpha = CGFloat(max(0, min(100, opacityPercent))) / 100.0
        let itemGap = Self.itemGapPx * scale
        let translationGap = Self.translationGapPx * scale
        let size = CGSize(width: CGFloat(pixelWidth), height: CGFloat(pixelHeight))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: size, format: format)

        let uiImage = renderer.image { _ in
            if backgroundAlpha > 0 {
                let margin = 3 * scale
                let cornerRadius = min(34 * scale, CGFloat(pixelHeight) / 2 - margin)
                UIColor.black.withAlphaComponent(backgroundAlpha).setFill()
                UIBezierPath(
                    roundedRect: CGRect(
                        x: margin,
                        y: margin,
                        width: CGFloat(pixelWidth) - margin * 2,
                        height: CGFloat(pixelHeight) - margin * 2
                    ),
                    cornerRadius: max(0, cornerRadius)
                ).fill()
            }

            var y = (CGFloat(pixelHeight) - built.totalHeight) / 2
            let textRectX = inset
            let textWidth = CGFloat(pixelWidth) - inset * 2
            for (index, row) in built.rows.enumerated() {
                let active = index == activeOffset
                let textColor = active ? played : unplayed
                let main = Self.recolored(row.main, color: textColor)
                main.draw(
                    with: CGRect(x: textRectX, y: y, width: textWidth, height: row.mainHeight),
                    options: [.usesLineFragmentOrigin, .usesFontLeading],
                    context: nil
                )
                y += row.mainHeight
                if let translation = row.translation {
                    y += translationGap
                    let translationColor = textColor.withAlphaComponent(textColor.cgColor.alpha * 0.84)
                    Self.recolored(translation, color: translationColor).draw(
                        with: CGRect(x: textRectX, y: y, width: textWidth, height: row.translationHeight),
                        options: [.usesLineFragmentOrigin, .usesFontLeading],
                        context: nil
                    )
                    y += row.translationHeight
                }
                if index != built.rows.count - 1 {
                    y += itemGap
                }
            }
        }
        guard let image = uiImage.cgImage else { return nil }
        let windowSize = CGSize(
            width: CGFloat(pixelWidth) / Self.pixelsPerPoint,
            height: CGFloat(pixelHeight) / Self.pixelsPerPoint
        )
        return (image, windowSize)
    }

    private static func recolored(_ string: NSAttributedString, color: UIColor) -> NSAttributedString {
        let result = NSMutableAttributedString(attributedString: string)
        result.addAttribute(.foregroundColor, value: color, range: NSRange(location: 0, length: result.length))
        return result
    }

    private static func attributedString(
        _ text: String,
        font: UIFont,
        color: UIColor,
        lineHeight: CGFloat
    ) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineBreakMode = .byTruncatingTail
        paragraph.minimumLineHeight = lineHeight
        paragraph.maximumLineHeight = lineHeight
        return NSAttributedString(
            string: text,
            attributes: [
                .font: font,
                .foregroundColor: color,
                .paragraphStyle: paragraph,
            ]
        )
    }

    private static func color(fromARGB value: UInt32) -> UIColor {
        let alpha = CGFloat((value >> 24) & 0xFF) / 255.0
        let red = CGFloat((value >> 16) & 0xFF) / 255.0
        let green = CGFloat((value >> 8) & 0xFF) / 255.0
        let blue = CGFloat(value & 0xFF) / 255.0
        return UIColor(red: red, green: green, blue: blue, alpha: alpha == 0 ? 1.0 : alpha)
    }

    private func makeSampleBuffer(from image: CGImage, presentationTime: CMTime) -> CMSampleBuffer? {
        let width = image.width
        let height = image.height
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
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Little.union(
            CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue)
        )
        guard let context = CGContext(
            data: baseAddress,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
            space: colorSpace,
            bitmapInfo: bitmapInfo.rawValue
        ) else {
            CVPixelBufferUnlockBaseAddress(buffer, [])
            return nil
        }
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        context.clear(bounds)
        context.draw(image, in: bounds)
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
