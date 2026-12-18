import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:html/parser.dart' as html_parser;
import 'package:html/dom.dart' as dom;

import '../../player/domain/models/song.dart';
import '../domain/lume_source_rule.dart';

/// 规则源搜出来的一条结果（还没变成 [Song]）。
class LumeTrack {
  const LumeTrack({
    required this.id,
    required this.title,
    required this.artist,
    this.album = '',
    this.cover = '',
    this.durationSeconds = 0,
    this.detailUrl = '',
    this.vars = const {},
  });

  final String id;
  final String title;
  final String artist;
  final String album;
  final String cover;
  final int durationSeconds;
  final String detailUrl;
  final Map<String, String> vars;
}

/// 规则源执行器：把一份 [LumeSourceRule] 跑起来。
///
/// 这里刻意只依赖 dio + html，不碰 WebView：Kazumi 那种「规则 + 拦截请求」的
/// 玩法在音乐站上很少需要，绝大多数站点要么有 JSON 接口，要么直链藏在网页源码
/// 里，正则就够。真需要 JS 才能算签名的站点，走已有的 LX/Ceru 插件（JS 插件
/// 体系本来就在)。
class LumeSourceEngine {
  LumeSourceEngine({Dio? dio})
    : _dio =
          dio ??
          Dio(
            BaseOptions(
              connectTimeout: const Duration(seconds: 12),
              // GD Studio 等公共解析镜像在高峰时仅拿一条直链就可能要十几秒；
              // 15 秒会把已经成功返回的结果误判成超时并静默换源。
              receiveTimeout: const Duration(seconds: 34),
              followRedirects: true,
              validateStatus: (status) => status != null && status < 500,
            ),
          );

  final Dio _dio;

  /// 搜索缓存：榜单/歌手页的元数据歌在解析时会反复用同一关键词搜所有源，
  /// GD Studio 这类接口一并发就超时，缓存能让同一首歌的二次解析秒回。
  final Map<String, _SearchCacheEntry> _searchCache = {};
  static const Duration _searchCacheTtl = Duration(minutes: 3);

  static const String defaultUserAgent =
      'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 (KHTML, like Gecko) '
      'Chrome/124.0 Mobile Safari/537.36';

  /// 按规则搜索，返回原始结果（不打缓存，调用方自己决定）。
  Future<List<LumeTrack>> search(
    LumeSourceRule rule,
    String keyword, {
    int page = 1,
    int limit = 30,
  }) async {
    final trimmed = keyword.trim();
    if (trimmed.isEmpty) return const [];
    final vars = <String, String>{
      ...rule.vars,
      'keyword': trimmed,
      'page': '$page',
      // 酷我这类接口页码从 0 开始，规则里写 {page0} 就行。
      'page0': '${page > 0 ? page - 1 : 0}',
      // 网易云这类接口按条数偏移，规则里写 {offset} 就行。
      'offset': '${(page > 0 ? page - 1 : 0) * limit}',
      'limit': '$limit',
    };
    final url = _expand(rule.search.url, vars);
    final body = _expand(rule.search.body, vars);
    final response = await _request(
      url,
      method: rule.search.method,
      body: body,
      headers: rule.headers,
    );

    // API 规则拿到 HTML（Cloudflare 拦截页、限流页、空响应）时直接当作无结果：
    // 规则没有 CSS 选择器，硬走 _searchHtml 会抛 `'' is not a valid selector`。
    if (rule.kind == RuleKind.api) {
      if (!_looksLikeJson(response)) return const [];
      return _searchJson(rule, response, vars, limit);
    }
    final useHtml =
        rule.kind == RuleKind.html ||
        (rule.kind == RuleKind.hybrid &&
            rule.search.items.contains(RegExp(r'[.#>\s]')));
    if (useHtml || !_looksLikeJson(response)) {
      return _searchHtml(rule, response, url, vars, limit);
    }
    return _searchJson(rule, response, vars, limit);
  }

