import UIKit
import AVFoundation
import AVKit
import CoreMedia
import QuartzCore
import Flutter

/// iOS 16+ picture-in-picture lyric overlay.
///
/// A sample-buffer display layer is rendered natively at 30 fps and handed to
/// AVPictureInPictureController. Audio keeps playing through the existing
/// just_audio pipeline; no silent player, Live Activity, or extra server is used.
@available(iOS 16.0, *)
final class PictureInPictureLyricHandler: NSObject {
    private static let channelName = "com.mintmusic/dynamic_island_lyric"
    private static var shared: PictureInPictureLyricHandler?

    private let channel: FlutterMethodChannel
    private let displayLayer = AVSampleBufferDisplayLayer()
    private let renderer = PictureInPictureLyricRenderer()
    private var timebase: CMTimebase?
    private var pipController: AVPictureInPictureController?

    private var lines: [PictureInPictureLyricRenderer.LyricLine] = []
    private var activeIndex = 0
    private var title = ""
    private var artist = ""
    private var showTranslation = true
    private var maxLineNum = 2
    private var fontSize = 16
    private var opacityPercent = 80
    private var playedColor: UInt32 = 0xFFFFFFFF
    private var unplayColor: UInt32 = 0xFF8E8E93

    private var isPlaying = false
    private var playbackRate = 1.0
    private var durationMs = 0.0
    private var anchorPositionMs = 0.0
    private var anchorHostTime = CACurrentMediaTime()

    private var frameTimer: Timer?
    private var sessionRequested = false
    private var activating = false
    private var pendingShowCompletions: [(Bool, String?) -> Void] = []
    private var lastPresentationTime = CMTime.invalid
    private var redrawPending = true

    static func register(with messenger: FlutterBinaryMessenger) {
        guard shared == nil else { return }
        shared = PictureInPictureLyricHandler(messenger: messenger)
    }

    private init(messenger: FlutterBinaryMessenger) {
        channel = FlutterMethodChannel(name: Self.channelName, binaryMessenger: messenger)
        super.init()
        channel.setMethodCallHandler { [weak self] call, result in
            self?.handle(call, result: result)
        }

        displayLayer.videoGravity = .resizeAspect
        displayLayer.isOpaque = false
        displayLayer.backgroundColor = UIColor.clear.cgColor

        var createdTimebase: CMTimebase?
        let status = CMTimebaseCreateWithSourceClock(
            allocator: kCFAllocatorDefault,
            sourceClock: CMClockGetHostTimeClock(),
            timebaseOut: &createdTimebase
        )
        if status == noErr, let created = createdTimebase {
            timebase = created
            CMTimebaseSetTime(created, time: .zero)
            CMTimebaseSetRate(created, rate: 0)
            displayLayer.controlTimebase = created
        }

        let source = AVPictureInPictureController.ContentSource(
            sampleBufferDisplayLayer: displayLayer,
            playbackDelegate: self
        )
        let controller = AVPictureInPictureController(contentSource: source)
        controller.delegate = self
        controller.requiresLinearPlayback = true
        controller.canStartPictureInPictureAutomaticallyFromInline = false
        pipController = controller
    }

    private var isSupported: Bool {
        AVPictureInPictureController.isPictureInPictureSupported() && timebase != nil
    }

