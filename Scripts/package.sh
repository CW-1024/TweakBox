#!/bin/bash
# TweakBox 打包脚本：将构建产物组装、签名并打成 IPA。
#
# 在仓库根目录执行，前置条件是 xcodebuild 已构建完成，
# DerivedData/Build/Products/Release-iphoneos/TweakBox.app 存在。
# 产物为仓库根目录下的 TweakBox.ipa。

set -e

# 定位构建产物
APP=$(find DerivedData/Build/Products/Release-iphoneos -maxdepth 1 -name 'TweakBox.app' -print -quit)
if [ -z "$APP" ]; then
  APP=$(find "$HOME/Library/Developer/Xcode/DerivedData" -path '*/Build/Products/*/TweakBox.app' -print -quit)
fi
if [ -z "$APP" ]; then
  APP=$(find . -name 'TweakBox.app' -print -quit)
fi
echo "Found app: $APP"
test -d "$APP"
du -sh "$APP" "$APP"/*

# 资源完整性校验：SDK 与工具链资源必须进包，缺失时直接失败并留下清单，
# 避免产出体积异常小、装上不能打包的 IPA。
test "$(stat -f%z "$APP/SDK26.zip")" -gt 40000000
for d in Perl ClangInclude logos Include VendorFrameworks Frameworks; do test -d "$APP/$d"; done
for f in commands.plist commandDictionary.plist extraCommandsDictionary.plist SDK26Resource.plist; do test -f "$APP/$f"; done

# 组装 Payload
rm -rf Payload TweakBox.ipa
mkdir Payload
cp -R "$APP" Payload/

# 由内向外逐个签名，entitlements 只落在主 App 与分享扩展上：
# 1. 嵌入的 framework 不带 entitlements
for f in Payload/TweakBox.app/Frameworks/*.framework; do codesign --force --sign - "$f"; done
# 2. 分享扩展带自己的 entitlements（App Group）
codesign --force --sign - --entitlements ShareExtension/TweakBoxShare.entitlements Payload/TweakBox.app/PlugIns/TweakBoxShare.appex
# 3. 主 App 带自己的 entitlements（App Group）
codesign --force --sign - --entitlements App/TweakBox.entitlements Payload/TweakBox.app

# 校验签名（--deep 已覆盖嵌套的扩展与 framework）
codesign --verify --deep --verbose=2 Payload/TweakBox.app

# 打成 IPA
zip -qr TweakBox.ipa Payload
ls -lh TweakBox.ipa

# 正常 IPA 约 88 MB：过小说明资源没进包，过大说明框架/资源重复打入，
# 两种都直接失败并留下上面的 du 清单，不产出体积异常的包。
IPA_SIZE=$(stat -f%z TweakBox.ipa)
test "$IPA_SIZE" -gt 70000000
test "$IPA_SIZE" -lt 130000000
