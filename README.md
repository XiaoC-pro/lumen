# Lume · 开源免费听歌 App（Android / iOS）

一个干净、免费、能和朋友「一起听」的音乐播放器。Flutter 一套代码，安卓和 iOS 同源。
没有广告、没有登录、没有会员墙：能放什么，取决于你挂了哪些**源规则**。

**当前版本：`2.0.6`**
- 安卓：`Lume-2.0.6-Android.apk`
- iOS：`Lume-2.0.6-ios.ipa`（未签名，用 AltStore / SideStore / TrollStore 自签安装）
- 版本号统一使用数字语义化版本（`2.0.6`），不再使用 `c1`/`b2` 这类字母命名。

**2.0.6 更新**
- 修复翻译歌词的「第一句没有翻译、后面正常」问题：双语歌词合并不再按顺序贪心配对，而是按时间差最近一对一配对，并跳过「作词 / 作曲 / 编曲」等制作信息行。此前 00:00 的作词行会把 1 秒多后的第一句翻译抢走，导致正式歌词第一句没有翻译。
- 同一修复适用于网易云、QQ 等所有带翻译的歌词路径。

**2.0.5 更新**
- 修复《怪物》(YOASOBI) 这类歌从歌手页进入会播到 Live 版的问题：版本识别新增「音乐节 / 巡演 / 演唱会 / 音乐会 / 盛典 / 晚会 / 演出 / festival / tour / concert」等现场演出关键词，版本不一致的同名候选不再混用。
- 修复「一起听」在 UU 加速器联机房 / 局域网粘贴 `IP:端口`（或 `ws://IP:端口/ws`）时出现 `Invalid port` 错误：房主地址统一解析成干净的主机与端口。
- 一起听跨网络连接支持选择公共服务器：内置 EMQX / Mosquitto 免费公共 MQTT 服务器，也支持保存、切换、删除自建中继或自己的服务器地址；房主与房客选同一服务器即可跨网络一起听。
- 修复一起听的功能缺口：房主收到房客的播放 / 暂停 / 切歌 / 拖动进度命令后真正执行；房间设置变更（允许房客控制、房名）正确同步。
- 音质切换如实显示：切到「无损」但当前音源只能给 320K/128K 时，沿音质链回退并用实际拿到的音质更新底部标签，同时提示「当前音源暂不支持无损，已使用 320K」。
- 歌词兜底接入 QQ 音乐与 LRCLIB 歌词源（网易云 / 咪咕 / 酷狗 / QQ / LRCLIB），网易云与 QQ 命中时自动带出翻译歌词；歌词兜底按播放版本匹配，补充部分外语歌（如 SennaRin《IVORY TOWER》）的歌词。
- 歌词缓存 key 升级到 v4，之前的旧缓存自动失效并重新拉取带翻译的歌词。

**2.0.4 更新**
- 修复《三人游》这类「歌词与音频版本对不上」的问题：多源聚合的同一首歌可能混着原版、剪辑版、Live 版等不同时长的音频；此前播放解析直接选出最快的候选，歌词却按搜索列表那一条的时长去查，于是对不上。现在解析结果会把**实际命中播放的那个候选**的规则 / 曲目 id / 时长写回歌曲，歌词兜底、歌词缓存与下载歌词都以真正在播的版本为准。
- 聚合解析会过滤掉与歌曲时长相差超过 5 秒的同名候选（通常是剪辑版 / 错版）；确实没有同版本候选时才退回原逻辑，避免整首歌无源。
- 歌词缓存 key 升级到 v3（带上真实播放身份），旧的错版缓存自动失效；同一首歌换源成另一个时长版本后歌词会重新加载。
- 下载歌词（LRC / 逐字）对聚合源也走同一套歌词兜底，不再出现「聚合歌曲下载后没歌词」。

**2.0.3 更新**
- 修复 iOS 下载音乐后闪退、且打开 App 就继续下载再闪退的循环：iOS 跳过有崩溃风险的 AVFoundation 原生内嵌标签写入（保留同名封面图片和 `.lrc` 旁车文件），下载任务启动时立即把「下载中」状态落盘，崩溃重启后转为暂停，不再自动重下。
- 修复《罗生门》之后的歌词匹配补充：聚合歌曲缺少时长时，从同一首歌的其他源候选补齐时长/专辑/封面，网易云榜单规则补充 `duration` 字段，歌词候选时长过滤重新生效。
- 删除临时探针测试，补充元数据补齐单元测试。

