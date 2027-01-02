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
DEPS_SHA256=ecbc7f083518d5ffa92aa7ad73c0407454c8025187c0e65f2806fa4286756ec3

# 工具链框架（clang、lld、libLLVM、perl、ios_system、头文件导出库）
# 与运行时资源（ClangInclude、Include、Perl、logos、VendorFrameworks）
if [ ! -d Vendor/clang.xcframework ]; then
  curl -fL "$BASE/deps2/TweakBoxDeps.zip" -o TweakBoxDeps.zip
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

# 静音保活文件 TweakBoxKeepAlive.wav：1 秒单声道 44.1kHz 16-bit 全零采样，二进制不进仓库，构建前生成
if [ ! -f Resources/TweakBoxKeepAlive.wav ]; then
  python3 -c "import wave; w=wave.open('Resources/TweakBoxKeepAlive.wav','wb'); w.setnchannels(1); w.setsampwidth(2); w.setframerate(44100); w.writeframes(bytes(88200)); w.close()"
fi

# ios_system 的 Info.plist 声明了 dSYMs 路径，空目录 git 不保存，构建前补上
mkdir -p Vendor/ios_system.xcframework/ios-arm64/dSYMs

du -sh Resources/* Vendor/*

