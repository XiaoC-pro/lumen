import UIKit
import AVFoundation
import AVKit
import CoreMedia
import QuartzCore
import Flutter

/// Content host for the video-call PiP window. Auto Layout keeps this view
/// pinned to the system-managed controller view; layoutSubviews synchronizes
/// the sample-buffer layer whenever iOS changes the PiP window's bounds.
@available(iOS 16.0, *)
private final class PictureInPictureLyricContentView: UIView {
    weak var renderedLayer: CALayer?

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let renderedLayer = renderedLayer else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        renderedLayer.frame = bounds
        CATransaction.commit()
    }
}

/// iOS 16+ picture-in-picture lyric overlay.
///
/// All frame sizes use `AVPictureInPictureVideoCallViewController`: it accepts
/// `preferredContentSize`, and unlike the standard sample-buffer player route
/// it lets the floating window follow the lyric renderer's content size while
/// PiP is running. The same native renderer, timeline and Flutter channel are
/// shared with Android's separate capsule implementation.
@available(iOS 16.0, *)
final class PictureInPictureLyricHandler: NSObject {
    private static let channelName = "com.mintmusic/dynamic_island_lyric"
    private static var shared: PictureInPictureLyricHandler?

    private enum Route {
        case sampleBuffer
        case videoCall
    }

    private let channel: FlutterMethodChannel
    private let displayLayer = AVSampleBufferDisplayLayer()
    private let renderer = PictureInPictureLyricRenderer()
    private var timebase: CMTimebase?
    private var sampleBufferController: AVPictureInPictureController!
    private var videoCallController: AVPictureInPictureController!
    private let videoCallContentController = AVPictureInPictureVideoCallViewController()
    private let videoCallContentView = PictureInPictureLyricContentView()

    // Both hosts live in the window *below* the opaque Flutter root view. The
    // renderer therefore stays ready while PiP is being prepared, but never
    // paints a stray inline thumbnail at the top-left of the app. When PiP
    // stops, the system returns the layer here instead of leaving it on the
    // Flutter view; didStop additionally flushes and detaches it.
    private let sampleSourceHost = UIView()
    private let videoCallSourceHost = UIView()
    private weak var attachedWindow: UIWindow?
    private var sourceWidthConstraint: NSLayoutConstraint?
    private var sourceHeightConstraint: NSLayoutConstraint?

    private var lines: [PictureInPictureLyricRenderer.LyricLine] = []
    private var activeIndex = 0
    private var title = ""
    private var artist = ""
    private var showTranslation = true
    private var maxLineNum = 2
    private var opacityPercent = 80
    private var windowScalePercent = 100
    private var layoutWindowSize = CGSize(width: 300, height: 100)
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
    private var activeRoute: Route?
    private var pendingRouteRestart = false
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

        configureHost(videoCallSourceHost)

        displayLayer.videoGravity = .resizeAspect
        displayLayer.isOpaque = false
        displayLayer.backgroundColor = UIColor.clear.cgColor
        displayLayer.opacity = 0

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

        let sampleSource = AVPictureInPictureController.ContentSource(
            sampleBufferDisplayLayer: displayLayer,
            playbackDelegate: self
        )
        let sampleController = AVPictureInPictureController(contentSource: sampleSource)
        sampleController.delegate = self
        sampleController.requiresLinearPlayback = true
        sampleController.canStartPictureInPictureAutomaticallyFromInline = false
        sampleBufferController = sampleController

        let contentView = videoCallContentController.view!
        contentView.backgroundColor = .clear
        contentView.isOpaque = false
        contentView.clipsToBounds = true
        contentView.layer.backgroundColor = UIColor.clear.cgColor
        contentView.layer.isOpaque = false
        videoCallContentController.preferredContentSize = windowSize
        videoCallContentView.backgroundColor = .clear
        videoCallContentView.isOpaque = false
        videoCallContentView.clipsToBounds = true
        videoCallContentView.isUserInteractionEnabled = false
        videoCallContentView.renderedLayer = displayLayer
        videoCallContentView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(videoCallContentView)
        NSLayoutConstraint.activate([
            videoCallContentView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            videoCallContentView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            videoCallContentView.topAnchor.constraint(equalTo: contentView.topAnchor),
            videoCallContentView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
        ])

