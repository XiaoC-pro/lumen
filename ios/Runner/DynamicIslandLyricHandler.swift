import ActivityKit
import Flutter
import UIKit

/// iOS 灵动岛 / 锁屏实时活动（ActivityKit Live Activity）的 Flutter 通道。
@available(iOS 16.2, *)
final class DynamicIslandLyricHandler: NSObject {
    private struct Line {
        let time: Int
        let text: String
        let translation: String?
    }

    private static var shared: DynamicIslandLyricHandler?

    private var lines: [Line] = []
    private var activeIndex = 0
    private var title = ""
    private var artist = ""
    private var maxLineNum = 2
    private var fontSize = 15.0
    private var opacityPercent = 90
    private var playedColor = 0xFFFFFFFF
    private var unplayColor = 0xFF8E8E93
    private var showTranslation = true
    private var isPlaying = false
    private var positionMs = 0
    private var sentPlayState = false
    private var currentActivity: Activity<DynamicIslandLyricAttributes>?
    private var updateTask: Task<Void, Never>?
    private var updateScheduled = false
    private var updateDirty = false
    private var updateEpoch = 0
    private static var cleanedOrphanedActivities = false

    static func register(with messenger: FlutterBinaryMessenger) {
        let handler = DynamicIslandLyricHandler()
        shared = handler
        let channel = FlutterMethodChannel(
            name: "com.mintmusic/dynamic_island_lyric",
            binaryMessenger: messenger
        )
        channel.setMethodCallHandler(handler.handle)
    }

