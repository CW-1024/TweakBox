#!/bin/bash
# 交叉编译 LLVM/clang/lld 为 iOS arm64 动态库，供 App 内嵌调用。
# 产物：toolchain.tar.gz（clang/lld/libLLVM 三个 framework + ClangInclude 头文件）
set -euo pipefail

VERSION="23.1.8"
WORK="${RUNNER_TEMP:-/tmp}/toolchain"
mkdir -p "$WORK"
cd "$WORK"

echo "== 下载 LLVM $VERSION 源码 =="
curl -fL -o llvm.tar.xz \
  "https://github.com/llvm/llvm-project/releases/download/llvmorg-$VERSION/llvm-project-$VERSION.src.tar.xz"
tar xf llvm.tar.xz
SRC="$WORK/llvm-project-$VERSION.src"
JOBS="$(sysctl -n hw.ncpu)"
echo "并行任务数：$JOBS"

echo "== 编译宿主 tablegen =="
cmake -S "$SRC/llvm" -B build-host -G Ninja \
  -DCMAKE_BUILD_TYPE=Release \
  -DLLVM_ENABLE_PROJECTS="clang;lld" \
  -DLLVM_TARGETS_TO_BUILD="AArch64" \
  -DLLVM_INCLUDE_TESTS=OFF -DLLVM_INCLUDE_EXAMPLES=OFF -DLLVM_INCLUDE_BENCHMARKS=OFF \
  -DLLVM_ENABLE_TERMINFO=OFF -DLLVM_ENABLE_ZLIB=OFF -DLLVM_ENABLE_ZSTD=OFF \
  -DLLVM_ENABLE_LIBXML2=OFF -DLLVM_ENABLE_LIBEDIT=OFF
cmake --build build-host --target llvm-tblgen clang-tblgen -j "$JOBS"

echo "== 交叉编译 iOS arm64 =="
SDK="$(xcrun --sdk iphoneos --show-sdk-path)"
cmake -S "$SRC/llvm" -B build-ios -G Ninja \
  -DCMAKE_TOOLCHAIN_FILE="$SRC/llvm/cmake/platforms/iOS.cmake" \
  -DCMAKE_OSX_SYSROOT="$SDK" \
  -DCMAKE_OSX_ARCHITECTURES="arm64" \
  -DCMAKE_OSX_DEPLOYMENT_TARGET="16.0" \
  -DCMAKE_BUILD_TYPE=Release \
  -DLLVM_TABLEGEN="$WORK/build-host/bin/llvm-tblgen" \
  -DCLANG_TABLEGEN="$WORK/build-host/bin/clang-tblgen" \
  -DLLVM_ENABLE_PROJECTS="clang;lld" \
  -DLLVM_TARGETS_TO_BUILD="AArch64" \
  -DLLVM_BUILD_TOOLS=OFF -DLLVM_BUILD_UTILS=OFF \
  -DLLVM_INCLUDE_TESTS=OFF -DLLVM_INCLUDE_EXAMPLES=OFF -DLLVM_INCLUDE_BENCHMARKS=OFF \
  -DLLVM_ENABLE_TERMINFO=OFF -DLLVM_ENABLE_ZLIB=OFF -DLLVM_ENABLE_ZSTD=OFF \
  -DLLVM_ENABLE_LIBXML2=OFF -DLLVM_ENABLE_LIBEDIT=OFF -DLLVM_ENABLE_FFI=OFF \
  -DLLVM_ENABLE_THREADS=ON -DLLVM_ENABLE_EH=ON -DLLVM_ENABLE_RTTI=ON \
  -DLLVM_LINK_LLVM_DYLIB=ON -DCLANG_LINK_CLANG_DYLIB=ON \
  -DCLANG_ENABLE_ARCMT=OFF -DCLANG_ENABLE_STATIC_ANALYZER=OFF \
  -DCLANG_BUILD_TOOLS=OFF -DLLD_BUILD_TOOLS=OFF
cmake --build build-ios --target LLVM clang-cpp lldMachO lldCommon clang-resource-headers -j "$JOBS"

