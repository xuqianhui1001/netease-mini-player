<div align="center">

# MiniNCM · 轻音

**An unofficial NetEase Cloud Music client — Android · Linux · Windows · iOS/macOS (developer preview)**

[中文](README.md) · **English**

Rust core (protocol / identity / cache / playback) + Flutter UI (one codebase for three release platforms, plus an Apple developer preview)
+ platform layer (Android Media3 / Linux·Windows rodio+CPAL / Apple Swift bridges)

[![Flutter](https://img.shields.io/badge/Flutter-3.50-02569B?logo=flutter&logoColor=white)](https://flutter.dev)
[![Rust](https://img.shields.io/badge/Rust-core-DEA584?logo=rust&logoColor=white)](https://www.rust-lang.org)
[![Android](https://img.shields.io/badge/Android-arm64-3DDC84?logo=android&logoColor=white)](#)
[![Linux](https://img.shields.io/badge/Linux-desktop-FCC624?logo=linux&logoColor=black)](#)
[![Windows](https://img.shields.io/badge/Windows-x64-0078D4?logo=windows&logoColor=white)](https://github.com/xuqianhui1001/netease-mini-player/actions/workflows/windows.yml)
[![Apple](https://img.shields.io/badge/Apple-iOS%20%2F%20macOS%20preview-000000?logo=apple&logoColor=white)](https://github.com/xuqianhui1001/netease-mini-player/actions/workflows/apple.yml)
[![CI](https://github.com/xuqianhui1001/netease-mini-player/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/xuqianhui1001/netease-mini-player/actions/workflows/ci.yml)
[![License](https://img.shields.io/badge/license-MIT-blue)](LICENSE)

<img src="docs/images/showcase/desktop-recommend.jpg" alt="Desktop recommendations" width="100%">

</div>

## What is this

MiniNCM shares one interface across mobile and desktop. Tap the player bar for lyrics, or long-press or right-click a track for queue, library and sharing actions. The interface follows the system language and can be switched between Chinese and English.

## Downloads

Choose a package from [GitHub Releases](https://github.com/xuqianhui1001/netease-mini-player/releases/latest):

| Platform | Installation |
|---|---|
| Android arm64 | Install the signed `*-android-arm64.apk`. |
| Linux x64 / arm64 | Extract the matching `.tar.gz` and run `bundle/minincm`, or install the corresponding Debian/Ubuntu `.deb`. |
| Linux x64 portable | Make the AppImage executable. Without FUSE, pass `--appimage-extract-and-run`. |
| Windows x64 | Run `*-setup.exe` or extract `*-x64.zip` and run `minincm.exe`. |

See the release page for file sizes and `SHA256SUMS.txt` for checksums. The Apple developer preview is not distributed there. See the [personal installation guide](docs/apple-self-sign.md) (Chinese).

## Screens

[Phone and desktop gallery](docs/images/showcase/README.md)

<table>
<tr>
<td width="33%"><img src="docs/images/showcase/recommend-daily.jpg" alt="Daily picks"></td>
<td width="33%"><img src="docs/images/showcase/song-detail.jpg" alt="Song detail"></td>
<td width="33%"><img src="docs/images/showcase/settings-plugins.jpg" alt="Plugin settings"></td>
</tr>
<tr>
<td align="center">Recommend · Daily picks</td>
<td align="center">Song detail (lyrics)</td>
<td align="center">Settings · Plugins</td>
</tr>
<tr>
<td width="33%"><img src="docs/images/showcase/search-playlist-square.jpg" alt="Playlist square"></td>
<td width="33%"><img src="docs/images/showcase/profile.jpg" alt="Profile"></td>
<td width="33%"><img src="docs/images/showcase/settings-appearance.jpg" alt="Appearance settings"></td>
</tr>
<tr>
<td align="center">Search · Playlist square</td>
<td align="center">Profile</td>
<td align="center">Settings · Appearance</td>
</tr>
</table>

## Features

- **Playback and audio**: reorder the queue, repeat or shuffle, use personal FM and heart mode, cache streams, set a sleep timer, normalise loudness and import AutoEQ profiles. Android plays MVs with Media3, including rotation and background playback. Linux and Windows open MVs in the system player.
- **Lyrics and sharing**: line or word highlighting, translations and selectable lyrics sources. Long-press to select lines and share a card with cover art and a QR code for the song.
- **Discovery**: daily picks and history, playlist categories, charts, new music, podcasts and search suggestions. Create and edit playlists, add tracks in bulk and search within a playlist.
- **Profiles and community**: browse artist catalogues, public playlists and feeds, reply to private messages, read notifications and comments. Membership details and purchased albums do not include payments or redemption.
- **Cloud drive**: check quota, upload, play and delete tracks. Uploads use a single whole-file request, not resumable transfers.
- **Source plugins**: on supported platforms, enable the host under Settings → Plugins to import scripts and select sources. Directory scanning is off by default. Only run scripts you trust. See the [plugin API](core/crates/ncm-plugin/README.md).
- **Desktop**: wide layouts support two-column views and playlist master-detail navigation. On Linux, closing to the tray falls back to minimising when the tray is unavailable.

## Architecture

The [Flutter client](ui/README.md) calls the [Rust core](core/crates/) through flutter_rust_bridge. `ncm-domain` defines shared models, `ncm-provider` abstracts sources, and `ncm-service` handles identity, data conversion and caching. The built-in provider uses a [pinned API library](core/vendor/UPSTREAM.txt).

[ncm-playback](core/crates/ncm-playback/) owns playback state. Desktop audio uses rodio/CPAL (ALSA on Linux, WASAPI on Windows) without a separate music player. Android uses Kotlin and Media3; the Apple preview uses native Swift bridges.

## Build & run

```bash
git clone https://github.com/xuqianhui1001/netease-mini-player.git
cd netease-mini-player
source tools/env.sh          # JDK 21 / Flutter / Android SDK / Rust (edit for your machine)

bash tools/build-linux.sh    # -> ui/build/linux/x64/debug/bundle/minincm
bash tools/build-android.sh  # -> .../app-x86_64-debug.apk (emulator) + app-arm64-v8a-debug.apk (device)
bash tools/ci.sh             # tests + bridge smoke + Linux/Android builds
```

Desktop packages (local scripts in [`packaging/`](packaging/)):

```bash
bash packaging/linux/build-deb.sh        # -> dist/minincm_<ver>_amd64.deb
bash packaging/linux/build-appimage.sh   # -> dist/MiniNCM-<ver>-linux-x86_64.AppImage
# Windows installer (Inno Setup), on Windows: iscc /DAppVersion=<ver> /Odist packaging\windows\installer.iss
```

Windows desktop **must be built on Windows** (Flutter desktop does not cross-compile), so there is no local
script: [`.github/workflows/windows.yml`](.github/workflows/windows.yml) produces
`MiniNCM-<version>-windows-x64.zip` on `windows-latest`. Locally on Windows:
`flutter config --enable-windows-desktop` then `flutter build windows --release` (cargokit builds the Rust `ncm_ffi`).
The optional WebView2 SDK is fetched with `pwsh -File tools/fetch-webview2-sdk.ps1` and exposed via
`WEBVIEW2_SDK_DIR` (without it the build still succeeds, with desktop WebView login falling back to QR / cookie).

**Desktop in-app WebView dependency**: Linux needs `libwebkit2gtk-4.1-0` at runtime (already in the deb
`Recommends`); Windows needs the Microsoft Edge WebView2 Runtime (preinstalled on Win11 / most Win10).
When missing, the app still starts: the Web login tab shows an explicit fallback message pointing to
QR code / cookie import, and the annual report H5 falls back to the system browser.

### Apple developer preview

`ui/ios` (iOS 15+) and `ui/macos` (macOS 12+, Apple Silicon) reuse the same Flutter UI and Rust core,
with Swift bridges for sign-in and activity pages, foreground audio events, file import, image saving and
sharing, downloads, and native window shortcuts. [Apple CI](.github/workflows/apple.yml) runs on a macOS
runner and verifies three-target Rust FFI, unsigned iOS simulator/device and macOS arm64 Runner builds,
native RunnerTests and two cold launches on both platforms.

In **your own fork**, open **Actions → iOS Personal Build → Run workflow**. Download `MiniNCM-ios-unsigned`
from the completed run, unzip it once, then sign the IPA locally with your own Apple Account using
[AltStore Classic](https://faq.altstore.io/altstore-classic/your-altstore) on Windows or Mac. Refresh before the free seven-day profile expires.
Alternatively, build from source with Xcode for iPhone or run `flutter build macos --debug` in `ui/` for Mac.
Upstream releases do not ship Apple installers. Real-device Keychain, audio output, and signing/distribution checks are still pending.
See [CONTRIBUTING.md](CONTRIBUTING.md) for the Apple gates that can be reproduced locally.

## Build & test gates

From the repository root, run `bash tools/ci-gates.sh list` to list checks or `bash tools/ci-gates.sh verify` for the offline suite. See [CI](https://github.com/xuqianhui1001/netease-mini-player/actions/workflows/ci.yml) for results. Run `bash tools/api-coverage.sh` to measure API coverage on this checkout. The build version comes from [pubspec.yaml](ui/pubspec.yaml).

## Docs

[Documentation](docs/README.md) · [Contributing](CONTRIBUTING.md) · [Linux packaging](packaging/linux/README.md) · [Windows packaging](packaging/windows/README.md)

## License

MIT — see [LICENSE](LICENSE). Third-party components and their licences (WTFPL / MIT / MPL-2.0 / BSD-3-Clause)
are listed in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

## Disclaimer

For study and research only. Please support the official service. This project does not provide or host audio content. Login credentials are stored locally, preferring the system's secure storage. Authenticated requests include the login information required by the service.
