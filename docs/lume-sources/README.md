# Lume 源规则镜像仓库

把整个目录推到任意静态托管（GitHub Pages / raw / jsDelivr / Gitee / 自己的 Nginx），
然后在 App 里「源规则 → 镜像地址」填 `lume-sources.json` 的地址，就能一键同步所有源。

## 结构

```
lume-sources.json          索引：列出所有规则
rules/
├─ radio-browser.json      Radio Browser 全球电台（免费、无 key）
└─ itunes-preview.json     iTunes 官方 30 秒试听（免费、无 key）
```

`lume-sources.json` 里 `url` 支持**相对路径**（相对索引文件所在地址），也支持绝对 URL。
所以 fork 之后什么都不用改，直接就能用。

## 加一条新源

1. 新建 `rules/your-source.json`：

```json
{
  "id": "your-source",
  "name": "我的源",
  "description": "一句话说明",
  "version": 1,
  "author": "你的名字",
  "kind": "api",
  "headers": { "User-Agent": "Lume/1.0" },
  "search": {
    "url": "https://api.example.com/search?q={keyword}&n={limit}",
    "items": "data.songs",
    "fields": {
      "id": "songId",
      "title": "title",
      "artist": "singer",
      "album": "albumName",
      "cover": "picUrl",
      "duration": "durationMs"
    }
  },
  "play": {
    "kind": "api",
    "url": "https://api.example.com/url?id={id}",
    "fields": { "url": "data[0].url" }
  }
}
```

2. 在 `lume-sources.json` 的 `sources` 里登记：

```json
{ "name": "我的源", "url": "rules/your-source.json", "version": 1, "author": "你" }
```

3. push，App 里点同步。

## 字段说明

| 键 | 说明 |
| --- | --- |
| `kind` | `api`（JSON 接口）或 `html`（网页 XPath 抓取） |
| `search.url` | 搜索地址，占位符：`{keyword}` `{limit}` `{page}` |
| `search.items` | 结果数组的路径，留空 = 响应根就是数组（`""`） |
| `search.fields` | 字段映射，值可以是 `a.b.c`、`list[0].x` 这样的 JSON 路径 |
| `play.url` | 取播放地址的地址，占位符：`{id}`（歌曲 id）`{title}` `{artist}` |
| `play.fields.url` | 播放直链在响应里的路径 |
| `headers` | 请求时附加的头（Referer / User-Agent 之类） |

`html` 类型的规则用 `items` 写 XPath 选条目，`fields` 的值写相对条目的 XPath。

## 注意

- 只有 `radio-browser` 和 `itunes-preview` 是公开、免费、无需授权的接口，所以内置在仓库里。
- 其它平台的规则请自行编写与使用，遵守目标站点的条款；规则里不要放账号 cookie / token。
- 规则里的 `version` 只是给你自己看的，App 每次同步按索引里的 `url` 覆盖本地同名规则。
