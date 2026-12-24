<div align="center">
  <img width="160" height="160" src="assets/branding/logo.png" alt="喜牛拉雅">
  <h1>喜牛拉雅</h1>
  <p>使用 Flutter 开发的喜马拉雅第三方下载与收听客户端</p>

  [![CI](https://github.com/lldxwn/xiniulaya/actions/workflows/ci.yml/badge.svg)](https://github.com/lldxwn/xiniulaya/actions/workflows/ci.yml)
  [![GitHub release](https://img.shields.io/github/v/release/lldxwn/xiniulaya)](https://github.com/lldxwn/xiniulaya/releases/latest)
  [![GitHub downloads](https://img.shields.io/github/downloads/lldxwn/xiniulaya/total)](https://github.com/lldxwn/xiniulaya/releases)
  [![License](https://img.shields.io/badge/license-AGPL--3.0--or--later-blue)](LICENSE)
</div>

<br/>

## 简介

喜牛拉雅（XMPlus 衍生版）是一个基于 Flutter 的 Android 收听与下载客户端，支持账号登录、音频播放、离线下载、书架管理、评论查看、播放进度记忆与本地备份等常用功能，并针对横屏、平板等大屏设备做了布局适配。

本项目基于 [teikengstudio/XMPlus](https://github.com/teikengstudio/XMPlus) 修改而来，沿用其 **AGPL-3.0-or-later** 许可证，所有修改后的源码均在本仓库公开。

## 下载

从 [Releases](https://github.com/lldxwn/xiniulaya/releases) 下载最新版安装包（Android arm64）。

## 主要功能

- 喜马拉雅账号登录、多账号切换与听时查看
- 播放页：倍速、定时关闭、播放模式、播放列表、评论、文稿、片头片尾跳过
- 播放页快捷按钮：支持自定义，最多 8 个，默认展示 6 个
- 书架与收听历史、专辑订阅更新
- 离线下载、批量下载与下载管理
- 横屏与平板大屏适配，播放页支持沉浸式横屏布局
- 深色模式、主题色、本地备份与恢复

## 构建

需要 Flutter 3.47.9（Dart 3.13.7）及 Android SDK。

```sh
flutter pub get --enforce-lockfile
bash tool/build_android_media.sh
flutter build apk --release --split-per-abi --no-pub
```

Windows 构建说明见 `licenses/native/SOURCE-MATERIALS-INCOMPLETE.txt`。

## 许可与来源

- 本项目按 [AGPL-3.0-or-later](LICENSE) 提供，修改版与衍生作品须继续以 AGPL-3.0 开源，并在分发时提供完整对应源码。
- 本项目基于 [teikengstudio/XMPlus](https://github.com/teikengstudio/XMPlus) 修改，原作者版权声明予以保留。
- 第三方组件与原生媒体库保留各自许可与版权声明，详见 [NOTICE](NOTICE) 和 `licenses/`。

## 免责声明

本项目为第三方非官方客户端，与喜马拉雅无隶属、合作或背书关系。项目仅供学习、研究与个人使用，请遵守平台规则、版权及当地法律法规，不得用于商业侵权或违法用途。

## 致谢

- [teikengstudio/XMPlus](https://github.com/teikengstudio/XMPlus)：本项目的基础项目
- [PiliPlus](https://github.com/bggRGjQaUbCoE/PiliPlus)：界面与 Windows runner 参考
- [Ximalaya-Downloader-Next](https://github.com/sld272/Ximalaya-Downloader-Next)：登录相关实现参考
- [Flutter](https://flutter.dev/) · [media-kit](https://github.com/media-kit/media-kit) · [Dio](https://pub.dev/packages/dio) · [FFmpeg](https://ffmpeg.org/)
