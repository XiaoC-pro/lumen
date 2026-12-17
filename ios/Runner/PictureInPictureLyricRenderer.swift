import UIKit
import AVFoundation
import CoreMedia
import CoreVideo

/// Renders the current lyric window into a 960x320 BGRA sample buffer.
/// The renderer is intentionally independent from Dart so scrolling and
/// highlighting stay smooth even when the Flutter UI is in the background.
final class PictureInPictureLyricRenderer {
    static let width = 960
    static let height = 320
    static let frameRate: Int32 = 30
    static let frameDuration = CMTime(value: 1, timescale: frameRate)

    struct LyricLine {
        let timeMs: Double
        let text: String
        let translation: String?
    }

    private struct Signature: Equatable {
        let texts: [String]
        let translations: [String]
        let activeOffset: Int
        let maxLineNum: Int
        let fontSize: Int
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

    private var cachedSignature: Signature?
    private var cachedImage: CGImage?

    func makeSampleBuffer(
        presentationTime: CMTime,
        lines: [LyricLine],
        activeIndex: Int,
        maxLineNum: Int,
        fontSize: Int,
        opacityPercent: Int,
        playedColor: UInt32,
        unplayColor: UInt32,
        showTranslation: Bool,
        placeholder: String
    ) -> CMSampleBuffer? {
        let clampedMax = max(1, min(3, maxLineNum))
        let active = lines.isEmpty ? 0 : max(0, min(activeIndex, lines.count - 1))
        let startIndex: Int
        if lines.isEmpty {
            startIndex = 0
        } else {
            startIndex = max(0, min(active, lines.count - clampedMax))
        }
        let endIndex = lines.isEmpty ? 0 : min(lines.count, startIndex + clampedMax)
        let visible = lines.isEmpty ? [LyricLine(timeMs: 0, text: placeholder, translation: nil)] : Array(lines[startIndex..<endIndex])

        let signature = Signature(
            texts: visible.map { $0.text },
            translations: visible.map { $0.translation ?? "" },
            activeOffset: lines.isEmpty ? 0 : active - startIndex,
            maxLineNum: clampedMax,
            fontSize: fontSize,
            opacityPercent: opacityPercent,
            playedColor: playedColor,
            unplayColor: unplayColor,
            showTranslation: showTranslation,
            placeholder: placeholder
        )

        let image: CGImage?
        if let cachedSignature = cachedSignature, cachedSignature == signature, let cachedImage = cachedImage {
            image = cachedImage
        } else {
            image = drawImage(
                visible: visible,
                activeOffset: signature.activeOffset,
                fontSize: fontSize,
                opacityPercent: opacityPercent,
                playedColor: playedColor,
                unplayColor: unplayColor,
                showTranslation: showTranslation
            )
            cachedSignature = signature
            cachedImage = image
        }
        guard let renderedImage = image else { return nil }
        return makeSampleBuffer(from: renderedImage, presentationTime: presentationTime)
    }

    private func drawImage(
        visible: [LyricLine],
        activeOffset: Int,
        fontSize: Int,
        opacityPercent: Int,
        playedColor: UInt32,
        unplayColor: UInt32,
        showTranslation: Bool
    ) -> CGImage? {
        let width = CGFloat(Self.width)
        let height = CGFloat(Self.height)
        let size = CGSize(width: width, height: height)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: size, format: format)

        let backgroundAlpha = CGFloat(max(0, min(100, opacityPercent))) / 100.0
        let basePointSize = CGFloat(max(12, min(22, fontSize))) * 3.2
        let played = Self.color(fromARGB: playedColor)
        let unplayed = Self.color(fromARGB: unplayColor)
        let topPadding: CGFloat = 14
        let availableHeight = height - topPadding * 2
        let horizontalInset: CGFloat = 26
        let textWidth = width - horizontalInset * 2

        struct Item {
            let text: String
            let translation: String?
            let active: Bool
        }
        let items: [Item] = visible.enumerated().map { index, line in
            let translation = showTranslation
                ? (line.translation?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "")
                : ""
            return Item(
                text: line.text.isEmpty ? "♪" : line.text,
                translation: translation.isEmpty ? nil : translation,
                active: index == activeOffset
            )
        }

        func buildRows(scale: CGFloat) -> (rows: [Row], totalHeight: CGFloat) {
            var rows: [Row] = []
            var totalHeight: CGFloat = 0
            let mainSize = max(12, basePointSize * scale)
            let translationSize = max(10, mainSize * 0.68)
            let itemGap = max(4, 12 * scale)
            let translationGap = max(1, 3 * scale)
            for (index, item) in items.enumerated() {
                let mainWeight: UIFont.Weight = item.active ? .semibold : .regular
                let mainFont = UIFont.systemFont(ofSize: mainSize, weight: mainWeight)
                let mainHeight = ceil(mainFont.lineHeight) + 2
                let mainColor = item.active ? played : unplayed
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
                    let translationColor = (item.active ? played : unplayed).withAlphaComponent(
                        (item.active ? played : unplayed).cgColor.alpha * 0.84
                    )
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
                if index != items.count - 1 {
                    totalHeight += itemGap
                }
            }
            return (rows, totalHeight)
        }

        var chosenScale: CGFloat = 0.55
        var scale: CGFloat = 1.0
        while scale >= 0.55 {
            let candidate = buildRows(scale: scale)
            if candidate.totalHeight <= availableHeight {
                chosenScale = scale
                break
            }
            scale -= 0.04
        }
        let built = buildRows(scale: chosenScale)
        let itemGap = max(4, 12 * chosenScale)
        let translationGap = max(1, 3 * chosenScale)

        let uiImage = renderer.image { _ in
            if backgroundAlpha > 0 {
                UIColor.black.withAlphaComponent(backgroundAlpha).setFill()
                UIBezierPath(
                    roundedRect: CGRect(x: 3, y: 3, width: width - 6, height: height - 6),
                    cornerRadius: 34
                ).fill()
            }

            var y = (height - built.totalHeight) / 2
            let textRectX = horizontalInset
            for (index, row) in built.rows.enumerated() {
                row.main.draw(
                    with: CGRect(x: textRectX, y: y, width: textWidth, height: row.mainHeight),
                    options: [.usesLineFragmentOrigin, .usesFontLeading],
                    context: nil
                )
                y += row.mainHeight
                if let translation = row.translation {
                    y += translationGap
                    translation.draw(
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
        return uiImage.cgImage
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
        let attributes: [CFString: Any] = [
            kCVPixelBufferCGImageCompatibilityKey: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey: true,
            kCVPixelBufferMetalCompatibilityKey: true,
            kCVPixelBufferIOSurfacePropertiesKey: [:] as [CFString: Any],
        ]
        var pixelBuffer: CVPixelBuffer?
        let createStatus = CVPixelBufferCreate(
            kCFAllocatorDefault,
            Self.width,
            Self.height,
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
            width: Self.width,
            height: Self.height,
            bitsPerComponent: 8,
            bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
            space: colorSpace,
            bitmapInfo: bitmapInfo.rawValue
        ) else {
            CVPixelBufferUnlockBaseAddress(buffer, [])
            return nil
        }
        let bounds = CGRect(x: 0, y: 0, width: Self.width, height: Self.height)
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