echo "== 编译入口封装 =="
cat > wrapper_clang.cpp <<'EOF'
// clang 驱动入口：App 通过 dlopen 调用，不依赖上游内部符号名。
// 编译带 -fvisibility=hidden，入口须显式 default 可见性才导出。
#include "llvm/Support/LLVMDriver.h"
extern int clang_main(int Argc, char **Argv, const llvm::ToolContext &);
extern "C" __attribute__((visibility("default"))) int tweakbox_clang_main(int argc, char **argv) {
    llvm::ToolContext Ctx{argv[0], nullptr, false};
    return clang_main(argc, argv, Ctx);
}
EOF
cat > wrapper_lld.cpp <<'EOF'
// lld Mach-O 链接入口：App 通过 dlopen 调用，不依赖上游内部符号名。
// 编译带 -fvisibility=hidden，入口须显式 default 可见性才导出。
#include "lld/Common/Driver.h"
#include "llvm/Support/raw_ostream.h"
#include <vector>
LLD_HAS_DRIVER(macho)
extern "C" __attribute__((visibility("default"))) int tweakbox_lld_main(int argc, char **argv) {
    std::vector<const char *> args(argv, argv + argc);
    lld::DriverDef drivers[] = {{lld::Flavor::Darwin, &lld::macho::link}};
    return lld::lldMain(args, llvm::outs(), llvm::errs(), drivers).retCode;
}
EOF
INCLUDES=(
  -I"$SRC/llvm/include" -I"$WORK/build-ios/include"
  -I"$SRC/clang/include" -I"$WORK/build-ios/tools/clang/include"
  -I"$SRC/lld/include"
)
COMMON=(
  -target arm64-apple-ios16.0 -isysroot "$SDK" -O2 -std=c++17
  -fvisibility=hidden -fno-exceptions -fno-rtti
  -L"$WORK/build-ios/lib" -Wl,-rpath,@loader_path -Wl,-rpath,@loader_path/..
)
clang++ "${COMMON[@]}" "${INCLUDES[@]}" -dynamiclib \
  -install_name @rpath/clang.framework/clang \
  wrapper_clang.cpp \
  "$SRC/clang/tools/driver/driver.cpp" \
  "$SRC/clang/tools/driver/cc1_main.cpp" \
  "$SRC/clang/tools/driver/cc1as_main.cpp" \
  "$SRC/clang/tools/driver/cc1gen_reproducer_main.cpp" \
  -lclang-cpp -lLLVM -lc++ -framework CoreFoundation \
  -o clang.dylib
clang++ "${COMMON[@]}" "${INCLUDES[@]}" -dynamiclib \
  -install_name @rpath/lld.framework/lld \
  wrapper_lld.cpp \
  -llldMachO -llldCommon -lLLVM -lc++ -framework CoreFoundation \
  -o lld.dylib

echo "== 打包 =="
OUT="$WORK/toolchain"
mkdir -p "$OUT/clang.framework" "$OUT/lld.framework" "$OUT/libLLVM.framework"
cp clang.dylib "$OUT/clang.framework/clang"
cp "$WORK/build-ios/lib/libclang-cpp.dylib" "$OUT/clang.framework/libclang-cpp.dylib"
cp lld.dylib "$OUT/lld.framework/lld"
cp "$WORK/build-ios/lib/libLLVM.dylib" "$OUT/libLLVM.framework/libLLVM"
RESOURCE_INCLUDE="$(echo "$WORK"/build-ios/lib/clang/*/include)"
cp -R "$RESOURCE_INCLUDE" "$OUT/ClangInclude"
rm -f "$OUT/ClangInclude"/__clang_cuda* "$OUT/ClangInclude"/__clang_hip*
echo "$VERSION" > "$OUT/VERSION"
install_name_tool -id @rpath/libLLVM.framework/libLLVM "$OUT/libLLVM.framework/libLLVM"
install_name_tool -id @rpath/libclang-cpp.dylib "$OUT/clang.framework/libclang-cpp.dylib"
for f in "$OUT/clang.framework/clang" "$OUT/clang.framework/libclang-cpp.dylib" \
         "$OUT/lld.framework/lld"; do
  install_name_tool -change "@rpath/libLLVM.23.1.dylib" \
    "@rpath/libLLVM.framework/libLLVM" "$f" || true
  install_name_tool -change "@rpath/libLLVM.dylib" \
    "@rpath/libLLVM.framework/libLLVM" "$f" || true
done
install_name_tool -change "@rpath/libclang-cpp.23.1.dylib" \
  "@rpath/libclang-cpp.dylib" "$OUT/clang.framework/clang" || true
strip -x "$OUT/clang.framework/clang" "$OUT/clang.framework/libclang-cpp.dylib" \
  "$OUT/lld.framework/lld" "$OUT/libLLVM.framework/libLLVM"
du -sh "$OUT"/*
nm -gU "$OUT/clang.framework/clang" | grep tweakbox
nm -gU "$OUT/lld.framework/lld" | grep tweakbox
otool -L "$OUT/clang.framework/clang"
tar czf "$WORK/toolchain.tar.gz" -C "$WORK" toolchain
ls -lh "$WORK/toolchain.tar.gz"
