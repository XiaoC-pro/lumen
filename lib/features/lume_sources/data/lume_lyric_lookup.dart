import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:mintmusic/features/player/domain/models/song.dart';

import '../domain/lume_source_rule.dart';
import 'lume_source_repository.dart';

/// 一次歌词兜底查询的结果：原文 + 网易云翻译（有则带）。
class LumeLyricBundle {
  const LumeLyricBundle({this.lrc, this.tlyric});

  final String? lrc;
  final String? tlyric;
}

/// 给「我们自己的源」补歌词。
///
/// 聚合出来的歌（`lx['lumeRuleId']` 有值）id 是各站点自己的编号，
/// 原版歌词链路按 id 去查会全部落空，表现就是「大部分歌没歌词」。
/// 这里改成**按歌名 + 歌手**去几家歌词库并发查找，按优先级取结果：
/// 网易云（带翻译）→ 咪咕 → 酷狗 → QQ 音乐 → LRCLIB。
///
/// 匹配规则故意收紧：歌名要对得上、歌手也要对得上（≥3 分）才算命中，
/// 否则「告白气球」会被别人翻唱的歌词顶掉。
class LumeLyricLookup {
  LumeLyricLookup({
    http.Client? client,
    this.timeout = const Duration(seconds: 8),
    Future<Set<String>> Function()? activeLyricSourceIds,
  }) : _client = client ?? http.Client(),
       _activeLyricSourceIds = activeLyricSourceIds;

  final http.Client _client;
  final Duration timeout;
  final Future<Set<String>> Function()? _activeLyricSourceIds;

  /// 命中所需最低分（歌名一致 2 分 + 歌手一致 2 分 / 部分一致 1 分）。
  static const int _minScore = 3;

  /// 短于这个长度的「歌词」基本都是纯音乐占位，宁可当没有。
  static const int _minChars = 60;

  /// 歌词版本与音频时长允许的误差（毫秒）：同一首歌的歌词候选常来自
  /// 不同版本（原版 / 剪辑 / Live），时长差太大就说明不是同一版。
  static const int _durationToleranceMs = 5000;

  static const Map<String, String> _neteaseHeaders = {
    'User-Agent':
        'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
        '(KHTML, like Gecko) Chrome/124.0 Safari/537.36',
    'Referer': 'https://music.163.com/',
  };

  static const Map<String, String> _miguHeaders = {
    'User-Agent':
        'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 '
        '(KHTML, like Gecko) Chrome/124.0 Mobile Safari/537.36',
  };

  static const Map<String, String> _kugouHeaders = {
    'User-Agent': 'Mozilla/5.0',
    'Referer': 'https://kugou.com/',
  };

  static const Map<String, String> _qqHeaders = {
    'User-Agent':
        'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
        '(KHTML, like Gecko) Chrome/124.0 Safari/537.36',
    'Referer': 'https://y.qq.com/',
  };

  static const Map<String, String> _lrclibHeaders = {
    'User-Agent': 'Lumen/1.0.0 (https://github.com/XiaoC-pro/lumen)',
  };

  /// 是否该由本类兜底：只有聚合源的歌才需要。
  static bool appliesTo(Song song) {
    final source = song.source?.toLowerCase() ?? '';
    if (source.startsWith('lume:')) return true;
    final lx = song.lx;
    if (lx == null) return false;
    final ruleId = lx['lumeRuleId'];
    if (ruleId is String && ruleId.isNotEmpty) return true;
    return lx['lumeChart'] == true;
  }

  /// 返回 LRC 文本，拿不到就 null。
  Future<String?> lrcFor(Song song) async {
    final bundle = await lyricsFor(song);
    return bundle?.lrc;
  }

