#!/bin/bash
# 全套依赖更新：LLVM 23 工具链组装 + libarchive/Perl/ios_system 交叉编译，
# 产物直接落到仓库 Vendor/ 与 Resources/，并打包 TweakBoxDeps.zip。
set -euo pipefail
cd "$(dirname "$0")/.."
WORK="${RUNNER_TEMP:-/tmp}/deps-build"
mkdir -p "$WORK"

echo "== 下载并修正 LLVM 23.1.8 工具链 =="
curl -fL -o "$WORK/toolchain.tar.gz" \
  "https://github.com/CW-1024/TweakBox/releases/download/toolchain-23.1.8/toolchain.tar.gz"
tar xzf "$WORK/toolchain.tar.gz" -C "$WORK"
TC="$WORK/toolchain"
# 打包时版本化 dylib 名未修正，dlopen 会找不到依赖，这里统一改名引用。
for f in "$TC/clang.framework/clang" "$TC/clang.framework/libclang-cpp.dylib" \
         "$TC/lld.framework/lld"; do
  install_name_tool -change "@rpath/libLLVM.23.1.dylib" \
    "@rpath/libLLVM.framework/libLLVM" "$f" || true
  install_name_tool -change "@rpath/libLLVM.dylib" \
    "@rpath/libLLVM.framework/libLLVM" "$f" || true
done
install_name_tool -change "@rpath/libclang-cpp.23.1.dylib" \
  "@rpath/libclang-cpp.dylib" "$TC/clang.framework/clang" || true
install_name_tool -id @rpath/libLLVM.framework/libLLVM "$TC/libLLVM.framework/libLLVM"
install_name_tool -id @rpath/libclang-cpp.dylib "$TC/clang.framework/libclang-cpp.dylib"
nm -gU "$TC/clang.framework/clang" | grep tweakbox_clang_main
nm -gU "$TC/lld.framework/lld" | grep tweakbox_lld_main
otool -L "$TC/clang.framework/clang" "$TC/lld.framework/lld"

echo "== 组装 xcframework（保留现有骨架，只换二进制）=="
cp "$TC/clang.framework/clang" Vendor/clang.xcframework/ios-arm64/clang.framework/clang
cp "$TC/clang.framework/libclang-cpp.dylib" \
  Vendor/clang.xcframework/ios-arm64/clang.framework/libclang-cpp.dylib
cp "$TC/lld.framework/lld" Vendor/lld.xcframework/ios-arm64/lld.framework/lld
cp "$TC/libLLVM.framework/libLLVM" \
  Vendor/libLLVM.xcframework/ios-arm64/libLLVM.framework/libLLVM
rm -rf Resources/ClangInclude
cp -R "$TC/ClangInclude" Resources/ClangInclude

echo "== 交叉编译 libarchive / Perl / ios_system =="
run_logged() {
  local name="$1"; shift
  if ! "$@" > "$WORK/$name.log" 2>&1; then
    cat "$WORK/$name.log"
    exit 1
  fi
  cat "$WORK/$name.log"
}
run_logged libarchive bash Scripts/build-libarchive.sh
test -f Vendor/libarchive/libarchive.a || { echo "错误：libarchive.a missing"; grep -iE "error|错误|failed|fatal" "$WORK/libarchive.log" | tail -5; tail -5 "$WORK/libarchive.log" | sed 's/^/  /'; exit 1; }
run_logged perl bash Scripts/build-perl.sh "$PWD/Resources/logos/bin/logos.pl"
test -f "${RUNNER_TEMP:-/tmp}/perl-build/perl.tar.gz" || { echo "错误：perl.tar.gz missing"; grep -iE "error|错误|failed|fatal" "$WORK/perl.log" | tail -5; tail -5 "$WORK/perl.log" | sed 's/^/  /'; exit 1; }
rm -rf Resources/Perl Vendor/perl.xcframework
tar xzf "${RUNNER_TEMP:-/tmp}/perl-build/perl.tar.gz"
run_logged ios-system bash Scripts/build-ios-system.sh

echo "== 清理仓库残留 =="
rm -rf Vendor/MBProgressHUD
rm -f Core/TweakBoxTreeSitter.h Core/TweakBoxTreeSitter.m \
  Core/TweakBoxTreeSitterQueries.h

echo "== 打包 TweakBoxDeps.zip =="
zip -qry "$WORK/TweakBoxDeps.zip" \
  Vendor/clang.xcframework Vendor/lld.xcframework Vendor/libLLVM.xcframework \
  Vendor/perl.xcframework Vendor/ios_system.xcframework Vendor/ClassDump \
  Vendor/libarchive Vendor/libarchive-headers \
  Resources/ClangInclude Resources/Include Resources/Perl \
  Resources/logos Resources/VendorFrameworks
SHA="$(shasum -a 256 "$WORK/TweakBoxDeps.zip" | awk '{print $1}')"
echo "$SHA  TweakBoxDeps.zip" > "$WORK/TweakBoxDeps.zip.sha256"
sed -i '' "s/^DEPS_SHA256=.*/DEPS_SHA256=$SHA/" Scripts/fetch-deps.sh
sed -i '' 's|/deps1/TweakBoxDeps.zip|/deps2/TweakBoxDeps.zip|' Scripts/fetch-deps.sh
ls -lh "$WORK/TweakBoxDeps.zip"
du -sh Vendor/* Resources/ClangInclude Resources/Perl
