import 'package:flutter/material.dart';

/// Coda 设计语言 tokens（1:1 取自 Coda `DesignSystem/Theme.swift`，
/// 见 .flutter-home/Temp/coda-ui-spec.md §2/§3）。
///
/// 布局由「窗口宽度 + 横竖屏」驱动，而不是设备型号；
/// 同一套视图在手机竖屏 / 横屏 / 平板 / 桌面宽窗间连续变形。
class CodaColors {
  CodaColors._();

  /// 全应用主色：暖红 #EC4949
  static const Color accent = Color(0xFFEC4949);

  /// 深主色 #C92929
  static const Color accentDeep = Color(0xFFC92929);

  /// 主色渐变 [#F85B5B → #C92929]，topLeading→bottomTrailing
  static const LinearGradient accentGradient = LinearGradient(
    colors: [Color(0xFFF85B5B), Color(0xFFC92929)],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  /// 歌单页氛围色模式（LikedMusic palette）dark
  static const Color ambientDarkBg = Color(0xFFFFFFFF); // white 6.3%
  static const Color ambientDarkSurface = Color(0xFF1B1B1E);
  static const Color ambientDarkSelection = Color(0xFF2E1F1F);
  static const Color ambientDarkAccent = Color(0xFFFF6E61);

  /// 歌单页氛围色模式 light
  static const Color ambientLightBg = Color(0xFFF2F2F6);
  static const Color ambientLightSelection = Color(0xFFFCF0F0);
  static const Color ambientLightAccent = Color(0xFFCF3029);
}

class CodaRadius {
  CodaRadius._();

  /// 小徽章描边（VIPBadge）
  static const double badge = 4.0;

  static const double small = 6.0;

  /// 卡片封面、行高亮、按压高亮
  static const double standard = 8.0;

  /// 歌手头像等
  static const double large = 12.0;

  /// 浮层面板 / 设置分区
  static const double panel = 20.0;

  /// 歌单/专辑大封面、首页雷达卡
  static const double cover = 22.0;

  /// 迷你播放条、浮层 chrome（手机/平板/桌面通用）
  static const double chrome = 26.0;
}

class CodaSpacing {
  CodaSpacing._();

  static const double micro = 2.0;
  static const double tight = 4.0;
  static const double small = 8.0;
  static const double control = 12.0;
  static const double component = 16.0;
  static const double group = 24.0;
  static const double phonePage = 20.0;
  static const double page = 24.0;
  static const double section = 20.0;
  static const double largeSection = 24.0;
  static const double discoverySection = 32.0;
}

class CodaLayout {
  CodaLayout._();

  // ── 行 / 货架 ──
  /// 歌曲行高（dense 56）
  static const double trackRowHeight = 64.0;
  static const double trackRowHeightDense = 56.0;

  /// 行内封面（dense 44）
  static const double trackArtworkSize = 48.0;
  static const double trackArtworkSizeDense = 44.0;

  /// 歌曲货架列宽 = 393 − 2×8 − 20 peek（全平台统一）
  static const double songShelfColumnWidth = 357.0;

  /// 首页封面卡（所有货架与首行雷达卡同宽）
  static const double cardSize = 178.0;

  /// 货架总高 = cardSize + 96（含两行文字）
  static const double coverShelfHeight = 274.0;

  // ── 侧栏 / 桌面 ──
  static const double sidebarWidth = 332.0;

  /// 悬浮 PlayerBar：高 64、水平边距 16、底距 10
  static const double playerBarHeight = 64.0;
  static const double playerBarHorizontalMargin = 16.0;
  static const double playerBarBottomMargin = 10.0;

  /// 进度条仅在 ≥720 宽的条内显示
  static const double playerBarProgressMinimumWidth = 720.0;

  /// 桌面 chrome 顶部红绿灯带高度
  static const double desktopChromeTopInset = 48.0;

  // ── 浮动玻璃 chrome ──
  /// 玻璃底栏：contentHeight 56 + innerInset 4 = 64
  static const double tabBarHeight = 64.0;
  static const double tabBarContentHeight = 56.0;
  static const double tabBarInnerInset = 4.0;

  /// 迷你播放条高
  static const double miniPlayerHeight = 52.0;
  static const double chromeHorizontalMargin = 12.0;
  static const double chromeBarSpacing = 8.0;
  static const double chromeBottomMargin = 6.0;