  /// 拉一条榜单货架（首页推荐用）。字段映射先看货架自己的 `fields`，
  /// 没有再退回规则 `search.fields`，这样同一个源可以复用一套字段。
  Future<List<LumeTrack>> fetchChart(
    LumeSourceRule rule,
    RuleChart chart, {
    int limit = 20,
  }) async {
    if (chart.url.isEmpty) return const [];
    final vars = <String, String>{...rule.vars, 'limit': '$limit', 'page': '1'};
    final url = _expand(chart.url, vars);
    final response = await _request(
      url,
      method: 'GET',
      body: '',
      headers: rule.headers,
    );
    if (response.trim().isEmpty) return const [];
    final dynamic decoded;
    try {
      decoded = _decodeJson(response, loose: rule.jsonLoose);
    } catch (_) {
      return const [];
    }
    final container = chart.items.isEmpty
        ? decoded
        : _readPath(decoded, chart.items);
    if (container is! List) return const [];
    final fields = <String, String>{...rule.search.fields, ...chart.fields};
    final tracks = <LumeTrack>[];
    for (final item in container.take(limit)) {
      if (item is! Map) continue;
      final map = Map<String, dynamic>.from(item);
      final title = _field(map, fields['title'] ?? 'name');
      if (title.isEmpty) continue;
      final id = _field(map, fields['id'] ?? 'id');
      final cover = _field(map, fields['cover'] ?? 'cover');
      tracks.add(
        LumeTrack(
          id: id.isNotEmpty ? id : title,
          title: title,
          artist: _field(map, fields['artist'] ?? 'artist'),
          album: _field(map, fields['album'] ?? 'album'),
          cover: _coverUrl(rule, cover, id),
          durationSeconds: _parseDuration(
            _field(map, fields['duration'] ?? ''),
          ),
          vars: {
            'id': id,
            if (cover.isNotEmpty) 'cover': cover,
            if (_field(map, fields['urlId'] ?? '').isNotEmpty)
              'urlId': _field(map, fields['urlId']!),
          },
        ),
      );
    }
    return tracks;
  }

  List<LumeTrack> _searchJson(
    LumeSourceRule rule,
    String raw,
    Map<String, String> vars,
    int limit,
  ) {
    final dynamic decoded;
    try {
      decoded = _decodeJson(raw, loose: rule.jsonLoose);
    } catch (_) {
      return const [];
    }
    final dynamic container = rule.search.items.isEmpty
        ? decoded
        : _readPath(decoded, rule.search.items);
    final List<dynamic> items;
    if (container is List) {
      items = container;
    } else if (container is Map) {
      items = [container];
    } else {
      return const [];
    }
    final tracks = <LumeTrack>[];
    for (final item in items.take(limit)) {
      if (item is! Map) continue;
      final map = Map<String, dynamic>.from(item);
      final rawTitle = _field(map, rule.search.fields['title'] ?? 'name');
      final title = _displayTitle(rule, rawTitle);
      if (title.isEmpty) continue;
      final id = _field(map, rule.search.fields['id'] ?? 'id');
      final cover = _field(map, rule.search.fields['cover'] ?? 'cover');
      tracks.add(
        LumeTrack(
          id: id.isEmpty ? title : id,
          title: title,
          artist: _field(map, rule.search.fields['artist'] ?? 'artist'),
          album: _field(map, rule.search.fields['album'] ?? 'album'),
          cover: _coverUrl(rule, cover, id),
          durationSeconds: _parseDuration(
            _field(map, rule.search.fields['duration'] ?? 'duration'),
          ),
          detailUrl: _field(map, rule.search.fields['detail'] ?? ''),
          vars: {
            ...vars,
            'id': id,
            'title': title,
            if (cover.isNotEmpty) 'cover': cover,
          },
        ),
      );
    }
    return tracks;
  }

  List<LumeTrack> _searchHtml(
    LumeSourceRule rule,
    String raw,
    String pageUrl,
    Map<String, String> vars,
    int limit,
  ) {
    final document = html_parser.parse(raw);
    final items = document.querySelectorAll(rule.search.items);
    final tracks = <LumeTrack>[];
    for (final element in items.take(limit)) {
      final title = _cssField(element, rule.search.fields['title'] ?? 'a@text');
      if (title.isEmpty) continue;
      final detail = _cssField(
        element,
        rule.search.fields['detail'] ?? 'a@href',
      );
      final cover = _cssField(
        element,
        rule.search.fields['cover'] ?? 'img@src',
      );
      final id = _cssField(element, rule.search.fields['id'] ?? '');
      tracks.add(
        LumeTrack(
          id: id.isNotEmpty ? id : (detail.isNotEmpty ? detail : title),
          title: title,
          artist: _cssField(element, rule.search.fields['artist'] ?? ''),
          album: _cssField(element, rule.search.fields['album'] ?? ''),
          cover: _absoluteUrl(pageUrl, _coverUrl(rule, cover, id)),
          durationSeconds: _parseDuration(
            _cssField(element, rule.search.fields['duration'] ?? ''),
          ),
          detailUrl: _absoluteUrl(pageUrl, detail),
          vars: {
            ...vars,
            'id': id,
            'title': title,
            'detail': _absoluteUrl(pageUrl, detail),
            if (cover.isNotEmpty) 'cover': cover,
          },
        ),
      );
    }
    return tracks;
  }

