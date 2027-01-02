<div align="center">

# 轻音 MiniNCM

**网易云音乐第三方客户端 · Android · Linux · Windows · iOS/macOS（开发预览）**

[**中文**](README.md) · [English](README.en.md)

Rust core(协议/身份/缓存/播放) + Flutter UI(一份代码跑三端，并带 Apple 开发预览) + 平台层(Android Media3 / Linux·Windows rodio+CPAL / Apple Swift 原生桥)

[![Flutter](https://img.shields.io/badge/Flutter-3.50-02569B?logo=flutter&logoColor=white)](https://flutter.dev)
[![Rust](https://img.shields.io/badge/Rust-core-DEA584?logo=rust&logoColor=white)](https://www.rust-lang.org)
[![Android](https://img.shields.io/badge/Android-arm64-3DDC84?logo=android&logoColor=white)](#)
[![Linux](https://img.shields.io/badge/Linux-desktop-FCC624?logo=linux&logoColor=black)](#)
[![Windows](https://img.shields.io/badge/Windows-x64-0078D4?logo=windows&logoColor=white)](https://github.com/xuqianhui1001/netease-mini-player/actions/workflows/windows.yml)
[![Apple](https://img.shields.io/badge/Apple-iOS%20%2F%20macOS%20preview-000000?logo=apple&logoColor=white)](https://github.com/xuqianhui1001/netease-mini-player/actions/workflows/apple.yml)
[![CI](https://github.com/xuqianhui1001/netease-mini-player/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/xuqianhui1001/netease-mini-player/actions/workflows/ci.yml)
[![License](https://img.shields.io/badge/license-MIT-blue)](LICENSE)

<img src="docs/images/showcase/desktop-recommend.jpg" alt="桌面端推荐页" width="100%">

</div>

## 这是什么

轻音在手机和桌面上使用同一套界面。点播放条进入歌词页，长按或右键歌曲可以管理队列、收藏和分享。界面支持中文和英文，默认跟随系统语言。

## 下载

从 [GitHub Releases](https://github.com/xuqianhui1001/netease-mini-player/releases/latest) 选择与设备匹配的安装包：

| 平台 | 下载与安装 |
|---|---|
| Android arm64 | 安装正式签名的 `*-android-arm64.apk`，可覆盖升级 |
| Linux x64 / arm64 | 解压对应架构的 `.tar.gz` 并运行 `bundle/minincm`，或在 Debian / Ubuntu 安装对应架构的 `.deb` |
| Linux x64 免安装 | 给 `.AppImage` 加执行权限；无 FUSE 时使用 `--appimage-extract-and-run` |
| Windows x64 | 运行 `*-setup.exe`，或解压 `*-x64.zip` 后运行 `minincm.exe` |

文件名、体积与校验值见各版本的发布页和 `SHA256SUMS.txt`。iPhone 和 Mac 的开发预览不在此分发，见 [Apple 个人安装与续签](docs/apple-self-sign.md)。

## 界面

[手机与桌面截图](docs/images/showcase/README.md)展示运行时的布局示例。

<table>
<tr>
<td width="33%"><img src="docs/images/showcase/recommend-daily.jpg" alt="每日推荐"></td>
<td width="33%"><img src="docs/images/showcase/song-detail.jpg" alt="歌曲详情"></td>
<td width="33%"><img src="docs/images/showcase/settings-plugins.jpg" alt="插件设置"></td>
</tr>
<tr>
<td align="center">推荐 · 每日推荐</td>
<td align="center">歌曲详情（歌词页）</td>
<td align="center">设置 · 插件</td>
</tr>
<tr>
<td width="33%"><img src="docs/images/showcase/search-playlist-square.jpg" alt="歌单广场"></td>
<td width="33%"><img src="docs/images/showcase/profile.jpg" alt="个人主页"></td>
<td width="33%"><img src="docs/images/showcase/settings-appearance.jpg" alt="外观设置"></td>
</tr>
<tr>
<td align="center">搜索 · 歌单广场</td>
<td align="center">个人主页</td>
<td align="center">设置 · 外观</td>
</tr>
</table>

## 功能一览

- **播放与音质**：队列拖拽、循环与随机播放、私人 FM 和心动模式、边听边存、定时关闭、响度均衡与 AutoEQ。Android 内嵌 Media3 播放 MV，支持横竖屏和后台播放；Linux 与 Windows 用系统播放器打开 MV。
- **歌词与分享**：逐行或逐字高亮，支持翻译和切换歌词来源。长按歌词多选后即可生成带封面和歌曲二维码的分享卡片。
- **发现音乐**：每日推荐和历史日推、分类歌单、排行榜、新歌新碟、播客、搜索联想和分区结果。可创建和编辑歌单、批量加曲或在歌单内搜索。
- **个人与社区**：查看艺人作品和用户公开歌单，浏览动态、回复私信、查看通知和评论。会员信息与已购专辑不提供支付或兑换功能。
- **音乐云盘**：查看容量、上传本地音频、播放和删除。上传使用完整文件的单次请求，不支持断点续传。
- **音源插件**：支持插件的平台可在「设置 → 插件」中启用宿主，导入脚本并选择音源。默认不扫描目录，启用前请确认脚本来源可信。详见[插件接口](core/crates/ncm-plugin/README.md)。
- **桌面**：宽屏支持双栏和歌单主从布局。Linux 支持关闭到托盘；托盘不可用时退回最小化。

## 架构

[Flutter 客户端](ui/README.md)通过 flutter_rust_bridge 调用 [Rust 核心](core/crates/)。`ncm-domain` 定义共享模型，`ncm-provider` 抽象音源，`ncm-service` 负责身份、数据转换和缓存，内置服务使用[锁定版本](core/vendor/UPSTREAM.txt)的接口库。

播放状态机在 [ncm-playback](core/crates/ncm-playback/)，桌面音频使用 rodio/CPAL（Linux ALSA、Windows WASAPI），不需要额外的音乐播放器。Android 使用 Kotlin 和 Media3，Apple 开发预览使用 Swift 原生桥。

## 快速开始

```bash
git clone https://github.com/xuqianhui1001/netease-mini-player.git
cd netease-mini-player
source tools/env.sh          # 用户级 JDK21 / Flutter / Android SDK / Rust(按需改成本机路径)

bash tools/build-linux.sh    # → ui/build/linux/x64/debug/bundle/minincm
bash tools/build-android.sh  # → ui/build/app/outputs/flutter-apk/app-x86_64-debug.apk(模拟器)
                             #   ui/build/app/outputs/flutter-apk/app-arm64-v8a-debug.apk(真机)
bash tools/ci.sh             # 单测 + 桥接测试 + Linux/Android 构建
```

不想本地编译? 可从带 Debug APK 构建的 [CI 运行](https://github.com/xuqianhui1001/netease-mini-player/actions/workflows/ci.yml) 下载调试包:
**Actions → CI → 最新一次运行 → Artifacts → `minincm-debug-apk`**
(内含 `MiniNCM-debug-x86_64.apk` 给模拟器、`MiniNCM-debug-arm64.apk` 给真机; 包名带 `.dev` 后缀, 可与正式包并存)。

**桌面分发物**(本地也能打, 脚本在 [`packaging/`](packaging/)):

```bash
bash packaging/linux/build-deb.sh       # → dist/minincm_<ver>_amd64.deb(装到 /opt/minincm + /usr/bin/minincm)
bash packaging/linux/build-appimage.sh   # → dist/MiniNCM-<ver>-linux-x86_64.AppImage(免安装单文件)
# Windows 安装包(Inno Setup)只能在 Windows 上编:
#   iscc /DAppVersion=<ver> /Odist packaging\windows\installer.iss
```

Windows 桌面版**只能在 Windows 上构建**(Flutter 桌面端不支持交叉编译),因此没有本地脚本;
由 [`.github/workflows/windows.yml`](.github/workflows/windows.yml) 在 `windows-latest` 上产出
`MiniNCM-<version>-windows-x64.zip`。在 Windows 上手工构建则是:
`flutter config --enable-windows-desktop` → `flutter build windows --release`(cargokit 会自动编 Rust 侧 `ncm_ffi`);
内嵌 WebView(WebView2)所需的 SDK 用 `pwsh -File tools/fetch-webview2-sdk.ps1` 拉取并设 `WEBVIEW2_SDK_DIR`
(不设也能构建, 只是登录降级为扫码/导入 Cookie)。

**桌面内嵌 WebView 依赖**: Linux 运行期需要 `libwebkit2gtk-4.1-0`(deb 已放 `Recommends`),
Windows 运行期需要 Microsoft Edge WebView2 Runtime(Win11/多数 Win10 自带)。缺依赖时应用照常启动,
登录弹层「网页登录」页签会明示降级文案并引导改用扫码/导入 Cookie; 年度报告 H5 退回系统浏览器打开。

### Apple 平台（开发预览）

`ui/ios`（iOS 15+）与 `ui/macos`（macOS 12+，Apple Silicon）复用同一份 Flutter UI 与 Rust 核心，
并通过 Swift 原生桥接登录与活动页、前台音频事件、文件导入、图片保存与分享、下载和窗口快捷键。
[Apple CI](.github/workflows/apple.yml) 在 macOS runner 上验证三目标 Rust FFI、无签名 iOS 模拟器/设备及 macOS arm64 Runner 构建、
原生 RunnerTests 和两端两次冷启动。

[个人安装教程](docs/apple-self-sign.md)：iPhone 用户可在自己的 Fork 手动构建未签名 IPA，用 Windows 或 Mac 在本地签名，或直接用 Xcode 安装。Mac 用户可在本机从源码运行。
主仓不提供签名、代签或 Apple 发行包。真机 Keychain、音频输出与签名分发尚未验收。可复现的 Apple 门禁见 [CONTRIBUTING.md](CONTRIBUTING.md)。

## 测试与门禁

从仓库根运行 `bash tools/ci-gates.sh list` 查看可用检查，`bash tools/ci-gates.sh verify` 执行离线检查。测试结果见 [CI](https://github.com/xuqianhui1001/netease-mini-player/actions/workflows/ci.yml)，接口覆盖用 `bash tools/api-coverage.sh` 在当前检出上计算。构建版本见 [pubspec.yaml](ui/pubspec.yaml)。

## 文档

[文档索引](docs/README.md) · [贡献指南](CONTRIBUTING.md) · [Linux 打包](packaging/linux/README.md) · [Windows 打包](packaging/windows/README.md)

## 许可

本项目代码以 **MIT** 发布,见 [`LICENSE`](LICENSE)。第三方组件与许可(WTFPL / MIT / MPL-2.0 / BSD-3-Clause)
逐项列在 [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md),其中网易云接口实现
(`core/vendor/ncm-api`,WTFPL)由 api-enhanced(MIT, © 2013-2022 Binaryify)移植而来。

## 声明

仅供学习与研究，请支持正版。本项目不提供或托管音频内容。登录凭据保存在本机，优先使用系统安全存储；内置服务请求会携带所需的登录信息。
