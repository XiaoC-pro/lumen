import 'dart:convert';

import 'package:dio/dio.dart';

import '../../player/domain/models/song.dart';
import '../application/lume_aggregator.dart';
import 'lume_source_repository.dart';

/// QQ 音乐兜底解析：只走「搜索拿 mid → 解析播放链接」两步，不依赖规则文件
/// 里的解析字段，也不走 LumeStreamAuditor 体检，尽可能在其它源失败或变慢时
/// 用最短链路拿到一条可播放链接。
class LumeQqRescue {
  LumeQqRescue({Dio? dio})
    : _dio =
          dio ??
          Dio(
            BaseOptions(
              connectTimeout: const Duration(seconds: 4),
              receiveTimeout: const Duration(seconds: 6),
              sendTimeout: const Duration(seconds: 4),
              headers: const {
                'User-Agent':
                    'Mozilla/5.0 (Linux; Android 13; Mobile) AppleWebKit/537.36',
                'Referer': 'https://y.qq.com/',
              },
            ),
          );

  final Dio _dio;
  final Map<String, String> _midCache = {};

  static const _smartboxUrl =
      'https://c.y.qq.com/splcloud/fcgi-bin/smartbox_new.fcg';
  static const _songInfoUrl = 'https://api.xunhuisi.store/API/QQMusic/Song.php';

  Future<LumePlayResolution?> resolve(Song song) async {
    final title = song.title.trim();
    if (title.isEmpty) return null;

    // 缓存键必须带版本签名：否则《X（Live）》命中《X》的缓存 mid，
    // 兜底解析会拿错版本。
    final cacheKey =
        '${LumeAggregator.baseTitle(title)}|'
        '${LumeAggregator.versionSignature(title)}|${song.artist.trim()}';
    final cachedMid = _midCache[cacheKey];
    if (cachedMid != null) {
      final url = await _resolveMid(cachedMid);
      if (url != null && url.isNotEmpty) {
        return _build(song, cachedMid, url);
      }
      _midCache.remove(cacheKey);
    }

    final mid = await _findMid(song);
    if (mid == null) return null;
    final url = await _resolveMid(mid);
    if (url == null || url.isEmpty) return null;
    _midCache[cacheKey] = mid;
    return _build(song, mid, url);
  }

  Future<String?> _findMid(Song song) async {
    final title = song.title.trim();
    final artist = song.artist.trim();
    final withArtist = LumeRuleRuntime.searchKeyword(title, artist);
    final titleOnly = LumeRuleRuntime.searchKeyword(title, '');
    final queries = <String>{
      withArtist,
      titleOnly,
    }.where((item) => item.isNotEmpty).toList(growable: false);

    final lists = await Future.wait(
      queries.map((query) async {
        try {
          final response = await _dio.get<dynamic>(
            _smartboxUrl,
            queryParameters: {
              'key': query,
              'format': 'json',
              'utf8': '1',
              'inCharset': 'utf8',
              'outCharset': 'utf-8',
            },
          );
          return _parseCandidates(response.data);
        } catch (_) {
          return const <_QqCandidate>[];
        }
      }),
    );

    final candidates = <_QqCandidate>[];
    final seen = <String>{};
    for (final list in lists) {
      for (final item in list) {
        if (seen.add(item.mid)) candidates.add(item);
      }
    }
    if (candidates.isEmpty) return null;

    final wantVersion = LumeAggregator.versionSignature(title);
    final wantBase = LumeAggregator.baseTitle(title);
    final wantArtists = _splitArtists(artist);

    int score(_QqCandidate candidate) {
      if (LumeAggregator.versionSignature(candidate.title) != wantVersion) {
        return -1;
      }
      final haveBase = LumeAggregator.baseTitle(candidate.title);
      if (wantBase.isEmpty || haveBase.isEmpty) return -1;
      final titleMatch =
          haveBase == wantBase ||
          haveBase.contains(wantBase) ||
          wantBase.contains(haveBase);
      if (!titleMatch) return -1;
      var value = haveBase == wantBase ? 2 : 1;
      if (wantArtists.isNotEmpty) {
        final artistScore = LumeAggregator.artistMatchScore(
          wantArtists,
          _splitArtists(candidate.singer),
        );
        if (artistScore <= 0) return -1;
        value += artistScore;
      }
      return value;
    }

    final scored = <({_QqCandidate candidate, int score})>[];
    for (final candidate in candidates) {
      final value = score(candidate);
      if (value >= 0) scored.add((candidate: candidate, score: value));
    }
    if (scored.isEmpty) return null;
    scored.sort((a, b) => b.score.compareTo(a.score));
    return scored.first.candidate.mid;
  }

