import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:mintmusic/features/player/domain/models/song.dart';

import '../domain/lume_source_rule.dart';
import 'lume_source_repository.dart';

/// 涓€娆℃瓕璇嶅厹搴曟煡璇㈢殑缁撴灉锛氬師鏂?+ 缃戞槗浜戠炕璇戯紙鏈夊垯甯︼級銆?
class LumeLyricBundle {
  const LumeLyricBundle({this.lrc, this.tlyric});

  final String? lrc;
  final String? tlyric;
}

/// 缁欍€屾垜浠嚜宸辩殑婧愩€嶈ˉ姝岃瘝銆?
///
/// 鑱氬悎鍑烘潵鐨勬瓕锛坄lx['lumeRuleId']` 鏈夊€硷級id 鏄悇绔欑偣鑷繁鐨勭紪鍙凤紝
/// 鍘熺増姝岃瘝閾捐矾鎸?id 鍘绘煡浼氬叏閮ㄨ惤绌猴紝琛ㄧ幇灏辨槸銆屽ぇ閮ㄥ垎姝屾病姝岃瘝銆嶃€?
/// 杩欓噷鏀规垚**鎸夋瓕鍚?+ 姝屾墜**鍘诲嚑瀹舵瓕璇嶅簱骞跺彂鏌ユ壘锛屾寜浼樺厛绾у彇缁撴灉锛?
/// 缃戞槗浜戯紙甯︾炕璇戯級鈫?鍜挄 鈫?閰风嫍 鈫?QQ 闊充箰 鈫?LRCLIB銆?
///
/// 鍖归厤瑙勫垯鏁呮剰鏀剁揣锛氭瓕鍚嶈瀵瑰緱涓娿€佹瓕鎵嬩篃瑕佸寰椾笂锛堚墺3 鍒嗭級鎵嶇畻鍛戒腑锛?
/// 鍚﹀垯銆屽憡鐧芥皵鐞冦€嶄細琚埆浜虹炕鍞辩殑姝岃瘝椤舵帀銆?
class LumeLyricLookup {
  LumeLyricLookup({
    http.Client? client,
    this.timeout = const Duration(seconds: 8),
  }) : _client = client ?? http.Client();

  final http.Client _client;
  final Duration timeout;

  /// 鍛戒腑鎵€闇€鏈€浣庡垎锛堟瓕鍚嶄竴鑷?2 鍒?+ 姝屾墜涓€鑷?2 鍒?/ 閮ㄥ垎涓€鑷?1 鍒嗭級銆?
  static const int _minScore = 3;

  /// 鐭簬杩欎釜闀垮害鐨勩€屾瓕璇嶃€嶅熀鏈兘鏄函闊充箰鍗犱綅锛屽畞鍙綋娌℃湁銆?
  static const int _minChars = 60;

