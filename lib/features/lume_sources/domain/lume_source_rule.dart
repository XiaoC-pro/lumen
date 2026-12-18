import 'dart:convert';

/// Lume 源规则（和 Kazumi 的动漫源规则一个思路：一份 JSON 描述站点怎么搜、
/// 怎么拿播放地址，不需要写代码就能加源）。
///
/// 三种形态：
///  * `api`  —— 站点本身有 JSON 接口，用 [RuleSearch.items] 指定数组位置，
///               字段用 JSON 路径取值；
///  * `html` —— 站点只有网页，用 CSS 选择器抓列表（`a.title@text`、
///               `img@src` 这种写法，`@text` 取文本，`@属性名` 取属性）；
///  * `hybrid` —— 搜用 CSS、播用接口（或反过来），两段各自声明。
///
/// 播放地址解析（[RulePlay]）支持：
///  * `api`：请求 JSON，按 [RulePlay.fields] 里的路径取直链；
///  * `regex`：请求网页（或详情页），用正则第 1 组抓直链；
///  * `template`：直接由模板拼出来（有些站点的直链是纯参数）。
class LumeSourceRule {
  const LumeSourceRule({
    required this.id,
    required this.name,
    required this.search,
    required this.play,
    this.description = '',
    this.version = 1,
    this.author = '',
    this.kind = RuleKind.api,
    this.category = LumeSourceCategory.audio,
    this.headers = const {},
    this.vars = const {},
    this.coverTemplate = '',
    this.enabled = true,
    this.charts = const [],
    this.artistSearch = '',
    this.metadataOnly = false,
    this.weight = 0,
    this.jsonLoose = false,
    this.qualityMap = const {},
    this.lyric = const RuleLyric(),
    this.fromCatalog,
  });

  /// 所有 Lume 规则源的 sourceId 都以这个前缀开头，避免和 LX/Ceru 插件撞车。
  static const String idPrefix = 'lume:';

  final String id;
  final String name;
  final String description;
  final int version;
  final String author;
  final RuleKind kind;

  /// 源的用途分类。聚合层按分类决定这个源参与哪条链路：
  /// 音频源进搜索/播放，搜索源只进搜索结果，歌词源只在歌词兜底时用，
  /// 榜单源上首页货架，歌手页源进歌手页聚合。
  final LumeSourceCategory category;
  final Map<String, String> headers;

  /// 规则级变量，比如 `{"source": "netease"}`，会在模板里替换 `{source}`。
  final Map<String, String> vars;

  /// 封面地址模板，支持 `{cover}` 与 `{id}`，留空则用搜索结果的原始封面值。
  final String coverTemplate;
  final bool enabled;
  final RuleSearch search;
  final RulePlay play;

  /// 榜单 / 推荐货架：首页「推荐」直接从这些地址拉列表（iTunes 榜单这类
  /// 公开接口最典型）。空表示这个源不提供推荐。
  final List<RuleChart> charts;

  /// 歌手搜索地址模板（可选）。留空则用 [search] 的地址，把歌手名当关键词。
  final String artistSearch;

  /// 只当元数据源：能搜、能进曲库，但不负责解析直链（网盘索引站这种）。
  /// 聚合层会把它排在可播放源后面，只有别的源搜不到时才露出来。
  final bool metadataOnly;

  /// 排序权重，越大越靠前（默认 0）。用来把「真·全曲」源摆在试听源之前。
  final int weight;

  /// 接口返回的是单引号伪 JSON（酷我 `r.s` 这种），解析前先做一次宽松转换。
  final bool jsonLoose;

  /// 应用音质名（`128k` / `320k` / `flac`）到源接口参数的映射，
  /// 例如 GD JOOX 用 `{"128k":"128","320k":"320","flac":"999"}`。
  /// 播放地址模板里用 `{quality}` 引用。
  final Map<String, String> qualityMap;

  /// 歌词段（歌词源专用）：描述怎么按「歌名 歌手」搜歌词、
  /// 原文（lrc）与翻译（tlyric）分别在响应的哪个字段。
  /// 老规则没有这段时为空。
  final RuleLyric lyric;

  /// 规则来源（仅本地状态，不写进对外导出的规则 JSON）：
  /// * `true`  —— 从仓库安装/更新，允许「更新」；
  /// * `false` —— 用户手动通过链接或 JSON 添加，重命名为「规则N」，不参与更新；
  /// * `null`  —— 旧版本持久化的规则，首次在线匹配目录时按仓库来源迁移。
  final bool? fromCatalog;

  String get sourceId => '$idPrefix$id';

