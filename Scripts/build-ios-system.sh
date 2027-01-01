#!/bin/bash
# 交叉编译 ios_system 3.0.7 为 iOS arm64 xcframework，产物落 Vendor/。
# 上游 tag 带 v 前缀（v3.0.7）；工程无共享 scheme，用 -target 构建单个
# ios_system framework（C/ObjC 五个源文件，无 Swift、无子模块依赖），
# 不走上游 xcfs 全套框架打包。只保留 ios-arm64 切片。
set -euo pipefail
set -E
trap 'echo "::error::build-ios-system.sh 失败 line $LINENO: $BASH_COMMAND"' ERR
trap 'rc=$?; if [ $rc -ne 0 ]; then echo "::error::build-ios-system.sh exit $rc stage=${STAGE:-start}"; fi' EXIT
cd "$(dirname "$0")/.."

VERSION="3.0.7"
WORK="${RUNNER_TEMP:-/tmp}/ios-system"
OUT="${1:-Vendor/ios_system.xcframework}"
rm -rf "$WORK"
mkdir -p "$WORK"

echo "== 克隆 ios_system v$VERSION =="
STAGE="克隆 ios_system v$VERSION"
echo "::notice::build-ios-system.sh $STAGE"
git clone --depth 1 --branch "v$VERSION" \
  https://github.com/holzschu/ios_system.git "$WORK/src"

echo "== 编译 iOS arm64（Release，最低 iOS 14.0 沿用上游工程设置）=="
xcodebuild build \
  -project "$WORK/src/ios_system.xcodeproj" \
  -target ios_system \
  -configuration Release \
  -sdk iphoneos \
  -derivedDataPath "$WORK/DerivedData" \
  ARCHS=arm64 VALID_ARCHS=arm64 ONLY_ACTIVE_ARCH=NO \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" \
  DEBUG_INFORMATION_FORMAT=dwarf

FRAMEWORK="$WORK/DerivedData/Build/Products/Release-iphoneos/ios_system.framework"
test -d "$FRAMEWORK"
# 公开头文件只有 ios_system.h（其余为工程内头文件，不进 framework），核对一遍。
test -f "$FRAMEWORK/Headers/ios_system.h"
test -f "$FRAMEWORK/Modules/module.modulemap"
strip -x "$FRAMEWORK/ios_system"

echo "== 打包 xcframework（仅 ios-arm64）=="
rm -rf "$OUT"
mkdir -p "$(dirname "$OUT")"
xcodebuild -create-xcframework \
  -framework "$FRAMEWORK" \
  -output "$OUT"
# 与现有包形态一致：声明 dSYMs 路径并留空目录（不带调试符号）。
mkdir -p "$OUT/ios-arm64/dSYMs"
/usr/libexec/PlistBuddy -c \
  "Add :AvailableLibraries:0:DebugSymbolsPath string dSYMs" \
  "$OUT/Info.plist"

echo "== 核对产物 =="
STAGE="核对产物"
echo "::notice::build-ios-system.sh $STAGE"
find "$OUT" | sort
lipo -info "$OUT/ios-arm64/ios_system.framework/ios_system"
# App 引擎依赖的符号必须齐全，缺任一即失败。
nm -gU "$OUT/ios-arm64/ios_system.framework/ios_system" > "$WORK/symbols.txt"
for sym in ios_switchSession ios_setStreams ios_setenv ios_getCommandStatus \
           initializeEnvironment commandsAsString joinMainThread \
           thread_stdin thread_stdout thread_stderr; do
  grep -q " _$sym\$" "$WORK/symbols.txt" || { echo "::error::缺少符号：$sym"; exit 1; }
done
echo "引擎符号齐全"
du -sh "$OUT" "$OUT/ios-arm64/ios_system.framework/ios_system"
