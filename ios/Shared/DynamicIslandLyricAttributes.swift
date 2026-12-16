import ActivityKit

@available(iOS 16.1, *)
public struct DynamicIslandLyricAttributes: ActivityAttributes {
    public struct LyricLineState: Codable, Hashable {
        public var text: String
        public var translation: String?
        public var isActive: Bool

        public init(
            text: String,
            translation: String? = nil,
            isActive: Bool = false
        ) {
            self.text = text
            self.translation = translation
            self.isActive = isActive
        }
    }

    public struct ContentState: Codable, Hashable {
        public var title: String
        public var artist: String
        public var lines: [LyricLineState]
        public var currentText: String
        public var currentTranslation: String?
        public var isPlaying: Bool
        public var maxLineNum: Int
        public var showTranslation: Bool
        public var playedColor: Int
        public var unplayColor: Int
        public var fontSize: Double
        public var opacityPercent: Int

        public init(
            title: String,
            artist: String,
            lines: [LyricLineState],
            currentText: String,
            currentTranslation: String? = nil,
            isPlaying: Bool,
            maxLineNum: Int,
            showTranslation: Bool,
            playedColor: Int,
            unplayColor: Int,
            fontSize: Double,
            opacityPercent: Int
        ) {
            self.title = title
            self.artist = artist
            self.lines = lines
            self.currentText = currentText
            self.currentTranslation = currentTranslation
            self.isPlaying = isPlaying
            self.maxLineNum = maxLineNum
            self.showTranslation = showTranslation
            self.playedColor = playedColor
            self.unplayColor = unplayColor
            self.fontSize = fontSize
            self.opacityPercent = opacityPercent
        }
    }

    public init() {}
}
