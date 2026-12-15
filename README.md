# Lume · 开源免费听歌 App（Android / iOS）

> **本项目由 DeepSeek（DSH Agent）全权制作。**
> 从选型调研、Fork 与改造、界面与交互设计、源规则引擎、歌词与播放链路、一起听协议与中继服务，
> 到图标、测试、构建与发布流水线，全部由 DeepSeek 完成；人类提出需求并进行验收。

Lume 是一款干净、免费、可以和朋友「一起听」的跨平台音乐播放器。一套 Flutter 代码同时支持
**Android** 与 **iOS**，没有广告、没有登录、没有会员墙：搜索、榜单、歌手页、播放、歌词、下载和
一起听都开箱即用，并支持像 Kazumi 镜像规则一样从 GitHub 直接同步音乐源规则。

**最新版本与更新日志请见 [GitHub Releases](https://github.com/XiaoC-pro/lume/releases)。**
每个版本的安装包（Android APK / iOS 未签名 IPA）与更新说明都发布在 Releases 页。

---

## 一、Lume 能做什么

### 首页与曲库

- **首页推荐**：热歌榜、新歌榜、飙升榜、原创榜等推荐货架，榜单曲目可直接播放。
- **QQ 音乐风格界面**：推荐页、搜索页、歌手页、播放页与底部播放条均按 QQ 音乐式的清晰布局打磨；
  支持深浅色主题与手机/平板自适应。
- **歌手页**：歌手头像、专辑/歌曲数量、全部歌曲列表；支持按**热度**或**时间**排序，可一键播放全部。
- **搜索**：支持搜索歌曲和歌手，点进歌手即可查看其全部歌曲；同一首歌只显示一条结果，列表只展示
  **歌名 + 歌手**，不显示来源，底层自动选择速度最快的可用音源。
- **自动换源**：音源失效、是试听片段或无法播放时自动切换下一个源；播放解析会把实际命中的版本
  写回歌曲，歌词、缓存和下载都以真正在播的版本为准。
- **网易云免费曲直连**：网易云榜单、歌手页与搜索里的免费歌曲（`fee=0/8`）直接走官方外链播放
  全曲；VIP 歌曲外链失效时由聚合器体检拦截并自动换其他源。

### 音质

- 支持无损 / 320K / 128K 音质选择；无损按音源能力解析，拿不到时自动沿音质链回退。
- 底部音质标签显示**实际拿到的音质**，并提示“当前音源暂不支持无损，已使用 320K”，不会显示
  一个没有生效的“成功”状态。

### 歌词

- AMLL Apple Music 风格逐字歌词与动效。
- 多源歌词兜底：**网易云、咪咕、酷狗、QQ 音乐、LRCLIB**，冷门外语歌也能补到歌词。
- 网易云与 QQ 命中时自动带出**翻译歌词**；双语歌词按时间差最近一对一配对，制作信息行不参与匹配，
  避免“第一句翻译错位”；歌词按播放版本和时长筛选，减少错版歌词。
- **倍速同步**：0.5x ~ 2.0x 倍速播放时歌词时钟按同一速率推进，切歌、拖动进度与变速都会立即
  重设锚点，避免“歌和词速度不一致”。
- 歌词缓存随歌词格式版本自动换代，旧缓存会失效并重新拉取。

### 一起听

- **同一 WiFi / 局域网**：房主开房自动显示 IP 与房号，客人填入即可加入；UDP 广播自动发现。
- **UU 加速器联机房**：把两台设备放进同一个虚拟局域网后，直接用上面的房主 IP + 房号加入；
  手动填写 `IP:端口` 或 `ws://IP:端口/ws` 都能正确解析。
- **跨网络**：内置免费公共 MQTT 服务器（如 EMQX、Mosquitto）可直接选择，也支持保存、切换、
  删除自建中继或自己的服务器地址；房主与房客选择同一个服务器即可跨网络一起听。
- 房主权威时钟与播放锚点、客人漂移自动纠偏；房客的播放 / 暂停 / 切歌 / 拖动进度命令交由房主
  统一执行后同步；房间设置变更同步、成员状态与房内聊天。

### 下载与本地

- 本地音乐扫描与播放、播放队列、后台播放与通知栏控制，支持倍速、定时关闭、均衡器与音效。
- **歌单增强（3.0.0）**：「歌单 → 导入」新增**分享链接导入**，粘贴 QQ 音乐或网易云音乐的
  歌单分享链接（含短链），一键解析并创建为本地歌单；也支持导入 `.cmpl` / `.cpl` / `.json`
  歌单文件与当前播放列表。
- 下载中心：下载音频、封面与歌词（LRC / 逐字）；iOS 侧使用封面图片 + `.lrc` 旁车文件，避免原生
  标签写入导致的闪退。
- 下载任务状态实时落盘，异常重启后不会出现崩溃循环。

### 源规则与自动更新

- 内置 9 个源规则（其中 4 个只做曲库/榜单索引），安装后即可使用，无需额外配置。
- **规则镜像**：填一个 JSON 索引地址即可一键从 GitHub / jsDelivr / 任意静态 CDN 同步全部源规则，
  规则更新不用发版；也支持自己维护镜像仓库。
- 内置规则版本升级时自动替换为新版本内容，并保留用户手动设置的启用状态。
- 规则为纯 JSON 声明式格式：支持 API（JSON 路径）与网页（XPath）两种解析方式，不要求用户写 JS。

---

## 二、内置音乐源

| 源 | 权重 | 说明 |
| --- | --- | --- |
| 网易云音乐（榜单/歌手/搜索） | 40 | 推荐榜单、歌手页曲库与搜索元数据；免费歌曲走官方外链播放全曲，VIP 自动换源 |
| QQ 音乐（推荐榜单） | 0 | 只提供元数据：热歌 / 新歌 / 飙升 / 流行指数 / 说唱榜 |
| QQ 音乐（搜索 + 解析） | 50 | 搜索并解析可播放音频 |
| 酷狗音乐 | 45 | 免费曲整首播放，含飙升榜 |
| 酷我音乐 | 40 | 免费曲完整播放，含热歌榜、短视频热歌榜 |
| 咪咕音乐 | 60 | 曲库索引与歌词兜底 |
| 网易云 / JOOX（GD 镜像） | 25 / 20 | 第三方聚合直链，支持多音质 |
| MyFreeMP3 曲库 | 5 | 元数据补充 |

> 榜单与歌手页使用元数据镜像，实际播放由聚合音源完成；官方 30 秒试听源等已移除。

---

## 三、源规则：像 Kazumi 镜像规则一样使用

App 里「源规则 → 镜像地址」填入一个 JSON 索引地址（例如仓库中的
`docs/lume-sources/lume-sources.json` 的 raw 地址或 jsDelivr 地址），即可一键同步全部规则。

**做自己的镜像源只需三步：**

1. Fork 或复制 `docs/lume-sources/` 到自己的仓库；
2. 在 `rules/` 里添加规则文件，并登记到 `lume-sources.json` 的 `sources` 数组；
3. 把 `lume-sources.json` 地址填入 App，用户点同步即可生效，无需发版。

规则格式示例（完整规则见 `docs/lume-sources/`）：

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
        "id": "data.songmid",
        "title": "data.songname",
        "artist": "data.singer[0].name",
        "album": "data.albumname",
        "cover": "data.albummid",
        "duration": "data.interval"
      }
    }
  ]
}
```

- 占位符：`{keyword}` `{limit}` `{id}` `{page}`。
- `items` 留空表示响应根就是数组；`fields` 支持 `list[0].a.b` 形式的 JSON 路径。
- 网页规则将 `kind` 改为 `html`，用 `xpath` 选择条目和字段即可。

---

## 四、一起听怎么连

1. **同一 WiFi（局域网）**：一台开房，另一台填房主 IP + 房号；自动发现，零服务器、延迟最低。
2. **UU 加速器联机房 / 联机加速器**：直接使用房主界面显示的虚拟网络 IP 与房号；支持解析
   `IP:端口` / `ws://IP:端口/ws`。
