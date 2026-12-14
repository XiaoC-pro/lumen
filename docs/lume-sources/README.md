# Lume 音乐源规则镜像仓

把整个目录推到任意静态托管（GitHub Pages / raw / jsDelivr / Gitee / 自己的 Nginx），
然后在 App 里「设置 → 音乐源 → 镜像地址」填 `lume-sources.json` 的地址，就能一键同步全部源。

内置的 12 个源在安装包里也有一份（首次启动播种、升级时自动补新增的），
不联网也能直接用；镜像同步的作用是**升级规则**和**换成别人的规则集**。

## 内置源一览

| 源 | 文件 | 权重 | 说明 |
| --- | --- | --- | --- |
| 网易云音乐（榜单/歌手） | `netease-discover.json` | 0 | `metadataOnly`：首页四个网易云榜单 + 歌手页热度/最新排序，本身不放音频 |
| 酷狗音乐 | `kugou.json` | 45 | 移动端免签名接口，全曲库；付费曲接口不给直链，会自动换源；带「飙升榜」 |
| 酷我音乐 | `kuwo.json` | 40 | 免费曲目给完整 128kbps mp3；带「热歌榜」「短视频热歌榜」 |
| 网易云音乐（官方接口） | `netease-open.json` | 38 | 网页版官方搜索 + `song/media/outer/url` 外链 |
| 网易云音乐（备用） | `netease-outer.json` | 35 | 第三方聚合搜索 + 官方外链 |
| QQ 音乐 | `vkeys-qq.json` | 30 | VIP 试听由 `rejectIf` 当场拦掉，只留完整直链 |
| 网易云（GD 镜像） | `gd-netease.json` | 25 | 搜索 + 320k 直链，免费无 key |
| JOOX（GD 镜像） | `gd-joox.json` | 20 | 港台曲库偏多 |
| iTunes 试听 | `itunes-cn.json` | 10 | Apple 30 秒试听 + 中港台榜单，只在别的源都放不了时兜底 |
| Radio Browser 电台 | `radio-browser.json` | 10 | 全球网络电台直播流 |
| MyFreeMP3 曲库 | `myfreemp3.json` | 5 | 只补元数据（`metadataOnly`），本身没有直链 |
| HTML 站点模板 | `template-html.json` | 0 | 停用状态：复制一份改成任意网页站的抓取规则 |

同一首歌多源命中时列表里只显示一条（歌名 + 歌手，不标源），
播放时按 `weight` 和实测延迟挑源，拿到直链先过**体检器**（HEAD/Range 探真实长度），
判定为 30 秒试听或不可达就自动换下一个源。

## 结构

```
lume-sources.json        索引：列出所有规则（version 6）
kugou.json               酷狗
kuwo.json                酷我（含两个榜单货架）
netease-open.json        网易云官方接口
netease-outer.json       网易云备用
vkeys-qq.json            QQ 音乐
gd-netease.json          GD 镜像网易云
gd-joox.json             GD 镜像 JOOX
itunes-cn.json           iTunes 试听 + 榜单
radio-browser.json       电台
myfreemp3.json           曲库元数据
template-html.json       HTML 抓取模板
```

`lume-sources.json` 里 `url` 支持**相对路径**（相对索引文件所在地址），也支持绝对 URL。

## 加一条新源

1. 新建 `your-source.json`：

```json
{
  "id": "your-source",
  "name": "我的源",
  "description": "一句话说明",
  "version": 1,
  "author": "你的名字",
  "kind": "api",
  "weight": 30,
  "headers": { "User-Agent": "Lume/1.0", "Referer": "https://example.com/" },
  "search": {
    "url": "https://api.example.com/search?q={keyword}&n={limit}&p={page}",
    "items": "data.songs",
    "fields": {
      "id": "songId",
      "title": "title",
      "artist": "singer",
      "album": "albumName",
      "cover": "picUrl",
      "duration": "duration"
    }
  },
  "play": {
    "kind": "api",
    "url": "https://api.example.com/url?id={id}",
    "fields": { "url": "data[0].url" },
    "rejectIf": { "data[0].quality": ["试听", "付费"] }
  },
  "charts": [
    {
      "id": "my-hot",
      "title": "我的热歌榜",
      "url": "https://api.example.com/rank?limit={limit}",
      "items": "data.list",
      "fields": { "id": "songId", "title": "title", "artist": "singer" }
    }
  ]
}
```

2. 在 `lume-sources.json` 的 `sources` 里登记：

```json
{ "name": "我的源", "url": "your-source.json", "version": 1, "author": "你" }
```

3. push，App 里点同步。

## 字段说明

| 键 | 说明 |
| --- | --- |
| `kind` | `api`（JSON 接口）、`html`（网页抓取）或 `hybrid` |
| `weight` | 排序/挑源权重，越大越优先（酷狗 45 > 酷我 40 > …） |
| `metadataOnly` | `true` = 只提供搜索元数据、不提供直链（如 MyFreeMP3） |
| `jsonLoose` | `true` = 兼容单引号伪 JSON（酷我这类接口） |
| `search.url` | 搜索地址，占位符：`{keyword}` `{limit}` `{page}` `{page0}` `{offset}` |
| `search.items` | 结果数组路径，留空 = 响应根就是数组 |
| `search.fields` | 字段映射，值支持 `a.b.c`、`list[0].x` 这样的路径 |
| `play.kind` | `api`（再请求一次接口）/ `template`（直接拼地址）/ `regex`（从网页正则抓） |
| `play.url` | 取播放地址的地址，占位符：`{id}` `{title}` `{artist}` |
| `play.fields.url` | 直链在响应里的路径 |
| `play.rejectIf` | 命中关键词就当「拿不到直链」，例 `{"quality":["试听","付费"]}` |
| `play.referer` / `headers` | 取直链时附加的头 |
| `charts` | 首页推荐货架：`id` `title` `url` `items` `fields` `cover` |

## 注意

- 规则里不要放账号 cookie / token；所有内置源都是公开接口。
- 站点改版后规则会失效，改完 push 再在 App 里同步即可，不用发新版。
