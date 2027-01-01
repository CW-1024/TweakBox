#!/bin/bash
# TweakBox 依赖获取脚本：下载工具链框架、运行时资源与 iOS 26.0 SDK。
#
# 在仓库根目录执行，只需联网运行一次：
#   bash Scripts/fetch-deps.sh
# 下载后 Vendor/ 与 Resources/ 齐全，之后构建与打包均可离线进行。
# CI 也调用本脚本，保证云端与本地用同一份依赖。

set -e
cd "$(dirname "$0")/.."

BASE=https://github.com/CW-1024/TweakBox/releases/download
DEPS_SHA256=673eb12a3bd5b8e6e0efaa828ab85a453377f740c0d0afb2bfd39e58ab02b9bb

# 工具链框架（clang、lld、libLLVM、perl、ios_system、头文件导出库）
# 与运行时资源（ClangInclude、Include、Perl、logos、VendorFrameworks）
curl -fL "$BASE/deps1/TweakBoxDeps.zip" -o TweakBoxDeps.zip
echo "$DEPS_SHA256  TweakBoxDeps.zip" | shasum -a 256 -c -
unzip -oq TweakBoxDeps.zip
rm TweakBoxDeps.zip

# iOS 26.0 SDK（App 运行时预置，首次构建时在 App 内解压）
mkdir -p Resources
curl -fL "$BASE/sdk26/SDK26.zip" -o Resources/SDK26.zip
test "$(stat -f%z Resources/SDK26.zip)" -gt 40000000

du -sh Resources/* Vendor/*
