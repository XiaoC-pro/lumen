import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:mintmusic/features/player/domain/models/song.dart';

/// 给「我们自己的源」补歌词。
///
/// 聚合出来的歌（`lx['lumeRuleId']` 有值）id 是各站点自己的编号，
/// 原版歌词链路按 id 去查会全部落空，表现就是「大部分歌没歌词」。
/// 这里改成**按歌名 + 歌手**去三家歌词库找：
/// 网易云（带翻译/逐字）→ 咪咕（华语曲库全、给现成 LRC 直链）→ 酷狗。
///
/// 匹配规则故意收紧：歌名要对得上、歌手也要对得上（≥3 分）才算命中，
/// 否则「告白气球」会被别人翻唱的歌词顶掉。
class LumeLyricLookup {
  LumeLyricLookup({
    http.Client? client,
    this.timeout = const Duration(seconds: 8),
  }) : _client = client ?? http.Client();

  final http.Client _client;
  final Duration timeout;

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

  /// 是否该由本类兜底：只有聚合源的歌才需要。
  static bool appliesTo(Song song) {
    final lx = song.lx;
    if (lx == null) return false;
    final ruleId = lx['lumeRuleId'];
    if (ruleId is String && ruleId.isNotEmpty) return true;
    return lx['lumeChart'] == true;
  }

  /// 返回 LRC 文本，拿不到就 null。
  Future<String?> lrcFor(Song song) async {
    final title = song.title.trim();
    if (title.isEmpty) return null;
    for (final provider in <Future<String?> Function(Song, String)>[
      _fromNetease,
      _fromMigu,
      _fromKugou,
    ]) {
      final text = await provider(song, title);
      if (text != null) return text;
    }
    return null;
  }

  // ---------------------------------------------------------------------------
  // 网易云
  // ---------------------------------------------------------------------------

  Future<String?> _fromNetease(Song song, String title) async {
    final search = await _getJson(
      Uri.parse('https://music.163.com/api/search/get'
          '?s=${_keyword(song, title)}&type=1&limit=8'),
      headers: _neteaseHeaders,
    );
    final raw = _dig(search, 'result.songs');
    if (raw is! List) return null;
    final ranked = raw.whereType<Map>().toList()
      ..sort((a, b) => _score(b, song, title).compareTo(_score(a, song, title)));
    return _pick(ranked, song, title, (item) async {
      final id = item['id'];
      if (id == null) return null;
      final lyric = await _getJson(
        Uri.parse('https://music.163.com/api/song/lyric'
            '?id=$id&lv=-1&kv=-1&tv=-1'),
        headers: _neteaseHeaders,
      );
      return _dig(lyric, 'lrc.lyric')?.toString();
    });
  }

  // ---------------------------------------------------------------------------
  // 咪咕（搜索接口直接给 lyricUrl，一步到位）
  // ---------------------------------------------------------------------------

  Future<String?> _fromMigu(Song song, String title) async {
    final search = await _getJson(
      Uri.parse('https://app.c.nf.migu.cn/MIGUM2.0/v1.0/content/search_all.do'
          '?text=${_keyword(song, title)}&pageNo=1&pageSize=10'
          '&searchSwitch=${Uri.encodeQueryComponent('{"song":1}')}'),
      headers: _miguHeaders,
    );
    final raw = _dig(search, 'songResultData.result');
    if (raw is! List) return null;
    final ranked = raw.whereType<Map>().toList()
      ..sort((a, b) => _miguScore(b, song, title)
          .compareTo(_miguScore(a, song, title)));
    return _pick(
      ranked,
      song,
      title,
      (item) async {
        final url = item['lyricUrl']?.toString() ?? '';
        if (url.isEmpty) return null;
        return _getText(Uri.parse(url));
      },
      scorer: _miguScore,
    );
  }

  // ---------------------------------------------------------------------------
  // 酷狗（两跳：search → download，content 是 base64）
  // ---------------------------------------------------------------------------

  Future<String?> _fromKugou(Song song, String title) async {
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
      ..sort((a, b) => _kugouScore(b, song, title)
          .compareTo(_kugouScore(a, song, title)));
    return _pick(
      ranked,
      song,
      title,
      (item) async {
        final id = item['id'];
        final accesskey = item['accesskey'];
        if (id == null || accesskey == null) return null;
        final download = await _getJson(
          Uri.parse('https://lyrics.kugou.com/download?ver=1&client=pc'
              '&id=$id&accesskey=$accesskey&fmt=lrc&charset=utf8'),
          headers: _kugouHeaders,
        );
        final content = _dig(download, 'content')?.toString();
        if (content == null || content.isEmpty) return null;
        try {
          return utf8.decode(base64.decode(content), allowMalformed: true);
        } catch (_) {
          return null;
        }
      },
      scorer: _kugouScore,
    );
  }

  // ---------------------------------------------------------------------------
  // 公共：候选打分 + 取最像的那份
  // ---------------------------------------------------------------------------

  /// 在按分数排好的候选里挑一份歌词：先要够分，再看长度（越完整越好）。
  Future<String?> _pick(
    List<Map> ranked,
    Song song,
    String title,
    Future<String?> Function(Map item) fetch, {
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
        final byScore =
            scoreOf(b, song, title).compareTo(scoreOf(a, song, title));
        if (byScore != 0) return byScore;
        return _durationRank(a, wantMs).compareTo(_durationRank(b, wantMs));
      });
    }
    String? best;
    var tries = 0;
    for (final item in eligible) {
      tries++;
      if (tries > 3) break; // 最多试 3 个候选，别把歌词请求拖成秒级
      final text = await fetch(item);
      if (text == null) continue;
      final trimmed = text.trim();
      if (trimmed.length < _minChars) continue;
      if (best == null || trimmed.length > best.length) best = trimmed;
      if (best.length > 600) break; // 已经拿到完整歌词，收工
    }
    return best;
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
    final query =
        artist.isEmpty || artist == '未知歌手' ? title : '$title $artist';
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

  static int _titleScore(String candidate, String title) {
    final name = _norm(candidate);
    final want = _norm(title);
    if (name.isEmpty || want.isEmpty) return 0;
    if (name == want) return 2;
    if (name.startsWith(want) || want.startsWith(name)) return 1;
    return 0;
  }

  static int _artistScore(List<String> candidates, String artist) {
    final want = _norm(artist);
    if (want.isEmpty || want == '未知歌手') return 0;
    final names = candidates.map(_norm).where((n) => n.isNotEmpty).toList();
    if (names.any((n) => n == want)) return 2;
    if (names.any((n) => n.contains(want) || want.contains(n))) return 1;
    return 0;
  }

  static String _norm(String value) => value
      .toLowerCase()
      .replaceAll(RegExp(r'[\s\-_/（）()【】\[\]·.,，。!！?？]'), '');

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