  /// 姝岃瘝鐗堟湰涓庨煶棰戞椂闀垮厑璁哥殑璇樊锛堟绉掞級锛氬悓涓€棣栨瓕鐨勬瓕璇嶅€欓€夊父鏉ヨ嚜
  /// 涓嶅悓鐗堟湰锛堝師鐗?/ 鍓緫 / Live锛夛紝鏃堕暱宸お澶у氨璇存槑涓嶆槸鍚屼竴鐗堛€?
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
    'User-Agent': 'Lumen/1.0.0 (https://github.com/XiaoC-pro/lume)',
  };

  /// 鏄惁璇ョ敱鏈被鍏滃簳锛氬彧鏈夎仛鍚堟簮鐨勬瓕鎵嶉渶瑕併€?
  static bool appliesTo(Song song) {
    final source = song.source?.toLowerCase() ?? '';
    if (source.startsWith('lume:')) return true;
    final lx = song.lx;
    if (lx == null) return false;
    final ruleId = lx['lumeRuleId'];
    if (ruleId is String && ruleId.isNotEmpty) return true;
    return lx['lumeChart'] == true;
  }

  /// 杩斿洖 LRC 鏂囨湰锛屾嬁涓嶅埌灏?null銆?
  Future<String?> lrcFor(Song song) async {
    final bundle = await lyricsFor(song);
    return bundle?.lrc;
  }

  /// 杩斿洖姝岃瘝锛堝惈缃戞槗浜戠炕璇戯級锛屾嬁涓嶅埌灏?null銆?
  Future<LumeLyricBundle?> lyricsFor(Song song) async {
    final title = song.title.trim();
    if (title.isEmpty) return null;

    // 鎾斁瑙ｆ瀽鍚庯紝姝屾洸宸茬粡璁板綍浜嗗疄闄呭懡涓殑闊抽骞冲彴涓庢洸鐩?id銆傚厛鐢ㄨ繖涓?
    // 鐪熷疄韬唤鍙栧搴斿钩鍙扮殑姝岃瘝锛堢綉鏄撲簯 / QQ锛夛紝鎷垮埌灏辫繑鍥烇紝閬垮厤鍚屽悕涓嶅悓
    // 鐗堟湰锛堝師鐗?/ Live / 绮鹃€夛級鐨勬瓕璇嶈鎼滅储缁撴灉娣风敤銆傚彇涓嶅埌鏃剁収鏃ц蛋涓嬮潰鐨?
    // 鎼滅储鍏滃簳锛屼繚鎸佸師鏈夎涓恒€?
    final boundFuture = _guard(() => _fromBoundSource(song));
    // 鎵€鏈夋簮骞跺彂鍙戝嚭璇锋眰锛屾寜浼樺厛绾у彇绗竴涓懡涓殑锛氱綉鏄撲簯浼樺厛锛屼絾涓嶄細琚?
    // 鎱㈡簮鎷栧埌瓒呮椂锛堝闈?lyric_controller 鎬昏秴鏃?12s锛夈€?
    final neteaseFuture = _guard(() => _fromNetease(song, title));
    final others = <Future<LumeLyricBundle?>>[
      _guard(() => _fromMigu(song, title)),
      _guard(() => _fromKugou(song, title)),
      _guard(() => _fromQq(song, title)),
      _guard(() => _fromLrclib(song, title)),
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
    // 鐢ㄦ埛娣诲姞鐨勬瓕璇嶆簮鎺掑湪鍐呯疆婧愬墠闈細瀹冧滑鏄敤鎴疯嚜宸辨寫鐨勭涓夋柟璇嶅簱锛?
    // 鍛戒腑浜嗗氨鐢紱娌″懡涓啀钀藉埌鍐呯疆鐨勫挭鍜?閰风嫍/QQ/LRCLIB銆?
    final artist = song.artist.trim();
    final keyword = artist.isEmpty || artist == '鏈煡姝屾墜'
        ? title
        : '$title $artist';
    final fromRules = await _guard(() => _fromRuleSources(keyword));
    if (fromRules != null) return fromRules;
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

  /// 閫愪釜灏濊瘯銆屾瓕璇嶆簮銆嶅垎绫讳笅鐨勫凡鍚敤瑙勫垯锛氭寜銆屾瓕鍚?姝屾墜銆嶆悳璇嶏紝
  /// 鍝潯鍏堢粰鍑洪潪绌烘瓕璇嶅氨鐢ㄥ摢鏉°€?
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

  /// 鎸夋挱鏀捐В鏋愬悗鐨勭湡瀹炲钩鍙版洸鐩?id 绮剧‘鍙栬瘝锛涘彧鏀寔鑳界ǔ瀹氱洿杩炴瓕璇嶇殑
  /// 骞冲彴锛屽彇涓嶅埌鎴栨瓕璇嶅お鐭氨杩斿洖 null锛屼氦缁欐悳绱㈠厹搴曘€?
  Future<LumeLyricBundle?> _fromBoundSource(Song song) async {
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
    if (_neteaseRuleIds.contains(ruleId) &&
        RegExp(r'^\d+$').hasMatch(trackId)) {
      bundle = await _fetchNeteaseLyric(trackId);
    } else if (ruleId == 'qq' && !RegExp(r'\s').hasMatch(trackId)) {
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
  // 缃戞槗浜戯紙甯︾炕璇?tlyric锛?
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
  // 鍜挄锛堟悳绱㈡帴鍙ｇ洿鎺ョ粰 lyricUrl锛屼竴姝ュ埌浣嶏級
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
  // 閰风嫍锛堜袱璺筹細search 鈫?download锛宑ontent 鏄?base64锛?
  // ---------------------------------------------------------------------------

  Future<LumeLyricBundle?> _fromKugou(Song song, String title) async {
    final buffer = StringBuffer(
      'https://krcs.kugou.com/search?ver=1&man=yes&client=mobi'
      '&keyword=${_keyword(song, title)}',
    );
    // 甯︿笂闊抽鏃堕暱/閰风嫍鏂囦欢 hash 鑳借閰风嫍鐩存帴缁欏嚭瀵瑰簲杩欎竴鐗堢殑姝岃瘝锛?
    // 鍚﹀垯鍚屽悕姝岀殑鍓緫鐗堛€丩ive 鐗堛€佸畬鏁寸増姝岃瘝浼氭贩鍦ㄥ€欓€夐噷涓旇繑鍥炰笉绋冲畾銆?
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
  // QQ 闊充箰锛堟悳绱?songmid 鈫?姝岃瘝 fcg锛屾湁 trans 瀛楁鏃堕『甯﹀甫涓婏級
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
  // LRCLIB锛堝厤璐瑰紑鏀炬瓕璇嶅簱锛屾捣澶栨洸搴撴瘮鍥藉唴鎺ュ彛鍏級
  // ---------------------------------------------------------------------------

  Future<LumeLyricBundle?> _fromLrclib(Song song, String title) async {
    final artist = song.artist.trim();
    final search = await _getJson(
      Uri.https('lrclib.net', '/api/search', {
        'track_name': _coreTitle(title),
        if (artist.isNotEmpty && artist != '鏈煡姝屾墜') 'artist_name': artist,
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
  // 鍏叡锛氬€欓€夋墦鍒?+ 鍙栨渶鍍忕殑閭ｄ唤
  // ---------------------------------------------------------------------------

  /// 鍦ㄦ寜鍒嗘暟鎺掑ソ鐨勫€欓€夐噷鎸戜竴浠芥瓕璇嶏細鍏堣澶熷垎锛屽啀鐪嬮暱搴︼紙瓒婂畬鏁磋秺濂斤級銆?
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
      if (scoreOf(item, song, title) < _minScore) continue; // 宸叉寜鍒嗘暟鎺掕繃锛屽悗闈㈠彧浼氭洿浣?
      final ms = _candidateDurationMs(item);
      if (wantMs != null &&
          ms != null &&
          (ms - wantMs).abs() > _durationToleranceMs) {
        continue; // 鍚岀被姝屽悕姝屾墜浣嗘椂闀垮涓嶄笂锛堝壀杈戠増/Live 姝岃瘝锛夛紝涓㈡帀
      }
      eligible.add(item);
    }
    if (eligible.isEmpty) return null;
    if (wantMs != null) {
      // 鍒嗘暟鐩稿悓鐨勫€欓€夐噷锛屾椂闀挎槑纭寰椾笂鐨勪紭鍏堜簬鏃堕暱鏈煡鐨勩€?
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
      if (tries > 3) break; // 鏈€澶氳瘯 3 涓€欓€夛紝鍒妸姝岃瘝璇锋眰鎷栨垚绉掔骇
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
      if (bestLrc != null && bestLrc.length > 600) break; // 宸茬粡鎷垮埌瀹屾暣姝岃瘝锛屾敹宸?
    }
    if (bestLrc == null && bestTlyric == null) return null;
    return LumeLyricBundle(lrc: bestLrc, tlyric: bestTlyric);
  }

  /// 鍊欓€夋瓕璇嶇殑鏃堕暱锛堟绉掞級锛涙帴鍙ｄ笉缁欐垨鏍煎紡涓嶅鏃惰繑鍥?null銆?
  /// 鏈変簺鎺ュ彛缁欑锛堝 119锛夛紝鏈変簺缁欐绉掞紙濡?119902锛夛紝鎸夋暟鍊奸噺绾у尯鍒嗐€?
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

  /// 0 = 鏃堕暱瀵瑰緱涓婏紱1 = 鏃堕暱鏈煡锛? = 宸茬煡浣嗗涓嶄笂銆?
  static int _durationRank(Map item, int wantMs) {
    final ms = _candidateDurationMs(item);
    if (ms == null) return 1;
    return (ms - wantMs).abs() <= _durationToleranceMs ? 0 : 2;
  }

  static String _keyword(Song song, String title) {
    final artist = song.artist.trim();
    final query = artist.isEmpty || artist == '鏈煡姝屾墜' ? title : '$title $artist';
    return Uri.encodeQueryComponent(query);
  }

  /// 2 鍒嗭細姝屽悕瀹屽叏涓€鑷达紱鍐嶅姞 2 鍒嗭細姝屾墜瀹屽叏涓€鑷达紱鍔?1 鍒嗭細姝屾墜閮ㄥ垎鍖呭惈銆?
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

  /// 鍘绘帀鎷彿閲岀殑鐗堟湰/feat 鏍囨敞涓庛€?- xxx銆嶅悗缂€锛岀敤浜庢瓕鍚嶆瘮杈冿細
  /// `IVORY TOWER (feat. SennaRin)` 鈫?`IVORY TOWER`銆?
  static String _coreTitle(String raw) {
    var text = raw;
    text = text.replaceAll(RegExp(r'[\(\[锛堛€怾[^\)\]锛夈€慮*[\)\]锛夈€慮'), ' ');
    text = text.replaceAll(RegExp(r'\s*[-鈥撯€擼\s*.*$'), ' ');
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

  static const String _artistSplit = r'[/銆?&;]|\s+(?:feat\.?|ft\.?|x|vs\.?)\s+';

  static List<String> _artistNames(String raw) {
    if (raw.trim() == '鏈煡姝屾墜') return const [];
    return raw
        .split(RegExp(_artistSplit, caseSensitive: false))
        .map(_norm)
        .where((n) => n.isNotEmpty && n != '鏈煡姝屾墜')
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
    RegExp(r'[\s\-_/锛堬級()銆愩€慭[\]路.,锛屻€?锛?锛焆'),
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
