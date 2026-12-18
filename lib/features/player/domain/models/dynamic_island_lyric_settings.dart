import 'dart:convert';

/// 灵动岛歌词设置。
///
/// 整体编码为一个 JSON 字符串保存，避免为每个样式项单独建 prefs key。
class DynamicIslandLyricSettings {
  const DynamicIslandLyricSettings({
    this.enable = false,
    this.showTranslation = true,
    this.maxLineNum = 2,
    this.fontSize = 15,
    this.opacityPercent = 92,
    this.windowScalePercent = 100,
    this.playedColor = 0xFFFFFFFF,
    this.unplayColor = 0xFF8E8E93,
  });

  static const DynamicIslandLyricSettings defaults =
      DynamicIslandLyricSettings();

  final bool enable;
  final bool showTranslation;

  /// Android 为点击灵动岛/胶囊展开后最多显示的主歌词行数（1-3）；
  /// iOS 画中画为主歌词行数上限，开启翻译时每条译文额外占一行。
  final int maxLineNum;
  final double fontSize;
  final int opacityPercent;

  /// iOS 画中画画框大小（60-120），同时缩放窗口与字号，100 为基准尺寸。
  final int windowScalePercent;

  /// 当前歌词行颜色（ARGB）。
  final int playedColor;

  /// 非当前歌词行颜色（ARGB）。
  final int unplayColor;

  double get opacity => (opacityPercent / 100).clamp(0.0, 1.0);

  DynamicIslandLyricSettings copyWith({
    bool? enable,
    bool? showTranslation,
    int? maxLineNum,
    double? fontSize,
    int? opacityPercent,
    int? windowScalePercent,
    int? playedColor,
    int? unplayColor,
  }) {
    return DynamicIslandLyricSettings(
      enable: enable ?? this.enable,
      showTranslation: showTranslation ?? this.showTranslation,
      maxLineNum: (maxLineNum ?? this.maxLineNum).clamp(1, 3),
      fontSize: (fontSize ?? this.fontSize).clamp(12.0, 22.0),
      opacityPercent: (opacityPercent ?? this.opacityPercent).clamp(0, 100),
      windowScalePercent: (windowScalePercent ?? this.windowScalePercent).clamp(
        60,
        120,
      ),
      playedColor: playedColor ?? this.playedColor,
      unplayColor: unplayColor ?? this.unplayColor,
    );
  }

  Map<String, dynamic> toJson() => {
    'enable': enable,
    'showTranslation': showTranslation,
    'maxLineNum': maxLineNum,
    'fontSize': fontSize,
    'opacityPercent': opacityPercent,
    'windowScalePercent': windowScalePercent,
    'playedColor': playedColor,
    'unplayColor': unplayColor,
  };

  factory DynamicIslandLyricSettings.fromJson(Map<String, dynamic> json) {
    const d = DynamicIslandLyricSettings();
    final maxLine = (json['maxLineNum'] as num?)?.toInt();
    final font = (json['fontSize'] as num?)?.toDouble();
    final opacity = (json['opacityPercent'] as num?)?.toInt();
    final windowScale = (json['windowScalePercent'] as num?)?.toInt();
    final played = (json['playedColor'] as num?)?.toInt();
    final unplay = (json['unplayColor'] as num?)?.toInt();
    return DynamicIslandLyricSettings(
      enable: json['enable'] is bool ? json['enable'] as bool : d.enable,
      showTranslation: json['showTranslation'] is bool
          ? json['showTranslation'] as bool
          : d.showTranslation,
      maxLineNum: (maxLine ?? d.maxLineNum).clamp(1, 3),
      fontSize: (font ?? d.fontSize).clamp(12.0, 22.0),
      opacityPercent: (opacity ?? d.opacityPercent).clamp(0, 100),
      windowScalePercent: (windowScale ?? d.windowScalePercent).clamp(60, 120),
      playedColor: played ?? d.playedColor,
      unplayColor: unplay ?? d.unplayColor,
    );
  }

  String encode() => jsonEncode(toJson());

  static DynamicIslandLyricSettings decode(String? raw) {
    if (raw == null || raw.isEmpty) return defaults;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return DynamicIslandLyricSettings.fromJson(decoded);
      }
    } catch (_) {
      // 损坏的本地配置回退默认值。
    }
    return defaults;
  }

  @override
  bool operator ==(Object other) {
    return other is DynamicIslandLyricSettings &&
        other.enable == enable &&
        other.showTranslation == showTranslation &&
        other.maxLineNum == maxLineNum &&
        other.fontSize == fontSize &&
        other.opacityPercent == opacityPercent &&
        other.windowScalePercent == windowScalePercent &&
        other.playedColor == playedColor &&
        other.unplayColor == unplayColor;
  }

  @override
  int get hashCode => Object.hash(
    enable,
    showTranslation,
    maxLineNum,
    fontSize,
    opacityPercent,
    windowScalePercent,
    playedColor,
    unplayColor,
  );
}
