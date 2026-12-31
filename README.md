<div align="center">

<img src="assets/app.jpg" alt="JoyComic" width="120" height="120" />

# JoyComic

### 多源聚合 · iOS & Android 双端漫画阅读与高清动漫客户端

[官方网站](https://joycomic.ojason.top) · [简体中文](README.md) · [English](README_EN.md)

基于 Flutter 构建，**JoyComic** 采用 Liquid Glass 视觉体系并原生支持 **iOS 与 Android 双平台**，内置 6 大主流漫画源并支持自定义 JSON 规则扩展，集成高清动漫追番播放器、五模式漫画精读、离线下载防缺页校验、整章 PDF 导出与 WebDAV 跨设备云同步。

🌐 **官方网站**：[https://joycomic.ojason.top](https://joycomic.ojason.top) · 💬 **交流社区**：[学AI，上 LINUX DO](https://linux.do) · 当前版本：`2.1.0`

[![Website](https://img.shields.io/badge/官网-joycomic.ojason.top-C93033?style=flat-square&logo=vercel&logoColor=white)](https://joycomic.ojason.top)
[![LINUX DO](https://img.shields.io/badge/社区-LINUX%20DO-1E88E5?style=flat-square&logo=discourse&logoColor=white)](https://linux.do)
[![Version](https://img.shields.io/badge/version-2.1.0-C93033?style=flat-square&logo=semver&logoColor=white)](https://github.com/xiaoqi419/JoyComic/releases)
[![Flutter](https://img.shields.io/badge/Flutter-3.32%2B-02569B?style=flat-square&logo=flutter&logoColor=white)](https://flutter.dev)
[![Dart](https://img.shields.io/badge/Dart-3.10%2B-0175C2?style=flat-square&logo=dart&logoColor=white)](https://dart.dev)
[![Platform](https://img.shields.io/badge/platform-iOS%20%7C%20Android-000000?style=flat-square&logo=flutter&logoColor=white)](#下载安装)
[![License](https://img.shields.io/badge/license-个人学习使用-9F7AEA?style=flat-square)](#声明)
[![CI](https://img.shields.io/badge/CI-GitHub%20Actions-2088FF?style=flat-square&logo=githubactions&logoColor=white)](https://github.com/xiaoqi419/JoyComic/actions)

[![Downloads](https://img.shields.io/github/downloads/xiaoqi419/JoyComic/total?style=flat-square&logo=github&logoColor=white&label=downloads)](https://github.com/xiaoqi419/JoyComic/releases)
[![Stars](https://img.shields.io/github/stars/xiaoqi419/JoyComic?style=flat-square&logo=githubstars&logoColor=white)](https://github.com/xiaoqi419/JoyComic/stargazers)
[![Forks](https://img.shields.io/github/forks/xiaoqi419/JoyComic?style=flat-square&logo=github&logoColor=white)](https://github.com/xiaoqi419/JoyComic/network/members)
[![Last Commit](https://img.shields.io/github/last-commit/xiaoqi419/JoyComic?style=flat-square&logo=git&logoColor=white)](https://github.com/xiaoqi419/JoyComic/commits)
[![Repo Size](https://img.shields.io/github/repo-size/xiaoqi419/JoyComic?style=flat-square&logo=github&logoColor=white)](#)
[![Issues](https://img.shields.io/github/issues/xiaoqi419/JoyComic?style=flat-square&logo=githubissues&logoColor=white)](https://github.com/xiaoqi419/JoyComic/issues)

[![Powered by 100milionseek](https://100milionseek.top/badge.svg)](https://100milionseek.top/)

</div>

> JoyComic 不提供、存储或分发漫画与视频资源。应用仅作为第三方客户端连接用户选择的内容服务，内容版权归原作者及对应平台所有。请遵守所在地法律法规及内容服务的使用条款。

---

## ✨ 核心功能

- **液态玻璃界面与双端原生打磨**：全新适配浅色与深色双主题、底部悬浮毛玻璃导航栏、骨架屏加载与轻触觉反馈；Android 端额外适配全面屏 Edge-to-Edge、120Hz 高刷屏、自适应图标与系统返回手势。
- **六大内置源 + 自定义扩展**：内置 **哔咔漫画 (PicACG)**、**禁漫天堂 (JM)**、**E-Hentai / ExHentai**、**Hitomi.la**、**绅士漫画**、**nHentai** 六大内容源，并支持导入声明式 JSON 规则扩展更多站点。
- **全站内容发现**：聚合首页推荐、全量分类、热门排行、跨源统一搜索、以图搜图与相关作品推荐。
- **作品详情与单图收藏**：完整作品简介、章节目录、云端与本地收藏、阅读器内单图精选收藏、评论点赞分享与精确阅读进度恢复。
- **五种精读模式**：支持纵向连续（条漫）、单页左右翻页、双页左右跨屏翻页，配备手势双击缩放、智能窗口预载、异常坏图清理重试与无缝切章。
- **高清动漫直放播放器**：内置 `media_kit` 硬件解码播放内核，支持多线路 HLS 影视直放、清晰度随时切换、按真实集名精确切线与全屏续播防丢进度。
- **离线下载与 PDF 导出**：章节后台下载队列支持暂停/恢复与持久化，自动校验图片容器完整性、识别缺失页并支持补下及单章 PDF 一键导出分享。
- **云端备份与网络自愈**：阅读历史、漫画收藏、单图精选与追番进度统一支持 WebDAV 打包备份还原；内置多节点 DoH 加密解析与多图床/多节点自动容灾。
- **隐私保护与运行诊断**：支持面容 / 密码锁与桌面伪装图标、统一缓存容量清理，以及脱敏日志查看与导出。

## 🔐 登录与站点说明

| 内容源 | 匿名浏览 | 账号 / 扩展能力 |
| --- | --- | --- |
| 禁漫天堂 (JM) | 无需登录 | 云端收藏、收藏同步、动漫影视与评论 |
| 哔咔 (PicACG) | 需要登录 | 全站浏览、收藏、评论、哔咔动漫与个人资料 |
| E-Hentai / ExHentai | 无需登录 | 支持 Cookie 登录解锁 ExHentai 里站画廊 |
| Hitomi.la / 绅士漫画 / nHentai | 无需登录 | 榜单分类、标签筛选、离线缓存与统一搜索 |
| 自定义 JSON 规则源 | 视站源而定 | 一键导入第三方扩展源并融入全局搜索与书架 |

登录或退出后，首页、分类页、分类内容页和收藏页会自动刷新对应内容源的状态。

## 🏗️ 技术栈

- **跨平台框架**：Flutter `3.32+` / Dart `3.10+`
- **网络与协议解析**：`dio`、`dio_cookie_manager`、`cookie_jar`、`crypto`、`pointycastle`、`html`
- **持久化与离线打包**：`sqlite3`、`shared_preferences`、`flutter_secure_storage`、`archive`、`pdf`
- **状态与原生界面**：`provider`、`go_router`、`cupertino_native_better`
- **阅读器与影视媒体**：`cached_network_image_ce`、`photo_view`、`scrollable_positioned_list`、`media_kit`

请求签名、图片解扰、离线完整性校验、PDF 导出与 WebDAV 同步均由 Dart / Flutter 代码完成，iOS 工程可在 CI 构建时自动生成。

## 📥 下载安装

前往官方网站 **[joycomic.ojason.top](https://joycomic.ojason.top)** 查看产品介绍，或直接在 [Releases](https://github.com/xiaoqi419/JoyComic/releases) 页下载对应平台的最新安装包：

### Android（正式签名 APK，推荐）
- 绝大多数现代安卓手机直接下载 **`joycomic-v*-arm64-v8a-signed.apk`** 即可安装；
- 老旧 32 位安卓设备可下载 **`joycomic-v*-armeabi-v7a-signed.apk`**；
- 固定包名 `top.ojason.joycomic` 并使用正式签名密钥，后续新版可直接覆盖升级，不丢收藏与历史记录。

### iOS / iPadOS（未签名 IPA）
- 下载 **`joycomic-unsigned.ipa`**，配合签名或巨魔工具安装到真机：
  1. 推荐使用 [TrollStore](https://github.com/opa334/TrollStore)（巨魔商店，免签永久安装），或通过 [AltStore](https://altstore.io/) / [SideStore](https://sidestore.io/) / [Sideloadly](https://sideloadly.io/) 进行自签安装；
  2. 或使用个人 Apple 开发者证书通过 `codesign` / Xcode 重签安装。

## 🔧 本地开发

环境要求：

- Flutter `3.32.0` 或更高版本
- Dart `3.10.0` 或更高版本
- 构建 Android 需要 JDK 17/21 与 Android SDK；构建 iOS 需要 macOS 与 Xcode

```shell
flutter pub get
flutter test
flutter run
```

运行静态分析：

```shell
flutter analyze
```

## 📦 构建双端安装包

本地构建 Android 分架构 Release APK（配置 `android/key.properties` 后自动启用正式签名，模板见 `android/key.properties.example`）：

```shell
flutter pub get
flutter build apk --release --split-per-abi
```

本地 macOS 构建 iOS 无签名包：

```shell
flutter create . --platforms=ios
flutter pub get
dart run flutter_launcher_icons
flutter build ios --release --no-codesign
```

仓库内置 GitHub Actions 双端自动构建流水线（`.github/workflows/build-android.yml` 与 `.github/workflows/build-ios.yml`），手动触发或推送 `v*` 标签即可自动产出已签名 Android APK 与未签名 iOS IPA。

## 📁 项目结构

```text
android/          Android 工程、权限、混淆规则与自适应图标配置
lib/
  comic_source/   多源契约、内置适配器与自定义规则引擎
  network/        API 请求、鉴权、DoH 解析与影视媒体链路
  database/       收藏、单图精选、历史与离线下载持久化
  foundation/     离线下载、PDF 导出、WebDAV 同步、缓存与诊断
  views/          主页面、五模式阅读器与高清影视播放器
  theme/          Liquid Glass 2.0 主题令牌与响应式界面规范
test/             单元测试、回归测试与组件测试
```

## 🔒 安全与隐私

- 账号凭据通过系统安全存储保存，不写入普通配置文件。
- 日志会对账号、密码、会话及敏感请求信息进行脱敏。
- WebDAV 配置与备份由用户自行提供和管理。
- 请勿在 Issue、日志或截图中公开账号凭据、会话令牌或私人服务器地址。

## 🤝 致谢

JoyComic 是独立原创项目，**不是任何仓库的 fork**，也未从下述项目复制或内置任何源代码。开发过程中参考了它们的协议、架构与实现思路，具体代码均由本项目自行实现。感谢作者公开分享工作成果：

- **[PicaComic](https://github.com/Pacalini/PicaComic)** — 多源契约架构、哔咔协议与网络层设计参考。该项目是 [wgh136/PicaComic](https://github.com/wgh136/PicaComic)（作者 [nyne](https://github.com/wgh136)）的维护分支，两者均为 MIT 许可。
- **[haka_comic](https://github.com/raoxwup/haka_comic)** — 阅读器画布绘制路径、禁漫图片解扰与阅读交互参考。

同时感谢：

- Flutter / Dart 官方框架与生态

## 📄 声明

本项目仅供学习、研究与个人使用。使用者应自行判断内容来源的合法性，并承担使用本软件产生的全部责任。项目名称、图标与第三方平台名称不代表任何官方合作或授权关系。

---

<div align="center">

<sub>Built with ❤️ using Flutter · 访问官网 <a href="https://joycomic.ojason.top">joycomic.ojason.top</a> · 社区交流 <a href="https://linux.do">LINUX DO</a></sub>

⭐ 如果这个项目对你有帮助，欢迎 Star 支持

</div>
