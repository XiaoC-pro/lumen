import 'dart:convert';

import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 支持获取个人每日推荐的两个音乐平台。
enum LumeMusicProvider { qq, netease }

extension LumeMusicProviderX on LumeMusicProvider {
  String get key => this == LumeMusicProvider.qq ? 'qq' : 'netease';

  String get label =>
      this == LumeMusicProvider.qq ? 'QQ 音乐' : '网易云音乐';

  String get shortLabel => this == LumeMusicProvider.qq ? 'QQ' : '网易云';

  String get loginTitle =>
      this == LumeMusicProvider.qq ? 'QQ 音乐账号登录' : '网易云音乐账号登录';

  static LumeMusicProvider? fromKey(String? value) {
    if (value == 'qq') return LumeMusicProvider.qq;
    if (value == 'netease') return LumeMusicProvider.netease;
    return null;
  }
}

/// 一次登录后保存在应用私有存储中的平台会话。
///
/// Cookie 只交给本应用使用，用于拉取「Lumen 推荐」，不参与其他模块。
class LumeAccountSession {
  const LumeAccountSession({
    required this.provider,
    required this.cookies,
    required this.accountId,
    required this.savedAt,
  });

  final LumeMusicProvider provider;

  /// Cookie 名 → Cookie 值。
  final Map<String, String> cookies;

  /// QQ 音乐为数字 UIN；网易云音乐使用 MUSIC_U 的指纹作为本机标识。
  final String accountId;

  final DateTime savedAt;

  String get cookieHeader => cookies.entries
      .map((entry) => '${entry.key}=${entry.value}')
      .join('; ');

  Map<String, dynamic> toJson() => {
        'provider': provider.key,
        'cookies': cookies,
        'accountId': accountId,
        'savedAt': savedAt.toIso8601String(),
      };

  factory LumeAccountSession.fromJson(Map<String, dynamic> json) {
    final provider =
        LumeMusicProviderX.fromKey(json['provider']?.toString()) ??
            LumeMusicProvider.qq;
    final rawCookies = json['cookies'];
    final cookies = rawCookies is Map
        ? rawCookies.map(
            (key, value) => MapEntry(key.toString(), value.toString()),
          )
        : <String, String>{};
    return LumeAccountSession(
      provider: provider,
      cookies: cookies,
      accountId: json['accountId']?.toString() ?? '',
      savedAt: DateTime.tryParse(json['savedAt']?.toString() ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0),
    );
  }
}

class LumeAccountState {
  const LumeAccountState({
    this.qq,
    this.netease,
    this.loaded = false,
  });

  final LumeAccountSession? qq;
  final LumeAccountSession? netease;
  final bool loaded;

  LumeAccountSession? of(LumeMusicProvider provider) =>
      provider == LumeMusicProvider.qq ? qq : netease;

  bool get hasAny => qq != null || netease != null;

  List<LumeMusicProvider> get activeProviders => [
        if (qq != null) LumeMusicProvider.qq,
        if (netease != null) LumeMusicProvider.netease,
      ];

  LumeAccountState copyWith({
    LumeAccountSession? qq,
    LumeAccountSession? netease,
    bool? loaded,
    bool clearQq = false,
    bool clearNetease = false,
  }) {
    return LumeAccountState(
      qq: clearQq ? null : qq ?? this.qq,
      netease: clearNetease ? null : netease ?? this.netease,
      loaded: loaded ?? this.loaded,
    );
  }
}

/// 会话持久化、Cookie 抓取与清理的底层实现。
class LumeAccountStore {
  LumeAccountStore._();

  static const _prefsKey = 'lume.accounts.sessions.v1';

  static const _qqCookieUrls = [
    'https://y.qq.com/',
    'https://u.y.qq.com/',
    'https://i.y.qq.com/',
    'https://qzone.qq.com/',
    'https://graph.qq.com/',
  ];

  static const _neteaseCookieUrls = [
    'https://music.163.com/',
    'https://interface.music.163.com/',
  ];

