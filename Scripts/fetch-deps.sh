#!/bin/bash
# TweakBox 依赖获取脚本：下载工具链框架、运行时资源与 iOS 26.0 SDK。
#
# 依赖已随仓库提供，正常克隆/下载仓库后无需运行本脚本，可直接离线构建。
# 仅当 Vendor/ 或 Resources/SDK26.zip 缺失时才联网补下载：
#   bash Scripts/fetch-deps.sh
# CI 也调用本脚本，依赖齐全时直接跳过。

set -e
cd "$(dirname "$0")/.."

BASE=https://github.com/CW-1024/TweakBox/releases/download
DEPS_SHA256=673eb12a3bd5b8e6e0efaa828ab85a453377f740c0d0afb2bfd39e58ab02b9bb

# 工具链框架（clang、lld、libLLVM、perl、ios_system、头文件导出库）
# 与运行时资源（ClangInclude、Include、Perl、logos、VendorFrameworks）
if [ ! -d Vendor/clang.xcframework ]; then
  curl -fL "$BASE/deps1/TweakBoxDeps.zip" -o TweakBoxDeps.zip
  echo "$DEPS_SHA256  TweakBoxDeps.zip" | shasum -a 256 -c -
  unzip -oq TweakBoxDeps.zip
  rm TweakBoxDeps.zip
fi

# iOS 26.0 SDK（App 运行时预置，首次构建时在 App 内解压）
mkdir -p Resources
if [ ! -f Resources/SDK26.zip ]; then
  curl -fL "$BASE/sdk26slim/SDK26.zip" -o Resources/SDK26.zip
fi
test "$(stat -f%z Resources/SDK26.zip)" -gt 30000000

# ios_system 的 Info.plist 声明了 dSYMs 路径，空目录 git 不保存，构建前补上
mkdir -p Vendor/ios_system.xcframework/ios-arm64/dSYMs

du -sh Resources/* Vendor/*

# 临时诊断：把编译 error 行发成注解便于定位，定位后删除。
xcodebuild -configuration Release -project TweakBox.xcodeproj -scheme TweakBox -sdk iphoneos -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO -derivedDataPath DerivedData build > /tmp/diag.log 2>&1 || true
grep -E "error:" /tmp/diag.log | head -30 | while IFS= read -r line; do echo "::error::$line"; done