    func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        let args = call.arguments as? [String: Any] ?? [:]
        switch call.method {
        case "checkPermission":
            if #available(iOS 16.2, *) {
                result(ActivityAuthorizationInfo().areActivitiesEnabled)
            } else {
                result(false)
            }
        case "openPermissionSettings":
            openAppSettings()
            result(nil)
        case "isShowing":
            if #available(iOS 16.2, *) {
                result(activeActivities().isEmpty == false)
            } else {
                result(false)
            }
        case "show":
            if #available(iOS 16.2, *) {
                showActivity(result: result)
            } else {
                result(false)
            }
        case "hide":
            if #available(iOS 16.2, *) {
                hideActivity(result: result)
            } else {
                result(nil)
            }
        case "updateConfig":
            maxLineNum = min(max(intArg(args, "maxLineNum", 2), 1), 3)
            fontSize = min(max(doubleArg(args, "fontSize", 15.0), 10.0), 30.0)
            opacityPercent = min(max(intArg(args, "opacityPercent", 90), 0), 100)
            playedColor = intArg(args, "playedColor", Int(0xFFFFFFFF))
            unplayColor = intArg(args, "unplayColor", Int(0xFF8E8E93))
            showTranslation = args["showTranslation"] as? Bool ?? showTranslation
            scheduleActivityUpdate()
            result(nil)
        case "updateLyric":
            applyLyric(args)
            scheduleActivityUpdate()
            result(nil)
        case "setPlayState":
            let nextPlaying = args["isPlaying"] as? Bool ?? false
            let previousPosition = positionMs
            positionMs = intArg(args, "positionMs", 0)
            let positionJumped = abs(positionMs - previousPosition) > 2500
            let changed = !sentPlayState || nextPlaying != isPlaying || positionJumped
            isPlaying = nextPlaying
            sentPlayState = true
            if changed {
                scheduleActivityUpdate()
            }
            result(nil)
        default:
            result(FlutterMethodNotImplemented)
        }
    }

    private func applyLyric(_ args: [String: Any]) {
        title = (args["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        artist = (args["artist"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        showTranslation = args["showTranslation"] as? Bool ?? showTranslation
        activeIndex = intArg(args, "activeIndex", 0)
        let rawLines = args["lines"] as? [[String: Any]] ?? []
        lines = rawLines.compactMap { item in
            let text = (item["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !text.isEmpty else { return nil }
            return Line(
                time: intArg(item, "time", 0),
                text: text,
                translation: normalized(item["translation"] as? String)
            )
        }
    }

    private func normalized(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private func intArg(_ args: [String: Any], _ key: String, _ fallback: Int) -> Int {
        if let number = args[key] as? NSNumber {
            return number.intValue
        }
        return fallback
    }

    private func doubleArg(_ args: [String: Any], _ key: String, _ fallback: Double) -> Double {
        if let number = args[key] as? NSNumber {
            return number.doubleValue
        }
        return fallback
    }

    private func openAppSettings() {
        DispatchQueue.main.async {
            if let url = URL(string: UIApplication.openSettingsURLString) {
                UIApplication.shared.open(url)
            }
        }
    }

    @available(iOS 16.2, *)
    private func activeActivities() -> [Activity<DynamicIslandLyricAttributes>] {
        Activity<DynamicIslandLyricAttributes>.activities.filter {
            $0.activityState == .active || $0.activityState == .stale
        }
    }

    @available(iOS 16.2, *)
    private func showActivity(result: @escaping FlutterResult) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            result(false)
            return
        }
        Task { @MainActor in
            // 进程被杀后系统不会调用 applicationWillTerminate，旧的活动可能一直
            // 留在灵动岛/锁屏。新进程第一次显示前先清掉上一次会话遗留的活动。
            if !Self.cleanedOrphanedActivities {
                Self.cleanedOrphanedActivities = true
                for activity in Activity<DynamicIslandLyricAttributes>.activities {
                    await activity.end(nil, dismissalPolicy: .immediate)
                }
                self.currentActivity = nil
            }
            if let existing = self.activeActivities().first {
                self.currentActivity = existing
                await existing.update(self.makeContent())
                result(true)
                return
            }
            do {
                let activity = try Activity<DynamicIslandLyricAttributes>.request(
                    attributes: DynamicIslandLyricAttributes(),
                    content: self.makeContent(),
                    pushType: nil
                )
                self.currentActivity = activity
                result(true)
            } catch {
                result(false)
            }
        }
    }

    @available(iOS 16.2, *)
    private func hideActivity(result: @escaping FlutterResult) {
        let activities = Activity<DynamicIslandLyricAttributes>.activities
        updateEpoch += 1
        updateTask?.cancel()
        updateTask = nil
        updateScheduled = false
        updateDirty = false
        currentActivity = nil
        Task { @MainActor in
            for activity in activities {
                await activity.end(nil, dismissalPolicy: .immediate)
            }
            self.sentPlayState = false
            result(nil)
        }
    }

    private func scheduleActivityUpdate() {
        if #available(iOS 16.2, *) {
            updateActivityAvailable()
        }
    }

    @available(iOS 16.2, *)
    private func updateActivityAvailable() {
        updateDirty = true
        guard !updateScheduled else { return }
        updateScheduled = true
        updateEpoch += 1
        let epoch = updateEpoch
        updateTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.drainActivityUpdates(epoch: epoch)
        }
    }

    @available(iOS 16.2, *)
    private func drainActivityUpdates(epoch: Int) async {
        while !Task.isCancelled && updateDirty && epoch == updateEpoch {
            updateDirty = false
            guard let activity = resolveActivity() else { break }
            await activity.update(makeContent())
        }
        guard epoch == updateEpoch else { return }
        updateTask = nil
        updateScheduled = false
        if updateDirty && !Task.isCancelled {
            updateActivityAvailable()
        }
    }

    @available(iOS 16.2, *)
    private func resolveActivity() -> Activity<DynamicIslandLyricAttributes>? {
        if let currentActivity,
           currentActivity.activityState == .active || currentActivity.activityState == .stale {
            return currentActivity
        }
        let active = Activity<DynamicIslandLyricAttributes>.activities.first {
            $0.activityState == .active || $0.activityState == .stale
        }
        currentActivity = active
        return active
    }

    /// iOS 在 App 进入后台播放音频时不允许本地更新 Live Activity。
    /// 把 staleDate 设为当前行结束后的短暂宽限：一旦进程被挂起/杀掉而无法继续
    /// 更新，系统会在内容过期后将 Widget 标记为 stale，由 Widget 隐藏歌词内容。
    @available(iOS 16.2, *)
    private func contentStaleDate() -> Date {
        if !isPlaying {
            return Date().addingTimeInterval(60)
        }
        guard !lines.isEmpty else {
            return Date().addingTimeInterval(15)
        }
        let currentIndex = min(max(activeIndex, 0), lines.count - 1)
        let nextStart: Int
        if currentIndex + 1 < lines.count {
            nextStart = lines[currentIndex + 1].time
        } else {
            nextStart = lines[currentIndex].time + 15000
        }
        let remainingMs = max(nextStart - positionMs, 0)
        return Date().addingTimeInterval(Double(min(remainingMs, 60000)) / 1000.0 + 2.5)
    }

    @available(iOS 16.2, *)
    private func makeContent() -> ActivityContent<DynamicIslandLyricAttributes.ContentState> {
        ActivityContent(state: makeState(), staleDate: contentStaleDate())
    }

    /// 应用正常终止时尽力立即结束所有活动；被系统直接杀掉时无法执行。
    static func endAllImmediately() {
        let activities = Activity<DynamicIslandLyricAttributes>.activities
        Task { @MainActor in
            for activity in activities {
                await activity.end(nil, dismissalPolicy: .immediate)
            }
            shared?.currentActivity = nil
        }
    }

    @available(iOS 16.2, *)
    private func makeState() -> DynamicIslandLyricAttributes.ContentState {
        let count = min(max(maxLineNum, 1), 3)
        let currentIndex = lines.isEmpty ? 0 : min(max(activeIndex, 0), lines.count - 1)
        let currentText = lines.indices.contains(currentIndex)
            ? lines[currentIndex].text
            : (title.isEmpty ? "Lume" : title)
        let currentTranslation = (showTranslation && lines.indices.contains(currentIndex))
            ? lines[currentIndex].translation
            : nil

        var displayLines: [DynamicIslandLyricAttributes.LyricLineState] = []
        if lines.isEmpty {
            displayLines = [
                .init(text: currentText, translation: nil, isActive: true)
            ]
        } else {
            let start = min(
                max(currentIndex - (count - 1) / 2, 0),
                max(lines.count - count, 0)
            )
            let end = min(lines.count, start + count)
            for index in start..<end {
                let line = lines[index]
                let active = index == currentIndex
                displayLines.append(
                    .init(
                        text: line.text,
                        translation: showTranslation ? line.translation : nil,
                        isActive: active
                    )
                )
            }
        }

        return DynamicIslandLyricAttributes.ContentState(
            title: title,
            artist: artist,
            lines: displayLines,
            currentText: currentText,
            currentTranslation: currentTranslation,
            isPlaying: isPlaying,
            maxLineNum: count,
            showTranslation: showTranslation,
            playedColor: playedColor,
            unplayColor: unplayColor,
            fontSize: fontSize,
            opacityPercent: opacityPercent
        )
    }
}