  /// 返回歌词（含网易云翻译），拿不到就 null。
  Future<LumeLyricBundle?> lyricsFor(Song song) async {
    final title = song.title.trim();
    if (title.isEmpty) return null;
    // 歌词仓库里的源是唯一开关：只有已添加且启用的歌词源才参与取词。
    // 这样用户在「歌词源」里删除某个平台后，它不会又从硬编码兜底里回来。
    final activeLyricIds = await _resolveActiveLyricSourceIds();
    final allowNetease = activeLyricIds.contains('netease-lyric');
    final allowQq = activeLyricIds.contains('qq-lyric');
    final allowKugou = activeLyricIds.contains('kugou-lyric');
    final allowMigu = activeLyricIds.contains('migu-lyric');
    final allowLrclib = activeLyricIds.contains('lrclib');
    if (activeLyricIds.isEmpty) return null;

    // 播放解析后，歌曲已经记录了实际命中的音频平台与曲目 id。先用这个
    // 真实身份取对应平台的歌词（网易云 / QQ），拿到就返回，避免同名不同
    // 版本（原版 / Live / 精选）的歌词被搜索结果混用。取不到时照旧走下面的
    // 搜索兜底，保持原有行为。
    final boundFuture = _guard(
      () => _fromBoundSource(
        song,
        allowNetease: allowNetease,
        allowQq: allowQq,
      ),
    );
    // 所有源并发发出请求，按优先级取第一个命中的：网易云优先，但不会被
    // 慢源拖到超时（外面 lyric_controller 总超时 12s）。
    final neteaseFuture = allowNetease
        ? _guard(() => _fromNetease(song, title))
        : Future<LumeLyricBundle?>.value();
    final artist = song.artist.trim();
    final keyword = artist.isEmpty || artist == '未知歌手'
        ? title
        : '$title $artist';
    // 规则歌词源（仓库里的第三方词库）优先；老平台条目是开关标记，
    // 真正的请求由各自按曲目 id / 歌名匹配的成熟实现完成。
    final fromRules = await _guard(() => _fromRuleSources(keyword));
    if (fromRules != null) return fromRules;
    final others = <Future<LumeLyricBundle?>>[
      if (allowMigu) _guard(() => _fromMigu(song, title)),
      if (allowKugou) _guard(() => _fromKugou(song, title)),
      if (allowQq) _guard(() => _fromQq(song, title)),
      if (allowLrclib) _guard(() => _fromLrclib(song, title)),
    ];

    final bound = await boundFuture;
    final boundLrc = _nonEmpty(bound?.lrc);
    if (boundLrc != null) {
      return LumeLyricBundle(lrc: boundLrc, tlyric: _nonEmpty(bound?.tlyric));
    }

    final netease = await neteaseFuture;
    final translation = _nonEmpty(netease?.tlyric);
    final neteaseLrc = _nonEmpty(netease?.lrc);
    if (neteaseLrc != null) {
      return LumeLyricBundle(lrc: neteaseLrc, tlyric: translation);
    }
    // 用户添加的歌词源排在内置源前面：它们是用户自己挑的第三方词库，
    // 命中了就用；没命中再落到内置的咪咕/酷狗/QQ/LRCLIB。
    for (final future in others) {
      final bundle = await future;
      final lrc = _nonEmpty(bundle?.lrc);
      if (lrc == null) continue;
      return LumeLyricBundle(
        lrc: lrc,
        tlyric: translation ?? _nonEmpty(bundle?.tlyric),
      );
    }
    return null;
  }

  /// 读取用户当前启用的歌词源。这里只把仓库里的规则标记当作开关；
  /// 第三方规则的实际请求由 [_fromRuleSources] 完成。
  Future<Set<String>> _resolveActiveLyricSourceIds() async {
    final override = _activeLyricSourceIds;
    if (override != null) return override();
    try {
      final runtime = await LumeRuleRuntime.ensure();
      return runtime.store
          .enabledRulesInCategory(LumeSourceCategory.lyric)
          .map((rule) => rule.id.toLowerCase())
          .toSet();
    } catch (_) {
      return const {};
    }
  }

  /// 逐个尝试「歌词源」分类下的已启用规则：按「歌名 歌手」搜词，
  /// 哪条先给出非空歌词就用哪条。
  Future<LumeLyricBundle?> _fromRuleSources(String keyword) async {
    final runtime = await LumeRuleRuntime.ensure();
    final rules = runtime.store
        .enabledRulesInCategory(LumeSourceCategory.lyric)
        .where((rule) => rule.lyric.url.isNotEmpty);
    for (final rule in rules) {
      final result = await runtime.engine.fetchLyric(rule, rule.lyric, keyword);
      final lrc = _nonEmpty(result?.lrc);
      if (lrc == null) continue;
      return LumeLyricBundle(lrc: lrc, tlyric: _nonEmpty(result?.tlyric));
    }
    return null;
  }

  Future<LumeLyricBundle?> _guard(
    Future<LumeLyricBundle?> Function() run,
  ) async {
    try {
      return await run();
    } catch (_) {
      return null;
    }
  }

  static String? _nonEmpty(String? value) {
    final trimmed = value?.trim();
    if (trimmed == null || trimmed.isEmpty) return null;
    return trimmed;
  }

