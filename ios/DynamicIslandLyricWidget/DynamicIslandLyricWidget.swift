import ActivityKit
import SwiftUI
import WidgetKit

@main
struct DynamicIslandLyricWidgetBundle: WidgetBundle {
    var body: some Widget {
        DynamicIslandLyricWidget()
    }
}

@available(iOS 16.2, *)
struct DynamicIslandLyricWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: DynamicIslandLyricAttributes.self) { context in
            if context.isStale {
                // App 进程被挂起或杀掉后无法再结束活动；内容过期后隐藏歌词。
                EmptyView()
            } else {
                LockScreenLyricView(state: context.state)
                    .activityBackgroundTint(
                        Color.black.opacity(Double(context.state.opacityPercent) / 100.0)
                    )
                    .activitySystemActionForegroundColor(Color.white)
            }
        } dynamicIsland: { context in
            let state = context.state
            let stale = context.isStale
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    if !stale {
                        Image(systemName: "music.note")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(Color(argb: state.playedColor))
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if !stale {
                        Image(systemName: state.isPlaying ? "waveform" : "pause.fill")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(Color(argb: state.unplayColor))
                    }
                }
                DynamicIslandExpandedRegion(.center) {
                    if !stale {
                        Text(headerText(state))
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(Color(argb: state.unplayColor))
                            .lineLimit(1)
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    if !stale {
                        LyricsBlock(state: state, compact: true)
                    }
                }
            } compactLeading: {
                EmptyView()
            } compactTrailing: {
                if !stale {
                    // 图标与歌词放进同一个紧凑区域，避免被传感器区域隔开。
                    HStack(spacing: 4) {
                        Image(systemName: "music.note")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(Color(argb: state.playedColor))
                        VStack(alignment: .leading, spacing: 0) {
                            Text(state.currentText)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundColor(Color(argb: state.playedColor))
                                .lineLimit(1)
                                .truncationMode(.tail)
                            if state.showTranslation,
                               let translation = state.currentTranslation,
                               !translation.isEmpty {
                                Text(translation)
                                    .font(.system(size: 8, weight: .regular))
                                    .foregroundColor(Color(argb: state.unplayColor))
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                            }
                        }
                        .frame(maxWidth: 78, alignment: .leading)
                    }
                }
            } minimal: {
                if !stale {
                    Image(systemName: "music.note")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(Color(argb: state.playedColor))
                }
            }
        }
    }

    private func headerText(_ state: DynamicIslandLyricAttributes.ContentState) -> String {
        if state.title.isEmpty && state.artist.isEmpty {
            return "Lume"
        }
        if state.artist.isEmpty {
            return state.title
        }
        if state.title.isEmpty {
            return state.artist
        }
        return "\(state.title)  ·  \(state.artist)"
    }
}

@available(iOS 16.2, *)
private struct LockScreenLyricView: View {
    let state: DynamicIslandLyricAttributes.ContentState

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "music.note")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(Color(argb: state.playedColor))
                VStack(alignment: .leading, spacing: 1) {
                    Text(state.title.isEmpty ? "Lume" : state.title)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(Color.white)
                        .lineLimit(1)
                    if !state.artist.isEmpty {
                        Text(state.artist)
                            .font(.system(size: 11))
                            .foregroundColor(Color(argb: state.unplayColor))
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 6)
                Image(systemName: state.isPlaying ? "waveform" : "pause.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(Color(argb: state.unplayColor))
            }
            LyricsBlock(state: state, compact: false)
        }
        .padding(16)
    }
}

@available(iOS 16.2, *)
private struct LyricsBlock: View {
    let state: DynamicIslandLyricAttributes.ContentState
    let compact: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 2 : 5) {
            ForEach(Array(state.lines.enumerated()), id: \.offset) { _, line in
                Text(line.text)
                    .font(
                        .system(
                            size: line.isActive
                                ? max(compact ? 13 : 15, state.fontSize)
                                : max(compact ? 11 : 12, state.fontSize - 2),
                            weight: line.isActive ? .semibold : .regular
                        )
                    )
                    .foregroundColor(
                        Color(argb: line.isActive ? state.playedColor : state.unplayColor)
                    )
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                if line.isActive && state.showTranslation,
                   let translation = line.translation,
                   !translation.isEmpty {
                    Text(translation)
                        .font(.system(size: compact ? 10 : 12))
                        .foregroundColor(Color(argb: state.unplayColor))
                        .lineLimit(1)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private extension Color {
    init(argb: Int) {
        let value = UInt32(truncatingIfNeeded: argb)
        let alpha = Double((value >> 24) & 0xFF) / 255.0
        let red = Double((value >> 16) & 0xFF) / 255.0
        let green = Double((value >> 8) & 0xFF) / 255.0
        let blue = Double(value & 0xFF) / 255.0
        self.init(.sRGB, red: red, green: green, blue: blue, opacity: alpha)
    }
}
