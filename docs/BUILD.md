# 构建与打包说明（Windows 出安卓包，实测通过）

本机工具链全部在 **D 盘**，不写 `C:\Users`（该目录对 Gradle 不可写，会报
`AccessDeniedException: C:\Users\Administrator\.android\debug.keystore.lock`）。

## 1. 工具链清单

| 用途 | 路径 |
| --- | --- |
| Flutter SDK | `D:\apps\deepseekWJ\purge\kazoomi\.toolchain\flutter` (3.38.8 stable) |
| JDK | `D:\apps\Dapps\android\jdk17` (17) |
| Android SDK | `D:\apps\Dapps\android\sdk`（platforms 31–36、build-tools 35.0.0/36.0.0、platform-tools、cmake 3.22.1、ndk 28.2.13676358） |
| Pub 缓存 | `D:\apps\deepseekWJ\purge\kazoomi\.toolchain\pub-cache` |
| Gradle 缓存 | `D:\apps\deepseekWJ\purge\lume\toolchain\gradle` |
| 签名证书 | `D:\apps\deepseekWJ\purge\lume\toolchain\keystore\lume-release.jks`（alias `lume`，口令 `lume2024`） |

SDK 组件必须用 `sdkmanager` 手动装好：Gradle 自己装会失败，报
`The SDK directory is not writable`。装的时候带代理：

```powershell
$sdk='D:\apps\Dapps\android\sdk'
& "$sdk\cmdline-tools\latest\bin\sdkmanager.bat" --sdk_root=$sdk `
  --proxy=http --proxy_host=127.0.0.1 --proxy_port=7890 `
  "platforms;android-36" "build-tools;36.0.0" "cmake;3.22.1" "ndk;28.2.13676358"
```

## 2. 构建

推荐直接跑脚本：

```powershell
pwsh -ExecutionPolicy Bypass -File D:\apps\deepseekWJ\purge\lume\toolchain\build_apk.ps1
```

它做四件事：设环境变量 → `flutter pub get` → 打插件补丁 → `flutter build apk --release` →
把三个 ABI 的 APK 复制到 `D:\apps\Dapps\lume\`。

## 3. 必须打的插件补丁（`toolchain\patch_pubcache.ps1`）

`pub get` 会覆盖插件源码，所以每次 `pub get` / `flutter clean` / 换缓存后都要重跑补丁：

1. **proguard 模板**：`flutter_inappwebview_android 1.1.3` 用了
   `getDefaultProguardFile('proguard-android.txt')`，AGP 9 拒绝该旧模板 →
   换 `proguard-android-optimize.txt`。
2. **库清单 package 属性**：32 个插件（just_audio / on_audio_query_android /
   wasm_run_flutter / file_picker …）的 `AndroidManifest.xml` 还带 `package="..."`，
   AGP 9 不再允许 → 删除，命名空间由 `android/build.gradle.kts` 统一注入。
3. **插件 compileSdk**：AAR 元数据要求使用方 `compileSdk >= 36`，插件自身写 34 →
   根 `build.gradle.kts` 里对所有 library 模块强制 `compileSdk = 36`。

## 4. 工程侧已做的构建改动

- `android/build.gradle.kts`：给缺 namespace 的 library 注入命名空间；
  统一 `ndkVersion = "28.2.13676358"`；`compileSdk = 36`；
  **关闭所有库模块的 lint 任务**（AGP 9 的 Lint 在分析第三方插件时会抛
  `NoSuchMethodError: JavaDocParser.parseDataItem`，属 Lint 自身 bug）。
- `android/app/build.gradle`：`lint { checkReleaseBuilds false }`；
  使用本仓库 keystore 签名（不再依赖 `C:\Users\...\.android\debug.keystore`）；
  首版 `minifyEnabled false`（R8 对 media_kit / just_audio 的 jni 类容易误删，
  要开混淆需补 keep 规则）。
- `android/gradle.properties`：`android.builtInKotlin=false`、
  `kotlin.jvm.target.validation.mode=warning`
  （插件混用 JVM target 1.8/11/17，不放松校验会直接失败）。

## 5. 产物

```
D:\apps\Dapps\lume\Lume-1.0.0-arm64-v8a.apk    51.6 MB   ← 绝大多数手机装这个
D:\apps\Dapps\lume\Lume-1.0.0-armeabi-v7a.apk  43.9 MB   ← 老 32 位机
D:\apps\Dapps\lume\Lume-1.0.0-x86_64.apk       54.6 MB   ← 模拟器
```

签名：v2 scheme 已验证通过（`apksigner verify` → `Verifies`）。包名 `app.lume.music`，
版本 1.0.0 (versionCode 2001)，应用名 `Lume`。

## 6. iOS

Windows 上无法产出 IPA：`flutter build ios` 需要 macOS + Xcode，且必须代码签名。
工程本身是标准 Flutter 结构，iOS 侧需要的改动只有：

1. `ios/Runner/Info.plist` 加 `NSLocalNetworkUsageDescription` +
   `NSBonjourServices`（一起听的局域网广播/发现要用）；
2. 加 `NSAppTransportSecurity → NSAllowsLocalNetworking`（局域网 http 房间）；
3. 音频后台：`UIBackgroundModes` 加 `audio`。

在 Mac 上执行 `flutter build ipa --release` 即可，无需改 Dart 代码。
