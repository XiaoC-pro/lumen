import 'dart:convert';
import 'dart:math';

import 'package:dio/dio.dart';
import 'package:encrypt/encrypt.dart' as enc;

import 'lume_account_store.dart';

class LumeDailyApiException implements Exception {
  const LumeDailyApiException(
    this.message, {
    this.authExpired = false,
  });

  final String message;
  final bool authExpired;

  @override
  String toString() => message;
}

/// 平台返回的一首每日推荐，合并前保持轻量结构。
class LumeDailyTrack {
  const LumeDailyTrack({
    required this.provider,
    required this.platformId,
    required this.title,
    required this.artists,
    required this.album,
    required this.duration,
    this.coverUrl,
    this.isrc,
  });

  final LumeMusicProvider provider;
  final String platformId;
  final String title;
  final List<String> artists;
  final String album;

  /// 秒。
  final int duration;
  final String? coverUrl;
  final String? isrc;

  String get artist => artists.join(' / ');
}

/// QQ 音乐网页版 / 网易云音乐网页版每日推荐的直接请求实现。
///
/// 登录 Cookie 由 [LumeAccountStore] 从 WebView 中读取，之后只在本机发请求。
class LumeDailyApi {
  LumeDailyApi({Dio? dio}) : _dio = dio ?? Dio();

  final Dio _dio;

  static const _desktopUa =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36';

  Future<List<LumeDailyTrack>> fetch(
    LumeMusicProvider provider,
    Map<String, String> cookies,
  ) {
    if (provider == LumeMusicProvider.qq) {
      return _fetchQqDaily(cookies);
    }
    return _fetchNeteaseDaily(cookies);
  }

  // ---------------------------------------------------------------------------
  // QQ 音乐
  // ---------------------------------------------------------------------------

  Future<List<LumeDailyTrack>> _fetchQqDaily(
    Map<String, String> cookies,
  ) async {
    final uin = LumeAccountStore.qqUin(cookies);
    final musicKey = LumeAccountStore.qqMusicKey(cookies);
    if (uin == null || musicKey == null) {
      throw const LumeDailyApiException(
        'QQ 音乐登录状态已失效，请重新登录',
        authExpired: true,
      );
    }

    final comm = <String, dynamic>{
      'ct': 24,
      'cv': 0,
      'uin': uin,
      'format': 'json',
      'inCharset': 'utf-8',
      'outCharset': 'utf-8',
      'notice': 0,
      'platform': 'yqq.json',
      'needNewCode': 0,
      'authst': musicKey,
    };

    final feedResponse = await _postMusicu(
      cookies,
      {
        'comm': comm,
        'req_0': {
          'module': 'music.recommend.RecommendFeed',
          'method': 'get_recommend_feed',
          'param': {
            'direction': 0,
            'page': 1,
            'v_cache': <dynamic>[],
            'v_uniq': <dynamic>[],
            's_num': 0,
          },
        },
      },
    );

    final feedReq = _asMap(feedResponse['req_0']);
    final feedCode = _asInt(feedReq?['code'] ?? feedResponse['code']);
    if (_isQqAuthError(feedCode)) {
      throw const LumeDailyApiException(
        'QQ 音乐登录状态已失效，请重新登录',
        authExpired: true,
      );
    }
    if (feedReq == null || feedReq['data'] == null) {
      throw const LumeDailyApiException('QQ 音乐每日推荐接口返回异常');
    }

    final feedData = feedReq['data'];
    final cards = <Map<dynamic, dynamic>>[];
    for (final node in _walkMaps(feedData)) {
      if (_asInt(node['subtype']) == 510) {
        cards.add(node);
        // 少数版本会直接在每日卡片中携带歌曲列表。
        final direct = node['songlist'];
        if (direct is List && direct.isNotEmpty) {
          final parsed = _parseQqSongList(direct);
          if (parsed.isNotEmpty) return parsed;
        }
      }
    }

    final candidates = <int>{};
    for (final card in cards) {
      _collectDissIds(card, candidates);
    }
    // 兼容卡片字段被包在更深层结构里的情况：在 subtype 510 卡片附近找数字 id。
    if (candidates.isEmpty) {
      for (final card in cards) {
        _collectAllLargeNumbers(card, candidates);
      }
    }
    if (candidates.isEmpty) {
      throw const LumeDailyApiException(
        'QQ 音乐今日推荐尚未生成，或接口结构发生变化',
      );
    }

    // 每日推荐卡片里的第一个大数字通常就是动态歌单 id。逐个验证，避免把封面 id 等误当歌单。
    for (final id in candidates.take(12)) {
      final response = await _postMusicu(
        cookies,
        {
          'comm': comm,
          'req_0': {
            'module': 'music.srfDissInfo.DissInfo',
            'method': 'CgiGetDiss',
            'param': {
              'disstid': id,
              'dirid': 0,
              'tag': true,
              'song_begin': 0,
              'song_num': 100,
              'userinfo': false,
              'orderlist': true,
              'onlysonglist': false,
            },
          },
        },
      );
      final req = _asMap(response['req_0']);
      final code = _asInt(req?['code'] ?? response['code']);
      if (_isQqAuthError(code)) {
        throw const LumeDailyApiException(
          'QQ 音乐登录状态已失效，请重新登录',
          authExpired: true,
        );
      }
      final data = _asMap(req?['data']);
      final list = data?['songlist'];
      if (list is List && list.isNotEmpty) {
        final parsed = _parseQqSongList(list);
        if (parsed.isNotEmpty) return parsed;
      }
    }

    throw const LumeDailyApiException('没有读取到 QQ 音乐今日推荐歌曲');
  }