  /// 内容页底部 clearance 必须与浮动 chrome 的实际盒高一致，
  /// 不能再额外附加不可见的 padding，否则内容会被提前裁切。
  static const double tabBarClearance = chromeBottomMargin + tabBarHeight;
  static const double fullChromeClearance =
      tabBarClearance + chromeBarSpacing + miniPlayerHeight;
  static const double playerChromeClearance = 74.0;

  // ── 断点（WindowLayout）──
  /// <760 视为紧凑（手机式布局）
  static const double compactWidth = 760.0;

  /// 断点滞回，防拖拽窗口时布局抖动
  static const double compactHysteresis = 16.0;

  /// ≥1080 播放条中央胶囊展开为桌面级控件
  static const double expandedChromeWidth = 1080.0;

  /// 手机横屏快捷条最大宽
  static const double landscapeBarMaxWidth = 1360.0;
  static const double minimumWindowWidth = 360.0;

  // ── 横屏快捷条（LandscapeChromeBar）──
  static const double landscapeBarHeight = 52.0;
  static const double landscapeBarBottomMargin = 12.0;
  static const double landscapeBarSideInsetNotch = 52.0;
  static const double landscapeBarSideInset = 16.0;
  static const double landscapeBarSpacing = 10.0;

  /// 中央迷你播放条占快捷条宽 58%（adaptive 46%）
  static const double landscapeMiniRatio = 0.58;
  static const double landscapeMiniRatioAdaptive = 0.46;

  /// 快捷项宽 clamp 46–68
  static const double landscapeShortcutMin = 46.0;
  static const double landscapeShortcutMax = 68.0;
  static const double landscapeBarClearance = 64.0;

  // ── 播放页宽屏 split 解算（NowPlayingSplitGeometry）──
  static const double splitHandleWidth = 44.0;
  static const double splitHandleHeight = 5.0;
  static const double splitHandleToContentSpacing = 32.0;
  static const double splitVerticalInset = 8.0;
  static const double splitReferenceCover = 420.0;
  static const double splitCoverScaleMin = 0.9;
  static const double splitCoverScaleMax = 1.2;

  /// 剩余高度 35% 分给 gap，gap 增长上限 50%
  static const double splitGapSurplusShare = 0.35;
  static const double splitMaxGapGrowth = 0.5;

  /// 封面宽 <260 隐藏音量行
  static const double splitVolumeHidingCover = 260.0;
  static const double splitMetadataHeight = 56.0;
  static const double splitProgressHeight = 52.0;
  static const double splitTransportHeight = 64.0;
  static const double splitVolumeHeight = 32.0;

  // ── 歌单 Hero ──
  static const double detailActionHeight = 56.0;
  static const double controlHeight = 44.0;
}

class CodaAnimation {
  CodaAnimation._();

  /// 页面 push / 分页切换共用曲线：.38s timingCurve(0.32, 0.72, 0, 1)
  static const Duration pageSlideDuration = Duration(milliseconds: 380);
  static const Curve pageSlideCurve = Cubic(0.32, 0.72, 0.0, 1.0);

  /// quick easeOut .15
  static const Duration quickDuration = Duration(milliseconds: 150);
  static const Curve quickCurve = Curves.easeOut;

  /// standard easeInOut .25
  static const Duration standardDuration = Duration(milliseconds: 250);
  static const Curve standardCurve = Curves.easeInOut;

  /// smooth .35
  static const Duration smoothDuration = Duration(milliseconds: 350);

  /// snappy .25
  static const Duration snappyDuration = Duration(milliseconds: 250);

  /// 选中 pill settle spring（GlassTabBar）
  static const Duration pillSettleDuration = Duration(milliseconds: 350);
  static const Curve pillSettleCurve = Curves.easeOutBack;

  /// 列表入场 stagger：每项 .04s、上限 .4s
  static const Duration staggerStep = Duration(milliseconds: 40);
  static const Duration staggerMax = Duration(milliseconds: 400);

  /// 歌词行切换 interpolatingSpring(mass 1, stiffness 100, damping 18)
  static const double lyricSpringStiffness = 100.0;
  static const double lyricSpringDamping = 18.0;
  static const double lyricSpringMass = 1.0;

  /// 歌词 blur 衰减动画 timingCurve(0.33, 0, 0.2, 0.1, .12)
  static const Duration lyricBlurDuration = Duration(milliseconds: 120);
  static const Curve lyricBlurCurve = Cubic(0.33, 0.0, 0.2, 0.1);
}