  static const Set<String> _neteaseRuleIds = {
    'netease',
    'netease-discover',
    'gd-netease',
  };

  /// 按播放解析后的真实平台曲目 id 精确取词；只支持能稳定直连歌词的
  /// 平台，取不到或歌词太短就返回 null，交给搜索兜底。
  Future<LumeLyricBundle?> _fromBoundSource(
    Song song, {
    required bool allowNetease,
    required bool allowQq,
  }) async {
    final lx = song.lx;
    if (lx == null) return null;
    final ruleId = (lx['lumeRuleId']?.toString() ?? '').trim().toLowerCase();
    if (ruleId.isEmpty) return null;
    var trackId = (lx['lumeTrackId']?.toString() ?? '').trim();
    if (trackId.isEmpty) return null;
    if (trackId.startsWith('${ruleId}_')) {
      trackId = trackId.substring(ruleId.length + 1);
    }
    LumeLyricBundle? bundle;
    if (allowNetease &&
        _neteaseRuleIds.contains(ruleId) &&
        RegExp(r'^\d+$').hasMatch(trackId)) {
      bundle = await _fetchNeteaseLyric(trackId);
    } else if (allowQq &&
        ruleId == 'qq' &&
        !RegExp(r'\s').hasMatch(trackId)) {
      bundle = await _fetchQqLyric(trackId);
    }
    if (bundle == null) return null;
    final lrc = _nonEmpty(bundle.lrc);
    if (lrc == null || lrc.length < _minChars) return null;
    final tlyric = _nonEmpty(bundle.tlyric);
    return LumeLyricBundle(
      lrc: lrc,
      tlyric: (tlyric != null && tlyric.length >= _minChars) ? tlyric : null,
    );
  }

  // ---------------------------------------------------------------------------
  // 网易云（带翻译 tlyric）
  // ---------------------------------------------------------------------------

  Future<LumeLyricBundle?> _fetchNeteaseLyric(String id) async {
    final lyric = await _getJson(
      Uri.parse(
        'https://music.163.com/api/song/lyric'
        '?id=$id&lv=-1&kv=-1&tv=-1',
      ),
      headers: _neteaseHeaders,
    );
    if (lyric is! Map) return null;
    final lrc = _nonEmpty(_dig(lyric, 'lrc.lyric')?.toString());
    final tlyric = _nonEmpty(_dig(lyric, 'tlyric.lyric')?.toString());
    if (lrc == null && tlyric == null) return null;
    return LumeLyricBundle(lrc: lrc, tlyric: tlyric);
  }

  Future<LumeLyricBundle?> _fromNetease(Song song, String title) async {
    final search = await _getJson(
      Uri.parse(
        'https://music.163.com/api/search/get'
        '?s=${_keyword(song, title)}&type=1&limit=8',
      ),
      headers: _neteaseHeaders,
    );
    final raw = _dig(search, 'result.songs');
    if (raw is! List) return null;
    final ranked = raw.whereType<Map>().toList()
      ..sort(
        (a, b) => _score(b, song, title).compareTo(_score(a, song, title)),
      );
    return _pick(ranked, song, title, (item) async {
      final id = item['id'];
      if (id == null) return null;
      return _fetchNeteaseLyric(id.toString());
    });
  }

  // ---------------------------------------------------------------------------
  // 咪咕（搜索接口直接给 lyricUrl，一步到位）
  // ---------------------------------------------------------------------------

  Future<LumeLyricBundle?> _fromMigu(Song song, String title) async {
    final search = await _getJson(
      Uri.parse(
        'https://app.c.nf.migu.cn/MIGUM2.0/v1.0/content/search_all.do'
        '?text=${_keyword(song, title)}&pageNo=1&pageSize=10'
        '&searchSwitch=${Uri.encodeQueryComponent('{"song":1}')}',
      ),
      headers: _miguHeaders,
    );
    final raw = _dig(search, 'songResultData.result');
    if (raw is! List) return null;
    final ranked = raw.whereType<Map>().toList()
      ..sort(
        (a, b) =>
            _miguScore(b, song, title).compareTo(_miguScore(a, song, title)),
      );
    return _pick(ranked, song, title, (item) async {
      final url = item['lyricUrl']?.toString() ?? '';
      if (url.isEmpty) return null;
      final text = await _getText(Uri.parse(url));
      final lrc = _nonEmpty(text);
      return lrc == null ? null : LumeLyricBundle(lrc: lrc);
    }, scorer: _miguScore);
  }

