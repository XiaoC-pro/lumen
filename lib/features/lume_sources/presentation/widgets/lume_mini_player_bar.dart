import 'package:flutter/material.dart';

import '../../../player/presentation/mini_player.dart';

/// 底部常驻「正在播放」条。
///
/// 直接用播放器那套 [MiniPlayer]：点一下进全屏播放页（能看歌词、能拖进度），
/// 右边按钮直接弹播放队列。没有歌在放的时候它自己会收成 0 高度，所以这些
/// 页面可以无脑挂在 `bottomNavigationBar` 上。
class LumeMiniPlayerBar extends StatelessWidget {
  const LumeMiniPlayerBar({super.key});

  @override
  Widget build(BuildContext context) {
    return const SafeArea(
      top: false,
      minimum: EdgeInsets.only(bottom: 6),
      child: MiniPlayer(),
    );
  }
}
