import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:mintmusic/features/player/domain/models/song.dart';

/// 歌手页的元数据来源：直接镜像网易云网页版的歌手接口。
///
/// 只负责「这个歌手有哪些歌、热度多少、发行先后」，
/// 真正播放时交给聚合器按歌名 + 歌手去我们自己的源（酷狗/酷我/QQ…）找直链，
/// 网易云搜不到这个歌手时调用方会退回多源聚合搜索。
enum LumeArtistOrder {
  /// 网易云「热门」排序（接口默认）。
  hot,

  /// 网易云「最新」排序。
  time;

  String get wireName => name;
}

class LumeArtistProfile {
  const LumeArtistProfile({
    required this.name,
    this.neteaseId,
    this.cover,
    this.albumCount = 0,
    this.songCount = 0,
  });

  final String name;
  final String? neteaseId;
  final String? cover;
  final int albumCount;
  final int songCount;

  bool get hasId => (neteaseId ?? '').isNotEmpty;
}

/// 网易云歌手接口的极简客户端（无需 key，网页版公开接口）。
class LumeArtistCatalog {
  LumeArtistCatalog({
    http.Client? client,
    this.timeout = const Duration(seconds: 10),
  }) : _client = client ?? http.Client();

  final http.Client _client;
  final Duration timeout;

  static const String _origin = 'https://music.163.com';
  static const Map<String, String> _headers = {
    'User-Agent':
        'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
            '(KHTML, like Gecko) Chrome/124.0 Safari/537.36',
    'Referer': 'https://music.163.com/',
  };

  /// 规则里给榜单/歌手曲目打的标记：告诉聚合器「这条是网易云元数据」。
  static const String ruleId = 'netease-discover';

  static const int _pageSize = 100;
  static const int _maxPages = 10;

  final Map<String, String?> _coverCache = <String, String?>{};
  final Map<String, Future<String?>> _coverInFlight =
      <String, Future<String?>>{};

  Future<LumeArtistProfile?> profile(String name) async {
    final artist = name.trim();
    if (artist.isEmpty) return null;
    final json = await _getJson(
      Uri.parse('$_origin/api/search/get?s=${Uri.encodeQueryComponent(artist)}'
          '&type=100&limit=1'),
    );
    final artists = _dig(json, 'result.artists');
    if (artists is! List || artists.isEmpty) return null;
    final first = artists.first;
    if (first is! Map) return null;
    return LumeArtistProfile(
      name: first['name']?.toString() ?? artist,
      neteaseId: first['id']?.toString(),
      cover: first['picUrl']?.toString(),
      albumCount: _asInt(first['albumSize']),
      songCount: _asInt(first['musicSize']),
    );
  }

  /// 按歌名 + 歌手补专辑封面（只用作展示元数据，不参与播放）。
  Future<String?> coverFor(String title, {String artist = ''}) async {
    final cleanTitle = title.trim();
    if (cleanTitle.isEmpty) return null;
    final cleanArtist = artist.trim();
    final key =
        '${_norm(cleanTitle)}|${_norm(cleanArtist)}';
    if (_coverCache.containsKey(key)) return _coverCache[key];
    final pending = _coverInFlight[key];
    if (pending != null) return pending;
    final future = _fetchCover(cleanTitle, cleanArtist);
    _coverInFlight[key] = future;
    try {
      final result = await future;
      _coverCache[key] = result;
      return result;
    } catch (_) {
      _coverCache[key] = null;
      return null;
    } finally {
      _coverInFlight.remove(key);
    }
  }

  Future<String?> _fetchCover(String title, String artist) async {
    final query = artist.isEmpty ? title : '$title $artist';
    final json = await _getJson(
      Uri.parse(
        '$_origin/api/cloudsearch/pc?s=${Uri.encodeQueryComponent(query)}'
        '&type=1&limit=5',
      ),
      requestTimeout: const Duration(seconds: 4),
    );
    final songs = _dig(json, 'result.songs');
    if (songs is! List || songs.isEmpty) return null;
    final wantedTitle = _norm(title);
    final firstArtist = artist.split(RegExp(r'[/、,&;,]')).first.trim();
    final wantedArtist = _norm(firstArtist);
    Map? best;
    var bestScore = -1;
    for (final raw in songs) {
      if (raw is! Map) continue;
      final name = _norm(raw['name']?.toString() ?? '');
      var score = 0;
      if (name == wantedTitle) {
        score += 4;
      } else if (name.isNotEmpty &&
          wantedTitle.isNotEmpty &&
          (name.contains(wantedTitle) || wantedTitle.contains(name))) {
        score += 1;
      }
      if (wantedArtist.isNotEmpty) {
        final names = <String>[];
        final artists = raw['ar'] ?? raw['artists'];
        if (artists is List) {
          for (final entry in artists) {
            if (entry is Map && entry['name'] != null) {
              names.add(entry['name'].toString());
            }
          }
        }
        final joined = _norm(names.join(' '));
        if (joined.contains(wantedArtist)) score += 2;
      }
      if (score > bestScore) {
        bestScore = score;
        best = raw;
      }
    }
    if (best == null) return null;
    final album = best['al'] ?? best['album'];
    final pic = album is Map ? (album['picUrl']?.toString() ?? '') : '';
    if (pic.isEmpty) return null;
    return pic.startsWith('http://')
        ? pic.replaceFirst('http://', 'https://')
        : pic;
  }