  static LumeSourceRule? tryParse(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      return LumeSourceRule.fromJson(Map<String, dynamic>.from(decoded));
    } catch (_) {
      return null;
    }
  }

  factory LumeSourceRule.fromJson(Map<String, dynamic> json) {
    final search = json['search'];
    final play = json['play'];
    if (search is! Map || play is! Map) {
      throw const FormatException('规则缺少 search / play 段');
    }
    final rawId = json['id']?.toString() ?? '';
    final name = json['name']?.toString() ?? '';
    if (name.isEmpty) throw const FormatException('规则缺少 name');
    return LumeSourceRule(
      id: rawId.isNotEmpty
          ? rawId
          : name.hashCode.toRadixString(16).replaceAll('-', ''),
      name: name,
      description: json['description']?.toString() ?? '',
      version: json['version'] is int
          ? json['version'] as int
          : int.tryParse(json['version']?.toString() ?? '') ?? 1,
      author: json['author']?.toString() ?? '',
      kind: RuleKind.parse(json['kind']?.toString()),
      category: LumeSourceCategory.parse(
        json['category']?.toString(),
        legacy: json,
      ),
      headers: _stringMap(json['headers']),
      vars: _stringMap(json['vars']),
      coverTemplate: json['cover']?.toString() ?? '',
      enabled: json['enabled'] is bool ? json['enabled'] as bool : true,
      artistSearch: json['artist']?.toString() ?? '',
      charts: [
        if (json['charts'] is List)
          for (final item in json['charts'] as List)
            if (item is Map)
              RuleChart.fromJson(Map<String, dynamic>.from(item)),
      ],
      search: RuleSearch.fromJson(Map<String, dynamic>.from(search)),
      play: RulePlay.fromJson(Map<String, dynamic>.from(play)),
      metadataOnly: json['metadataOnly'] is bool
          ? json['metadataOnly'] as bool
          : false,
      weight: json['weight'] is int
          ? json['weight'] as int
          : int.tryParse(json['weight']?.toString() ?? '') ?? 0,
      jsonLoose: json['jsonLoose'] is bool ? json['jsonLoose'] as bool : false,
      qualityMap: _stringMap(json['qualityMap']),
      lyric: json['lyric'] is Map
          ? RuleLyric.fromJson(Map<String, dynamic>.from(json['lyric'] as Map))
          : const RuleLyric(),
      fromCatalog: json['_fromCatalog'] is bool
          ? json['_fromCatalog'] as bool
          : null,
    );
  }

  Map<String, dynamic> toJson({bool includeLocalState = true}) => {
    'id': id,
    'name': name,
    if (description.isNotEmpty) 'description': description,
    'version': version,
    if (author.isNotEmpty) 'author': author,
    'kind': kind.wireName,
    'category': category.wireName,
    if (headers.isNotEmpty) 'headers': headers,
    if (vars.isNotEmpty) 'vars': vars,
    if (coverTemplate.isNotEmpty) 'cover': coverTemplate,
    if (artistSearch.isNotEmpty) 'artist': artistSearch,
    if (metadataOnly) 'metadataOnly': true,
    if (weight != 0) 'weight': weight,
    if (jsonLoose) 'jsonLoose': true,
    if (qualityMap.isNotEmpty) 'qualityMap': qualityMap,
    if (lyric.url.isNotEmpty) 'lyric': lyric.toJson(),
    if (charts.isNotEmpty)
      'charts': charts.map((chart) => chart.toJson()).toList(growable: false),
    'enabled': enabled,
    'search': search.toJson(),
    'play': play.toJson(),
    if (includeLocalState && fromCatalog != null) '_fromCatalog': fromCatalog,
  };

  LumeSourceRule copyWith({
    String? id,
    String? name,
    bool? enabled,
    LumeSourceCategory? category,
    bool? fromCatalog,
  }) => LumeSourceRule(
    id: id ?? this.id,
    name: name ?? this.name,
    description: description,
    version: version,
    author: author,
    kind: kind,
    category: category ?? this.category,
    headers: headers,
    vars: vars,
    coverTemplate: coverTemplate,
    enabled: enabled ?? this.enabled,
    charts: charts,
    artistSearch: artistSearch,
    search: search,
    play: play,
    metadataOnly: metadataOnly,
    weight: weight,
    jsonLoose: jsonLoose,
    qualityMap: qualityMap,
    lyric: lyric,
    fromCatalog: fromCatalog ?? this.fromCatalog,
  );

  static Map<String, String> _stringMap(Object? raw) {
    if (raw is! Map) return const {};
    return raw.map((key, value) => MapEntry(key.toString(), value.toString()));
  }

  static Map<String, List<String>> _listMap(Object? raw) {
    if (raw is! Map) return const {};
    return {
      for (final entry in raw.entries)
        entry.key.toString(): _stringList(entry.value),
    };
  }

  static List<String> _stringList(Object? raw) {
    if (raw is List) {
      return [
        for (final item in raw)
          if (item != null && item.toString().isNotEmpty) item.toString(),
      ];
    }
    if (raw == null) return const [];
    final single = raw.toString();
    return single.isEmpty ? const [] : [single];
  }
}