  /// 从应用私有存储中读取两个平台的登录状态。
  static Future<LumeAccountState> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_prefsKey);
    if (raw == null || raw.isEmpty) {
      return const LumeAccountState(loaded: true);
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return const LumeAccountState(loaded: true);
      LumeAccountSession? qq;
      LumeAccountSession? netease;
      final qqJson = decoded['qq'];
      if (qqJson is Map) {
        final session = LumeAccountSession.fromJson(
          Map<String, dynamic>.from(qqJson),
        );
        if (isUsable(session.provider, session.cookies)) qq = session;
      }
      final neteaseJson = decoded['netease'];
      if (neteaseJson is Map) {
        final session = LumeAccountSession.fromJson(
          Map<String, dynamic>.from(neteaseJson),
        );
        if (isUsable(session.provider, session.cookies)) netease = session;
      }
      return LumeAccountState(qq: qq, netease: netease, loaded: true);
    } catch (_) {
      return const LumeAccountState(loaded: true);
    }
  }

  static Future<void> save(LumeAccountState state) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _prefsKey,
      jsonEncode({
        if (state.qq != null) 'qq': state.qq!.toJson(),
        if (state.netease != null) 'netease': state.netease!.toJson(),
      }),
    );
  }

  static Map<String, String> _lowerCaseLookup(Map<String, String> cookies) {
    return {
      for (final entry in cookies.entries)
        entry.key.toLowerCase(): entry.value,
    };
  }

  static String? _cookie(Map<String, String> cookies, List<String> names) {
    final lookup = _lowerCaseLookup(cookies);
    for (final name in names) {
      final value = lookup[name.toLowerCase()];
      if (value != null && value.trim().isNotEmpty) return value.trim();
    }
    return null;
  }

  /// QQ 音乐的已登录会话必须同时具备音乐 Key 与账号 UIN。
  static String? qqMusicKey(Map<String, String> cookies) {
    return _cookie(cookies, const [
      'qm_keyst',
      'qqmusic_key',
      'music_key',
    ]);
  }

  static String? qqUin(Map<String, String> cookies) {
    final raw = _cookie(cookies, const ['uin', 'p_uin', 'wxuin']);
    if (raw == null) return null;
    var value = Uri.decodeComponent(raw);
    value = value.replaceFirst(RegExp(r'^[oO]'), '');
    value = value.replaceAll(RegExp(r'[^0-9]'), '');
    value = value.replaceFirst(RegExp(r'^0+'), '');
    return value.isEmpty ? null : value;
  }

  static String? neteaseCsrf(Map<String, String> cookies) {
    return _cookie(cookies, const ['__csrf']);
  }

  static String? neteaseAccountId(Map<String, String> cookies) {
    final musicU = _cookie(cookies, const ['MUSIC_U', 'MUSIC_A']);
    if (musicU == null || musicU.isEmpty) return null;
    // 仅用于界面展示的本机指纹，不向外发送。
    var hash = 0;
    for (final unit in musicU.codeUnits) {
      hash = (hash * 31 + unit) & 0x7fffffff;
    }
    return hash.toRadixString(16).padLeft(8, '0');
  }

  static bool isUsable(
    LumeMusicProvider provider,
    Map<String, String> cookies,
  ) {
    if (provider == LumeMusicProvider.qq) {
      return qqMusicKey(cookies) != null && qqUin(cookies) != null;
    }
    return _cookie(cookies, const ['MUSIC_U', 'MUSIC_A']) != null;
  }

  /// 把 WebView 中对应平台的 Cookie 合并成单层映射。
  static Future<Map<String, String>> collectCookies(
    LumeMusicProvider provider,
  ) async {
    final manager = CookieManager.instance();
    final urls = provider == LumeMusicProvider.qq
        ? _qqCookieUrls
        : _neteaseCookieUrls;
    final result = <String, String>{};
    // 后查询的地址优先级更高，可覆盖同名 Cookie。
    for (final url in urls.reversed) {
      try {
        final cookies = await manager.getCookies(url: WebUri(url));
        for (final cookie in cookies) {
          if (cookie.value.isEmpty) continue;
          result[cookie.name] = cookie.value;
        }
      } catch (_) {
        // 单个域读取失败不影响其他域。
      }
    }
    return result;
  }

  /// 删除指定平台在应用 WebView 中的 Cookie。
  static Future<void> clearProviderCookies(LumeMusicProvider provider) async {
    final manager = CookieManager.instance();
    final urls = provider == LumeMusicProvider.qq
        ? _qqCookieUrls
        : _neteaseCookieUrls;
    for (final url in urls) {
      try {
        final cookies = await manager.getCookies(url: WebUri(url));
        for (final cookie in cookies) {
          await manager.deleteCookie(
            url: WebUri(url),
            name: cookie.name,
            path: cookie.path ?? '/',
            domain: cookie.domain,
          );
        }
        await manager.deleteCookies(
          url: WebUri(url),
          path: '/',
          domain: provider == LumeMusicProvider.qq ? '.qq.com' : '.163.com',
        );
      } catch (_) {
        // 清理失败时仍继续其他域。
      }
    }
  }

  static LumeAccountSession buildSession(
    LumeMusicProvider provider,
    Map<String, String> cookies,
  ) {
    final accountId = provider == LumeMusicProvider.qq
        ? (qqUin(cookies) ?? '')
        : (neteaseAccountId(cookies) ?? '');
    return LumeAccountSession(
      provider: provider,
      cookies: Map<String, String>.unmodifiable(cookies),
      accountId: accountId,
      savedAt: DateTime.now(),
    );
  }
}
