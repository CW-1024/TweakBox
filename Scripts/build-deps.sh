#!/bin/bash
# 全套依赖更新：LLVM 23 工具链组装 + libarchive/Perl/ios_system 交叉编译，
# 产物直接落到仓库 Vendor/ 与 Resources/，并打包 TweakBoxDeps.zip。
set -euo pipefail
set -E
trap 'echo "::error::build-deps.sh 失败 line $LINENO: $BASH_COMMAND"' ERR
trap 'rc=$?; if [ $rc -ne 0 ]; then echo "::error::build-deps.sh exit $rc stage=${STAGE:-start}"; fi' EXIT
cd "$(dirname "$0")/.."
WORK="${RUNNER_TEMP:-/tmp}/deps-build"
mkdir -p "$WORK"

echo "== 下载并修正 LLVM 23.1.8 工具链 =="
STAGE="下载并修正 LLVM 23.1.8 工具链"
echo "::notice::build-deps.sh $STAGE"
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
STAGE="交叉编译 libarchive / Perl / ios_system"
echo "::notice::build-deps.sh $STAGE"
run_logged() {
  local name="$1"; shift
  if ! "$@" > "$WORK/$name.log" 2>&1; then
    cat "$WORK/$name.log"
    python3 -c "import sys; lines=open(sys.argv[1],errors='replace').read().splitlines(); idx=[i for i,x in enumerate(lines) if ': error:' in x] or [i for i,x in enumerate(lines) if 'Error' in x and 'ignored' not in x and not x.rstrip().endswith('.pm')][-2:]; sel=[]; [sel.extend(lines[max(0,i-2):i+3]) for i in idx[:2]]; sel=(sel or [])+['---tail---']+lines[-25:]; print('::error::'+'%0A'.join(x.replace('%','%25')[:180] for x in sel))" "$WORK/$name.log"
    exit 1
  fi
  cat "$WORK/$name.log"
}
run_logged libarchive bash Scripts/build-libarchive.sh
test -f Vendor/libarchive/libarchive.a || { echo "::error::libarchive.a missing"; grep -iE "error|错误|failed|fatal" "$WORK/libarchive.log" | tail -5; tail -5 "$WORK/libarchive.log" | sed 's/^/::error::/'; exit 1; }
run_logged perl bash Scripts/build-perl.sh "$PWD/Resources/logos/bin/logos.pl"
test -f "${RUNNER_TEMP:-/tmp}/perl-build/perl.tar.gz" || { echo "::error::perl.tar.gz missing"; grep -iE "error|错误|failed|fatal" "$WORK/perl.log" | tail -5; tail -5 "$WORK/perl.log" | sed 's/^/::error::/'; exit 1; }
rm -rf Resources/Perl Vendor/perl.xcframework
tar xzf "${RUNNER_TEMP:-/tmp}/perl-build/perl.tar.gz"
run_logged ios-system bash Scripts/build-ios-system.sh

echo "== 清理仓库残留 =="
STAGE="清理仓库残留"
echo "::notice::build-deps.sh $STAGE"
rm -rf Vendor/MBProgressHUD
rm -f Core/TweakBoxTreeSitter.h Core/TweakBoxTreeSitter.m \
  Core/TweakBoxTreeSitterQueries.h

echo "== 打包 TweakBoxDeps.zip =="
STAGE="打包 TweakBoxDeps.zip"
echo "::notice::build-deps.sh $STAGE"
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
# retrigger after runner capacity cancellation
# retrigger 2
# retrigger 3
# retrigger 4
