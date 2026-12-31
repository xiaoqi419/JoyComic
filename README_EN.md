<div align="center">

<img src="assets/app.jpg" alt="JoyComic" width="120" height="120" />

# JoyComic

### Multi-Source iOS & Android Comic Reader & HD Anime Client

[Official Website](https://joycomic.ojason.top) · [简体中文](README.md) · [English](README_EN.md)

Built with Flutter, **JoyComic** delivers a Liquid Glass light/dark interface across **iOS and Android**, unifying 6 built-in comic sources, custom JSON rule extensions, an integrated HD anime video player, 5-mode reading, offline downloads with integrity verification, PDF export, and WebDAV cloud sync.

🌐 **Official Website**: [https://joycomic.ojason.top](https://joycomic.ojason.top) · 💬 **Community**: [Learn AI, join LINUX DO](https://linux.do) · Current release: `2.1.0`

[![Website](https://img.shields.io/badge/website-joycomic.ojason.top-C93033?style=flat-square&logo=vercel&logoColor=white)](https://joycomic.ojason.top)
[![LINUX DO](https://img.shields.io/badge/community-LINUX%20DO-1E88E5?style=flat-square&logo=discourse&logoColor=white)](https://linux.do)
[![Version](https://img.shields.io/badge/version-2.1.0-C93033?style=flat-square&logo=semver&logoColor=white)](https://github.com/xiaoqi419/JoyComic/releases)
[![Flutter](https://img.shields.io/badge/Flutter-3.32%2B-02569B?style=flat-square&logo=flutter&logoColor=white)](https://flutter.dev)
[![Dart](https://img.shields.io/badge/Dart-3.10%2B-0175C2?style=flat-square&logo=dart&logoColor=white)](https://dart.dev)
[![Platform](https://img.shields.io/badge/platform-iOS%20%7C%20Android-000000?style=flat-square&logo=flutter&logoColor=white)](#download)
[![License](https://img.shields.io/badge/license-personal%20use-9F7AEA?style=flat-square)](#disclaimer)
[![CI](https://img.shields.io/badge/CI-GitHub%20Actions-2088FF?style=flat-square&logo=githubactions&logoColor=white)](https://github.com/xiaoqi419/JoyComic/actions)

[![Downloads](https://img.shields.io/github/downloads/xiaoqi419/JoyComic/total?style=flat-square&logo=github&logoColor=white&label=downloads)](https://github.com/xiaoqi419/JoyComic/releases)
[![Stars](https://img.shields.io/github/stars/xiaoqi419/JoyComic?style=flat-square&logo=githubstars&logoColor=white)](https://github.com/xiaoqi419/JoyComic/stargazers)
[![Forks](https://img.shields.io/github/forks/xiaoqi419/JoyComic?style=flat-square&logo=github&logoColor=white)](https://github.com/xiaoqi419/JoyComic/network/members)
[![Last Commit](https://img.shields.io/github/last-commit/xiaoqi419/JoyComic?style=flat-square&logo=git&logoColor=white)](https://github.com/xiaoqi419/JoyComic/commits)
[![Repo Size](https://img.shields.io/github/repo-size/xiaoqi419/JoyComic?style=flat-square&logo=github&logoColor=white)](#)
[![Issues](https://img.shields.io/github/issues/xiaoqi419/JoyComic?style=flat-square&logo=githubissues&logoColor=white)](https://github.com/xiaoqi419/JoyComic/issues)

[![Powered by 100milionseek](https://100milionseek.top/badge.svg)](https://100milionseek.top/)

</div>

> JoyComic does not provide, host or distribute any comic or video content. The app is a third-party client that connects only to content services chosen by the user. All content remains the property of its original authors and the respective platforms. Please comply with the laws of your jurisdiction and the terms of service of those platforms.

---

## ✨ Features

- **Liquid Glass UI & Dual-Platform Polish**: Adaptive light/dark themes, floating glass navigation, skeleton loaders, and tactile haptic feedback; Android adds Edge-to-Edge layout, 120Hz high-refresh-rate selection, adaptive launcher icons, and system back-gesture handling.
- **Multi-Source Hub + Custom Rules**: Built-in adapters for **Bika (PicACG)**, **JM**, **E-Hentai / ExHentai**, **Hitomi.la**, **HTManga**, and **nHentai**, plus declarative JSON rules for importing extra community sources.
- **Content Discovery**: Home recommendations, full category browsing, rankings, cross-source unified search, reverse image search, and related recommendations.
- **Comic Details & Single-Image Favorites**: Full metadata, chapter lists, cloud & local favorites, single-page image bookmarking, comments, likes, sharing, and accurate reading-progress restoration.
- **Five Reading Modes**: Vertical continuous (webtoon), single-page LTR, single-page RTL, double-page LTR, and double-page RTL — with gesture zoom, bounded preloading, automatic corrupt-image recovery, and chapter switching.
- **HD Anime Video Player**: Hardware-accelerated `media_kit` playback supporting multi-line HLS streams, quality switching, episode identity matching, automatic failover, and seamless resume across fullscreen and quality changes.
- **Offline Downloads & PDF Export**: Chapter download queue with pause/resume, file container integrity checks, missing-page detection and repair, and single-chapter PDF export.
- **Cloud Sync & Network Resilience**: WebDAV backup and restore for reading history, favorites, single-image bookmarks, and video playback progress; built-in multi-node DoH DNS resolution and automatic route failover.
- **Privacy & Diagnostics**: Biometric/PIN app lock, custom disguise app icons, unified cache/storage quota controls, and sanitized runtime log viewer/export.

## 🔐 Sign-in & Source Capabilities

| Source | Anonymous Browsing | Optional / Account Capabilities |
| --- | --- | --- |
| JM | Supported | Cloud favorites, favorites sync, anime video & comments |
| Bika (PicACG) | Required | Content browsing, favorites, comments, anime video & profile |
| E-Hentai / ExHentai | Supported | Cookie sign-in unlocks ExHentai galleries and full account browsing |
| Hitomi.la / HTManga / nHentai | Supported | Full browsing, tag filtering, offline downloads & unified search |
| Custom JSON Rules | Depends on source | Extend browsing, categories & search into the unified reader |

After signing in or out, the home, category, category-content, and favorites pages automatically refresh the corresponding source state.

## 🏗️ Tech Stack

- **Framework**: Flutter `3.32+` / Dart `3.10+`
- **Networking & Parsing**: `dio`, `dio_cookie_manager`, `cookie_jar`, `crypto`, `pointycastle`, `html`
- **Storage & Sync**: `sqlite3`, `shared_preferences`, `flutter_secure_storage`, `archive`, `pdf`
- **Navigation & State**: `provider`, `go_router`, `cupertino_native_better`
- **Reader & Video Media**: `cached_network_image_ce`, `photo_view`, `scrollable_positioned_list`, `media_kit`

Request signing, image descrambling, offline integrity checks, PDF archiving, and WebDAV sync are all implemented in Dart/Flutter. The iOS project can be generated at CI build time.

## 📥 Download

Visit the official website **[joycomic.ojason.top](https://joycomic.ojason.top)** or download the latest installers directly from [Releases](https://github.com/xiaoqi419/JoyComic/releases):

### Android (Signed APK)
- Most modern Android phones: install **`joycomic-v*-arm64-v8a-signed.apk`** (recommended).
- Legacy 32-bit Android devices: install **`joycomic-v*-armeabi-v7a-signed.apk`**.
- Signed with a fixed release keystore under application ID `top.ojason.joycomic` for seamless in-place upgrades.

### iOS / iPadOS (Unsigned IPA)
- Download **`joycomic-unsigned.ipa`** and install via TrollStore or a signing tool:
  1. [TrollStore](https://github.com/opa334/TrollStore) (recommended, permanent install without re-signing), or sideload via [AltStore](https://altstore.io/) / [SideStore](https://sidestore.io/) / [Sideloadly](https://sideloadly.io/)
  2. Or sign with `codesign` / Xcode using your own Apple Developer certificate

## 🔧 Local Development

Requirements:

- Flutter `3.32.0` or newer
- Dart `3.10.0` or newer
- JDK 17/21 + Android SDK for Android builds; macOS with Xcode for iOS builds

```shell
flutter pub get
flutter test
flutter run
```

Run static analysis:

```shell
flutter analyze
```

## 📦 Building for Android & iOS

Local Android split-per-ABI Release APKs (copy `android/key.properties.example` to `android/key.properties` to enable release signing):

```shell
flutter pub get
flutter build apk --release --split-per-abi
```

Local macOS iOS unsigned build:

```shell
flutter create . --platforms=ios
flutter pub get
dart run flutter_launcher_icons
flutter build ios --release --no-codesign
```

GitHub Actions workflows (`.github/workflows/build-android.yml` and `.github/workflows/build-ios.yml`) automatically build signed Android APKs and unsigned iOS IPAs on manual dispatch or `v*` tags.

## 📁 Project Structure

```text
android/          Android project, manifest, R8 rules & adaptive icons
lib/
  comic_source/   Source contracts, built-in sources & JSON rule engine
  network/        API clients, auth, DoH, parsing & video pipeline
  database/       Favorites, bookmarks, history & download persistence
  foundation/     Downloads, PDF export, WebDAV sync, cache & diagnostics
  views/          Pages, multi-mode reader & anime video player
  theme/          Liquid Glass 2.0 theme tokens & responsive UI specs
test/             Unit, regression & widget tests
```

## 🔒 Security and Privacy

- Account credentials are stored in system secure storage, never in plain config files.
- Runtime logs redact accounts, passwords, session tokens, and sensitive request headers.
- WebDAV configuration and backups are provided and managed solely by the user.
- Never expose credentials, session tokens, or private server addresses in issues, logs, or screenshots.

## 🤝 Acknowledgements

JoyComic is an independent, original project. It is **not a fork** of any existing repository, and no source code was copied or vendored from the projects below. Their protocols, architecture and implementation approaches were studied as references during development, and JoyComic reimplements everything in its own code. Sincere thanks to the authors for making their work public:

- **[PicaComic](https://github.com/Pacalini/PicaComic)** — multi-source contract architecture, Bika protocol and network-layer design reference. Maintained fork of [wgh136/PicaComic](https://github.com/wgh136/PicaComic) by [nyne](https://github.com/wgh136); both are MIT-licensed.
- **[haka_comic](https://github.com/raoxwup/haka_comic)** — reader canvas rendering path, JM image descrambling and reading-interaction reference.

Thanks also to:

- The official Flutter / Dart framework and ecosystem

## 📄 Disclaimer

This project is intended for learning, research and personal use only. Users are responsible for judging the legality of content sources and assume full responsibility for any use of this software. The project name, icon and third-party platform names do not imply any official partnership or authorization.

---

<div align="center">

<sub>Built with ❤️ using Flutter · Visit <a href="https://joycomic.ojason.top">joycomic.ojason.top</a> · Community <a href="https://linux.do">LINUX DO</a></sub>

⭐ If this project helps you, a Star is appreciated

</div>