  /// 解析播放直链。返回 null 表示这条规则在这首歌上拿不到地址。
  Future<String?> resolvePlayUrl(
    LumeSourceRule rule,
    LumeTrack track, {
    String quality = '320k',
  }) async {
    final vars = <String, String>{...rule.vars, ...track.vars};
    vars['quality'] =
        rule.qualityMap[quality] ?? rule.qualityMap['320k'] ?? quality;
    if (rule.metadataOnly) return null;
    if (track.detailUrl.isNotEmpty && !vars.containsKey('detail')) {
      vars['detail'] = track.detailUrl;
    }
    vars['id'] = track.id;
    final play = rule.play;
    final url = _expand(play.url, vars);
    if (play.kind == PlayKind.template) {
      return url.isEmpty ? null : url;
    }

    final headers = <String, String>{...rule.headers, ...play.headers};
    final referer = play.referer.isNotEmpty
        ? _expand(play.referer, vars)
        : _originOf(url);
    if (referer.isNotEmpty) headers.putIfAbsent('Referer', () => referer);

    final raw = await _request(
      url,
      method: play.method,
      body: _expand(play.body, vars),
      headers: headers,
    );

    if (play.kind == PlayKind.regex) {
      final pattern = RegExp(_expand(play.regex, vars));
      final match = pattern.firstMatch(raw);
      if (match == null) return null;
      final candidate = match.groupCount >= 1 ? match.group(1) : match.group(0);
      if (candidate == null || candidate.isEmpty) return null;
      return _absoluteUrl(url, candidate);
    }

    // api 形态：JSON，直链可能被包一层（有的站点返回 {code:200,url:"..."}）。
    final dynamic decoded;
    try {
      decoded = _decodeJson(raw, loose: rule.jsonLoose);
    } catch (_) {
      // 有的「api」其实返回纯文本直链（酷我 anti.s 就是）。
      final text = raw.trim();
      return text.startsWith('http') ? text : null;
    }
    // 前端拦截：接口只给试听/VIP 时直接算失败，让聚合层换下一个源。
    if (play.rejectIf.isNotEmpty) {
      for (final entry in play.rejectIf.entries) {
        final value = _readPath(decoded, entry.key);
        if (value == null) continue;
        final text = _unescapeEntities(value.toString());
        for (final keyword in entry.value) {
          if (keyword.isNotEmpty && text.contains(keyword)) return null;
        }
      }
    }
    for (final entry in play.fields.entries) {
      final value = _readPath(decoded, entry.value);
      if (value is String && value.startsWith('http')) {
        return _absoluteUrl(url, value);
      }
    }
    return null;
  }

  /// 歌词源查询：按「歌名 歌手」请求 [lyric] 段声明的接口，取回原文与翻译。
  /// 返回 null 表示这条源没给出可用歌词。
  Future<LumeLyricResult?> fetchLyric(
    LumeSourceRule rule,
    RuleLyric lyric,
    String keyword,
  ) async {
    if (lyric.url.isEmpty) return null;
    final trimmed = keyword.trim();
    if (trimmed.isEmpty) return null;
    final vars = <String, String>{
      ...rule.vars,
      'keyword': trimmed,
      'page': '1',
      'limit': '5',
    };
    final url = _expand(lyric.url, vars);
    final response = await _request(
      url,
      method: lyric.method,
      body: _expand(lyric.body, vars),
      headers: rule.headers,
    );
    if (response.trim().isEmpty) return null;
    if (!_looksLikeJson(response)) return null;
    final dynamic decoded;
    try {
      decoded = _decodeJson(response, loose: rule.jsonLoose);
    } catch (_) {
      return null;
    }
    final dynamic container = lyric.items.isEmpty
        ? decoded
        : _readPath(decoded, lyric.items);
    final List<dynamic> items;
    if (container is List) {
      items = container;
    } else if (container is Map) {
      items = [container];
    } else {
      return null;
    }
    for (final item in items.take(5)) {
      if (item is! Map) continue;
      final map = Map<String, dynamic>.from(item);
      final lrc = _cleanText(_field(map, lyric.fields['lrc'] ?? 'lrc'));
      final tlyric = _cleanText(
        _field(map, lyric.fields['tlyric'] ?? 'tlyric'),
      );
      if (lrc.isEmpty && tlyric.isEmpty) continue;
      return LumeLyricResult(lrc: lrc, tlyric: tlyric);
    }
    return null;
  }

