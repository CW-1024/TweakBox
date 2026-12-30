# TweakBox — 最小离线版

只保留离线功能，开箱离线运行：文件管理、插件开发编译打包、头文件导出。

## 界面

- **文件**：文件管理器，新建文件夹/空文件、导入、搜索、排序、显示隐藏文件、
  多选、复制/移动/删除、压缩/解压、分享、QuickLook 预览、导入为项目；
  其他 App 分享 zip/deb/ipa/源码可落到文件里
- **项目**：新建/导入插件项目（系统文件或从文件管理器选择），编辑源码，
  本地编译打包 deb/dylib，构建日志与结果，回收站
- **设置**：构建设置、头文件导出（REipa，从 IPA / Mach-O 导出 class-dump
  头文件）、存储空间、界面设置（跟随系统/浅色/深色）、后台运行与任务通知开关
- 液态玻璃 UI：iOS 26 真玻璃，旧系统毛玻璃兜底；悬浮胶囊底栏；图标含浅色/深色/tinted 三变体；中英双语手动切换、默认中文（设置-语言，Localizable.xcstrings）

## SDK 与工具链

iOS 26.0 SDK 已预置（`Resources/SDK26.zip` + 校验清单），首次构建自动解压，
之后纯离线；部署目标可选 15.0 起。工具链 xcframework
（clang/lld/libLLVM/perl/ios_system）和 classdump 预编译库均已预置，
无需跑生成/下载脚本。

## Mac 构建

1. 解压本包，用 Xcode 26 打开 `TweakBox.xcodeproj`
2. 选择 TweakBox scheme，目标选真机（arm64）或模拟器
3. 在 Signing & Capabilities 里选自己的开发团队（bundle id `com.dylix.lite`，可改）
4. 直接 Build & Run

## 说明与未验证项

- 本包在 Linux 上组装，未经 Xcode 编译验证；文件级自检已通过
  （import 闭包、未定义符号、重复定义、工程引用零悬空）
- C++ 项目使用 26.0 SDK 头文件编译，未验证，报错请回传日志
- 巨魔/越狱环境可 ad-hoc 签名安装；个人证书签名需在 Xcode 选团队
- 不含 IPA 打包功能

## 代码结构

- `App/`：入口与设置、主题与统一组件、图标与本地化
- `Features/`：文件管理、项目列表与存储、编辑器、构建设置与日志、
  二进制工具（Hex/Mach-O）、plist 编辑、音视频播放器
- `Core/`：编译引擎与控制器、打包、SDK、压缩导入、头文件导出、
  存储清理、语言与长任务支持；文件统一 Dylix 前缀命名
- `Resources/`、`Vendor/`：预置 SDK、工具链与第三方库
