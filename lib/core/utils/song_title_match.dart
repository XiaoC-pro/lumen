/// 歌名「括号内容分类」与「版本识别」共享工具。
///
/// 要解决的问题：`baseTitle` 早期实现会无条件剥掉所有括号内容，导致
/// 《爆弾魔》和《爆弾魔（Re-Recording）》被当成同一首歌合并；而外语歌
/// 括号里常常是曲名的翻译（如《夜に駆ける（向夜晚奔去）》），同样会被
/// 误合并。规则改为：
/// - 括号内容命中版本词表（Live / 伴奏 / Remix / 重录 / Acoustic …）
///   → 视为「版本变体」，剥掉后可与原曲归并；
/// - 括号内容是 feat. / with / vs 等合作标注 → 剥掉；
/// - 其余括号内容（多为外语歌名的翻译或别名）→ 保留为歌曲身份的一部分，
///   与原曲视为不同的 key（方向安全：只会「少合并」，不会「误合并」）。
library;

class SongTitleMatcher {
  SongTitleMatcher._();

  /// 全角/半角中英方圆括号（不含花括号）。
  static final RegExp bracketPattern = RegExp(r'[\(\[（【][^\)\]）】]*[\)\]）】]');

  /// 合作者标注：feat. / ft. / prod. / with / vs
  static final RegExp collabPattern = RegExp(
    r'\bfeat\.?|\bft\.|\bprod\.|\bwith\b|\bvs\b',
    caseSensitive: false,
  );

  static String bracketInner(String bracket) =>
      bracket.replaceAll(RegExp(r'^[\(\[（【]|[\)\]）】]$'), '').trim();

  /// 括号内容是否为「版本描述」或「合作标注」。
  static bool isVersionOrCollabBracket(String inner) {
    final content = inner.trim();
    if (content.isEmpty) return true;
    return versionSignature(content).isNotEmpty ||
        collabPattern.hasMatch(content);
  }

  /// 只剥离「版本描述」与「合作者」括号；翻译/别名括号保留内容
  /// （去掉括号字符本身）。
  static String stripVersionAndCollabBrackets(String text) {
    return text.replaceAllMapped(bracketPattern, (match) {
      final inner = bracketInner(match.group(0) ?? '');
      if (isVersionOrCollabBracket(inner)) return ' ';
      return inner;
    });
  }