  /// 搜索并转成 [Song]，供搜索/一起听复用。
  Future<List<Song>> searchSongs(
    LumeSourceRule rule,
    String keyword, {
    int page = 1,
    int limit = 30,
  }) async {
    final key = '${rule.id}|$page|$limit|${keyword.trim().toLowerCase()}';
    final cached = _searchCache[key];
    if (cached != null &&
        DateTime.now().difference(cached.at) < _searchCacheTtl) {
      return cached.songs;
    }
    final tracks = await search(rule, keyword, page: page, limit: limit);
    final songs = tracks
        .map((track) => toSong(rule, track))
        .toList(growable: false);
    if (songs.isNotEmpty) {
      if (_searchCache.length > 300) _searchCache.clear();
      _searchCache[key] = _SearchCacheEntry(songs, DateTime.now());
    }
    return songs;
  }

  Song toSong(LumeSourceRule rule, LumeTrack track) {
    return Song(
      id: '${rule.id}_${track.id}',
      title: track.title,
      artist: track.artist,
      album: track.album,
      duration: track.durationSeconds,
      coverUrl: track.cover.isEmpty ? null : track.cover,
      source: rule.sourceId,
      lx: {
        'lumeRuleId': rule.id,
        'lumeTrackId': track.id,
        'lumeVars': track.vars,
        if (track.detailUrl.isNotEmpty) 'lumeDetail': track.detailUrl,
      },
    );
  }

  // ---------------------------------------------------------------------------
  // 内部工具
  // ---------------------------------------------------------------------------

  Future<String> _request(
    String url, {
    required String method,
    required String body,
    required Map<String, String> headers,
  }) async {
    if (url.isEmpty) return '';
    final finalHeaders = <String, String>{
      'User-Agent': defaultUserAgent,
      ...headers,
    };
    final canRetry = method == 'GET';
    for (var attempt = 0; ; attempt++) {
      try {
        final response = await _dio.request<String>(
          url,
          data: method == 'GET' ? null : body,
          options: Options(
            method: method,
            headers: finalHeaders,
            responseType: ResponseType.plain,
            followRedirects: true,
          ),
        );
        final data = response.data ?? '';
        // 部分公开 API（如 Wikimedia 的 CirrusSearch）会用 HTTP 200 返回
        // 临时繁忙错误。它不是空曲库，稍候重试同一请求通常就能拿到结果。
        if (canRetry && attempt < 2 && _isTransientApiBusy(data)) {
          await Future<void>.delayed(
            Duration(milliseconds: 450 * (attempt + 1)),
          );
          continue;
        }
        return data;
      } on DioException catch (error) {
        // 公共镜像会瞬时返回 503/429 / Cloudflare 52x，或把连接直接掐断。GET 是可重放的，
        // 退避后最多再试两次；超时不叠加重试，避免把一首歌的等待拖到分钟级。
        final status = error.response?.statusCode ?? 0;
        final transientStatus =
            status == 429 ||
            status == 500 ||
            status == 502 ||
            status == 503 ||
            status == 504 ||
            status == 520 ||
            status == 521 ||
            status == 522 ||
            status == 523 ||
            status == 524;
        final droppedConnection =
            error.type == DioExceptionType.connectionError ||
            error.type == DioExceptionType.connectionTimeout;
        if (!canRetry ||
            attempt >= 2 ||
            !(transientStatus || droppedConnection)) {
          rethrow;
        }
        await Future<void>.delayed(Duration(milliseconds: 450 * (attempt + 1)));
      }
    }
  }

  bool _looksLikeJson(String raw) {
    final trimmed = raw.trimLeft();
    return trimmed.startsWith('{') || trimmed.startsWith('[');
  }