    private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        let work: () -> Void = { [weak self] in
            guard let self = self else {
                result(nil)
                return
            }
            let args = call.arguments as? [String: Any] ?? [:]
            switch call.method {
            case "checkPermission":
                result(self.isSupported)
            case "openPermissionSettings":
                result(nil)
            case "isShowing":
                result(self.pipController?.isPictureInPictureActive == true)
            case "show":
                if !self.isSupported {
                    result(false)
                    return
                }
                self.show { success, _ in
                    result(success)
                }
            case "hide":
                self.hide()
                result(nil)
            case "updateConfig":
                self.applyConfig(args)
                result(nil)
            case "updateLyric":
                self.applyLyric(args)
                result(nil)
            case "setPlayState":
                self.applyPlayState(args)
                result(nil)
            default:
                result(FlutterMethodNotImplemented)
            }
        }
        if Thread.isMainThread {
            work()
        } else {
            DispatchQueue.main.async(execute: work)
        }
    }

    // MARK: - Flutter state

    private func applyConfig(_ args: [String: Any]) {
        if let value = args["maxLineNum"] as? NSNumber {
            maxLineNum = max(1, min(3, value.intValue))
        }
        if let value = args["fontSize"] as? NSNumber {
            fontSize = max(12, min(22, value.intValue))
        }
        if let value = args["opacityPercent"] as? NSNumber {
            opacityPercent = max(40, min(100, value.intValue))
        }
        if let value = args["playedColor"] as? NSNumber {
            playedColor = UInt32(truncatingIfNeeded: value.uint64Value)
        }
        if let value = args["unplayColor"] as? NSNumber {
            unplayColor = UInt32(truncatingIfNeeded: value.uint64Value)
        }
        if let value = args["showTranslation"] as? Bool {
            showTranslation = value
        }
        redrawPending = true
    }

    private func applyLyric(_ args: [String: Any]) {
        if let rawLines = args["lines"] as? [[String: Any]] {
            lines = rawLines.compactMap { raw -> PictureInPictureLyricRenderer.LyricLine? in
                guard let text = raw["text"] as? String else { return nil }
                let time = (raw["time"] as? NSNumber)?.doubleValue ?? 0
                let translation = (raw["translation"] as? String)?
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                return PictureInPictureLyricRenderer.LyricLine(
                    timeMs: time,
                    text: text,
                    translation: (translation?.isEmpty ?? true) ? nil : translation
                )
            }.sorted { $0.timeMs < $1.timeMs }
        }
        if let value = args["showTranslation"] as? Bool {
            showTranslation = value
        }
        if let value = args["title"] as? String {
            title = value
        }
        if let value = args["artist"] as? String {
            artist = value
        }
        activeIndex = indexForPosition(currentPositionMs(at: CACurrentMediaTime()))
        redrawPending = true
    }

    private func applyPlayState(_ args: [String: Any]) {
        let newPlaying = args["isPlaying"] as? Bool ?? false
        let newPositionMs = max(0, (args["positionMs"] as? NSNumber)?.doubleValue ?? 0)
        let requestedRate = (args["playbackRate"] as? NSNumber)?.doubleValue ?? 1.0
        let newRate = max(0.1, min(4.0, requestedRate))
        let newDurationMs = max(0, (args["durationMs"] as? NSNumber)?.doubleValue ?? durationMs)
        let discontinuity = args["discontinuous"] as? Bool ?? false
        let now = CACurrentMediaTime()
        let nativePositionMs = currentPositionMs(at: now)
        let oldPlaying = isPlaying
        let rateChanged = abs(newRate - playbackRate) > 0.001
        let durationChanged = abs(newDurationMs - durationMs) > 1

        var shouldReanchor = false
        if newPlaying != oldPlaying || rateChanged {
            shouldReanchor = true
        } else if newPlaying {
            let drift = abs(newPositionMs - nativePositionMs)
            shouldReanchor = discontinuity ? drift > 60 : drift > 600
        } else {
            // A PiP pause tap reaches Dart first and rounds back up to ~200 ms
            // later. Keep the native anchor for that echo; explicit seeks still
            // carry `discontinuous` and realign immediately.
            shouldReanchor = discontinuity || abs(newPositionMs - nativePositionMs) > 500
        }

        durationMs = newDurationMs
        playbackRate = newRate
        if shouldReanchor {
            isPlaying = newPlaying
            anchorPositionMs = newPositionMs
            anchorHostTime = now
            applyTimebase(positionMs: newPositionMs, playing: newPlaying, rate: newRate)
            flushForDiscontinuity()
        }
        if durationChanged {
            pipController?.invalidatePlaybackState()
            redrawPending = true
        }
        if shouldReanchor {
            tick()
        }
    }

    private func applyTimebase(positionMs: Double, playing: Bool, rate: Double) {
        guard let timebase = timebase else { return }
        CMTimebaseSetRate(timebase, rate: 0)
        let time = CMTime(value: CMTimeValue(max(0, positionMs).rounded()), timescale: 1000)
        CMTimebaseSetTime(timebase, time: time)
        CMTimebaseSetRate(timebase, rate: playing ? rate : 0)
    }

    private func flushForDiscontinuity() {
        displayLayer.flush()
        lastPresentationTime = .invalid
        redrawPending = true
        pipController?.invalidatePlaybackState()
    }

    private func currentPositionMs(at hostTime: CFTimeInterval) -> Double {
        let elapsed = max(0, hostTime - anchorHostTime)
        let position = anchorPositionMs + (isPlaying ? elapsed * 1000.0 * playbackRate : 0)
        return max(0, position)
    }

    private func indexForPosition(_ positionMs: Double) -> Int {
        guard !lines.isEmpty else { return 0 }
        var low = 0
        var high = lines.count - 1
        var answer = 0
        while low <= high {
            let mid = (low + high) / 2
            if lines[mid].timeMs <= positionMs {
                answer = mid
                low = mid + 1
            } else {
                high = mid - 1
            }
        }
        return answer
    }

    // MARK: - Rendering

    private func startTimer() {
        guard frameTimer == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            self?.tick()
        }
        timer.tolerance = 0.003
        RunLoop.main.add(timer, forMode: .common)
        frameTimer = timer
    }

    private func stopTimer() {
        frameTimer?.invalidate()
        frameTimer = nil
    }

    private func tick() {
        guard sessionRequested || pipController?.isPictureInPictureActive == true else { return }
        guard let timebase = timebase else { return }
        let now = CACurrentMediaTime()
        if isPlaying {
            let index = indexForPosition(currentPositionMs(at: now))
            if index != activeIndex {
                activeIndex = index
                redrawPending = true
            }
        }
        guard displayLayer.isReadyForMoreMediaData else { return }
        if displayLayer.status == .failed || displayLayer.requiresFlushToResumeDecoding {
            displayLayer.flush()
            lastPresentationTime = .invalid
            redrawPending = true
        }
        if !isPlaying && !redrawPending && lastPresentationTime.isValid {
            return
        }

        var presentationTime: CMTime
        if isPlaying {
            let leadSeconds = (2.0 / 30.0) / max(0.1, playbackRate)
            presentationTime = CMTimeAdd(
                CMTimebaseGetTime(timebase),
                CMTime(seconds: leadSeconds, preferredTimescale: 600)
            )
        } else {
            presentationTime = CMTimebaseGetTime(timebase)
        }
        if lastPresentationTime.isValid && CMTimeCompare(presentationTime, lastPresentationTime) <= 0 {
            presentationTime = CMTimeAdd(lastPresentationTime, PictureInPictureLyricRenderer.frameDuration)
        }

        let placeholder = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "Lume 画中画歌词"
            : title
        guard let sampleBuffer = renderer.makeSampleBuffer(
            presentationTime: presentationTime,
            lines: lines,
            activeIndex: activeIndex,
            maxLineNum: maxLineNum,
            fontSize: fontSize,
            opacityPercent: opacityPercent,
            playedColor: playedColor,
            unplayColor: unplayColor,
            showTranslation: showTranslation,
            placeholder: placeholder
        ) else { return }
        displayLayer.enqueue(sampleBuffer)
        lastPresentationTime = presentationTime
        redrawPending = false
    }

    // MARK: - Picture-in-picture lifecycle

    private func attachDisplayLayer() -> Bool {
        if displayLayer.superlayer != nil { return true }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first
        let window = scene?.windows.first(where: { $0.isKeyWindow }) ?? scene?.windows.first
        guard let hostView = window?.rootViewController?.view else {
            return false
        }
        let hostLayer = hostView.layer
        displayLayer.frame = CGRect(x: 0, y: 0, width: 96, height: 32)
        displayLayer.masksToBounds = true
        hostLayer.insertSublayer(displayLayer, at: 0)
        return true
    }

    private func show(completion: @escaping (Bool, String?) -> Void) {
        guard let controller = pipController else {
            completion(false, "画中画控制器不可用")
            return
        }
        if controller.isPictureInPictureActive {
            sessionRequested = true
            redrawPending = true
            startTimer()
            tick()
            completion(true, nil)
            return
        }
        if activating || !pendingShowCompletions.isEmpty {
            pendingShowCompletions.append(completion)
            return
        }
        guard attachDisplayLayer() else {
            completion(false, "找不到可用于画中画的窗口")
            return
        }
        sessionRequested = true
        activating = true
        pendingShowCompletions = [completion]
        redrawPending = true
        startTimer()
        attemptStart(attempt: 0)
    }

    private func attemptStart(attempt: Int) {
        guard !pendingShowCompletions.isEmpty, sessionRequested else {
            activating = false
            return
        }
        guard let controller = pipController else {
            completeStart(false, "画中画控制器不可用")
            return
        }
        if controller.isPictureInPictureActive {
            completeStart(true, nil)
            return
        }
        if attempt >= 30 {
            completeStart(false, "画中画启动超时，请确认系统支持画中画且音频正在播放")
            return
        }
        _ = attachDisplayLayer()
        redrawPending = true
        tick()
        let isReady: Bool
        if #available(iOS 17.4, *) {
            isReady = displayLayer.isReadyForDisplay
        } else {
            // isReadyForDisplay is unavailable before iOS 17.4. The queued
            // sample-buffer renderer reports .rendering once its first frame
            // has been submitted successfully.
            isReady = displayLayer.status == .rendering
        }
        if controller.isPictureInPicturePossible && isReady {
            controller.startPictureInPicture()
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) { [weak self] in
                guard let self = self, self.activating else { return }
                if self.pipController?.isPictureInPictureActive == true {
                    self.completeStart(true, nil)
                } else {
                    self.completeStart(false, "画中画启动超时")
                }
            }
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            self?.attemptStart(attempt: attempt + 1)
        }
    }

    private func completeStart(_ success: Bool, _ message: String?) {
        let completions = pendingShowCompletions
        pendingShowCompletions.removeAll()
        activating = false
        if success {
            startTimer()
        } else {
            sessionRequested = false
            stopTimer()
        }
        completions.forEach { $0(success, message) }
    }

    private func hide() {
        sessionRequested = false
        if activating || !pendingShowCompletions.isEmpty {
            completeStart(false, "画中画启动已取消")
        }
        if pipController?.isPictureInPictureActive == true {
            pipController?.stopPictureInPicture()
        } else {
            stopTimer()
        }
    }

    private func requestNativePlayback(_ playing: Bool) {
        channel.invokeMethod("onPlaybackRequested", arguments: ["playing": playing])
    }
}

