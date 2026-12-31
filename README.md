# TweakBox

iOS 上的离线插件开发与文件管理工具：编辑源码、本地编译打包、导出头文件、管理文件，全部离线运行。需要 iOS 16 或更高版本。

作者 / 维护者：DD

## 界面

三个标签页：

- **文件**：新建文件夹/空文件、导入、搜索、排序、显示隐藏文件、多选、复制/移动/删除、压缩/解压（含 rar/7z 与加密包密码）、分享与预览；文本与 plist 编辑、Hex 查看、Mach-O 依赖编辑、音视频播放；文件可导入为项目，其他 App 分享的文件也会落到这里。
- **项目**：新建或导入插件项目（从系统文件或文件管理器选择），编辑源码，本地编译打包为 deb / dylib，查看构建日志与结果；含回收站。
- **设置**：构建设置、头文件导出（从 IPA / Mach-O 导出 class-dump 头文件）、存储空间、界面外观（跟随系统/浅色/深色）、语言（跟随系统/中文/English，默认跟随系统）、后台运行与任务通知开关。

界面采用自绘液态玻璃风格，全系统同一套毛玻璃实现；悬浮胶囊底栏，图标含浅色/深色/tinted 三种变体。设置中可释放随包的精选源码快照到 Documents 离线编辑、导出 ZIP 或恢复原始。

## 沙盒目录

手机「文件」App 中可见 TweakBox 的 Documents 目录，默认目录统一命名：

- `Projects/<项目名>/`：项目源码，项目配置为 `TweakBox.json`；项目内含 `Builds/`（构建结果）与 `Attachments/`（附件）。
- `头文件导出/`：头文件导出的具名 ZIP 副本。
- `Build-<uuid>/`、`Imported-<uuid>/`、`HeaderExport-<uuid>/`、`HeaderExports/`：构建、导入与头文件导出的内部工作目录。
- `.TweakBoxTrash/`：项目回收站（隐藏）。
- `Library/Caches/TweakBoxSDK/`、`Library/Caches/TweakBoxBuildCheckpoints/`：SDK 与构建检查点缓存，可在设置 → 存储空间清理。

## SDK 与工具链

iOS 26.0 SDK 已预置（`Resources/SDK26.zip` 及校验清单），首次构建时自动解压，之后纯离线使用；插件部署目标可选 iOS 15.0 起。工具链（clang、lld、libLLVM、perl、ios_system）与头文件导出库均以 xcframework 形式预置在 `Vendor/`，开箱可用。

## 构建

本地构建：

1. 用 Xcode 26 打开 `TweakBox.xcodeproj`。
2. 选择 TweakBox scheme，目标选真机（arm64）或模拟器。
3. 在 Signing & Capabilities 中选择自己的开发团队（bundle id 为 `com.tweakbox.app`）。
4. Build & Run。

巨魔/越狱环境可 ad-hoc 签名安装；个人证书签名需在 Xcode 中选择团队。本应用不提供 IPA 打包功能。

CI 使用 GitHub Actions，在 `macos-26-intel` runner 上做云端编译验证。

## 工程结构

- `App/`：应用入口、主题与统一组件、图标、启动屏与本地化。
- `Features/`：文件管理、项目、编辑器、播放器等界面。
- `Core/`：编译引擎、打包、SDK 资源、归档、头文件导出与存储清理。
- `Resources/`：预置 SDK、示例项目与运行时资源。
- `Vendor/`：工具链 xcframework 与第三方组件。
