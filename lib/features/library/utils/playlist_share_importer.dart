import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

/// 分享链接歌单导入失败的统一异常（消息可直接展示给用户）。
class PlaylistShareImportException implements Exception {
  PlaylistShareImportException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 解析出的歌单分享链接信息。
class SharedPlaylistLink {
  const SharedPlaylistLink({
    required this.platform,
    required this.playlistId,
  });

  final SharedPlaylistPlatform platform;
  final String playlistId;
}

enum SharedPlaylistPlatform {
  netease('网易云音乐'),
  qq('QQ 音乐');

  const SharedPlaylistPlatform(this.label);

  final String label;
}

/// 歌单里的一首歌（已统一成 Lume 歌单导入所需的字段）。
class SharedPlaylistSong {
  const SharedPlaylistSong({
    required this.id,
    required this.title,
    required this.artist,
    required this.album,
    required this.durationSeconds,
    required this.coverUrl,
  });

  final String id;
  final String title;
  final String artist;
  final String album;
  final int durationSeconds;
  final String coverUrl;
}

/// 从一个 QQ 音乐 / 网易云音乐分享链接解析出的完整歌单。
class SharedPlaylist {
  const SharedPlaylist({
    required this.platform,
    required this.playlistId,
    required this.name,
    required this.description,
    required this.coverUrl,
    required this.songs,
  });

  final SharedPlaylistPlatform platform;
  final String playlistId;
  final String name;
  final String description;
  final String coverUrl;
  final List<SharedPlaylistSong> songs;

  /// 转换成 [PlaylistRepository.createPlaylistWithSongs] 接受的数据格式。
  ///
  /// source 使用 `lume:agg`，播放时由 Lume 聚合器按歌名/歌手/时长在
  /// 各个内置源之间自动搜索并择速换源，不依赖原平台是否可用。
  List<Map<String, dynamic>> toSongMaps() {
    final platformKey = platform.name;
    return [
      for (var i = 0; i < songs.length; i++)
        {
          'id': 'share_${platformKey}_${songs[i].id}',
          'title': songs[i].title,
          'artist': songs[i].artist,
          'album': songs[i].album,
          'duration': songs[i].durationSeconds,
          'coverUrl': songs[i].coverUrl.isNotEmpty
              ? songs[i].coverUrl
              : coverUrl,
          'source': 'lume:agg',
          'sourceUrl': '',
          'lrc': '',
        },
    ];
  }
}

/// QQ 音乐 / 网易云音乐歌单分享链接导入。
///
/// 支持形如：
/// - https://music.163.com/playlist?id=24381616
/// - https://music.163.com/#/playlist?id=24381616
/// - https://y.music.163.com/m/playlist?id=24381616
/// - https://y.qq.com/n/ryqq/playlist/7927599544
/// - https://y.qq.com/n2/m/share/details/taoge.html?id=7927599544
/// - https://163cn.tv/... / https://c6.y.qq.com/base/fcgi-bin/u?__=... 短链
class PlaylistShareImporter {
  PlaylistShareImporter._();

  static const Duration _timeout = Duration(seconds: 20);

  static const Map<String, String> _commonHeaders = {
    'User-Agent':
        'Mozilla/5.0 (Linux; Android 13; Pixel 7) AppleWebKit/537.36 '
            '(KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36',
    'Accept': 'application/json, text/plain, */*',
    'Accept-Language': 'zh-CN,zh;q=0.9',
  };

  /// 解析用户粘贴的分享文本/链接（不含网络请求）。
  ///
  /// 抛 [PlaylistShareImportException] 说明链接不属于支持的音乐平台或缺少歌单 id。
  static SharedPlaylistLink parseShareLink(String input) {
    final rawUrl = _extractFirstUrl(input);
    if (rawUrl == null) {
      throw PlaylistShareImportException(
        '请输入 QQ 音乐或网易云音乐的歌单分享链接',
      );
    }
    final uri = Uri.tryParse(rawUrl);
    if (uri == null) {
      throw PlaylistShareImportException('链接格式不正确');
    }
    final parsed = _parseUri(uri);
    if (parsed == null) {
      throw PlaylistShareImportException(
        '暂只支持 QQ 音乐和网易云音乐的歌单分享链接',
      );
    }
    return parsed;
  }