@available(iOS 16.0, *)
extension PictureInPictureLyricHandler: AVPictureInPictureControllerDelegate {
    func pictureInPictureControllerWillStartPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        sessionRequested = true
        startTimer()
    }

    func pictureInPictureControllerDidStartPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        sessionRequested = true
        redrawPending = true
        completeStart(true, nil)
        tick()
    }

    func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        failedToStartPictureInPictureWithError error: Error
    ) {
        sessionRequested = false
        stopTimer()
        completeStart(false, error.localizedDescription)
    }

    func pictureInPictureControllerDidStopPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        sessionRequested = false
        stopTimer()
        if activating || !pendingShowCompletions.isEmpty {
            completeStart(false, "画中画启动已停止")
        }
    }

    func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void
    ) {
        completionHandler(true)
    }
}

@available(iOS 16.0, *)
extension PictureInPictureLyricHandler: AVPictureInPictureSampleBufferPlaybackDelegate {
    func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, setPlaying playing: Bool) {
        let now = CACurrentMediaTime()
        let position = currentPositionMs(at: now)
        isPlaying = playing
        anchorPositionMs = position
        anchorHostTime = now
        applyTimebase(positionMs: position, playing: playing, rate: playbackRate)
        flushForDiscontinuity()
        tick()
        requestNativePlayback(playing)
    }

    func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        didTransitionToRenderSize newRenderSize: CMVideoDimensions
    ) {
        redrawPending = true
    }

    func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        skipByInterval skipInterval: CMTime,
        completion completionHandler: @escaping () -> Void
    ) {
        // Linear playback hides skip/scrub controls; keep this callback safe.
        completionHandler()
    }

    func pictureInPictureControllerTimeRangeForPlayback(
        _ pictureInPictureController: AVPictureInPictureController
    ) -> CMTimeRange {
        let seconds = durationMs > 0 ? durationMs / 1000.0 : 3600.0
        return CMTimeRange(
            start: .zero,
            duration: CMTime(seconds: max(1.0, seconds) + 1.0, preferredTimescale: 600)
        )
    }

    func pictureInPictureControllerIsPlaybackPaused(
        _ pictureInPictureController: AVPictureInPictureController
    ) -> Bool {
        return !isPlaying
    }

    func pictureInPictureControllerShouldProhibitBackgroundAudioPlayback(
        _ pictureInPictureController: AVPictureInPictureController
    ) -> Bool {
        return false
    }
}
