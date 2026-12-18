import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/theme_provider.dart';
import '../../lume_daily/application/lume_daily_providers.dart';
import '../../lume_daily/data/lume_account_store.dart';

/// 设置页「账号登录」标签内容。
class LumeAccountLoginContent extends ConsumerWidget {
  const LumeAccountLoginContent({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final accounts = ref.watch(lumeAccountsProvider);
    final colors = ref.watch(themeColorsProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(AppSpacing.lg),
          decoration: BoxDecoration(
            color: colors.surface,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: colors.divider.withValues(alpha: 0.5)),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.recommend_rounded, size: 22, color: colors.primary),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  '登录 QQ 音乐或网易云音乐账号后，可在「发现」页查看「Lumen 推荐」。'
                  '已登录平台的个人每日推荐会整合在一起，重复歌曲自动合并。',
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.55,
                    color: colors.textSecondary,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.lg),
        _AccountProviderCard(
          provider: LumeMusicProvider.qq,
          account: accounts.qq,
        ),
        const SizedBox(height: AppSpacing.md),
        _AccountProviderCard(
          provider: LumeMusicProvider.netease,
          account: accounts.netease,
        ),
        const SizedBox(height: AppSpacing.md),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Text(
            '登录状态仅保存在当前应用内，仅用于获取「Lumen 推荐」和控制其是否显示，'
            '不会影响其他模块。可同时登录两个平台。',
            style: TextStyle(
              fontSize: 12,
              height: 1.5,
              color: colors.textHint,
            ),
          ),
        ),
      ],
    );
  }
}

/// 独立「账号登录」页，供「Lumen 推荐」空状态等入口直接打开。
class LumeAccountLoginPage extends ConsumerWidget {
  const LumeAccountLoginPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = ref.watch(themeColorsProvider);
    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        iconTheme: IconThemeData(color: colors.textPrimary),
        title: Text(
          '账号登录',
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w700,
            color: colors.textPrimary,
          ),
        ),
      ),
      body: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: const LumeAccountLoginContent(),
        ),
      ),
    );
  }
}

class _AccountProviderCard extends ConsumerWidget {
  const _AccountProviderCard({
    required this.provider,
    required this.account,
  });

  final LumeMusicProvider provider;
  final LumeAccountSession? account;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = ref.watch(themeColorsProvider);
    final loggedIn = account != null;
    final accent = provider == LumeMusicProvider.qq
        ? const Color(0xFF31C27C)
        : const Color(0xFFE60026);
    return Container(
      padding: const EdgeInsets.all(AppSpacing.lg),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colors.divider.withValues(alpha: 0.5)),
      ),
      child: Row(
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: accent.withValues(alpha: 0.14),
              shape: BoxShape.circle,
            ),
            child: Icon(
              provider == LumeMusicProvider.qq
                  ? Icons.music_note_rounded
                  : Icons.cloud_rounded,
              color: accent,
              size: 24,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  provider.loginTitle,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: colors.textPrimary,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  loggedIn ? '已登录 · 个人每日推荐已接入' : '未登录',
                  style: TextStyle(
                    fontSize: 12,
                    color: loggedIn ? accent : colors.textHint,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          if (loggedIn)
            TextButton(
              onPressed: () => _logout(context, ref),
              style: TextButton.styleFrom(
                foregroundColor: colors.textSecondary,
                visualDensity: VisualDensity.compact,
              ),
              child: const Text('退出登录'),
            )
          else
            FilledButton(
              onPressed: () => _login(context, ref),
              style: FilledButton.styleFrom(
                backgroundColor: accent,
                foregroundColor: Colors.white,
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 18),
              ),
              child: const Text('登录'),
            ),
        ],
      ),
    );
  }

  Future<void> _login(BuildContext context, WidgetRef ref) async {
    await LumeAccountStore.clearProviderCookies(provider);
    if (!context.mounted) return;
    final success = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => LumeWebLoginPage(provider: provider),
      ),
    );
    if (success == true && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('${provider.label}登录成功')),
      );
    }
  }

  Future<void> _logout(BuildContext context, WidgetRef ref) async {
    await ref.read(lumeAccountsProvider.notifier).logout(provider);
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('已退出${provider.label}')),
      );
    }
  }
}

/// 只承载平台登录页面的简化 WebView 弹层：没有地址栏、标签页或网页导航按钮。
class LumeWebLoginPage extends ConsumerStatefulWidget {
  const LumeWebLoginPage({super.key, required this.provider});

  final LumeMusicProvider provider;

  @override
  ConsumerState<LumeWebLoginPage> createState() => _LumeWebLoginPageState();
}

class _LumeWebLoginPageState extends ConsumerState<LumeWebLoginPage> {
  static const _desktopUa =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36';

  Timer? _pollTimer;
  bool _checking = false;
  bool _finished = false;
  double _progress = 0;

  String get _initialUrl => widget.provider == LumeMusicProvider.qq
      ? 'https://y.qq.com/n/ryqq/profile'
      : 'https://music.163.com/#/login';

  @override
  void initState() {
    super.initState();
    _pollTimer = Timer.periodic(
      const Duration(seconds: 2),
      (_) => _checkLogin(),
    );
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    super.dispose();
  }

  Future<void> _checkLogin() async {
    if (_checking || _finished || !mounted) return;
    _checking = true;
    try {
      final cookies = await LumeAccountStore.collectCookies(widget.provider);
      if (!LumeAccountStore.isUsable(widget.provider, cookies)) return;
      _finished = true;
      _pollTimer?.cancel();
      await ref
          .read(lumeAccountsProvider.notifier)
          .saveSession(widget.provider, cookies);
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } finally {
      _checking = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = ref.watch(themeColorsProvider);
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            Container(
              height: 52,
              padding: const EdgeInsets.only(left: 16, right: 6),
              color: colors.background,
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      widget.provider.loginTitle,
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w600,
                        color: colors.textPrimary,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: '关闭',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: Icon(Icons.close_rounded, color: colors.textSecondary),
                  ),
                ],
              ),
            ),
            if (_progress < 1 && _progress > 0)
              LinearProgressIndicator(
                value: _progress,
                minHeight: 2,
                backgroundColor: colors.divider.withValues(alpha: 0.3),
              ),
            Expanded(
              child: InAppWebView(
                initialUrlRequest: URLRequest(url: WebUri(_initialUrl)),
                initialSettings: InAppWebViewSettings(
                  javaScriptEnabled: true,
                  domStorageEnabled: true,
                  thirdPartyCookiesEnabled: true,
                  sharedCookiesEnabled: true,
                  supportZoom: false,
                  mediaPlaybackRequiresUserGesture: false,
                  transparentBackground: false,
                  userAgent: _desktopUa,
                  isInspectable: false,
                  allowFileAccess: false,
                  allowContentAccess: false,
                ),
                onProgressChanged: (controller, progress) {
                  if (!mounted) return;
                  setState(() => _progress = progress / 100);
                },
                onLoadStop: (controller, url) => _checkLogin(),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