  /// 拉取链接对应的歌单。可选传入 [client] 便于测试。
  static Future<SharedPlaylist> importFromShareText(
    String input, {
    http.Client? client,
  }) async {
    final ownsClient = client == null;
    final httpClient = client ?? http.Client();
    try {
      final rawUrl = _extractFirstUrl(input);
      if (rawUrl == null) {
        throw PlaylistShareImportException(
          '请输入 QQ 音乐或网易云音乐的歌单分享链接',
        );
      }
      var uri = Uri.tryParse(rawUrl);
      if (uri == null) {
        throw PlaylistShareImportException('链接格式不正确');
      }

      var parsed = _parseUri(uri);
      if (parsed == null) {
        // 短链 / 跳转链接需要先跟随重定向再判断平台与歌单 id。
        uri = await _followRedirects(httpClient, uri);
        parsed = _parseUri(uri);
      }
      if (parsed == null) {
        throw PlaylistShareImportException(
          '暂只支持 QQ 音乐和网易云音乐的歌单分享链接',
        );
      }

      switch (parsed.platform) {
        case SharedPlaylistPlatform.netease:
          return await fetchNetEasePlaylist(
            parsed.playlistId,
            client: httpClient,
          );
        case SharedPlaylistPlatform.qq:
          return await fetchQQPlaylist(parsed.playlistId, client: httpClient);
      }
    } on PlaylistShareImportException {
      rethrow;
    } on TimeoutException {
      throw PlaylistShareImportException('获取歌单超时，请检查网络后重试');
    } catch (e) {
      throw PlaylistShareImportException('导入失败：$e');
    } finally {
      if (ownsClient) httpClient.close();
    }
  }

  /// 拉取网易云音乐歌单（公开歌单，无需登录）。
  static Future<SharedPlaylist> fetchNetEasePlaylist(
    String playlistId, {
    http.Client? client,
  }) async {
    final ownsClient = client == null;
    final httpClient = client ?? http.Client();
    try {
      final detailUri = Uri.parse(
        'https://music.163.com/api/v6/playlist/detail'
        '?id=$playlistId&n=1000&s=0',
      );
      final detailRes = await httpClient
          .get(detailUri, headers: _neteaseHeaders)
          .timeout(_timeout);
      if (detailRes.statusCode != 200) {
        throw PlaylistShareImportException(
          '网易云歌单获取失败（HTTP ${detailRes.statusCode}）',
        );
      }
      final detailJson = _decodeJsonObject(detailRes, '网易云歌单');
      final playlistRaw = detailJson['playlist'];
      if (detailJson['code'] != 200 || playlistRaw is! Map) {
        throw PlaylistShareImportException('网易云歌单不存在或未公开');
      }
      final playlist = Map<String, dynamic>.from(playlistRaw);
      final name =
          (playlist['name']?.toString().trim().isNotEmpty ?? false)
              ? playlist['name'].toString().trim()
              : '网易云歌单 $playlistId';
      final description = playlist['description']?.toString() ?? '';
      final coverUrl = _httpsUrl(
        playlist['coverImgUrl']?.toString() ??
            playlist['coverUrl']?.toString() ??
            '',
      );

      final trackIds = <int>[];
      final rawTrackIds = playlist['trackIds'];
      if (rawTrackIds is List) {
        for (final item in rawTrackIds) {
          final id = item is Map ? _asInt(item['id']) : _asInt(item);
          if (id != null) trackIds.add(id);
        }
      }

      final tracksById = <int, Map<String, dynamic>>{};
      final rawTracks = playlist['tracks'];
      if (rawTracks is List) {
        for (final item in rawTracks) {
          if (item is Map) {
            final id = _asInt(item['id']);
            if (id != null) tracksById[id] = Map<String, dynamic>.from(item);
          }
        }
      }

      final idsToFetch = trackIds.isNotEmpty
          ? trackIds
          : tracksById.keys.toList(growable: false);
      if (trackIds.isEmpty && tracksById.isEmpty) {
        throw PlaylistShareImportException('这个网易云歌单里没有歌曲');
      }

      // 歌单详情只带前几首歌的完整信息，其余歌曲按 trackIds 分批查询。
      if (trackIds.isNotEmpty && tracksById.length < trackIds.length) {
        final missing = [
          for (final id in trackIds)
            if (!tracksById.containsKey(id)) id,
        ];
        const chunkSize = 100;
        for (var start = 0; start < missing.length; start += chunkSize) {
          final chunk = missing.sublist(
            start,
            (start + chunkSize).clamp(0, missing.length),
          );
          try {
            final songs = await _fetchNetEaseSongDetails(
              httpClient,
              chunk,
            );
            tracksById.addAll(songs);
          } on Exception {
            // 个别分片失败时保留已拿到的部分，尽力导入。
          }
        }
      }

      final songs = <SharedPlaylistSong>[];
      final seenIds = <int>{};
      for (final id in idsToFetch) {
        if (!seenIds.add(id)) continue;
        final track = tracksById[id];
        if (track == null) continue;
        final parsedSong = _neteaseTrackToSong(track, id);
        if (parsedSong != null) songs.add(parsedSong);
      }
      if (songs.isEmpty) {
        throw PlaylistShareImportException('这个网易云歌单里没有可导入的歌曲');
      }
      return SharedPlaylist(
        platform: SharedPlaylistPlatform.netease,
        playlistId: playlistId,
        name: name,
        description: description,
        coverUrl: coverUrl,
        songs: songs,
      );
    } on PlaylistShareImportException {
      rethrow;
    } on TimeoutException {
      throw PlaylistShareImportException('获取网易云歌单超时，请检查网络后重试');
    } finally {
      if (ownsClient) httpClient.close();
    }
  }