  List<_QqCandidate> _parseCandidates(dynamic data) {
    dynamic decoded = data;
    if (decoded is String) {
      try {
        decoded = jsonDecode(decoded);
      } catch (_) {
        return const <_QqCandidate>[];
      }
    }
    if (decoded is! Map) return const <_QqCandidate>[];
    final dataMap = decoded['data'];
    if (dataMap is! Map) return const <_QqCandidate>[];
    final songMap = dataMap['song'];
    if (songMap is! Map) return const <_QqCandidate>[];
    final rawList = songMap['itemlist'];
    if (rawList is! List) return const <_QqCandidate>[];

    final out = <_QqCandidate>[];
    for (final raw in rawList) {
      if (raw is! Map) continue;
      final mid = raw['mid']?.toString().trim() ?? '';
      final name = raw['name']?.toString().trim() ?? '';
      if (mid.isEmpty || name.isEmpty) continue;
      out.add(
        _QqCandidate(mid: mid, title: name, singer: _singerText(raw['singer'])),
      );
    }
    return out;
  }

  Future<String?> _resolveMid(String mid) async {
    try {
      final response = await _dio.get<dynamic>(
        _songInfoUrl,
        queryParameters: {'mid': mid, 'type': 'json'},
      );
      dynamic data = response.data;
      if (data is String) {
        try {
          data = jsonDecode(data);
        } catch (_) {
          return null;
        }
      }
      if (data is! Map) return null;
      final code = int.tryParse(data['code']?.toString() ?? '');
      if (code != null && code != 200) return null;
      final rawUrl = data['music_url']?.toString().trim() ?? '';
      if (rawUrl.startsWith('http://') || rawUrl.startsWith('https://')) {
        return rawUrl;
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  LumePlayResolution _build(Song song, String mid, String url) {
    return LumePlayResolution(
      url: url,
      ruleId: 'qq',
      trackId: mid,
      title: song.title,
      artist: song.artist,
      album: song.album,
      duration: song.duration,
      detail: '',
      vars: {'id': mid, 'title': song.title},
      partial: false,
    );
  }

  static String _singerText(dynamic raw) {
    if (raw is String) return raw;
    if (raw is List) {
      return raw
          .map((item) {
            if (item is Map) {
              return (item['name'] ?? item['title'] ?? '').toString();
            }
            return item.toString();
          })
          .where((item) => item.trim().isNotEmpty)
          .join(' / ');
    }
    if (raw is Map) {
      return (raw['name'] ?? raw['title'] ?? '').toString();
    }
    return '';
  }

  static List<String> _splitArtists(String raw) {
    return raw
        .split(
          RegExp(
            r'\s*(?:/|、|,|，|;|；|&|×|\+|\|)\s*|\s+(?:feat\.?|ft\.?|with|vs\.?)\s+',
            caseSensitive: false,
          ),
        )
        .map((item) => item.trim())
        .where((item) => item.isNotEmpty)
        .toList(growable: false);
  }
}

class _QqCandidate {
  const _QqCandidate({
    required this.mid,
    required this.title,
    required this.singer,
  });

  final String mid;
  final String title;
  final String singer;
}