  bool _isQqAuthError(int? code) {
    if (code == null) return false;
    // QQ 音乐在登录失效时常见的业务码。
    return code == 1000 ||
        code == 1001 ||
        code == 1040 ||
        code == 2002 ||
        code == -1000;
  }

  Future<Map<String, dynamic>> _postMusicu(
    Map<String, String> cookies,
    Map<String, dynamic> body,
  ) async {
    try {
      final response = await _dio.post<dynamic>(
        'https://u.y.qq.com/cgi-bin/musicu.fcg',
        data: jsonEncode(body),
        options: Options(
          contentType: Headers.jsonContentType,
          responseType: ResponseType.json,
          sendTimeout: const Duration(seconds: 15),
          receiveTimeout: const Duration(seconds: 20),
          headers: {
            'Cookie': _cookieHeader(cookies),
            'User-Agent': _desktopUa,
            'Referer': 'https://y.qq.com/',
            'Origin': 'https://y.qq.com',
            'Accept': 'application/json, text/plain, */*',
          },
        ),
      );
      var data = response.data;
      if (data is String) data = jsonDecode(data);
      if (data is Map) return Map<String, dynamic>.from(data);
      throw const LumeDailyApiException('QQ 音乐接口返回了无法解析的数据');
    } on DioException catch (error) {
      throw LumeDailyApiException(
        'QQ 音乐网络请求失败：${_friendlyDioError(error)}',
      );
    } on FormatException {
      throw const LumeDailyApiException('QQ 音乐接口返回了无法解析的数据');
    }
  }

  List<LumeDailyTrack> _parseQqSongList(List<dynamic> list) {
    final result = <LumeDailyTrack>[];
    final seen = <String>{};
    for (final raw in list) {
      final track = _parseQqTrack(raw);
      if (track == null) continue;
      if (seen.add(track.platformId)) result.add(track);
    }
    return result;
  }

