# TweakBox

iOS 上的离线插件开发与文件管理工具：编辑源码、本地编译打包、导出头文件、管理文件，全部离线运行。需要 iOS 18 或更高版本。

作者 / 维护者：DD

## 界面

三个标签页：

- **文件**：新建文件夹/空文件、导入、搜索、排序、显示隐藏文件、多选、复制/移动/删除（移入回收站）、压缩/解压（含 rar/7z 与加密包密码）、分享与预览；文本与 plist 编辑、Hex 查看、Mach-O 依赖编辑、音视频播放、证书/描述文件只读属性；ipa/tipa、Mach-O 与应用包长按可直接导出头文件，源码包与文件夹可导入为项目，其他 App 分享的文件也会落到这里。
- **项目**：新建或导入插件项目（系统文件或文件管理器），编辑源码，本地编译打包为 deb / dylib，查看构建日志与结果；含共用回收站。
- **设置**：构建设置、优化方案、存储空间、界面设置（外观跟随系统/浅色/深色、语言中文/English 默认简体中文、长按菜单吸附左侧/右侧）直接在主设置界面分组里选，后台运行与任务通知开关。

界面采用自绘液态玻璃风格，全系统同一套毛玻璃实现；悬浮胶囊底栏，图标含浅色/深色/tinted 三种变体。

## 沙盒目录

文件共享已开启（`UIFileSharingEnabled` 与 `UISupportsDocumentBrowser` 为 true、`LSSupportsOpeningDocumentsInPlace` 为 false，系统「文件」App 显示文件夹；别的 App 分享文件走分享扩展：分享面板选 TweakBox（最多 25 个），扩展把文件拷进 App Group 共享容器 `TweakBoxShareInbox`（组名动态发现：签名工具写入的 `ALTAppGroups`、本进程 entitlement 实际值、工程写死值依次试，兼容重签改组）并打开主 App（`UIWindowScene.open`），主 App 扫取导入 Documents 根目录，成功/失败都提示，导入失败的文件留待下次扫描重试）：打开手机「文件」App →「浏览」→「我的 iPhone」→「TweakBox」，即是 App 的 Documents 目录，可直接放取文件，与 App 内文件页同一份。启动时自动建好 `Projects/`，Documents 不为空，文件夹稳定出现；点开头的隐藏目录（如 `.TweakBoxTrash/`）在系统「文件」App 里不显示，只能在 App 内管理。签名工具的「文件共享」选项需打开（关时工具会改写文件共享键，文件夹不显示）。默认目录统一命名：

- `Projects/`：项目唯一主文件夹。每个项目一个容器 `Projects/<项目名>/`，内含同名源码目录（配置为 `TweakBox.json`）、`Builds/`（构建结果）与 `Attachments/`（附件）；导入暂存与无归属旧构建收在主文件夹隐藏区，文件根目录不散落项目与构建文件夹。
- `头文件导出/`：头文件导出的 ZIP，只留这一份（临时目录导出后即删）。
- `.TweakBoxTrash/`：文件与项目共用回收站（隐藏，一直保留到手动永久删除或清空）。
- `Library/Caches/com.tweakbox.sdk/`：SDK 缓存，可在设置 → 存储空间清理。插件构建增量复用未改动文件的对象文件（缓存 `Builds/.object-cache`，随构建清理），参数变化自动失效。

## 后台任务与文件提供者

长任务（插件编译、头文件导出、压缩/解压大包、导入）开始时申请后台保活并提交 `BGProcessingTask`（标识 `com.tweakbox.app.processing`），切后台后系统授予处理窗口时继续运行； iOS 26 起另提交 `BGContinuedProcessingTask`（通配标识 `com.tweakbox.app.continued.*`），系统以 Live Activity 显示进度。完成或失败按「任务通知」开关发本地通知（前台不重复弹）。iOS 18 上系统只给有限保活窗口，超长任务仍可能被挂起，回前台后继续收尾。

文件提供者扩展（`com.tweakbox.app.FileProvider`）把项目目录暴露给系统「文件」App 与其他 App：后备存储是 App Group 容器的 `Projects/`，`Documents/Projects` 是指向它的符号链接（启动时自动建立并搬移已有项目），两边读写同一份文件。签名须保留 App Group entitlement（轻松签文件共享/沙盒选项打开、扩展一并签名）；组被剥掉时项目退回 Documents 真实目录，文件提供者看不到项目，其余功能不受影响。

## SDK 与工具链

iOS 26.0 SDK 已预置（`Resources/SDK26.zip` 及校验清单），首次构建时自动解压，之后纯离线使用；编译 SDK 固定 iOS 26.0，插件最低系统固定 iOS 15.0。工具链（clang、lld、libLLVM、perl、ios_system）与头文件导出库以 xcframework 形式随仓库放在 `Vendor/`，运行时资源与 SDK 在 `Resources/`，克隆或下载仓库后无需联网即可构建打包。同一份依赖另存于本仓库 Release 附件（tag `deps1` 与 `sdk26`）作备份；依赖缺失时运行 `bash Scripts/fetch-deps.sh` 可补下载。头文件导出库源码在 `Vendor/REipa`，`Vendor/ClassDump` 为其预编译静态库，改源码后需重新编译替换。

## 构建

本地构建（Mac + Xcode 26）：

1. 依赖已随仓库提供，无需下载；若 `Vendor/` 或 `Resources/SDK26.zip` 缺失，在仓库根目录运行 `bash Scripts/fetch-deps.sh` 补齐。
2. 用 Xcode 打开 `TweakBox.xcodeproj`，选择 TweakBox scheme，目标选真机（arm64）。工具链无模拟器切片，模拟器不能完整构建/运行本应用，请使用真机。
3. 在 Signing & Capabilities 中选择自己的开发团队（bundle id 为 `com.tweakbox.app`），Build & Run。

打 IPA（ad-hoc 签名，与 CI 相同）：

```bash
xcodebuild -configuration Release -project TweakBox.xcodeproj -scheme TweakBox -sdk iphoneos -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO -derivedDataPath DerivedData build
bash Scripts/package.sh   # 产物为仓库根目录 TweakBox.ipa
```

CI 使用 GitHub Actions，在 `macos-26-intel` runner 上调用同一套脚本做云端编译验证。

## 工程结构

- `App/`：应用入口、主题与统一组件、图标、启动屏与本地化。
- `Features/`：文件管理、项目、编辑器、播放器等界面。
- `Core/`：编译引擎、打包、SDK 资源、归档、头文件导出与存储清理。
- `Resources/`：预置 SDK 与运行时资源。
- `Vendor/`：工具链 xcframework 与第三方组件。
- `Scripts/`：依赖下载脚本 `fetch-deps.sh` 与 IPA 打包脚本 `package.sh`（组装、签名与体积校验），CI 直接调用。