3. **跨网络（公共服务器或自建中继）**：
   - App 内置公共 MQTT 服务器选项，房主与房客选同一个服务器即可；
   - 也可以自建中继，只需转发很小的控制消息，音频由各端自行获取：

   ```bash
   cd server/lume-relay
   dart run lume_relay.dart --port 47830
   # 或者：docker compose up -d
   ```

   细节见 [server/lume-relay/README.md](server/lume-relay/README.md)。

同步逻辑：房主位置是唯一权威（epoch + seq + 锚点），定期广播；房客持续自检并在偏差过大时纠偏；
房客的播放控制交给房主执行后再广播，避免各放各的。房间聊天、成员列表与权限设置一并同步。

---

## 五、开源来源与致谢

Lume 把几个成熟开源项目的可用部分整合起来，并补齐它们缺少的能力：

| 角色 | 上游项目 | 取用与改造 |
| --- | --- | --- |
| **主体基座** | [Mint-Music](https://github.com/kingmuchen/Mint-Music)（Flutter，MIT） | 播放器内核、队列、歌词（AMLL）、本地音乐、设置与主题、插件壳；Fork 为 Lume 并重构品牌、源规则与一起听 |
| **规则哲学** | [Kazumi](https://github.com/Predidit/Kazumi)（Flutter，GPL-3.0） | 参考“规则即数据、可从 GitHub 镜像导入”的玩法，重写音乐版纯 JSON 规则 |
| **规则生态参照** | [LX Music](https://github.com/lyswhut/lx-music-desktop)、[MusicFree](https://github.com/maotoumao/MusicFree) | 参考搜索 / 直链 / 歌词的字段设计，改为声明式规则 |
| **一起听协议参照** | Kazumi syncplay、[Syncplay](https://syncplay.pl/) | 参考房间同步交互，重写为 Dart 协议，支持局域网、公共 MQTT 与中继 |
| **公网中继形态** | [alisten](https://github.com/dfwei/alisten) | 房间只转发控制消息、音频各自取流 |
| **音频与播放依赖** | media_kit、just_audio、audio_service、on_audio_query | 沿用 |
| **歌词渲染** | [AMLL](https://github.com/amll-dev/applemusic-like-lyrics) | 沿用 WebView 桥接 |

---

## 六、构建与开发

本地构建 Android 包（Windows）：

```bash
pwsh -ExecutionPolicy Bypass -File toolchain/build_apk.ps1
```

推送版本 tag 后，GitHub Actions 会自动构建 Android APK 与 iOS 未签名 IPA，并发布到 Releases：

```bash
git tag vX.Y.Z && git push gh vX.Y.Z
```

- `android`：Ubuntu + JDK 17 + Flutter → `Lume-X.Y.Z-Android.apk`
- `ios`：macOS + Xcode → `flutter build ios --no-codesign` → `Lume-X.Y.Z-ios.ipa`

未签名 IPA 可通过 AltStore / SideStore 自签安装；有开发者账号时可把证书接入 CI 生成签名包。

日常开发：

```bash
flutter pub get
flutter run -d <device>
flutter build apk --release
```

构建细节与踩坑记录见 [docs/BUILD.md](docs/BUILD.md)。CI 与本机共用插件补丁：
`toolchain/ci_patch_pubcache.py`（Linux/macOS）、`toolchain/patch_pubcache.ps1`（Windows）。

### 目录速查

```text
lib/features/together/        一起听（协议 / 控制器 / 局域网与 MQTT 传输 / 页面）
lib/features/lume_sources/    源规则引擎、镜像同步、聚合与歌词兜底
lib/features/player/          播放器、队列、歌词解析与渲染
assets/lume_sources/          内置初始源规则
server/lume-relay/            中继服务与烟测脚本
docs/lume-sources/            可 fork 的规则镜像
docs/BUILD.md                 构建与打包全流程
toolchain/                    构建辅助与插件补丁
```

---

## 七、许可

- 主体基于 [Mint-Music](https://github.com/kingmuchen/Mint-Music)（MIT）。
- 规则与一起听玩法参考 [Kazumi](https://github.com/Predidit/Kazumi)（仅参考思路）、
  [MusicFree](https://github.com/maotoumao/MusicFree)、[LX Music](https://github.com/lyswhut/lx-music-desktop)。
- 一起听协议参考 Syncplay / Kazumi syncplay；歌词渲染使用 AMLL。

App 本体按上游 MIT 许可分发；规则与品牌资源随仓库。
