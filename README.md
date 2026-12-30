# TweakBox

离线插件开发与文件管理工具：文件管理、插件编译打包、头文件导出，开箱离线运行。

## 界面

- **文件**：新建文件夹/空文件、导入、搜索、排序、显示隐藏文件、多选、
  复制/移动/删除、压缩/解压（含 rar/7z 与加密包密码）、分享、预览、
  文本与 plist 编辑、Hex 查看、Mach-O 依赖编辑、音视频播放、导入为项目；
  其他 App 分享的文件可落到文件里
- **项目**：新建/导入插件项目（系统文件或从文件管理器选择），编辑源码，
  本地编译打包 deb/dylib，构建日志与结果，回收站
- **设置**：构建设置、头文件导出（从 IPA / Mach-O 导出 class-dump 头文件）、
  存储空间、界面设置（跟随系统/浅色/深色）、语言（中文/English，默认中文）、
  后台运行与任务通知开关
- 液态玻璃 UI：iOS 26 真玻璃，旧系统毛玻璃兜底；悬浮胶囊底栏；
  图标含浅色/深色/tinted 三变体

## SDK 与工具链

iOS 26.0 SDK 已预置（`Resources/SDK26.zip` + 校验清单），首次构建自动解压，
之后纯离线；部署目标可选 15.0 起。工具链 xcframework
（clang/lld/libLLVM/perl/ios_system）和头文件导出预编译库均已预置，
无需跑生成/下载脚本。

## 构建

1. 解压本包，用 Xcode 26 打开 `TweakBox.xcodeproj`
2. 选择 TweakBox scheme，目标选真机（arm64）或模拟器
3. 在 Signing & Capabilities 里选自己的开发团队（bundle id `com.tweakbox.app`）
4. 直接 Build & Run

巨魔/越狱环境可 ad-hoc 签名安装；个人证书签名需在 Xcode 选团队。
不含 IPA 打包功能。

## 代码结构

- `App/`：入口与设置、主题与统一组件、图标与本地化
- `Features/`：文件管理、项目、编辑器、播放器等界面
- `Core/`：编译引擎、打包、SDK、归档、头文件导出、存储清理
- `Resources/`、`Vendor/`：预置 SDK、工具链与第三方组件

CI：GitHub Actions macOS 云端编译验证。