  // ---------------------------------------------------------------------------
  // 酷狗（两跳：search → download，content 是 base64）
  // ---------------------------------------------------------------------------

  Future<LumeLyricBundle?> _fromKugou(Song song, String title) async {
    final buffer = StringBuffer(
      'https://krcs.kugou.com/search?ver=1&man=yes&client=mobi'
      '&keyword=${_keyword(song, title)}',
    );
    // 带上音频时长/酷狗文件 hash 能让酷狗直接给出对应这一版的歌词，
    // 否则同名歌的剪辑版、Live 版、完整版歌词会混在候选里且返回不稳定。
    if (song.duration > 0) {
      buffer.write('&duration=${song.duration * 1000}');
    }
    final lx = song.lx;
    if (lx != null && lx['lumeRuleId'] == 'kugou') {
      final trackId = lx['lumeTrackId']?.toString() ?? '';
      if (RegExp(r'^[0-9a-fA-F]{32}$').hasMatch(trackId)) {
        buffer.write('&hash=$trackId');
      }
    }
    final search = await _getJson(
      Uri.parse(buffer.toString()),
      headers: _kugouHeaders,
    );
    final raw = _dig(search, 'candidates');
    if (raw is! List) return null;
    final ranked = raw.whereType<Map>().toList()
      ..sort(
        (a, b) =>
            _kugouScore(b, song, title).compareTo(_kugouScore(a, song, title)),
      );
    return _pick(ranked, song, title, (item) async {
      final id = item['id'];
      final accesskey = item['accesskey'];
      if (id == null || accesskey == null) return null;
      final download = await _getJson(
        Uri.parse(
          'https://lyrics.kugou.com/download?ver=1&client=pc'
          '&id=$id&accesskey=$accesskey&fmt=lrc&charset=utf8',
        ),
        headers: _kugouHeaders,
      );
      final content = _dig(download, 'content')?.toString();
      if (content == null || content.isEmpty) return null;
      try {
        final text = utf8.decode(base64.decode(content), allowMalformed: true);
        final lrc = _nonEmpty(text);
        return lrc == null ? null : LumeLyricBundle(lrc: lrc);
      } catch (_) {
        return null;
      }
    }, scorer: _kugouScore);
  }

  // ---------------------------------------------------------------------------
  // QQ 音乐（搜索 songmid → 歌词 fcg，有 trans 字段时顺带带上）
  // ---------------------------------------------------------------------------

  Future<LumeLyricBundle?> _fetchQqLyric(String mid) async {
    final lyric = await _getJson(
      Uri.https('c.y.qq.com', '/lyric/fcgi-bin/fcg_query_lyric_new.fcg', {
        'songmid': mid,
        'format': 'json',
        'nobase64': '1',
        'g_tk': '5381',
      }),
      headers: _qqHeaders,
    );
    if (lyric is! Map) return null;
    final lrc = _nonEmpty(_dig(lyric, 'lyric')?.toString());
    final trans = _nonEmpty(_dig(lyric, 'trans')?.toString());
    if (lrc == null && trans == null) return null;
    return LumeLyricBundle(lrc: lrc, tlyric: trans);
  }

  Future<LumeLyricBundle?> _fromQq(Song song, String title) async {
    final search = await _getJson(
      Uri.parse(
        'https://c.y.qq.com/soso/fcgi-bin/client_search_cp'
        '?p=1&n=8&w=${_keyword(song, title)}&format=json&cr=1&new_json=0',
      ),
      headers: _qqHeaders,
    );
    final raw = _dig(search, 'data.song.list');
    if (raw is! List) return null;
    final ranked = raw.whereType<Map>().toList()
      ..sort(
        (a, b) => _qqScore(b, song, title).compareTo(_qqScore(a, song, title)),
      );
    return _pick(ranked, song, title, (item) async {
      final mid = item['songmid']?.toString() ?? '';
      if (mid.isEmpty) return null;
      return _fetchQqLyric(mid);
    }, scorer: _qqScore);
  }

  // ---------------------------------------------------------------------------
  // LRCLIB（免费开放歌词库，海外曲库比国内接口全）
  // ---------------------------------------------------------------------------

