# Lume · 开源免费听歌 App（Android / iOS）

一个干净、免费、能和朋友「一起听」的音乐播放器。Flutter 一套代码，安卓和 iOS 同源。
没有广告、没有登录、没有会员墙：能放什么，取决于你挂了哪些**源规则**。

```
lume/
├─ src/                    Flutter App（fork 自 Mint-Music）
├─ server/lume-relay/      「一起听」公网中继（零依赖单文件 Dart）
└─ docs/lume-sources/      示例源规则仓库（可以直接推到 GitHub 当镜像用）
```

## 功能

| | |
| --- | --- |
| 播放 | 本地文件、在线流、播放队列、歌词、后台播放与通知栏控制 |
| 源规则 | 网页解析（XPath）与 API 解析（JSON 路径）两种规则，可一键从 GitHub/任意静态地址**镜像导入** |
| 一起听 | 同一首歌同一进度，房主权威同步、漂移自动纠偏、房内聊天、成员状态 |
| 搜索 | 多源聚合搜索，结果带源标签 |
| 界面 | Material 3、深浅色、手机/平板自适应 |

## 「一起听」怎么连

三种模式，按场景选：

1. **同一 WiFi（局域网）** —— 一台开房，另一台填 IP + 房号。零配置、零服务器、延迟最低。
2. **UU 加速器 / 联机加速器** —— 直接用模式 1。这类加速器（UU、奇游等）的「联机房」本质是把两台设备拉进同一个虚拟局域网，虚拟网卡之间可以直接用小段流量互连，所以填对方在虚拟网络里的 IP 就能连上。开房的手机在 App 里会显示自己的局域网 IP，用那个就行。
3. **跨网络（公网中继）** —— 房主点「用中继开房」拿房号，房客填同一个中继地址 + 房号。中继只转发几百字节的控制消息，音频各自去源站取流，所以带宽几乎为零，一台 1 核小鸡能扛几百个房间：

   ```bash
   cd server/lume-relay
   dart run lume_relay.dart --port 47830      # 需要 Dart 3.x，或先 dart compile exe
   # 或者：docker compose up -d
   ```

   细节见 [server/lume-relay/README.md](server/lume-relay/README.md)。

同步逻辑：房主的播放位置是唯一权威（`PlaybackAnchor`：epoch + seq + 位置 + 播放状态 + 时间戳），每 2.5 秒推一次；房客每 400ms 自查一次，偏差超过 250ms 就 `seek` 纠偏；房客的播放/暂停/切歌会以 `room_command` 发给房主，由房主统一执行再广播，避免各放各的。

## 源规则：像 Kazumi 镜像规则一样用

App 里「源规则 → 镜像地址」填一个 JSON 索引地址（`https://raw.githubusercontent.com/<你>/lume-sources/main/lume-sources.json` 或 jsDelivr/CDN），就能一键同步全部源。

**做自己的镜像源只需要三步：**

1. Fork 或复制 `docs/lume-sources/` 到你自己的仓库；
2. 在 `rules/` 里加你的规则文件，再登记到 `lume-sources.json` 的 `sources` 数组；
3. 把 `lume-sources.json` 的地址填进 App。改完 push，用户点同步就生效 —— App 不用发版。

规则长这样（完整的见 `docs/lume-sources/rules/`）：

```json
{
  "id": "itunes-preview",
  "name": "iTunes 试听",
  "version": 2,
  "kind": "api",
  "search": {
    "url": "https://itunes.apple.com/search?media=music&limit={limit}&term={keyword}",
    "items": "results",
    "fields": {
      "id": "trackId", "title": "trackName", "artist": "artistName",
      "album": "collectionName", "cover": "artworkUrl100", "duration": "trackTimeMillis"
    }
  },
  "play": {
    "kind": "api",
    "url": "https://itunes.apple.com/lookup?id={id}",
    "fields": { "url": "results[0].previewUrl" }
  }
}
```

- 占位符：`{keyword}` `{limit}` `{id}` `{page}`
- `items` 留空表示响应根就是数组；`fields` 里写 JSON 路径，支持 `list[0].a.b`
- 网页源把 `kind` 换成 `html`，用 `xpath` 选条目和字段即可

**现成的两条免费源：**
- `Radio Browser 电台` —— 全球公开网络电台，无 key、直链直播（CC0 数据）
- `iTunes 试听` —— 苹果官方 30 秒试听，适合试听和验证同步

> 这两条是真正免费且公开授权的接口。别的源（各音乐平台）请自己写规则、自己承担合规责任，仓库里不内置。

## iOS 打包

Windows 上只能开发调试，出 IPA 需要 Mac：

```bash
cd src
flutter build ios --release --no-codesign     # 产物验证
flutter build ipa --release                   # 需要 Xcode 登录开发者账号自动签名
```

`flutter build ipa` 会在 `build/ios/ipa/` 出包，用 Xcode 的 Organizer 或 Transporter 上传 TestFlight。
未签名的 `.app` 也能通过 SideStore / AltStore 侧载（需要自签证书）。

## 开发

```bash
cd src
flutter pub get
flutter run -d <device>
flutter build apk --release       # 安卓产物在 build/app/outputs/flutter-apk/
```

- Flutter 3.50.3 / Dart 3.14.3（`pubspec.yaml` 要求 sdk `^3.11.4`）
- 安卓：`minSdk` 由 Flutter 决定，`applicationId = app.lume.music`，release 先用 debug 签名，正式发版请换自己的 keystore
- iOS：`CFBundleDisplayName = Lume`

## 目录速查

```
src/lib/features/together/        一起听（domain 协议 / application 控制器 / data 传输 / presentation 页面）
src/lib/features/music_source/    源规则引擎、镜像同步、多源聚合搜索
src/lib/features/player/          播放器与队列
src/assets/lume_sources/          内置的初始源规则（首次启动自动导入）
server/lume-relay/                中继服务 + 烟测脚本
docs/lume-sources/                可 fork 的规则镜像仓库
docs/brand/                       图标源文件
```

## 致谢

- 基座：[Mint-Music](https://github.com/liuyao222/Mint-Music)（Flutter 播放器）
- 灵感与规则风格：[Kazumi](https://github.com/Predidit/Kazumi)（动画源规则 + 镜像）、[MusicFree](https://github.com/maotoumao/MusicFree)（插件思路）
- 一起听协议参考：Kazumi 的 syncplay、Syncplay 项目

App 本体按上游许可（MIT）分发；规则与品牌资源随仓库。