**2.0.2 更新**
- 修复《三人游》（单依纯）歌词与音乐节奏不一致：歌词兜底现在按音频时长筛选同版本候选，酷狗歌词搜索同时带上时长与文件 hash，不再拿剪辑版 / Live 版歌词。
- 修复《罗生门（Follow）》（梨冻紧 / Wiz_H张子豪）播放提示“无源”并自动切歌：歌手匹配支持别名包含（如「张子豪」与「Wiz_H张子豪」），QQ 音源重新命中可播放的 M4A 320k 版本。
- Lume 聚合歌的歌词缓存升级到新一代 key，旧版缓存的错误歌词自动失效。

**2.0.1 更新**
- 修复切歌后旧请求覆盖播放器、仍然播放上一首歌的问题（播放器音源切换串行化 + 请求过期检查）。
- 修复歌曲匹配错歌：原版 / Live / 伴奏 / 翻唱 / Remix 等版本分别匹配、不再合并，歌手必须真实匹配。
- 开始支持无损音质：GD JOOX 源按所选音质解析（FLAC / 320k / 128k），无损失败自动回退 320k。
- QQ 音乐继续走公共解析接口（VIP 曲目可出 320k AAC，含歌词）。

> 本项目由 **DeepSeek（DSH agent）** 全程驱动开发：选型调研、Fork 与改造、一起听协议与实现、
> 源规则引擎、中继服务、图标、构建流水线，均在人与 Agent 的对话中完成。

---

## 一、这个 App 是怎么来的：整合了哪些开源项目

Lume 不是一个从零写起的播放器，而是把几个成熟开源项目的「能用的部分」拼起来，
再把它们缺的那块补上。