        let callSource = AVPictureInPictureController.ContentSource(
            activeVideoCallSourceView: videoCallSourceHost,
            contentViewController: videoCallContentController
        )
        let callController = AVPictureInPictureController(contentSource: callSource)
        callController.delegate = self
        callController.requiresLinearPlayback = true
        callController.canStartPictureInPictureAutomaticallyFromInline = false
        videoCallController = callController
    }

    private func configureHost(_ host: UIView) {
        host.backgroundColor = .clear
        host.isOpaque = false
        host.clipsToBounds = true
        host.isUserInteractionEnabled = false
        host.translatesAutoresizingMaskIntoConstraints = false
    }

    private var isSupported: Bool {
        AVPictureInPictureController.isPictureInPictureSupported() && timebase != nil
    }

    private var windowSize: CGSize {
        return layoutWindowSize
    }

    private var desiredRoute: Route {
        // The video-call PiP is the only system route that accepts a live
        // preferredContentSize, including at 100%. The sample-buffer controller
        // is kept idle so this is a single-route lifecycle with no restart gap.
        return .videoCall
    }

    private var liveController: AVPictureInPictureController? {
        if sampleBufferController?.isPictureInPictureActive == true {
            return sampleBufferController
        }
        if videoCallController?.isPictureInPictureActive == true {
            return videoCallController
        }
        return nil
    }

    private func controller(for route: Route) -> AVPictureInPictureController {
        return route == .sampleBuffer ? sampleBufferController : videoCallController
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
                result(self.liveController != nil)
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
        if let value = args["opacityPercent"] as? NSNumber {
            opacityPercent = max(0, min(100, value.intValue))
        }
        if let value = args["windowScalePercent"] as? NSNumber {
            windowScalePercent = max(60, min(120, value.intValue))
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
        tick()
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
            sampleBufferController?.invalidatePlaybackState()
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
        sampleBufferController?.invalidatePlaybackState()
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
        guard sessionRequested || liveController != nil else { return }
        guard displayLayer.opacity > 0 else { return }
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
        guard let frame = renderer.makeFrame(
            presentationTime: presentationTime,
            lines: lines,
            activeIndex: activeIndex,
            maxLineNum: maxLineNum,
            opacityPercent: opacityPercent,
            playedColor: playedColor,
            unplayColor: unplayColor,
            showTranslation: showTranslation,
            placeholder: placeholder,
            windowScalePercent: windowScalePercent
        ) else { return }
        if abs(frame.windowSize.width - layoutWindowSize.width) > 0.01 ||
            abs(frame.windowSize.height - layoutWindowSize.height) > 0.01 {
            layoutWindowSize = frame.windowSize
            applyWindowSize(layoutWindowSize)
        }
        displayLayer.enqueue(frame.sampleBuffer)
        lastPresentationTime = presentationTime
        redrawPending = false
    }

    // MARK: - Source hosts and visual lifecycle

    private func activeWindow() -> UIWindow? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first
        return scene?.windows.first(where: { $0.isKeyWindow }) ?? scene?.windows.first
    }

    private func centeredFrame(for size: CGSize, in window: UIWindow) -> CGRect {
        let bounds = window.bounds
        return CGRect(
            x: bounds.midX - size.width / 2,
            y: bounds.midY - size.height / 2,
            width: size.width,
            height: size.height
        )
    }

    /// Returns false only when there is no window to host the PiP source.
    @discardableResult
    private func attachSourceHostsIfNeeded() -> Bool {
        guard let window = activeWindow() else { return false }
        attachedWindow = window
        if videoCallSourceHost.superview !== window {
            sourceWidthConstraint?.isActive = false
            sourceHeightConstraint?.isActive = false
            videoCallSourceHost.removeFromSuperview()
            // Behind the opaque Flutter root view: never visible inline.
            window.insertSubview(videoCallSourceHost, at: 0)
            let width = videoCallSourceHost.widthAnchor.constraint(
                equalToConstant: windowSize.width
            )
            let height = videoCallSourceHost.heightAnchor.constraint(
                equalToConstant: windowSize.height
            )
            NSLayoutConstraint.activate([
                videoCallSourceHost.centerXAnchor.constraint(equalTo: window.centerXAnchor),
                videoCallSourceHost.centerYAnchor.constraint(equalTo: window.centerYAnchor),
                width,
                height,
            ])
            sourceWidthConstraint = width
            sourceHeightConstraint = height
        }
        sourceWidthConstraint?.constant = windowSize.width
        sourceHeightConstraint?.constant = windowSize.height
        window.layoutIfNeeded()
        return true
    }

    private func layoutDisplayLayer(for route: Route) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        switch route {
        case .sampleBuffer:
            sampleSourceHost.bounds = CGRect(origin: .zero, size: windowSize)
            displayLayer.frame = sampleSourceHost.bounds
        case .videoCall:
            let view = videoCallContentController.view!
            view.layoutIfNeeded()
            videoCallContentView.layoutIfNeeded()
            displayLayer.frame = videoCallContentView.bounds
        }
        CATransaction.commit()
    }

    private func attachDisplayLayer(for route: Route) {
        let targetLayer: CALayer = route == .sampleBuffer
            ? sampleSourceHost.layer
            : videoCallContentView.layer
        if displayLayer.superlayer !== targetLayer {
            displayLayer.removeFromSuperlayer()
            displayLayer.opacity = 1
            layoutDisplayLayer(for: route)
            targetLayer.addSublayer(displayLayer)
        } else {
            displayLayer.opacity = 1
            layoutDisplayLayer(for: route)
        }
    }

    /// Blanks the layer before the system allocates its close animation
    /// snapshot, so no frozen lyric thumbnail lingers while shrinking away.
    private func prepareDisplayLayerForClosing() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        displayLayer.opacity = 0
        displayLayer.flushAndRemoveImage()
        CATransaction.commit()
        CATransaction.flush()
    }

    /// Removes the layer from whatever host the system returned it to. The
    /// layer is re-attached on the next start; a stopped PiP is never inline.
    private func detachAndClearDisplayLayer() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        displayLayer.opacity = 0
        displayLayer.flushAndRemoveImage()
        displayLayer.removeFromSuperlayer()
        CATransaction.commit()
        CATransaction.flush()
    }

    private func applyWindowSize(_ size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        videoCallContentController.preferredContentSize = size
        sourceWidthConstraint?.constant = size.width
        sourceHeightConstraint?.constant = size.height
        UIView.performWithoutAnimation {
            let contentView = videoCallContentController.view!
            if !videoCallController.isPictureInPictureActive {
                contentView.frame = CGRect(origin: .zero, size: size)
            }
            if let window = attachedWindow, videoCallSourceHost.superview === window {
                window.layoutIfNeeded()
            }
            contentView.setNeedsLayout()
            contentView.layoutIfNeeded()
            videoCallContentView.setNeedsLayout()
            videoCallContentView.layoutIfNeeded()
        }
        if let route = activeRoute {
            layoutDisplayLayer(for: route)
        }
    }

    // MARK: - Picture-in-picture lifecycle

    private func show(completion: @escaping (Bool, String?) -> Void) {
        guard isSupported else {
            completion(false, "当前设备不支持画中画")
            return
        }
        if liveController != nil {
            sessionRequested = true
            redrawPending = true
            startTimer()
            tick()
            completion(true, nil)
            return
        }
        if activating {
            pendingShowCompletions.append(completion)
            return
        }
        guard attachSourceHostsIfNeeded() else {
            completion(false, "找不到可用于画中画的窗口")
            return
        }
        sessionRequested = true
        pendingShowCompletions.append(completion)
        redrawPending = true
        beginStart(route: desiredRoute)
    }

    private func beginStart(route: Route) {
        activeRoute = route
        activating = true
        pendingRouteRestart = false
        attachDisplayLayer(for: route)
        redrawPending = true
        lastPresentationTime = .invalid
        startTimer()
        attemptStart(attempt: 0)
    }

    private func attemptStart(attempt: Int) {
        guard activating, sessionRequested, let route = activeRoute else { return }
        let active = controller(for: route)
        if active.isPictureInPictureActive {
            completeStart(true, nil)
            return
        }
        if attempt >= 60 {
            completeStart(false, "画中画启动超时，请确认系统支持画中画且音频正在播放")
            return
        }
        _ = attachSourceHostsIfNeeded()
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
        if active.isPictureInPicturePossible && isReady {
            active.startPictureInPicture()
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) { [weak self] in
                guard let self = self, self.activating, self.activeRoute == route else { return }
                if self.controller(for: route).isPictureInPictureActive {
                    self.completeStart(true, nil)
                } else {
                    self.completeStart(false, "画中画启动超时")
                }
            }
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            guard let self = self, self.activating, self.activeRoute == route else { return }
            self.attemptStart(attempt: attempt + 1)
        }
    }

    private func completeStart(_ success: Bool, _ message: String?) {
        let completions = pendingShowCompletions
        pendingShowCompletions.removeAll()
        activating = false
        if success {
            startTimer()
            redrawPending = true
        } else {
            sessionRequested = false
            pendingRouteRestart = false
            stopTimer()
            detachAndClearDisplayLayer()
            activeRoute = nil
        }
        completions.forEach { $0(success, message) }
        if success && pendingRouteRestart {
            restartActiveSessionIfNeeded()
        }
    }

    private func restartActiveSessionIfNeeded() {
        guard pendingRouteRestart, let live = liveController else { return }
        stopTimer()
        prepareDisplayLayerForClosing()
        live.stopPictureInPicture()
    }

    private func hide() {
        sessionRequested = false
        pendingRouteRestart = false
        if activating || !pendingShowCompletions.isEmpty {
            completeStart(false, "画中画启动已取消")
        }
        if let live = liveController {
            stopTimer()
            prepareDisplayLayerForClosing()
            live.stopPictureInPicture()
        } else {
            stopTimer()
            detachAndClearDisplayLayer()
            activeRoute = nil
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
        if activating {
            completeStart(true, nil)
        }
        tick()
    }

    func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        failedToStartPictureInPictureWithError error: Error
    ) {
        completeStart(false, error.localizedDescription)
    }

    func pictureInPictureControllerWillStopPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        // A route restart keeps the logical session alive; a user/system stop
        // ends it. Blank the layer in both cases before the close snapshot.
        if !pendingRouteRestart {
            sessionRequested = false
        }
        stopTimer()
        prepareDisplayLayerForClosing()
    }

    func pictureInPictureControllerDidStopPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        stopTimer()
        let shouldRestart = pendingRouteRestart && sessionRequested
        pendingRouteRestart = false
        detachAndClearDisplayLayer()
        if shouldRestart {
            activateAfterRouteRestart()
            return
        }
        sessionRequested = false
        activeRoute = nil
        activating = false
        if !pendingShowCompletions.isEmpty {
            let completions = pendingShowCompletions
            pendingShowCompletions.removeAll()
            completions.forEach { $0(false, "画中画启动已停止") }
        }
    }

    private func activateAfterRouteRestart() {
        sessionRequested = true
        beginStart(route: desiredRoute)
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
