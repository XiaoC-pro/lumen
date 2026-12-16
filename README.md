<div align="center">
  <img src="assets/images/LumeLogo.png" alt="Lume" width="120" />

  ### Lume

  **基于自定义规则的开源跨平台音乐播放器**

  [![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](LICENSE)
  [![Latest Release](https://img.shields.io/github/v/release/XiaoC-pro/lume?label=release&color=blue)](https://github.com/XiaoC-pro/lume/releases)
  [![Platform](https://img.shields.io/badge/platform-Android%20%7C%20iOS-blue)](#支持平台)
  [![Made with Flutter](https://img.shields.io/badge/made%20with-Flutter-02569B?logo=flutter&logoColor=white)](https://flutter.dev)

  [下载](#下载) · [功能](#功能) · [规则](#规则与扩展) · [一起听](#一起听) · [贡献](#贡献) · [隐私政策](PRIVACY.md) · [免责声明](#免责声明)
</div>

Lume 是一个使用 Flutter 开发的跨平台音乐播放器项目，目前提供 Android 与 iOS 版本。项目专注播放器本身的使用体验，包括搜索与播放、播放队列、歌词与翻译、本地音乐、歌单导入、下载和“一起听”房间；同时通过声明式规则适配第三方平台的公开接口、元数据与歌词来源。

> Lume 不托管任何音乐、歌词、封面或视频文件。仓库中的规则仅描述如何向第三方服务发起请求与解析响应，示例规则用于技术研究与学习；实际可用的内容与服务由第三方平台提供。

## 开发说明

Lume 由项目维护者提出需求、负责设计审查与最终验收；开发过程使用了 **DeepSeek 及 DeepSeek Harness（DSH Agent）** 辅助完成调研、编码、测试与文档维护，并在提交前经过实际运行与验证。将 DeepSeek 作为开发工具使用，不表示 DeepSeek 对本项目提供赞助、合作或官方背书。

本项目目前**没有赞助商或商业赞助收入**，仓库也没有设置赞助入口。第三方平台名称仅用于说明兼容或交互的对象。

## 目录

- [支持平台](#支持平台)
- [下载](#下载)
- [界面预览](#界面预览)
- [功能](#功能)
- [规则与扩展](#规则与扩展)
- [一起听](#一起听)
- [常见问题](#常见问题)
- [构建与开发](#构建与开发)
- [开发说明](#开发说明)
- [贡献](#贡献)
- [美术与第三方资源](#美术与第三方资源)
- [免责声明](#免责声明)
- [隐私政策](#隐私政策)
- [代码签名策略](#代码签名策略)
- [许可与致谢](#许可与致谢)

## 支持平台

| 平台 | 状态 | 说明 |
| --- | --- | --- |
| Android | 官方支持 | Releases 提供通用 APK |
| iOS | 官方支持 | Releases 提供未签名 IPA，需要自行签名后安装 |

工程中保留了 Flutter 生成的其他平台目录，但这些目录未纳入官方构建与发布流程，也不在本项目的支持范围内。

## 下载

最新版本与更新日志见 [GitHub Releases](https://github.com/XiaoC-pro/lume/releases)。

- **Android**：下载 `Lume-<版本>-Android.apk` 安装。
- **iOS**：下载 `Lume-<版本>-ios.ipa`。该 IPA 未经代码签名，需要使用自己的 Apple 开发者账号或可信的签名工具自行签名安装（例如 AltStore、SideStore 或其他自签工具）。
- 请只从本仓库的 Releases 页面获取安装包。第三方重新打包或转发的安装包不受本项目控制。

## 界面预览

<table>
  <tr>
    <td align="center"><img src="docs/screenshots/01.jpg" width="230" alt="界面预览 1" /></td>
    <td align="center"><img src="docs/screenshots/02.jpg" width="230" alt="界面预览 2" /></td>
    <td align="center"><img src="docs/screenshots/03.jpg" width="230" alt="界面预览 3" /></td>
  </tr>
  <tr>
    <td align="center"><img src="docs/screenshots/04.jpg" width="230" alt="界面预览 4" /></td>
    <td align="center"><img src="docs/screenshots/05.jpg" width="230" alt="界面预览 5" /></td>
    <td align="center"><img src="docs/screenshots/06.jpg" width="230" alt="界面预览 6" /></td>
  </tr>
  <tr>
    <td align="center" colspan="3"><img src="docs/screenshots/07.jpg" width="230" alt="界面预览 7" /></td>
  </tr>
</table>

截图中的专辑封面、艺人图片与歌词等内容的权利归各自权利人所有，仅用于展示应用界面。

## 功能

- **搜索与推荐**：多源歌曲/歌手搜索聚合，推荐与榜单、歌手页曲目列表；支持可选登录第三方音乐平台账号以读取个人推荐，未登录也可使用核心播放功能。
- **播放与队列**：播放/暂停、上一首/下一首、进度拖动、顺序/单曲/随机播放、播放队列管理、后台播放与通知栏控制；支持 0.5x–2.0x 倍速、定时关闭与均衡器/音效。
- **歌词**：支持滚动歌词、逐字歌词与 AMLL 风格动效；网易云、咪咕、酷狗、QQ 音乐、LRCLIB 多源歌词兜底，部分来源提供翻译；按实际播放版本与时长匹配，并支持歌词缓存。歌词与音频版本一致时才可避免错位。
- **歌单与本地音乐**：本地音频扫描与播放、歌单创建与管理；支持导入 QQ 音乐 / 网易云音乐歌单分享链接、`.cmpl` / `.cpl` / `.json` 歌单文件以及当前播放列表。
- **下载**：支持保存音频、封面与歌词；歌曲下载状态和任务信息保存在本机。
- **自定义规则**：声明式 JSON 规则支持 API（JSON 路径）与网页（XPath）解析；支持从 GitHub、jsDelivr 或自建静态地址同步规则镜像，规则更新无需重新发版。规则格式与示例见 [docs/lume-sources](docs/lume-sources/)。
- **扩展能力**：保留插件兼容层，允许加载用户自行获取的扩展插件；插件的行为与数据访问取决于其自身实现，请仅使用可信来源的插件。
- **一起听**：支持局域网开房与自动发现、虚拟局域网地址手动加入（如 UU 加速器联机房）、公共 MQTT 或自建中继跨网房间；包含成员列表、房间聊天、房客播放控制权限、倍速与进度同步、“立即对齐”等能力。

## 规则与扩展

App 的“源规则”功能用于将不同服务的公开接口或页面适配为搜索、榜单、歌曲解析与歌词来源。规则是纯数据描述，不包含音视频内容。

- 在 App 中进入源规则设置，可以填写一个 JSON 索引地址同步规则；也可以 fork [docs/lume-sources](docs/lume-sources/) 并在自己的仓库中维护规则镜像。
- 规则写法规格与字段示例见 [docs/lume-sources](docs/lume-sources/)。
- 规则可用性取决于第三方服务、网络环境和规则自身的维护状态。本项目不保证任何特定平台、歌曲或音质持续可用。
- 请仅为你合法访问的内容使用规则，并遵守适用法律及第三方服务条款；不要添加或使用用于绕过登录、付费墙、DRM 或其他访问控制的内容与规则。若发现仓库中的示例规则存在不当之处，欢迎通过 Issue 反馈。

## 一起听

1. **同一局域网**：房主开房，其他设备输入房主 IP 与房号加入，或通过局域网广播自动发现。
2. **虚拟局域网**：使用 UU 加速器等工具将设备放入同一虚拟网络后，填写显示的 IP 与端口即可加入。
3. **跨网络**：房主和房客选择同一个 MQTT 服务器，或部署自己的中继服务后填写中继地址。中继只转发房间控制消息，音频由各端自行向来源获取。

自建中继示例（需要 Dart 环境）：

```bash
cd server/lume-relay
dart run lume_relay.dart --port 47830
```

更多说明见 [server/lume-relay/README.md](server/lume-relay/README.md)。

房间内的成员状态、聊天消息、播放控制与歌曲元数据会在房间参与者之间交换；使用公共 MQTT 服务器时，这些消息会经过第三方服务器转发，请勿在房间中发送敏感信息。

## 常见问题

<details>
<summary><b>歌曲搜索不到、无法播放或提示源不可用？</b></summary>

播放依赖第三方服务与规则。可以先在源规则设置中检查规则是否启用、更新规则镜像，或切换可用的规则/音源后重试。不同网络环境和不同歌曲的可用性会有差异，本项目不托管音频文件，也不保证第三方服务持续可用。
</details>

<details>
<summary><b>歌词显示不准、慢一句或与歌曲不匹配？</b></summary>

歌词来自多个第三方歌词源，并按歌曲元数据、版本与时长匹配。现场版、翻唱、Remix 或时长相近的不同录音可能与另一版本的歌词时间轴不同。建议选择与当前音源一致的歌曲版本，清除应用缓存后重试；问题仍存在时，欢迎提交 Issue，并注明歌曲名、歌手、音源、歌曲时长、歌词来源与问题时间点，方便定位。
</details>

<details>
<summary><b>iOS 的 IPA 怎么安装？</b></summary>

Releases 中的 iOS 包为未签名 IPA。需要使用自己的 Apple 开发者账号或自签工具（如 AltStore、SideStore）完成签名后再安装。签名与安装过程由用户自行操作，项目不提供证书或账号服务。
</details>

<details>
<summary><b>如何更新源规则？</b></summary>

在 App 的源规则设置中同步内置规则或填写规则镜像地址；也可以指向自己维护的静态 JSON 索引。规则镜像的格式和目录组织方式见 [docs/lume-sources](docs/lume-sources/)。
</details>

<details>
<summary><b>Lume 会收集我的个人信息吗？</b></summary>

开发者不运营用于收集用户数据的后端，项目中未接入统计、广告或崩溃上报 SDK。本地数据、可选账号会话与“一起听”消息的处理方式详见 [隐私政策](PRIVACY.md)。
</details>

## 构建与开发

参与开发前请先阅读 [CONTRIBUTING.md](CONTRIBUTING.md)。

### 环境要求

- Flutter（CI 当前使用 Flutter 3.50.3）与 Dart SDK `^3.11.4`
- Android：JDK 17、Android SDK 36、NDK 28.2.13676358（CI 配置）
- iOS：macOS、Xcode 与 CocoaPods

### 本地命令

```bash
flutter pub get
flutter test
flutter run -d <device>
flutter build apk --release
```

Windows 下也可以使用仓库内的 APK 构建脚本：

```bash
pwsh -ExecutionPolicy Bypass -File toolchain/build_apk.ps1
```

### 发布流程

推送 `v*` 标签后，GitHub Actions 会自动构建 Android APK 与 iOS 未签名 IPA，并发布到 Releases：

```bash
git tag vX.Y.Z
git push origin vX.Y.Z
```

完整的构建与打包说明见 [docs/BUILD.md](docs/BUILD.md)。

### 目录速查

```text
lib/features/player/          播放器、队列、歌词解析与渲染
lib/features/together/        一起听协议、控制器、传输与页面
lib/features/lume_sources/    规则引擎、镜像同步、聚合与歌词兜底
lib/features/lume_daily/      可选的平台账号推荐
assets/lume_sources/          内置示例源规则
docs/lume-sources/            可 fork 的规则镜像
server/lume-relay/            自建一起听中继服务
toolchain/                    本地构建辅助脚本
```

## 贡献

欢迎提交 Issue 和 Pull Request。提交前请阅读 [CONTRIBUTING.md](CONTRIBUTING.md)，并遵守其中的规则与 AI 辅助贡献说明。

- 提交 Bug 反馈或功能建议时，请使用仓库的 [Issue 模板](https://github.com/XiaoC-pro/lume/issues/new/choose)。
- 涉及安全问题或隐私问题，请阅读 [SECURITY.md](SECURITY.md)，避免在公开 Issue 中披露敏感细节。
- 提交贡献即表示你确认自己有权提交相关内容，并同意你的贡献按本仓库的 MIT 许可分发；第三方素材或代码需要保留其原有许可与署名。

## 美术与第三方资源

- **应用图标与界面截图**：仓库中的 Lume 图标与截图用于展示本项目；截图内出现的专辑封面、艺人图片、平台标识和其他第三方素材，其著作权与商标权归各自权利人所有。
- **字体**：`assets/fonts` 与 `assets/amll` 中包含的字体文件（包括 `PingFangSC-Semibold.woff2`、`lyricfont.ttf` 等）来自上游项目或公开分发文件，其版权归原作者/权利人所有，不因本仓库的 MIT 许可而改变。若你是权利人并认为相关文件的再分发不妥，请通过 Issue 与我们联系。
- **第三方依赖与歌词渲染**：Flutter、just_audio、audio_service、media_kit、AMLL 等依赖遵循其各自的开源许可，具体版本见 `pubspec.lock` 及各上游仓库。

## 免责声明

1. 本软件按“现状”提供，不附带任何明示或默示的保证，包括但不限于对适销性、特定用途适用性、持续可用性或非侵权性的保证。
2. 本项目仅提供本地音乐播放、自定义规则引擎与一起听等功能，不托管、不存储、不上传、不分发任何音频、视频、歌词、封面或其他媒体内容。软件中的规则仅描述如何向用户指定的第三方服务发起请求；第三方内容的合法性、准确性、可用性与稳定性由相关服务提供者及使用者负责。
3. 使用者应遵守所在地法律法规、第三方平台的服务条款与知识产权规则，尊重著作权及相关权利。请勿使用本项目获取、传播未经授权的内容，或规避技术保护措施。
4. 示例规则与相关文档仅用于技术研究与学习，不构成对任何第三方服务的认可、授权或背书。若权利人认为仓库中的规则、图标、字体、截图或其他内容侵犯其合法权益，请通过 Issue 说明并提供必要信息，项目会评估并采取移除或替换等措施。
5. Lume 与 QQ 音乐、网易云音乐、酷狗音乐、酷我音乐、咪咕音乐、Apple Music 等第三方平台及本项目致谢中提到的其他开源项目之间，不存在隶属、合作、赞助或背书关系；相关名称、商标与内容的权利归各自权利人所有。
6. 在适用法律允许的最大范围内，项目维护者及贡献者不对使用或依赖本软件产生的任何直接或间接损失承担责任。

## 隐私政策

完整的隐私说明见 [PRIVACY.md](PRIVACY.md)。要点如下：

- 开发者不运营用于接收用户数据的云端服务，项目中未接入统计、广告或崩溃上报 SDK。
- 播放记录、歌单、设置、搜索历史、下载任务与歌词缓存保存在本机应用数据目录中。
- 第三方平台账号登录为可选功能：登录通过内嵌网页由平台完成，应用仅在本地保存完成功能所需的登录会话；可在应用内退出登录并清除本地会话。
- “一起听”的昵称、房间号、成员状态、聊天、曲目与播放控制信息会在房间参与者之间传输；局域网模式下数据仅在本地网络中传递，跨网模式经过你选择的 MQTT 服务器或中继服务。请勿发送敏感个人信息。
- 音乐、歌词、封面、规则镜像与平台账号相关请求会直接发往对应第三方服务；这些服务可能收到常规网络请求信息并按其自身隐私政策处理数据。
- 自定义规则与插件可能执行脚本、访问网络或读写应用数据，请仅启用可信来源。卸载应用或在系统设置中清除应用数据可移除本地数据。

## 代码签名策略

- 官方 Android 安装包由本仓库的 GitHub Actions 构建，使用固定的 CI 签名材料签名，以保证通过本仓库 Releases 发布的版本可以覆盖升级。构建流程与签名配置见 [`.github/workflows/build.yml`](.github/workflows/build.yml)。
- 官方 iOS 产物为未签名 IPA，不包含任何发布证书、描述文件或配置描述；用户需自行签名。
- 只有本仓库 Releases 页面中的产物属于官方发布。第三方重新打包、修改或分发的安装包与本项目无关，请自行评估其来源与完整性。

## 许可与致谢

本仓库中由项目贡献者创作的代码与文档按 [MIT License](LICENSE) 分发（`Copyright (c) 2026 kingmuchen`）。第三方依赖、字体、商标、专辑封面、截图中的第三方内容等不因本仓库的 MIT 许可而改变其原有权利归属，详见[美术与第三方资源](#美术与第三方资源)。

Lume 的播放器底座与界面基础来自 [Mint-Music](https://github.com/kingmuchen/Mint-Music)（MIT）；源规则与镜像思路参考了 [Kazumi](https://github.com/Predidit/Kazumi)，并参考 [MusicFree](https://github.com/maotoumao/MusicFree)、[LX Music](https://github.com/lyswhut/lx-music-desktop) 的数据模型设计；歌词渲染使用 [AMLL](https://github.com/amll-dev/applemusic-like-lyrics)。同时感谢一起听协议设计与同步播放领域的开源项目，以及所有 Flutter 依赖包的作者。