| 角色 | 上游项目 | 我们取用了什么 | 改了什么 |
| --- | --- | --- | --- |
| **主体基座** | [Mint-Music](https://github.com/kingmuchen/Mint-Music)（Flutter，MIT） | 播放器内核、队列、歌词（AMLL）、本地音乐扫描、设置与主题体系、插件壳 | Fork 出 `lume` 分支：换品牌/图标/包名，接入源规则引擎与一起听，修 AGP 9 构建链 |
| **规则哲学** | [Kazumi](https://github.com/Predidit/Kazumi)（Flutter，GPL-3.0） | 「规则即数据」的思路：用户可写规则、可从 GitHub 一键**镜像导入**、规则与客户端解耦 | 不复制其代码，按同一套思路重写音乐版规则格式（API/HTML 双模式 + JSON 索引镜像） |
| **规则生态参照** | [LX Music](https://github.com/lyswhut/lx-music-desktop)、[MusicFree](https://github.com/maotoumao/MusicFree) | 自定义源插件的字段设计与用户预期（搜索/取直链/歌词三段式） | 改用纯 JSON 声明式规则，不需要用户写 JS，可被任意 CDN 静态托管 |
| **一起听协议参照** | Kazumi 的 syncplay 实现、[Syncplay](https://syncplay.pl/) | 房主权威时钟、guest 漂移纠偏、房内聊天的交互范式 | 重写为 Dart 端到端协议（epoch + seq + anchor），并加了局域网自发现与公网中继两种传输 |
| **公网中继形态** | [alisten](https://github.com/dfwei/alisten) 等自建房间服务 | 「房间只转发控制消息、音频各自取流」的低带宽模型 | 用零依赖单文件 Dart 重写，300 行，可 docker 一把梭 |
| **音频/播放依赖** | media_kit、just_audio、audio_service、on_audio_query | 播放、后台、通知栏、媒体库 | 沿用，未改 |
| **歌词渲染** | [AMLL](https://github.com/amll-dev/applemusic-like-lyrics) | 逐字歌词与动效 | 沿用其 WebView 桥 |

一句话：**播放器是 Mint-Music 的，规则与一起听的玩法是 Kazumi 的，实现是这一版新写的。**

---

## 二、功能

| | |
| --- | --- |
| 播放 | 本地文件、在线流、播放队列、歌词、后台播放与通知栏控制 |
| 源规则 | 网页解析（XPath）与 API 解析（JSON 路径）两种规则，可一键从 GitHub/任意静态地址**镜像导入** |
| 一起听 | 同一首歌同一进度，房主权威同步、漂移自动纠偏、房内聊天、成员状态 |
| 搜索 | 9 个内置源聚合搜索（其中 4 个只做曲库索引），同一首歌只出一条（歌名 + 歌手，不标源），点结果直接放 |
| 歌手页 | 歌手资料与曲目镜像网易云，「热度 / 时间」两套排序也用网易云的；网易云没收录的歌手自动退回多源搜索（QQ 音乐等在列） |
| 首页推荐 | 推荐货架镜像网易云（热歌榜 / 新歌榜 / 飙升榜 / 原创榜）和 QQ 音乐（热歌榜 / 新歌榜 / 飙升榜 / 流行指数 / 说唱榜），播放走非官方音源；规则里 `charts` 想加几个加几个，酷狗/酷我的榜也在 |
| 挑源 | 按权重 + 实测延迟挑最快的源，直链先体检，试听/失效自动换下一个 |
| 界面 | Material 3、深浅色、手机/平板自适应 |

## 三、「一起听」怎么连

三种模式，按场景选：

1. **同一 WiFi（局域网）** —— 一台开房，另一台填 IP + 房号。零配置、零服务器、延迟最低。
   房主界面会显示本机局域网 IP，并同时用 UDP 广播（`_lume-room._tcp`）做自动发现。
2. **UU 加速器 / 联机加速器** —— 直接用模式 1。这类加速器（UU、奇游等）的「联机房」本质是把
   两台设备拉进同一个虚拟局域网，虚拟网卡之间可以直接用小流量互连，所以填对方在虚拟网络里的
   IP 就能连上。开房的手机在 App 里会显示自己的局域网 IP，用那个就行。
3. **跨网络（公网中继）** —— 房主点「用中继开房」拿房号，房客填同一个中继地址 + 房号。
   中继只转发几百字节的控制消息，音频各自去源站取流，所以带宽几乎为零，一台 1 核小鸡能扛几百个房间：

   ```bash
   cd server/lume-relay
   dart run lume_relay.dart --port 47830      # 需要 Dart 3.x，或先 dart compile exe
   # 或者：docker compose up -d
   ```

   细节见 [server/lume-relay/README.md](server/lume-relay/README.md)。

同步逻辑：房主的播放位置是唯一权威（`PlaybackAnchor`：epoch + seq + 位置 + 播放状态 + 时间戳），
每 2.5 秒推一次；房客每 400ms 自查一次，偏差超过 250ms 就 `seek` 纠偏；房客的播放/暂停/切歌会以
`room_command` 发给房主，由房主统一执行再广播，避免各放各的。

## 四、源规则：像 Kazumi 镜像规则一样用

App 里「源规则 → 镜像地址」填一个 JSON 索引地址
（`https://raw.githubusercontent.com/<你>/lume-sources/main/lume-sources.json` 或 jsDelivr/CDN），
就能一键同步全部源。

**做自己的镜像源只需要三步：**

1. Fork 或复制 `docs/lume-sources/` 到你自己的仓库；
2. 在 `rules/` 里加你的规则文件，再登记到 `lume-sources.json` 的 `sources` 数组；
3. 把 `lume-sources.json` 的地址填进 App。改完 push，用户点同步就生效 —— App 不用发版。

规则长这样（完整的见 `docs/lume-sources/`，这里用 QQ 推荐榜单规则节选）：

```json
{
  "id": "qq-discover",
  "name": "QQ音乐（推荐榜单）",
  "version": 1,
  "kind": "api",
  "weight": 0,
  "metadataOnly": true,
  "cover": "https://y.qq.com/music/photo_new/T002R300x300M000{cover}.jpg",
  "charts": [
    {
      "id": "qq-hot",
      "title": "QQ音乐热歌榜",
      "url": "https://c.y.qq.com/v8/fcg-bin/fcg_v8_toplist_cp.fcg?topid=26&num={limit}&format=json&page=detail&song_begin=0&song_num={limit}&tpl=3&inCharset=utf8&outCharset=utf-8",
      "items": "songlist",
      "fields": {
        "id": "data.songmid", "title": "data.songname", "artist": "data.singer[0].name",
        "album": "data.albumname", "cover": "data.albummid", "duration": "data.interval"
      }
    }
  ]
}
```

- 占位符：`{keyword}` `{limit}` `{id}` `{page}`
- `items` 留空表示响应根就是数组；`fields` 里写 JSON 路径，支持 `list[0].a.b`
- 网页源把 `kind` 换成 `html`，用 `xpath` 选条目和字段即可

**内置的源（装完就能听，不用配任何东西）：**

| 源 | 权重 | 能放什么 |
| --- | --- | --- |
| 网易云音乐（榜单/歌手） | 0 | 只出元数据（`metadataOnly`）：首页四个网易云榜单 + 歌手页热度/最新排序，不放音频 |
| QQ音乐（推荐榜单） | 0 | 只出元数据（`metadataOnly`）：热歌/新歌/飙升/流行指数/说唱 5 个榜单，播放走非官方音源 |
| QQ音乐（搜索 + 解析） | 50 | smartbox 搜歌拿到 mid，xunhuisi 解析完整 m4a（含多数 VIP 歌，如周杰伦/知我） |
| 酷狗音乐 | 45 | 全曲库免费曲给整首，付费曲无直链时自动换源；带「飙升榜」 |
| 酷我音乐 | 40 | 免费曲给完整 128kbps mp3；带「热歌榜」「短视频热歌榜」 |
| 咪咕音乐（曲库索引） | 60 | 只出元数据（`metadataOnly`）：华语曲库搜索，也做歌词兜底 |
| 网易云 / JOOX（GD 镜像） | 25 / 20 | 第三方聚合 320k 直链，免费无 key |
| MyFreeMP3 曲库 | 5 | 只补元数据（`metadataOnly`） |

> 官方接口源（网易云搜索+outer 外链、iTunes 30 秒试听、Radio Browser 电台）已经移除：
> 榜单与歌手页继续镜像网易云/QQ，实际播放走酷我/酷狗/GD 这些非官方音源。

同一首歌多个源都有时，列表里**只显示一条**（歌名 + 歌手，不标源）；
播放时只从能放整首的源里按实测延迟竞速，拿到直链先体检（HEAD/Range 探真实长度），
判定是 30 秒试听或不可达就**自动换下一个源**。榜单曲目也走同一条链路：
先按歌名 + 歌手去非官方音源里找，找不到才退下一个源。

## 五、出包：本地 + GitHub Actions

本地产安卓包（Windows）：

```bash
pwsh -ExecutionPolicy Bypass -File toolchain/build_apk.ps1
# 产物：build/app/outputs/flutter-apk/app-release.apk → Lume-2.0.6-Android.apk
```

**iOS 不需要 Mac**：推 tag 就会由 GitHub Actions 的 `macos-latest` 构建未签名 IPA 并发布 Release。

```bash
git tag v2.0.6 && git push gh v2.0.6
```

流水线（[.github/workflows/build.yml](.github/workflows/build.yml)）跑两个 job：
- `android`：ubuntu + JDK 17 + Flutter 3.50.3 → `Lume-2.0.6-Android.apk`
- `ios`：macos + Xcode → `flutter build ios --no-codesign` → 打包 `Lume-2.0.6-ios.ipa`

未签名 IPA 通过 AltStore / SideStore（自签 7 天）或 TrollStore（免签）安装；
有开发者账号的话把证书塞进 CI 即可直接出可安装签名包。

## 六、开发

```bash
flutter pub get
flutter run -d <device>
flutter build apk --release
```

构建细节与踩过的坑（AGP 9 / Lint / 插件清单 / 签名 / SDK 组件）见 [docs/BUILD.md](docs/BUILD.md)。
CI 与本机共用同一份插件补丁：`toolchain/ci_patch_pubcache.py`（Linux/macOS）、
`toolchain/patch_pubcache.ps1`（Windows）。

## 七、目录速查

```
lib/features/together/        一起听（domain 协议 / application 控制器 / data 传输 / presentation 页面）
lib/features/lume_sources/    源规则引擎、镜像同步、规则目录
lib/features/player/          播放器与队列
assets/lume_sources/          内置初始源规则（首次启动自动导入）
server/lume-relay/            中继服务 + 烟测脚本
docs/lume-sources/            可 fork 的规则镜像仓库
docs/BUILD.md                 构建与打包全流程
toolchain/                    插件补丁 + 本地构建脚本
```

## 八、许可与致谢

- 主体基于 [Mint-Music](https://github.com/kingmuchen/Mint-Music)（MIT）
- 规则与一起听的玩法参照 [Kazumi](https://github.com/Predidit/Kazumi)（GPL-3.0，仅参考思路未复制代码）、
  [MusicFree](https://github.com/maotoumao/MusicFree)、[LX Music](https://github.com/lyswhut/lx-music-desktop)
- 一起听协议参考 Syncplay / Kazumi syncplay
- 歌词渲染 [AMLL](https://github.com/amll-dev/applemusic-like-lyrics)

App 本体按上游 MIT 许可分发；规则与品牌资源随仓库。