  LumeDailyTrack? _parseQqTrack(dynamic raw) {
    final rawMap = _asMap(raw);
    if (rawMap == null) return null;
    var map = rawMap;
    // 新版本有时返回 { songInfo: {...} } / { track: {...} }。
    for (final wrapper in const [
      'track',
      'songInfo',
      'songinfo',
      'song',
      'musicData',
    ]) {
      final nested = _asMap(map[wrapper]);
      if (nested != null &&
          (nested['name'] != null ||
              nested['title'] != null ||
              nested['songname'] != null)) {
        map = nested;
        break;
      }
    }

    final title = _firstString([
      map['name'],
      map['title'],
      map['songname'],
      map['songName'],
    ]);
    if (title.isEmpty) return null;

    final mid = _firstString([
      map['mid'],
      map['songmid'],
      map['songMid'],
    ]);
    final numericId = _firstString([
      map['id'],
      map['songid'],
      map['songId'],
    ]);
    final platformId = mid.isNotEmpty ? mid : numericId;
    if (platformId.isEmpty) return null;

    final artists = <String>[];
    final singer = map['singer'] ?? map['singers'] ?? map['artist'];
    if (singer is List) {
      for (final item in singer) {
        final singerMap = _asMap(item);
        final name = _firstString([
          singerMap?['name'],
          singerMap?['title'],
          item,
        ]);
        if (name.isNotEmpty) artists.add(name);
      }
    }
    if (artists.isEmpty) {
      final name = _firstString([
        map['singerName'],
        map['singername'],
        map['artist'],
        map['singer'],
      ]);
      if (name.isNotEmpty) artists.add(name);
    }
    if (artists.isEmpty) {
      artists.add('未知歌手');
    }

    final albumMap = _asMap(map['album']);
    final album = _firstString([
      albumMap?['name'],
      albumMap?['title'],
      map['albumname'],
      map['albumName'],
    ]);
    final albumMid = _firstString([
      albumMap?['mid'],
      map['albummid'],
      map['albumMid'],
    ]);
    var cover = _firstString([
      albumMap?['picUrl'],
      albumMap?['cover'],
      map['cover'],
      map['picUrl'],
    ]);
    if (cover.isEmpty && albumMid.isNotEmpty) {
      cover = 'https://y.gtimg.cn/music/photo_new/T002R300x300M000$albumMid.jpg';
    }

    var duration = _asInt(
          map['interval'] ??
              map['duration'] ??
              map['songInterval'] ??
              map['intervalSeconds'],
        ) ??
        0;
    if (duration > 10000) duration = duration ~/ 1000;

    final isrc = _firstString([
      map['isrc'],
      map['ISRC'],
      map['SongIsrc'],
    ]);

    return LumeDailyTrack(
      provider: LumeMusicProvider.qq,
      platformId: platformId,
      title: title,
      artists: artists,
      album: album,
      duration: duration,
      coverUrl: cover.isEmpty ? null : cover,
      isrc: isrc.isEmpty ? null : isrc,
    );
  }

  void _collectDissIds(dynamic node, Set<int> ids) {
    if (node is Map) {
      for (final entry in node.entries) {
        final key = entry.key.toString().toLowerCase();
        final value = entry.value;
        final looksLikeId = key == 'id' ||
            key == 'tid' ||
            key == 'disstid' ||
            key == 'dissid' ||
            key == 'content_id' ||
            key == 'contentid' ||
            key == 'resid' ||
            key == 'res_id' ||
            key == 'resource_id';
        if (looksLikeId) {
          final number = _asInt(value);
          if (number != null && number > 1000) ids.add(number);
        }
        if (value is Map || value is List) {
          _collectDissIds(value, ids);
        }
      }
    } else if (node is List) {
      for (final item in node) {
        _collectDissIds(item, ids);
      }
    }
  }

  void _collectAllLargeNumbers(dynamic node, Set<int> ids) {
    if (node is Map) {
      for (final value in node.values) {
        final number = _asInt(value);
        if (number != null && number > 1000 && number < 1000000000000) {
          ids.add(number);
        }
        if (value is Map || value is List) {
          _collectAllLargeNumbers(value, ids);
        }
      }
    } else if (node is List) {
      for (final item in node) {
        _collectAllLargeNumbers(item, ids);
      }
    }
  }

  // ---------------------------------------------------------------------------
  // 网易云音乐
  // ---------------------------------------------------------------------------