/// 源的用途分类。
enum LumeSourceCategory {
  /// 音频源：能搜、能解析直链，进搜索结果与播放解析。
  audio,

  /// 搜索源：绑定搜索结果显示哪些来源（相同项仍会合并）。
  search,

  /// 歌词源：按「歌名 歌手」搜歌词与翻译，只在歌词兜底链路里用。
  lyric,

  /// 推荐榜单源：提供 `charts` 货架，上首页推荐位。
  chart,

  /// 歌手页源：参与歌手页的聚合搜索。
  artist;

  String get wireName => name;

  String get label => switch (this) {
    LumeSourceCategory.audio => '音频源',
    LumeSourceCategory.search => '搜索源',
    LumeSourceCategory.lyric => '歌词源',
    LumeSourceCategory.chart => '推荐榜单源',
    LumeSourceCategory.artist => '歌手页源',
  };

  static LumeSourceCategory parse(String? value, {Map? legacy}) {
    switch (value) {
      case 'audio':
        return LumeSourceCategory.audio;
      case 'search':
        return LumeSourceCategory.search;
      case 'lyric':
        return LumeSourceCategory.lyric;
      case 'chart':
        return LumeSourceCategory.chart;
      case 'artist':
        return LumeSourceCategory.artist;
    }
    // 老规则没有 category 字段：按内容推断，保证存量规则行为不变。
    if (legacy != null) {
      if (legacy['lyric'] is Map) return LumeSourceCategory.lyric;
      final metadataOnly = legacy['metadataOnly'];
      if (metadataOnly is bool && metadataOnly) {
        final charts = legacy['charts'];
        if (charts is List && charts.isNotEmpty) {
          // 网易云榜单镜像这类：只供货架内容不供直链 → 榜单源。
          return LumeSourceCategory.chart;
        }
        return LumeSourceCategory.search;
      }
    }
    return LumeSourceCategory.audio;
  }
}

/// 歌词段。`items` 为空表示响应本身就是数组；`fields.lrc` / `fields.tlyric`
/// 写 JSON 路径（`lrc.lyric` 这种）。
class RuleLyric {
  const RuleLyric({
    this.url = '',
    this.method = 'GET',
    this.body = '',
    this.items = '',
    this.fields = const {},
  });

  final String url;
  final String method;
  final String body;
  final String items;
  final Map<String, String> fields;

  bool get isEmpty => url.isEmpty;

  factory RuleLyric.fromJson(Map<String, dynamic> json) => RuleLyric(
    url: json['url']?.toString() ?? '',
    method: (json['method']?.toString() ?? 'GET').toUpperCase(),
    body: json['body']?.toString() ?? '',
    items: json['items']?.toString() ?? '',
    fields: LumeSourceRule._stringMap(json['fields']),
  );

  Map<String, dynamic> toJson() => {
    'url': url,
    if (method != 'GET') 'method': method,
    if (body.isNotEmpty) 'body': body,
    if (items.isNotEmpty) 'items': items,
    if (fields.isNotEmpty) 'fields': fields,
  };
}

/// 一条榜单货架（首页「推荐」用）。字段映射写法和 [RuleSearch.fields] 一样。
class RuleChart {
  const RuleChart({
    required this.id,
    required this.title,
    required this.url,
    this.items = '',
    this.fields = const {},
    this.cover = '',
  });

  /// 货架 id，页面之间靠它区分（同一规则里唯一）。
  final String id;

  /// 货架标题，比如「热歌榜」。
  final String title;

  /// 拉列表的地址，支持 `{limit}` 之类占位。
  final String url;

  /// 列表在 JSON 里的路径，留空表示响应本身就是数组。
  final String items;

  final Map<String, String> fields;

  /// 货架封面（可选），留空则用第一首歌的封面。
  final String cover;

  factory RuleChart.fromJson(Map<String, dynamic> json) => RuleChart(
    id: json['id']?.toString() ?? json['title']?.toString() ?? 'chart',
    title: json['title']?.toString() ?? '榜单',
    url: json['url']?.toString() ?? '',
    items: json['items']?.toString() ?? '',
    fields: LumeSourceRule._stringMap(json['fields']),
    cover: json['cover']?.toString() ?? '',
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'url': url,
    if (items.isNotEmpty) 'items': items,
    if (fields.isNotEmpty) 'fields': fields,
    if (cover.isNotEmpty) 'cover': cover,
  };
}