  bool _isTransientApiBusy(String raw) {
    final text = raw.toLowerCase();
    return text.contains('cirrussearch-too-busy-error') ||
        text.contains('cirrussearch-too-many-requests');
  }

  /// Wikimedia Commons 搜索结果是文件名（`File:xxx.flac`）。去掉命名空间和
  /// 扩展名只影响界面标题/匹配，原始 pageid 仍用于解析 imageinfo 直链。
  String _displayTitle(LumeSourceRule rule, String title) {
    if (rule.id != 'wikimedia-commons-flac') return title;
    var cleaned = title.trim();
    if (cleaned.startsWith('File:')) cleaned = cleaned.substring(5).trim();
    cleaned = cleaned.replaceFirst(
      RegExp(r'\.(flac|wav|oga|ogg)$', caseSensitive: false),
      '',
    );
    return cleaned.trim();
  }

  /// 模板变量替换：`{keyword}` 会做 URL 编码，其余原样（调用方自己编码 id）。
  String _expand(String template, Map<String, String> vars) {
    if (template.isEmpty) return '';
    var result = template;
    for (final entry in vars.entries) {
      final value = entry.key == 'keyword'
          ? Uri.encodeQueryComponent(entry.value)
          : entry.value;
      result = result.replaceAll('{${entry.key}}', value);
    }
    return result;
  }

  String _field(Map<String, dynamic> map, String path) {
    if (path.isEmpty) return '';
    // 对象数组投影：`artists[*].name` 按接口顺序拼接全部歌手。
    const wildcard = '[*]';
    final mark = path.indexOf(wildcard);
    if (mark >= 0) {
      final head = path.substring(0, mark);
      final tail = path.substring(mark + wildcard.length);
      final values = _readPath(map, head);
      if (values is! List || tail.isEmpty) return '';
      return _cleanText(
        values
            .whereType<Map>()
            .map(
              (item) => _field(
                Map<String, dynamic>.from(item),
                tail.startsWith('.') ? tail.substring(1) : tail,
              ),
            )
            .where((item) => item.isNotEmpty)
            .join(' / '),
      );
    }
    final value = _readPath(map, path);
    if (value == null) return '';
    // 很多接口把 artist 给成数组（`["周杰伦","李玖哲"]`），拼起来更符合直觉。
    if (value is List) {
      return _cleanText(
        value
            .where((item) => item != null && item.toString().trim().isNotEmpty)
            .map((item) => item.toString().trim())
            .join(' / '),
      );
    }
    return _cleanText(value.toString());
  }

  /// 极简 JSON 路径：`data.list`、`items[0].url`、`url`。
  dynamic _readPath(dynamic node, String path) {
    if (path.isEmpty) return node;
    dynamic current = node;
    for (final rawSegment in path.split('.')) {
      if (current == null) return null;
      var segment = rawSegment;
      final bracket = RegExp(r'^(.*?)\[(\d+)\]$').firstMatch(segment);
      if (bracket != null) {
        segment = bracket.group(1) ?? '';
        final index = int.parse(bracket.group(2)!);
        if (segment.isNotEmpty) {
          if (current is! Map) return null;
          current = current[segment];
        }
        if (current is! List || index >= current.length) return null;
        current = current[index];
        continue;
      }
      if (current is! Map) return null;
      current = current[segment];
    }
    return current;
  }

  String _cssField(dom.Element element, String spec) {
    if (spec.isEmpty) return '';
    final at = spec.lastIndexOf('@');
    if (at <= 0) {
      final node = element.querySelector(spec);
      return node?.text.trim() ?? '';
    }
    final selector = spec.substring(0, at);
    final attribute = spec.substring(at + 1).trim();
    final node = element.querySelector(selector);
    if (node == null) return '';
    switch (attribute) {
      case 'text':
        return node.text.trim();
      case 'html':
        return node.innerHtml;
      default:
        final value = node.attributes[attribute];
        if (value != null) return value.trim();
        return '';
    }
  }