  Future<List<LumeDailyTrack>> _fetchNeteaseDaily(
    Map<String, String> cookies,
  ) async {
    final csrf = LumeAccountStore.neteaseCsrf(cookies) ?? '';
    final payload = <String, dynamic>{
      'afresh': false,
      'csrf_token': csrf,
    };
    final encrypted = _weapi(payload);

    try {
      final response = await _dio.post<dynamic>(
        'https://music.163.com/weapi/v3/discovery/recommend/songs'
        '?csrf_token=${Uri.encodeQueryComponent(csrf)}',
        data: {
          'params': encrypted.$1,
          'encSecKey': encrypted.$2,
        },
        options: Options(
          contentType: Headers.formUrlEncodedContentType,
          responseType: ResponseType.json,
          sendTimeout: const Duration(seconds: 15),
          receiveTimeout: const Duration(seconds: 20),
          headers: {
            'Cookie': _cookieHeader(cookies),
            'User-Agent': _desktopUa,
            'Referer': 'https://music.163.com/',
            'Origin': 'https://music.163.com',
            'Accept': 'application/json, text/plain, */*',
          },
        ),
      );
      var decoded = response.data;
      if (decoded is String) decoded = jsonDecode(decoded);
      final data = _asMap(decoded);
      if (data == null) {
        throw const LumeDailyApiException('网易云音乐接口返回了无法解析的数据');
      }
      final code = _asInt(data['code']);
      if (code == 301 || code == 302 || code == -462) {
        throw const LumeDailyApiException(
          '网易云音乐登录状态已失效，请重新登录',
          authExpired: true,
        );
      }
      if (code != 200) {
        throw LumeDailyApiException(
          '网易云音乐每日推荐接口返回异常（code: $code）',
        );
      }
      final body = _asMap(data['data']) ?? data;
      final rawList =
          body['dailySongs'] ?? body['recommend'] ?? body['songs'];
      if (rawList is! List) {
        throw const LumeDailyApiException('没有读取到网易云音乐今日推荐歌曲');
      }
      final tracks = <LumeDailyTrack>[];
      final seen = <String>{};
      for (final raw in rawList) {
        final track = _parseNeteaseTrack(raw);
        if (track == null) continue;
        if (seen.add(track.platformId)) tracks.add(track);
      }
      return tracks;
    } on DioException catch (error) {
      throw LumeDailyApiException(
        '网易云音乐网络请求失败：${_friendlyDioError(error)}',
      );
    } on FormatException {
      throw const LumeDailyApiException('网易云音乐接口返回了无法解析的数据');
    }
  }

  LumeDailyTrack? _parseNeteaseTrack(dynamic raw) {
    final map = _asMap(raw);
    if (map == null) return null;
    final id = _firstString([map['id'], map['songId']]);
    final title = _firstString([map['name'], map['songName']]);
    if (id.isEmpty || title.isEmpty) return null;

    final artists = <String>[];
    final rawArtists = map['ar'] ?? map['artists'] ?? map['artist'];
    if (rawArtists is List) {
      for (final item in rawArtists) {
        final artistMap = _asMap(item);
        final name = _firstString([artistMap?['name'], item]);
        if (name.isNotEmpty) artists.add(name);
      }
    }
    if (artists.isEmpty) artists.add('未知歌手');

    final albumMap = _asMap(map['al']) ?? _asMap(map['album']);
    final album = _firstString([albumMap?['name'], map['albumName']]);
    var cover = _firstString([
      albumMap?['picUrl'],
      albumMap?['blurPicUrl'],
      map['cover'],
    ]);
    if (cover.isNotEmpty && !cover.contains('param=')) {
      cover = '$cover?param=300y300';
    }

    var duration = _asInt(map['dt'] ?? map['duration']) ?? 0;
    if (duration > 10000) duration = duration ~/ 1000;
    final isrc = _firstString([map['isrc'], map['ISRC']]);

    return LumeDailyTrack(
      provider: LumeMusicProvider.netease,
      platformId: id,
      title: title,
      artists: artists,
      album: album,
      duration: duration,
      coverUrl: cover.isEmpty ? null : cover,
      isrc: isrc.isEmpty ? null : isrc,
    );
  }

