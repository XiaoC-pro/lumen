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

  /// 歌手全部歌（网易云 top/song，`order=hot` 热度 / `order=time` 最新）。
  Future<List<Song>> songs(
    String name, {
    LumeArtistOrder order = LumeArtistOrder.hot,
    int limit = 100,
    LumeArtistProfile? profile,
  }) async {
    final info = profile ?? await this.profile(name);
    if (info == null || !info.hasId) return const [];
    final json = await _getJson(
      Uri.parse('$_origin/api/artist/top/song?id=${info.neteaseId}'
          '&order=${order.wireName}'),
    );
    final raw = _dig(json, 'songs');
    if (raw is! List) return const [];
    final songs = <Song>[];
    for (final item in raw) {
      if (item is! Map) continue;
      final title = item['name']?.toString().trim() ?? '';
      if (title.isEmpty) continue;
      final artists = item['ar'];
      final names = <String>[];
      if (artists is List) {
        for (final entry in artists) {
          if (entry is Map) {
            final value = entry['name']?.toString().trim() ?? '';
            if (value.isNotEmpty) names.add(value);
          }
        }
      }
      final album = item['al'];
      final albumName = album is Map ? (album['name']?.toString() ?? '') : '';
      final cover = album is Map ? album['picUrl']?.toString() : null;
      final durationMs = _asInt(item['dt']);
      final hot = item['pop'];
      songs.add(
        Song(
          id: item['id']?.toString() ?? title,
          title: title,
          artist: names.isEmpty ? info.name : names.join(' / '),
          album: albumName,
          duration: durationMs > 0 ? (durationMs / 1000).round() : 0,
          coverUrl: (cover == null || cover.isEmpty) ? info.cover : cover,
          // 元数据来自网易云歌手接口，但播放要走我们自己的聚合器（自动换源），
          // 所以 source 必须是 lume 前缀；写成 'netease' 会被路由到未安装的网易云插件。
          source: 'lume:agg',
          lx: {
            'lumeRuleId': ruleId,
            'lumeTrackId': item['id']?.toString() ?? title,
            'lumeSources': hot is num ? hot.round() : 0,
            if (durationMs > 0) 'lumeDurationMs': durationMs,
          },
        ),
      );
      if (songs.length >= limit) break;
    }
    return songs;
  }

  Future<dynamic> _getJson(Uri uri) async {
    try {
      final response =
          await _client.get(uri, headers: _headers).timeout(timeout);
      if (response.statusCode != 200) return null;
      return jsonDecode(utf8.decode(response.bodyBytes));
    } catch (_) {
      return null;
    }
  }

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