  /// 拉取 QQ 音乐歌单（公开歌单，无需登录）。
  static Future<SharedPlaylist> fetchQQPlaylist(
    String playlistId, {
    http.Client? client,
  }) async {
    final ownsClient = client == null;
    final httpClient = client ?? http.Client();
    try {
      final Uri uri = Uri.parse(
        'https://i.y.qq.com/qzone-music/fcg-bin/'
        'fcg_ucc_getcdinfo_byids_cp.fcg?type=1&json=1&utf8=1&onlysong=0'
        '&disstid=$playlistId&format=json&inCharset=utf8&outCharset=utf-8',
      );
      final res = await httpClient
          .get(uri, headers: _qqHeaders)
          .timeout(_timeout);
      if (res.statusCode != 200) {
        throw PlaylistShareImportException(
          'QQ 音乐歌单获取失败（HTTP ${res.statusCode}）',
        );
      }
      final json = _decodeJsonObject(res, 'QQ 音乐歌单');
      final subcode = _asInt(json['subcode']);
      if (subcode != null && subcode != 0) {
        throw PlaylistShareImportException(
          'QQ 音乐歌单不存在、未公开或仅自己可见',
        );
      }
      final rawCdList = json['cdlist'];
      if (rawCdList is! List || rawCdList.isEmpty || rawCdList.first is! Map) {
        throw PlaylistShareImportException('QQ 音乐歌单不存在、未公开或仅自己可见');
      }
      final cd = Map<String, dynamic>.from(rawCdList.first as Map);
      final nameRaw = cd['dissname']?.toString().trim() ?? '';
      final name = nameRaw.isNotEmpty ? nameRaw : 'QQ 音乐歌单 $playlistId';
      final coverUrl = _httpsUrl(cd['logo']?.toString() ?? '');
      final description =
          cd['desc']?.toString() ?? cd['shortdesc']?.toString() ?? '';

      final rawSongList = cd['songlist'];
      final songs = <SharedPlaylistSong>[];
      if (rawSongList is List) {
        for (var i = 0; i < rawSongList.length; i++) {
          final raw = rawSongList[i];
          if (raw is! Map) continue;
          final song = Map<String, dynamic>.from(raw);
          final mid =
              song['songmid']?.toString() ??
              song['mid']?.toString() ??
              song['songid']?.toString() ??
              '$playlistId-$i';
          final title =
              song['songname']?.toString() ??
              song['name']?.toString() ??
              song['title']?.toString() ??
              '';
          if (title.trim().isEmpty) continue;
          final artist = _joinQQSingers(song['singer']);
          final album = _qqAlbumName(song);
          final albumMid = _qqAlbumMid(song);
          final cover = albumMid.isNotEmpty
              ? 'https://y.qq.com/music/photo_new/T002R300x300M000'
                    '$albumMid.jpg?max_age=2592000'
              : coverUrl;
          final intervalRaw =
              _asInt(song['interval']) ?? _asInt(song['durationSeconds']);
          final fallbackDuration = _asInt(song['duration']);
          final interval =
              intervalRaw ??
              (fallbackDuration == null
                  ? 0
                  : fallbackDuration > 10000
                  ? (fallbackDuration / 1000).round()
                  : fallbackDuration);
          songs.add(
            SharedPlaylistSong(
              id: mid,
              title: title.trim(),
              artist: artist,
              album: album,
              durationSeconds: interval,
              coverUrl: _httpsUrl(cover),
            ),
          );
        }
      }
      if (songs.isEmpty) {
        throw PlaylistShareImportException('这个 QQ 音乐歌单里没有可导入的歌曲');
      }
      return SharedPlaylist(
        platform: SharedPlaylistPlatform.qq,
        playlistId: playlistId,
        name: name,
        description: description,
        coverUrl: coverUrl,
        songs: songs,
      );
    } on PlaylistShareImportException {
      rethrow;
    } on TimeoutException {
      throw PlaylistShareImportException('获取 QQ 音乐歌单超时，请检查网络后重试');
    } finally {
      if (ownsClient) httpClient.close();
    }
  }