  static const _weapiModulus =
      '00e0b509f6259df8642dbc35662901477df22677ec152b5ff68ace615bb7b72515'
      '2b3ab17a876aea8a5aa76d2e417629ec4ee341f56135fccf695280104e0312ecbd'
      'a92557c93870114af6c9d05c4f7f0c3685b7a46bee255932575cce10b424d813'
      'cfe4875d3e82047b97ddef52741d546b8e289dc6935b3ece0462db0a22b8e7';

  static const _weapiExponent = '010001';
  static const _weapiIv = '0102030405060708';
  static const _weapiFirstKey = '0CoJUm6Qyw8W8jud';

  /// 返回 (params, encSecKey)。算法与网易云网页版 weapi 保持一致。
  (String, String) _weapi(Map<String, dynamic> payload) {
    final text = jsonEncode(payload);
    final secretKey = _randomString(16);
    final firstPass = _aesEncrypt(text, _weapiFirstKey);
    final params = _aesEncrypt(firstPass, secretKey);
    return (params, _rsaEncrypt(secretKey));
  }

  String _aesEncrypt(String text, String key) {
    final encrypter = enc.Encrypter(
      enc.AES(
        enc.Key.fromUtf8(key),
        mode: enc.AESMode.cbc,
        padding: 'PKCS7',
      ),
    );
    final encrypted = encrypter.encrypt(text, iv: enc.IV.fromUtf8(_weapiIv));
    return encrypted.base64;
  }

  String _rsaEncrypt(String text) {
    final reversed = text.split('').reversed.join();
    final message = BigInt.parse(
      _bytesToHex(utf8.encode(reversed)),
      radix: 16,
    );
    final exponent = BigInt.parse(_weapiExponent, radix: 16);
    final modulus = BigInt.parse(_weapiModulus, radix: 16);
    return message.modPow(exponent, modulus).toRadixString(16).padLeft(256, '0');
  }

  String _bytesToHex(List<int> bytes) {
    final buffer = StringBuffer();
    for (final byte in bytes) {
      buffer.write(byte.toRadixString(16).padLeft(2, '0'));
    }
    return buffer.toString();
  }

  String _randomString(int length) {
    const chars =
        'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789';
    final random = Random.secure();
    return List.generate(
      length,
      (_) => chars[random.nextInt(chars.length)],
    ).join();
  }

  // ---------------------------------------------------------------------------
  // 通用
  // ---------------------------------------------------------------------------

  String _cookieHeader(Map<String, String> cookies) {
    return cookies.entries
        .map((entry) => '${entry.key}=${entry.value}')
        .join('; ');
  }

  String _friendlyDioError(DioException error) {
    switch (error.type) {
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.sendTimeout:
      case DioExceptionType.receiveTimeout:
      case DioExceptionType.transformTimeout:
        return '请求超时';
      case DioExceptionType.connectionError:
        return '网络连接失败';
      case DioExceptionType.badResponse:
        return '服务器返回 ${error.response?.statusCode ?? '错误'}';
      case DioExceptionType.cancel:
        return '请求已取消';
      case DioExceptionType.badCertificate:
        return '证书校验失败';
      case DioExceptionType.unknown:
        return '网络异常';
    }
  }

  static Map<String, dynamic>? _asMap(dynamic value) {
    if (value is Map<String, dynamic>) return value;
    if (value is Map) {
      return value.map((key, item) => MapEntry(key.toString(), item));
    }
    return null;
  }

  static int? _asInt(dynamic value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    if (value is String) return int.tryParse(value);
    return null;
  }

  static String _firstString(List<dynamic> values) {
    for (final value in values) {
      if (value == null || value is Map || value is List) continue;
      final text = value.toString().trim();
      if (text.isNotEmpty) return text;
    }
    return '';
  }

  static Iterable<dynamic> _walkMaps(dynamic node) sync* {
    if (node is Map) {
      yield node;
      for (final value in node.values) {
        yield* _walkMaps(value);
      }
    } else if (node is List) {
      for (final item in node) {
        yield* _walkMaps(item);
      }
    }
  }
}
