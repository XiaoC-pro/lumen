# Lumen 音乐源仓库

这是 Lumen 的公开规则目录，不是打进安装包的音源。应用首次启动时没有音乐源：打开
「设置 → 音乐源 → 音乐源规则」，选择分类后逐个点「添加」，或点「一键添加/更新所有源」。
规则、榜单、歌词匹配方式都在这里维护，应用只负责按仓库地址拉取。

镜像地址（默认三个依次回退：gh-proxy → raw.githubusercontent → jsDelivr）：

```
https://gh-proxy.com/https://raw.githubusercontent.com/XiaoC-pro/lumen/main/docs/lume-sources/lume-sources.json
https://raw.githubusercontent.com/XiaoC-pro/lumen/main/docs/lume-sources/lume-sources.json
https://cdn.jsdelivr.net/gh/XiaoC-pro/lumen@v1.0.2/docs/lume-sources/lume-sources.json
```

## 五类源

每个分类独立添加、独立更新、独立删除。删除仓库源后它仍留在仓库列表里可重新添加；
自己通过链接/JSON 添加的源删除后即从列表消失。

| 分类 | 作用 | 当前仓库条目 |
| --- | --- | --- |
| 音频源 `audio` | 解析直链并参与播放与搜索 | QQ音乐、酷狗音乐、酷我音乐、网易云音乐、网易云 GD 镜像、JOOX GD 镜像 |
| 搜索源 `search` | 绑定搜索结果里出现哪些平台，同名同歌手聚合去重 | QQ、酷狗、酷我、网易云搜索条目，咪咕曲库、MyFreeMP3 |
| 歌词源 `lyric` | 原文与外语翻译歌词来源 | 网易云（含翻译）、QQ音乐（含翻译）、酷狗、咪咕、LRCLIB 第三方兜底 |
| 推荐榜单源 `chart` | 发现页多榜单推荐，按来源出现次数取前 10 | 网易云榜单、QQ音乐巅峰榜、酷狗榜单、酷我榜单 |
| 歌手页源 `artist` | 绑定歌手资料与曲目来源，跨源按歌名/歌手合并 | 网易云歌手页 |

音频源按 `weight` 权重及解析成功率参与播放选用；网易云 VIP 或任何平台取不到直链时，
聚合器会依次尝试其它已添加的音频源。GD 镜像提供 320k / FLAC 无损质量映射。

## 目录结构

- `lume-sources.json`：索引（当前版本 14），每条有 `id`、`name`、`url`、`version`、`category`。
- `netease.json`、`qq.json`、`kugou.json`、`kuwo.json`、`gd-netease.json`、`gd-joox.json`：音频规则。
- `*-search.json`：只参与搜索展示的条目，播放仍交给音频源。
- `*-chart.json`、`netease-discover.json`、`qq-discover.json`：榜单货架。
- `netease-lyric.json`、`qq-lyric.json`、`kugou-lyric.json`、`migu-lyric.json`、`lrclib.json`：歌词来源。
- `netease-artist.json`：歌手页来源。

## 规则格式

```json
{
  "id": "your-source",
  "name": "我的音源",
  "category": "audio",
  "version": 1,
  "kind": "api",
  "weight": 30,
  "headers": { "User-Agent": "Lumen/1.0.0", "Referer": "https://example.com/" },
  "search": {
    "url": "https://api.example.com/search?q={keyword}&limit={limit}&page={page}",
    "items": "data.songs",
    "fields": { "id": "id", "title": "name", "artist": "singer", "album": "album", "cover": "pic", "duration": "duration" }
  },
  "play": { "kind": "api", "url": "https://api.example.com/url?id={id}", "fields": { "url": "data.url" } }
}
```

- `category`：`audio` / `search` / `lyric` / `chart` / `artist`。
- `metadataOnly: true`：只提供元数据，不负责播放；搜索分类即使只提供元数据也会显示。
- `weight`：音频选用优先级，数值越大越优先；各平台的优先级不受 UI 排序影响。
- `charts`：`id`、`title`、`url`、`items`、`fields` 的数组；榜单页合并同曲并计数选取。
- `artist`：可选歌手搜索地址模板；规则由对应聚合实现读取。
- `lyric`：`url`、`items`、`fields.lrc`、`fields.tlyric`；`{keyword}` 为“歌名 歌手”。
- `play.kind`：`api` / `template` / `regex`；`qualityMap` 可把 `128k`、`320k`、`flac` 映射到站点参数。
- `lume-sources.json` 的 `url` 支持相对路径与绝对地址。改完规则先提交并推送，再在应用内点「更新」或「一键添加/更新所有源」。

规则只使用公开接口，不放账号 Cookie 或私密 Token。第三方镜像可能随时变更，失效条目会在编辑时标记。