  static const Map<String, String> _neteaseHeaders = {
    ..._commonHeaders,
    'Referer': 'https://music.163.com/',
  };

  static const Map<String, String> _qqHeaders = {
    ..._commonHeaders,
    'Referer': 'https://y.qq.com/',
  };

  static Future<Map<int, Map<String, dynamic>>> _fetchNetEaseSongDetails(
    http.Client client,
    List<int> ids,
  ) async {
    final c = jsonEncode([
      for (final id in ids) {'id': id},
    ]);
    final uri = Uri.parse(
      'https://music.163.com/api/v3/song/detail?c=${Uri.encodeQueryComponent(c)}',
    );
    final res = await client
        .get(uri, headers: _neteaseHeaders)
        .timeout(_timeout);
    if (res.statusCode != 200) {
      throw PlaylistShareImportException('网易云歌曲详情获取失败');
    }
    final json = _decodeJsonObject(res, '网易云歌曲详情');
    final result = <int, Map<String, dynamic>>{};
    final rawSongs = json['songs'];
    if (rawSongs is List) {
      for (final item in rawSongs) {
        if (item is! Map) continue;
        final id = _asInt(item['id']);
        if (id != null) result[id] = Map<String, dynamic>.from(item);
      }
    }
    return result;
  }

  static SharedPlaylistSong? _neteaseTrackToSong(
    Map<String, dynamic> track,
    int id,
  ) {
    final title = (track['name']?.toString() ?? '').trim();
    if (title.isEmpty) return null;
    final artist = _joinNetEaseArtists(track);
    final albumObj = track['al'] ?? track['album'];
    final albumMap = albumObj is Map ? Map<String, dynamic>.from(albumObj) : null;
    final album = albumMap?['name']?.toString() ?? '未知专辑';
    final cover = _httpsUrl(albumMap?['picUrl']?.toString() ?? '');
    final durationMs =
        _asInt(track['dt']) ??
        _asInt(track['duration']) ??
        _asInt(track['durationMs']) ??
        0;
    return SharedPlaylistSong(
      id: id.toString(),
      title: title,
      artist: artist.isEmpty ? '未知歌手' : artist,
      album: album,
      durationSeconds: (durationMs / 1000).round(),
      coverUrl: cover,
    );
  }

  static String _joinNetEaseArtists(Map<String, dynamic> track) {
    final ar = track['ar'] ?? track['artists'];
    final names = <String>[];
    if (ar is List) {
      for (final item in ar) {
        final name = item is Map ? item['name']?.toString() : item?.toString();
        if (name != null && name.trim().isNotEmpty) names.add(name.trim());
      }
    }
    if (names.isEmpty && track['artist'] != null) {
      names.add(track['artist'].toString());
    }
    return names.join(' / ');
  }

  static String _joinQQSingers(Object? singer) {
    final names = <String>[];
    if (singer is List) {
      for (final item in singer) {
        final name = item is Map ? item['name']?.toString() : item?.toString();
        if (name != null && name.trim().isNotEmpty) names.add(name.trim());
      }
    } else if (singer is String && singer.trim().isNotEmpty) {
      names.add(singer.trim());
    } else if (singer is Map) {
      final name = singer['name']?.toString();
      if (name != null && name.trim().isNotEmpty) names.add(name.trim());
    }
    return names.join(' / ');
  }

  static String _qqAlbumName(Map<String, dynamic> song) {
    final raw = song['albumname'] ?? song['album'];
    if (raw is String) return raw;
    if (raw is Map) return raw['name']?.toString() ?? '未知专辑';
    return '未知专辑';
  }

  static String _qqAlbumMid(Map<String, dynamic> song) {
    final direct = song['albummid']?.toString() ?? '';
    if (direct.isNotEmpty) return direct;
    final album = song['album'];
    if (album is Map) return album['mid']?.toString() ?? '';
    return '';
  }

  static String? _extractFirstUrl(String input) {
    final match = RegExp(
      r'''https?://[^\s<>"'，。；、）】]+''',
      caseSensitive: false,
    ).firstMatch(input);
    if (match == null) return null;
    var url = match.group(0) ?? '';
    url = url.replaceFirst(RegExp(r'[)\]}>.,;!?]+$'), '');
    return url;
  }