  /// 歌手全部歌（网易云 v1 artist/songs，`order=hot` 热度 / `order=time` 最新）。
  ///
  /// 旧的 `/api/artist/top/song` 只回 50 首，冷门歌（比如陶喆的 Melody
  /// 在「最新」排序下）会漏掉；这里改成分页把歌手的曲库全部取回来。
  Future<List<Song>> songs(
    String name, {
    LumeArtistOrder order = LumeArtistOrder.hot,
    int limit = 1000,
    LumeArtistProfile? profile,
  }) async {
    final info = profile ?? await this.profile(name);
    if (info == null || !info.hasId) return const [];
    final artistId = info.neteaseId!;
    final capped = limit <= 0 ? _pageSize * _maxPages : limit;
    final maxCount =
        capped > _pageSize * _maxPages ? _pageSize * _maxPages : capped;
    final firstJson = await _getJson(
      Uri.parse('$_origin/api/v1/artist/songs?id=$artistId'
          '&offset=0&limit=$_pageSize&order=${order.wireName}'),
    );
    final firstSongs = firstJson is Map ? firstJson['songs'] : null;
    if (firstSongs is! List || firstSongs.isEmpty) return const [];
    final total = firstJson is Map ? _asInt(firstJson['total']) : 0;
    final target = total > 0 && total < maxCount ? total : maxCount;
    final pages = <List<dynamic>>[firstSongs];
    final pageCount = (target + _pageSize - 1) ~/ _pageSize;
    if (pageCount > 1) {
      final offsets = <int>[
        for (var i = 1; i < pageCount && i < _maxPages; i++) i * _pageSize,
      ];
      final rest = await Future.wait(offsets.map((offset) async {
        final json = await _getJson(
          Uri.parse('$_origin/api/v1/artist/songs?id=$artistId'
              '&offset=$offset&limit=$_pageSize&order=${order.wireName}'),
        );
        final list = json is Map ? json['songs'] : null;
        return list is List ? list : const <dynamic>[];
      }));
      pages.addAll(rest);
    }
    final songs = <Song>[];
    final seen = <String>{};
    for (final page in pages) {
      for (final item in page) {
        if (item is! Map) continue;
        final title = item['name']?.toString().trim() ?? '';
        if (title.isEmpty) continue;
        final rawArtists = item['artists'] ?? item['ar'];
        final names = <String>[];
        if (rawArtists is List) {
          for (final entry in rawArtists) {
            if (entry is Map) {
              final value = entry['name']?.toString().trim() ?? '';
              if (value.isNotEmpty) names.add(value);
            }
          }
        }
        final album = item['album'] ?? item['al'];
        final albumName = album is Map ? (album['name']?.toString() ?? '') : '';
        final cover = album is Map ? (album['picUrl']?.toString() ?? '') : '';
        final publishTime =
            album is Map ? _asInt(album['publishTime']) : 0;
        final year = publishTime > 0
            ? DateTime.fromMillisecondsSinceEpoch(publishTime).year
            : null;
        final durationMs = _asInt(item['duration'] ?? item['dt']);
        final hot = item['popularity'] ?? item['pop'];
        final artistText = names.isEmpty ? info.name : names.join(' / ');
        final dedupeKey =
            '${title.toLowerCase().replaceAll(RegExp(r'\s+'), '')}'
            '|${artistText.toLowerCase()}';
        if (!seen.add(dedupeKey)) continue;
        final id = item['id']?.toString() ?? title;
        songs.add(
          Song(
            id: id,
            title: title,
            artist: artistText,
            album: albumName,
            duration: durationMs > 0 ? (durationMs / 1000).round() : 0,
            coverUrl: cover.isEmpty ? info.cover : cover,
            year: year,
            // 元数据来自网易云歌手接口，但播放要走我们自己的聚合器（自动换源），
            // 所以 source 必须是 lume 前缀；写成 'netease' 会被路由到未安装的网易云插件。
            source: 'lume:agg',
            lx: {
              'lumeRuleId': ruleId,
              'lumeTrackId': id,
              'lumeSources': hot is num ? hot.round() : 0,
              if (durationMs > 0) 'lumeDurationMs': durationMs,
            },
          ),
        );
        if (songs.length >= target) break;
      }
      if (songs.length >= target) break;
    }
    return songs;
  }

  Future<dynamic> _getJson(Uri uri, {Duration? requestTimeout}) async {
    try {
      final response = await _client
          .get(uri, headers: _headers)
          .timeout(requestTimeout ?? timeout);
      if (response.statusCode != 200) return null;
      return jsonDecode(utf8.decode(response.bodyBytes));
    } catch (_) {
      return null;
    }
  }

  static String _norm(String raw) => raw
      .toLowerCase()
      .replaceAll(RegExp(r'\s+'), '')
      .replaceAll(RegExp(r'[()（）\[\]【】·.,，。!！?？"\-_/]'), '');

  static dynamic _dig(dynamic source, String path) {
    dynamic current = source;
    for (final segment in path.split('.')) {
      if (current is Map) {
        current = current[segment];
      } else {
        return null;
      }
    }
    return current;
  }

  static int _asInt(Object? value) {
    if (value is int) return value;
    if (value is num) return value.round();
    return int.tryParse(value?.toString() ?? '') ?? 0;
  }
}