enum RuleKind {
  api,
  html,
  hybrid;

  String get wireName => name;

  static RuleKind parse(String? value) {
    switch (value) {
      case 'html':
        return RuleKind.html;
      case 'hybrid':
        return RuleKind.hybrid;
      default:
        return RuleKind.api;
    }
  }
}

/// 搜索段。`items` 为空表示响应本身就是数组（公共 API 常见）。
class RuleSearch {
  const RuleSearch({
    required this.url,
    this.method = 'GET',
    this.body = '',
    this.items = '',
    this.fields = const {},
  });

  final String url;
  final String method;
  final String body;

  /// api：JSON 路径（`data.list` 这种）；html：每一条的 CSS 选择器。
  final String items;

  /// 字段映射：`id` / `title` / `artist` / `album` / `cover` / `duration` /
  /// `detail`（详情页地址，html 形态常用）。html 取值写 `选择器@text` 或
  /// `选择器@href`；api 形态写 JSON 路径。
  final Map<String, String> fields;

  factory RuleSearch.fromJson(Map<String, dynamic> json) => RuleSearch(
    url: json['url']?.toString() ?? '',
    method: (json['method']?.toString() ?? 'GET').toUpperCase(),
    body: json['body']?.toString() ?? '',
    items: json['items']?.toString() ?? '',
    fields: LumeSourceRule._stringMap(json['fields']),
  );

  Map<String, dynamic> toJson() => {
    'url': url,
    'method': method,
    if (body.isNotEmpty) 'body': body,
    if (items.isNotEmpty) 'items': items,
    if (fields.isNotEmpty) 'fields': fields,
  };
}

enum PlayKind { api, regex, template }

/// 播放地址解析段。
class RulePlay {
  const RulePlay({
    required this.kind,
    required this.url,
    this.method = 'GET',
    this.body = '',
    this.fields = const {},
    this.regex = '',
    this.referer = '',
    this.headers = const {},
    this.rejectIf = const {},
  });

  final PlayKind kind;
  final String url;
  final String method;
  final String body;

  /// `api` 形态：直链在 JSON 里的路径，默认取 `url`。
  final Map<String, String> fields;

  /// `regex` 形态：从网页里抓直链的正则（第 1 组为地址）。
  final String regex;

  /// 有些站点要求 Referer，留空则用规则里的 `url` 的 origin。
  final String referer;
  final Map<String, String> headers;

  /// 前端拦截条件：解析出来的 JSON 里某个字段命中关键词就当作「拿不到直链」。
  ///
  /// 写法和 [fields] 一样用 JSON 路径，值是关键词数组，例如
  /// `{"quality": ["试听", "付费"]}` —— 用来挡掉「VIP 只能试听」这类接口。
  final Map<String, List<String>> rejectIf;

  factory RulePlay.fromJson(Map<String, dynamic> json) {
    final kindText = json['kind']?.toString();
    final fields = LumeSourceRule._stringMap(json['fields']);
    final regex = json['regex']?.toString() ?? '';
    final PlayKind kind;
    if (kindText == 'regex' || (kindText == null && regex.isNotEmpty)) {
      kind = PlayKind.regex;
    } else if (kindText == 'template') {
      kind = PlayKind.template;
    } else {
      kind = PlayKind.api;
    }
    return RulePlay(
      kind: kind,
      url: json['url']?.toString() ?? '',
      method: (json['method']?.toString() ?? 'GET').toUpperCase(),
      body: json['body']?.toString() ?? '',
      fields: fields.isEmpty ? const {'url': 'url'} : fields,
      regex: regex,
      referer: json['referer']?.toString() ?? '',
      headers: LumeSourceRule._stringMap(json['headers']),
      rejectIf: LumeSourceRule._listMap(json['rejectIf']),
    );
  }

  Map<String, dynamic> toJson() => {
    'kind': kind.name,
    'url': url,
    if (method != 'GET') 'method': method,
    if (body.isNotEmpty) 'body': body,
    if (kind == PlayKind.api) 'fields': fields,
    if (regex.isNotEmpty) 'regex': regex,
    if (referer.isNotEmpty) 'referer': referer,
    if (headers.isNotEmpty) 'headers': headers,
    if (rejectIf.isNotEmpty)
      'rejectIf': {
        for (final entry in rejectIf.entries) entry.key: entry.value,
      },
  };
}
