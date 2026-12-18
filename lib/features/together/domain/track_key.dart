import '../../../core/utils/song_title_match.dart';

/// 跨音源曲目标识。
///
/// 一起听房间里，房主和房客可能用的是完全不同的音源插件：
/// 房主的 `song.id` 可能是 `netease:186016`，房客那边根本没有这个 id。
/// 所以房间里传递的永远不是插件内部 id，而是由「标题 + 歌手」规范化出来的
/// [TrackKey]，房客拿到后用它在自己的音源里做二次匹配。
///
/// 规范化规则（顺序很重要，任一步变化都会破坏兼容性，改动需同时升 [version]）：
///  1. 全角转半角，统一小写；
///  2. 去掉版本/合作括号内容（`(Live)`、`【伴奏】`、`feat. xxx`）；
///     外语歌名的翻译括号（如《夜に駆ける（向夜晚奔去）》）保留内容，
///     避免与原版互串；v2 起使用 SongTitleMatcher 的统一词表；
///  3. 去掉所有空白、标点与符号，只保留字母数字与汉字；
///  4. 标题额外去掉常见后缀（`- live`、`remix`、`伴奏`… 已在第 2 步处理大半）。
class TrackKey {
  TrackKey._();

  /// 规范化算法版本。算法一旦变动必须 +1，否则新旧版本房主/房客会互相匹配失败。
  static const int version = 2;

  static final RegExp _braces = RegExp(r'\{[^}]*\}');
  static final RegExp _versionMarkers = RegExp(
    r'(?:feat\.?|ft\.|prod\.|live|remix|instrumental|伴奏|纯音乐|翻唱|cover|'
    r'demo|acoustic|edit|version|版|'
    r're-?record(?:ed|ing)?|重录|重録|再録|remaster)',
    caseSensitive: false,
  );
  // 保留假名与谚文，否则纯日文/韩文歌名归一化后变成空串，房间里无法匹配。
  // 该调整只影响原本会被清空的字符，不改已有中文/英文歌的 key。
  static final RegExp _nonWord = RegExp(
    r'[^0-9a-z\u3040-\u30ff\u3400-\u4dbf\u4e00-\u9fff\uac00-\ud7af]+',
  );

  /// 全角字符转半角，避免同一首歌因为输入法差异被当成两首。
  static String _toHalfWidth(String input) {
    final buffer = StringBuffer();
    for (final rune in input.runes) {
      if (rune == 0x3000) {
        buffer.write(' ');
      } else if (rune >= 0xFF01 && rune <= 0xFF5E) {
        buffer.writeCharCode(rune - 0xFEE0);
      } else {
        buffer.writeCharCode(rune);
      }
    }
    return buffer.toString();
  }

  /// 规范化单个字段。空值统一返回空串，调用方据此做降级匹配。
  static String normalize(String? input, {bool dropVersionMarkers = false}) {
    if (input == null || input.isEmpty) return '';
    var text = _toHalfWidth(input).toLowerCase();
    // 版本/合作括号剥成空格；翻译括号保留内容（共享统一词表）。
    text = SongTitleMatcher.stripVersionAndCollabBrackets(text);
    // 花括号不在共享括号表内，整体剥掉。
    text = text.replaceAll(_braces, ' ');
    // 括号删掉后残留的 `- live` 之类尾巴，用显式标记词再削一遍。
    if (dropVersionMarkers) {
      text = text.replaceAll(_versionMarkers, ' ');
    }
    text = text.replaceAll(_nonWord, '');
    return text;
  }

  /// 生成曲目 key。歌手可能为空（本地文件很常见），此时只用标题，
  /// 但会把 `artistMissing` 状态带进 key，避免和「有歌手」的版本互串。
  static String build({required String title, String? artist}) {
    final t = normalize(title, dropVersionMarkers: true);
    final a = normalize(artist);
    if (t.isEmpty) return '';
    return a.isEmpty ? 'v$version|t:$t' : 'v$version|t:$t|a:$a';
  }

  /// 宽松匹配：全 key 相等，或标题相同且任一方缺歌手。
  static bool looseEquals(String a, String b) {
    if (a.isEmpty || b.isEmpty) return false;
    if (a == b) return true;
    final at = a.split('|t:').last.split('|a:').first;
    final bt = b.split('|t:').last.split('|a:').first;
    final aHasArtist = a.contains('|a:');
    final bHasArtist = b.contains('|a:');
    if (at != bt) return false;
    return !aHasArtist || !bHasArtist;
  }
}

/// 时长容差判定。
///
/// 同一首歌在不同音源里的时长常差 1–3 秒（片头彩铃、无损裁切），
/// 但「Live 版 / 伴奏版」通常差 10 秒以上，用它来区分版本。
class TrackDurationMatcher {
  TrackDurationMatcher._();

  static const int absoluteToleranceMs = 4000;
  static const double relativeTolerance = 0.04;

  static bool close(int aMs, int bMs) {
    if (aMs <= 0 || bMs <= 0) return true; // 任一方缺时长，不参与判定
    final diff = (aMs - bMs).abs();
    if (diff <= absoluteToleranceMs) return true;
    final base = aMs > bMs ? aMs : bMs;
    return diff / base <= relativeTolerance;
  }
}