  static SharedPlaylistLink? _parseUri(Uri uri) {
    final host = uri.host.toLowerCase();
    final raw = uri.toString();
    final lowerRaw = raw.toLowerCase();

    final isNetease =
        host.endsWith('music.163.com') ||
        host == '163cn.tv' ||
        host.endsWith('163cn.tv') ||
        host.endsWith('music.126.net');
    final isQQ =
        host.endsWith('y.qq.com') ||
        host.endsWith('qq.com') &&
            (host.contains('music') ||
                host.contains('y.qq') ||
                host.contains('c6.y') ||
                host.contains('i.y') ||
                host.contains('c.y') ||
                host.contains('m.y'));
    if (!isNetease && !isQQ) return null;

    String? id;
    final queryMatch = RegExp(
      r'[?&#](?:id|disstid|playlistid|playlist_id)=(\d+)',
      caseSensitive: false,
    ).firstMatch(raw);
    if (queryMatch != null) id = queryMatch.group(1);
    id ??= RegExp(
      r'/playlist/(\d+)',
      caseSensitive: false,
    ).firstMatch(raw)?.group(1);
    id ??= RegExp(
      r'/taoge(?:[^?#]*)?(?:\?|&|#)id=(\d+)',
      caseSensitive: false,
    ).firstMatch(raw)?.group(1);
    if (id == null) {
      // 支持直接粘贴纯歌单 id（可选带前缀），例如 7927599544。
      final trimmed = raw.trim();
      if (RegExp(r'^\d{5,}$').hasMatch(trimmed)) {
        if (isNetease) {
          return SharedPlaylistLink(
            platform: SharedPlaylistPlatform.netease,
            playlistId: trimmed,
          );
        }
        return SharedPlaylistLink(
          platform: SharedPlaylistPlatform.qq,
          playlistId: trimmed,
        );
      }
      return null;
    }
    if (isNetease) {
      return SharedPlaylistLink(
        platform: SharedPlaylistPlatform.netease,
        playlistId: id,
      );
    }
    // 防止 music.163 在某些路径下被误判，优先按 host 判断。
    if (isQQ && !lowerRaw.contains('music.163.com')) {
      return SharedPlaylistLink(
        platform: SharedPlaylistPlatform.qq,
        playlistId: id,
      );
    }
    return null;
  }

  static Future<Uri> _followRedirects(http.Client client, Uri start) async {
    var uri = start;
    for (var i = 0; i < 6; i++) {
      final request = http.Request('GET', uri)..followRedirects = false;
      request.headers.addAll(_commonHeaders);
      final streamed = await client.send(request).timeout(_timeout);
      final response = await http.Response.fromStream(streamed);
      final location = response.headers['location'];
      if (location != null && location.trim().isNotEmpty) {
        uri = uri.resolve(location.trim());
        continue;
      }
      final body = utf8.decode(response.bodyBytes, allowMalformed: true);
      final next = _extractRedirectFromBody(uri, body);
      if (next != null) {
        uri = next;
        continue;
      }
      break;
    }
    return uri;
  }

  static Uri? _extractRedirectFromBody(Uri base, String body) {
    final patterns = <RegExp>[
      RegExp(
        r'''location\.href\s*=\s*["']([^"']+)["']''',
        caseSensitive: false,
      ),
      RegExp(
        r'''location\.replace\(\s*["']([^"']+)["']\s*\)''',
        caseSensitive: false,
      ),
      RegExp(
        r'''<meta[^>]+http-equiv=["']?refresh["']?[^>]+content=["'][^"']*url=([^"']+)["']''',
        caseSensitive: false,
      ),
    ];
    for (final pattern in patterns) {
      final match = pattern.firstMatch(body);
      final value = match?.group(1)?.trim();
      if (value != null && value.isNotEmpty) {
        final parsed = Uri.tryParse(value);
        if (parsed != null) {
          return parsed.hasScheme ? parsed : base.resolveUri(parsed);
        }
      }
    }
    return null;
  }

  static Map<String, dynamic> _decodeJsonObject(
    http.Response response,
    String label,
  ) {
    try {
      final text = utf8.decode(response.bodyBytes, allowMalformed: true);
      final decoded = jsonDecode(text);
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } catch (_) {
      // fallthrough
    }
    throw PlaylistShareImportException('$label返回内容无法解析');
  }

  static int? _asInt(Object? value) {
    if (value is int) return value;
    if (value is num) return value.round();
    if (value is String) return int.tryParse(value.trim());
    return null;
  }

  static String _httpsUrl(String url) {
    final trimmed = url.trim();
    if (trimmed.startsWith('http://')) {
      return 'https://${trimmed.substring(7)}';
    }
    return trimmed;
  }
}