  String _coverUrl(LumeSourceRule rule, String cover, String id) {
    if (rule.coverTemplate.isEmpty) return _secureNeteaseCover(cover);
    // 模板里引用了字段但接口没给（例如 QQ 智能联想没有 albummid），
    // 直接拼会得到 T002R300x300M000.jpg 这种坏封面，宁可留空让上层补。
    if (rule.coverTemplate.contains('{cover}') && cover.isEmpty) return '';
    if (rule.coverTemplate.contains('{id}') && id.isEmpty) return '';
    var result = rule.coverTemplate
        .replaceAll('{cover}', cover)
        .replaceAll('{id}', id);
    for (final entry in rule.vars.entries) {
      result = result.replaceAll('{${entry.key}}', entry.value);
    }
    return _secureNeteaseCover(result);
  }

  /// 网易云经典接口的封面可能是 http；官方 CDN 同时支持 https。
  String _secureNeteaseCover(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.scheme != 'http') return url;
    final host = uri.host.toLowerCase();
    if (host != 'music.126.net' && !host.endsWith('.music.126.net')) {
      return url;
    }
    return uri.replace(scheme: 'https').toString();
  }

  int _parseDuration(String raw) {
    final text = raw.trim();
    if (text.isEmpty) return 0;
    if (text.contains(':')) {
      var seconds = 0;
      for (final part in text.split(':')) {
        final value = int.tryParse(part.trim()) ?? 0;
        seconds = seconds * 60 + value;
      }
      return seconds;
    }
    // vkeys 这类接口给的是「4分59秒」。
    final cn = RegExp(r'(\d+)\s*分\s*(\d+)').firstMatch(text);
    if (cn != null) {
      final minutes = int.tryParse(cn.group(1) ?? '') ?? 0;
      final seconds = int.tryParse(cn.group(2) ?? '') ?? 0;
      return minutes * 60 + seconds;
    }
    final minuteOnly = RegExp(r'^(\d+)\s*分').firstMatch(text);
    if (minuteOnly != null)
      return (int.tryParse(minuteOnly.group(1) ?? '') ?? 0) * 60;
    final value = int.tryParse(text) ?? 0;
    // 超过 4 位数基本就是毫秒（`214000`），除以 1000。
    return value > 10000 ? value ~/ 1000 : value;
  }

  /// 宽松解码：酷我 `r.s` 返回单引号伪 JSON，直接 `jsonDecode` 会炸。
  dynamic _decodeJson(String raw, {bool loose = false}) {
    try {
      return jsonDecode(raw);
    } catch (error) {
      if (!loose) rethrow;
      final fixed = raw.replaceAllMapped(
        RegExp(r"'([^']*)'"),
        (match) => '"${(match.group(1) ?? '').replaceAll('"', r'\"')}"',
      );
      return jsonDecode(fixed);
    }
  }

  String _unescapeEntities(String raw) {
    if (!raw.contains('&')) return raw;
    return raw
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .replaceAll('&apos;', "'")
        .trim();
  }

  String _cleanText(String raw) {
    return _unescapeUnicode(_unescapeEntities(raw));
  }

  /// 有些接口把 `&` 编码成了字面量 `\u0026`（甚至双重转义），
  /// jsonDecode 之后仍残留反斜杠序列，这里统一还原成正常字符。
  String _unescapeUnicode(String raw) {
    if (!raw.contains(r'\u')) return raw;
    // 接口可能还多包了一层反斜杠（`\\u0026`），所以吃掉连续的反斜杠。
    return raw.replaceAllMapped(
      RegExp(r'\\+u([0-9a-fA-F]{4})'),
      (match) =>
          String.fromCharCode(int.parse(match.group(1) ?? '0000', radix: 16)),
    );
  }

  String _absoluteUrl(String base, String maybeRelative) {
    if (maybeRelative.isEmpty) return '';
    final uri = Uri.tryParse(maybeRelative);
    if (uri != null && uri.hasScheme) return maybeRelative;
    final baseUri = Uri.tryParse(base);
    if (baseUri == null) return maybeRelative;
    try {
      return baseUri.resolve(maybeRelative).toString();
    } catch (_) {
      return maybeRelative;
    }
  }

  String _originOf(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.hasScheme) return '';
    return '${uri.scheme}://${uri.host}/';
  }
}

class _SearchCacheEntry {
  const _SearchCacheEntry(this.songs, this.at);

  final List<Song> songs;
  final DateTime at;
}

/// 一条歌词查询的结果：原文（lrc）与翻译（tlyric），都可能为空串。
class LumeLyricResult {
  const LumeLyricResult({required this.lrc, required this.tlyric});

  final String lrc;
  final String tlyric;
}