  Future<LumeLyricBundle?> _fromLrclib(Song song, String title) async {
    final artist = song.artist.trim();
    final search = await _getJson(
      Uri.https('lrclib.net', '/api/search', {
        'track_name': _coreTitle(title),
        if (artist.isNotEmpty && artist != '未知歌手') 'artist_name': artist,
      }),
      headers: _lrclibHeaders,
    );
    if (search is! List) return null;
    final ranked = search.whereType<Map>().toList()
      ..sort(
        (a, b) => _lrclibScore(
          b,
          song,
          title,
        ).compareTo(_lrclibScore(a, song, title)),
      );
    return _pick(ranked, song, title, (item) async {
      final synced = _nonEmpty(item['syncedLyrics']?.toString());
      if (synced == null) return null;
      return LumeLyricBundle(lrc: synced);
    }, scorer: _lrclibScore);
  }

  // ---------------------------------------------------------------------------
  // 公共：候选打分 + 取最像的那份
  // ---------------------------------------------------------------------------

  /// 在按分数排好的候选里挑一份歌词：先要够分，再看长度（越完整越好）。
  Future<LumeLyricBundle?> _pick(
    List<Map> ranked,
    Song song,
    String title,
    Future<LumeLyricBundle?> Function(Map item) fetch, {
    int Function(Map item, Song song, String title)? scorer,
  }) async {
    final scoreOf = scorer ?? _score;
    final wantMs = song.duration > 0 ? song.duration * 1000 : null;
    final eligible = <Map>[];
    for (final item in ranked) {
      if (scoreOf(item, song, title) < _minScore) continue; // 已按分数排过，后面只会更低
      final ms = _candidateDurationMs(item);
      if (wantMs != null &&
          ms != null &&
          (ms - wantMs).abs() > _durationToleranceMs) {
        continue; // 同类歌名歌手但时长对不上（剪辑版/Live 歌词），丢掉
      }
      eligible.add(item);
    }
    if (eligible.isEmpty) return null;
    if (wantMs != null) {
      // 分数相同的候选里，时长明确对得上的优先于时长未知的。
      eligible.sort((a, b) {
        final byScore = scoreOf(
          b,
          song,
          title,
        ).compareTo(scoreOf(a, song, title));
        if (byScore != 0) return byScore;
        return _durationRank(a, wantMs).compareTo(_durationRank(b, wantMs));
      });
    }
    String? bestLrc;
    String? bestTlyric;
    var tries = 0;
    for (final item in eligible) {
      tries++;
      if (tries > 3) break; // 最多试 3 个候选，别把歌词请求拖成秒级
      final got = await fetch(item);
      if (got == null) continue;
      final lrc = got.lrc?.trim() ?? '';
      final tlyric = got.tlyric?.trim() ?? '';
      final hasLrc = lrc.length >= _minChars;
      final hasTranslation = tlyric.length >= _minChars;
      if (!hasLrc && !hasTranslation) continue;
      if (hasLrc && (bestLrc == null || lrc.length > bestLrc.length)) {
        bestLrc = lrc;
      }
      if (hasTranslation &&
          (bestTlyric == null || tlyric.length > bestTlyric.length)) {
        bestTlyric = tlyric;
      }
      if (bestLrc != null && bestLrc.length > 600) break; // 已经拿到完整歌词，收工
    }
    if (bestLrc == null && bestTlyric == null) return null;
    return LumeLyricBundle(lrc: bestLrc, tlyric: bestTlyric);
  }

  /// 候选歌词的时长（毫秒）；接口不给或格式不对时返回 null。
  /// 有些接口给秒（如 119），有些给毫秒（如 119902），按数值量级区分。
  static int? _candidateDurationMs(Map item) {
    for (final key in const ['duration', 'dt', 'songDuration', 'interval']) {
      final value = item[key];
      if (value is num) {
        final raw = value.toDouble();
        if (raw <= 0) continue;
        final ms = raw < 3600 ? (raw * 1000).round() : raw.round();
        if (ms > 0) return ms;
      } else if (value is String) {
        final parsed = num.tryParse(value.trim());
        if (parsed != null && parsed > 0) {
          final raw = parsed.toDouble();
          return raw < 3600 ? (raw * 1000).round() : raw.round();
        }
      }
    }
    return null;
  }

  /// 0 = 时长对得上；1 = 时长未知；2 = 已知但对不上。
  static int _durationRank(Map item, int wantMs) {
    final ms = _candidateDurationMs(item);
    if (ms == null) return 1;
    return (ms - wantMs).abs() <= _durationToleranceMs ? 0 : 2;
  }

  static String _keyword(Song song, String title) {
    final artist = song.artist.trim();
    final query = artist.isEmpty || artist == '未知歌手' ? title : '$title $artist';
    return Uri.encodeQueryComponent(query);
  }