  /// 版本标签：原版为空串；Live / 伴奏 / 翻唱 / Remix / 重录 / Acoustic
  /// / Edit 等各自成组。
  /// 只扫描括号内、连字符后的后缀和末尾词，避免把 "Live Forever" 这类
  /// 正常歌名误判成 Live 版本。
  static String versionSignature(String raw) {
    var text = raw.toLowerCase().trim();
    text = text
        .replaceAll('（', '(')
        .replaceAll('）', ')')
        .replaceAll('【', '[')
        .replaceAll('】', ']')
        .replaceAll('《', ' ')
        .replaceAll('》', ' ');
    final tags = <String>{};

    void scan(String segment) {
      final s = segment.toLowerCase();
      // 音乐节 / 艺术节 / 巡演 / 音乐会 / 晚会等现场演出也算 Live 版本，
      // 否则「怪物 (2023云思妙想音乐艺术节洛杉矶站)」这类标题会被当成原版。
      if (RegExp(
        r'\blive\b|现场|演唱会|综艺|声生不息|音乐现场|'
        r'音乐节|艺术节|音乐艺术节|巡回|巡演|音乐会|音乐盛典|盛典|'
        r'晚会|歌会|演出|\bconcert\b|\bfestival\b|\btour\b|\bshowcase\b',
      ).hasMatch(s)) {
        tags.add('live');
      }
      if (RegExp(
        r'伴奏|纯音乐|无人声|消音|卡拉ok|ktv|karaoke|instrumental|\binst\b|\binst\.',
      ).hasMatch(s)) {
        tags.add('inst');
      }
      if (RegExp(r'\bcover\b|翻唱|翻自|翻版').hasMatch(s)) {
        tags.add('cover');
      }
      if (RegExp(r'\bremix\b|\bdj\b|混音|重混').hasMatch(s)) {
        tags.add('remix');
      }
      if (RegExp(r'\bdemo\b').hasMatch(s)) tags.add('demo');
      if (RegExp(r'加速|\bspeed ?up\b|\bsped up\b').hasMatch(s)) {
        tags.add('speedup');
      }
      if (RegExp(r'降速|\bslow(?:ed)? ?down\b').hasMatch(s)) {
        tags.add('slowed');
      }
      if (RegExp(r'降调|升调|变速|变调').hasMatch(s)) tags.add('pitch');
      if (RegExp(r'试听|片段|剪辑|\bpreview\b|\bsnippet\b').hasMatch(s)) {
        tags.add('preview');
      }
      if (RegExp(
        r'钢琴版|吉他版|\bpiano version\b|\bguitar version\b',
      ).hasMatch(s)) {
        tags.add('arrangement');
      }
      // 重录 / 重制 / 再録：Re-Recording、Remastered 一类（此前漏判，
      // 导致《爆弾魔（Re-Recording）》与《爆弾魔》被误合并）。
      if (RegExp(
        r're-?record(?:ed|ing)?|重录|重録|再録|再录音|重制|\bremaster(?:ed)?\b',
      ).hasMatch(s)) {
        tags.add('rerecord');
      }
      if (RegExp(r'\bacoustic\b|\bunplugged\b|不插电').hasMatch(s)) {
        tags.add('acoustic');
      }
      // 泛化版本词：Radio Edit / Ver. / Version / Bootleg。
      if (RegExp(
        r'\bbootleg\b|\bradio edit\b|\bver\.|\bversion\b|\bedit\b',
      ).hasMatch(s)) {
        tags.add('edit');
      }
    }

    for (final match in bracketPattern.allMatches(text)) {
      final content = match.group(0) ?? '';
      scan(bracketInner(content));
    }
    final withoutBrackets = text.replaceAll(bracketPattern, ' ').trim();
    // "歌名 - Live" / "歌名 Live" 这类后缀
    final dashMatch = RegExp(r'\s*[-–—]\s*(.+)$').firstMatch(withoutBrackets);
    if (dashMatch != null) scan(dashMatch.group(1) ?? '');
    final tokens = withoutBrackets
        .split(RegExp(r'\s+'))
        .where((token) => token.isNotEmpty)
        .toList();
    if (tokens.length > 1) scan(tokens.last);
    // 紧贴歌名的中文后缀：三人游伴奏 / 三人游现场版
    final attached = RegExp(
      r'(?:live版|remix版|demo版|伴奏|纯音乐|现场版?|伴奏版?|dj版?|加速版?|降调版?|升调版?|翻唱版?|重录版?|再録|重制版?|原声版?|acoustic版?)$',
    ).firstMatch(withoutBrackets);
    if (attached != null) scan(attached.group(0) ?? '');
    final list = tags.toList()..sort();
    return list.join('+');
  }

  /// 用于比较的歌名主体：剥离版本/合作括号（翻译括号保留内容）、
  /// 版本后缀和标点。
  static String baseTitle(String raw) {
    var text = raw.toLowerCase();
    text = stripVersionAndCollabBrackets(text);
    final dash = RegExp(r'\s*[-–—]\s*').firstMatch(text);
    if (dash != null) {
      text = text.substring(0, dash.start);
    }
    text = text.replaceAll(
      RegExp(
        r'\s*(?:\blive\b|\bremix\b|\bdemo\b|\binst\.?\b|\binstrumental\b|\bcover\b|\bkaraoke\b|\bktv\b|\bacoustic\b|\bunplugged\b|re-?record(?:ed|ing)?|\bremaster(?:ed)?\b|伴奏|纯音乐|现场版?|伴奏版?|dj版?|加速版?|降调版?|升调版?|翻唱版?|重录版?|重制版?|再録)\s*$',
      ),
      '',
    );
    text = text.replaceAll(RegExp(r"""[\s\-_·・.,;:"'!?~《》]"""), '');
    return text.trim();
  }
}
