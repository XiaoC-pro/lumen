/// 歌手名归一：同一个人的中文名和英文名合成一个「人」。
///
/// 聚合搜索时，网易云/酷狗给「周杰伦」，iTunes/QQ 给「Jay Chou」，
/// 不归一的话搜索页会出现两个头像，歌手页也只各显示一半的歌。
///
/// 显示名规则（用户要的）：
///  - 华语歌手显示中文名；
///  - 国外歌手保留英文名（表里没有英文对应时，谁出现的歌多用谁）。
class LumeArtistAliases {
  LumeArtistAliases._();

  /// 中文名 → 其它写法（全部小写比较）。
  static const Map<String, List<String>> _groupId = {
    '周杰伦': ['jay chou', 'jaychou', '周杰倫'],
    '陈奕迅': ['eason chan', 'eason'],
    '林俊杰': ['jj lin', 'lin junjie'],
    '邓紫棋': ['g.e.m.', 'gem', '鄧紫棋', 'deng ziqi'],
    '蔡依林': ['jolin tsai', 'jolin'],
    '王力宏': ['leehom wang', 'leehom'],
    '陶喆': ['david tao'],
    '张学友': ['jacky cheung', '張學友'],
    '刘德华': ['andy lau', '劉德華'],
    '五月天': ['mayday', '五月天 mayday'],
    '孙燕姿': ['stefanie sun', '孫燕姿'],
    '梁静茹': ['fish leong', '梁靜茹'],
    '薛之谦': ['joker xue', '薛之謙'],
    '李荣浩': ['ronghao li', '李榮浩'],
    '华晨宇': ['hua chenyu', '華晨宇'],
    '毛不易': ['mao buyi'],
    '汪苏泷': ['silence wang', '汪蘇瀧'],
    '许嵩': ['vae', '許嵩'],
    '朴树': ['pu shu', '樸樹'],
    '李宗盛': ['jonathan lee'],
    '罗大佑': ['lo ta-yu', '羅大佑'],
    '张国荣': ['leslie cheung', '張國榮'],
    '梅艳芳': ['anita mui', '梅艷芳'],
    '王菲': ['faye wong'],
    '那英': ['na ying'],
    '韩红': ['han hong', '韓紅'],
    '宋冬野': ['song dongye'],
    '赵雷': ['zhao lei', '趙雷'],
    '李健': ['li jian'],
    '田馥甄': ['hebe tien', 'hebe'],
    'S.H.E': ['s.h.e', 'she'],
    '周传雄': ['steve chou', '周傳雄'],
    '张信哲': ['jeff chang', '張信哲'],
    '动力火车': ['power station', '動力火車'],
    '信乐团': ['shin', '信樂團'],
    '飞儿乐团': ['f.i.r.', 'fir', '飛兒樂團'],
    '苏打绿': ['sodagreen', '蘇打綠'],
    '逃跑计划': ['escape plan', '逃跑計劃'],
    '万能青年旅店': ['omnipotent youth society', '萬能青年旅店'],
    '痛仰': ['miserable faith'],
    '新裤子': ['new pants', '新褲子'],
    '二手玫瑰': ['second hand rose'],
  };

  /// 英文写法 → 中文名（由 [_groupId] 反推）。
  static final Map<String, String> _aliasToCanonical = () {
    final map = <String, String>{};
    for (final entry in _groupId.entries) {
      map[_key(entry.key)] = entry.key;
      for (final alias in entry.value) {
        map[_key(alias)] = entry.key;
      }
    }
    return map;
  }();

  static String _key(String value) =>
      value.toLowerCase().replaceAll(RegExp(r'\s+'), ' ').trim();

  /// 归一后的显示名：表里有就用中文名（国外歌手本来就没有中文名，保持原样）。
  static String canonical(String name) {
    final key = _key(name);
    if (key.isEmpty) return name;
    final hit = _aliasToCanonical[key];
    if (hit != null) return hit;
    // “周杰伦 (Jay Chou)” / “Jay Chou / 周杰伦” 这种混合写法，取第一个能命中的片段。
    for (final part in name.split(RegExp(r'[/、,，()（）\[\]]'))) {
      final partKey = _key(part);
      if (partKey.isEmpty) continue;
      final partHit = _aliasToCanonical[partKey];
      if (partHit != null) return partHit;
    }
    return name.trim();
  }

  /// 这个名字的所有写法（含自己），用于「歌手页把同一个人的歌全搜一遍」。
  static List<String> variants(String name) {
    final canonicalName = canonical(name);
    final group = _groupId[canonicalName];
    if (group == null) return [name.trim()];
    return [canonicalName, ...group];
  }

  /// 两个名字是不是同一个人。
  static bool sameArtist(String a, String b) =>
      _key(canonical(a)) == _key(canonical(b));
}