  /// 2 分：歌名完全一致；再加 2 分：歌手完全一致；加 1 分：歌手部分包含。
  static int _score(Map item, Song song, String title) {
    var score = _titleScore(item['name']?.toString() ?? '', title);
    final artists = item['artists'];
    final names = <String>[];
    if (artists is List) {
      for (final entry in artists) {
        if (entry is Map) names.add(entry['name']?.toString() ?? '');
      }
    }
    score += _artistScore(names, song.artist);
    return score;
  }

  static int _miguScore(Map item, Song song, String title) {
    var score = _titleScore(item['name']?.toString() ?? '', title);
    final singers = item['singers'];
    final names = <String>[];
    if (singers is List) {
      for (final entry in singers) {
        if (entry is Map) names.add(entry['name']?.toString() ?? '');
      }
    }
    score += _artistScore(names, song.artist);
    return score;
  }

  static int _kugouScore(Map item, Song song, String title) {
    var score = _titleScore(item['song']?.toString() ?? '', title);
    final singer = item['singer']?.toString() ?? '';
    score += _artistScore([singer], song.artist);
    return score;
  }

  static int _qqScore(Map item, Song song, String title) {
    var score = _titleScore(item['songname']?.toString() ?? '', title);
    final singers = item['singer'];
    final names = <String>[];
    if (singers is List) {
      for (final entry in singers) {
        if (entry is Map) names.add(entry['name']?.toString() ?? '');
      }
    } else if (singers != null) {
      names.add(singers.toString());
    }
    score += _artistScore(names, song.artist);
    return score;
  }

  static int _lrclibScore(Map item, Song song, String title) {
    var score = _titleScore(item['trackName']?.toString() ?? '', title);
    score += _artistScore([item['artistName']?.toString() ?? ''], song.artist);
    return score;
  }

  /// 去掉括号里的版本/feat 标注与「 - xxx」后缀，用于歌名比较：
  /// `IVORY TOWER (feat. SennaRin)` → `IVORY TOWER`。
  static String _coreTitle(String raw) {
    var text = raw;
    text = text.replaceAll(RegExp(r'[\(\[（【][^\)\]）】]*[\)\]）】]'), ' ');
    text = text.replaceAll(RegExp(r'\s*[-–—]\s*.*$'), ' ');
    return text.trim();
  }

  static int _titleScore(String candidate, String title) {
    final name = _norm(_coreTitle(candidate));
    final want = _norm(_coreTitle(title));
    if (name.isEmpty || want.isEmpty) return 0;
    if (name == want) return 2;
    if (name.startsWith(want) || want.startsWith(name)) return 1;
    return 0;
  }

  static const String _artistSplit = r'[/、,&;]|\s+(?:feat\.?|ft\.?|x|vs\.?)\s+';

  static List<String> _artistNames(String raw) {
    if (raw.trim() == '未知歌手') return const [];
    return raw
        .split(RegExp(_artistSplit, caseSensitive: false))
        .map(_norm)
        .where((n) => n.isNotEmpty && n != '未知歌手')
        .toList();
  }

  static int _artistScore(List<String> candidates, String artist) {
    final wants = _artistNames(artist);
    if (wants.isEmpty) return 0;
    final names = <String>[];
    for (final candidate in candidates) {
      names.addAll(_artistNames(candidate));
    }
    if (names.isEmpty) return 0;
    if (names.any((n) => wants.contains(n))) return 2;
    if (names.any((n) => wants.any((w) => n.contains(w) || w.contains(n)))) {
      return 1;
    }
    return 0;
  }

  static String _norm(String value) => value.toLowerCase().replaceAll(
    RegExp(r'[\s\-_/（）()【】\[\]·.,，。!！?？]'),
    '',
  );

  Future<String?> _getText(Uri uri) async {
    try {
      final response = await _client
          .get(uri, headers: const {'User-Agent': 'Mozilla/5.0'})
          .timeout(timeout);
      if (response.statusCode != 200) return null;
      return utf8.decode(response.bodyBytes, allowMalformed: true);
    } catch (_) {
      return null;
    }
  }

  Future<dynamic> _getJson(Uri uri, {Map<String, String>? headers}) async {
    try {
      final response = await _client
          .get(uri, headers: headers ?? _neteaseHeaders)
          .timeout(timeout);
      if (response.statusCode != 200) return null;
      return jsonDecode(utf8.decode(response.bodyBytes, allowMalformed: true));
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
}
