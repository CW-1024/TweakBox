#!/bin/bash
# 交叉编译 libarchive 为 iOS arm64 静态库，供 App 内嵌链接（替代系统 libarchive）。
#
# 产物：
#   Vendor/libarchive/libarchive.a            libarchive + zstd/lz4/xz/bzip2 合并的单个静态库
#   Vendor/libarchive-headers/archive.h       与库同版本的头文件
#   Vendor/libarchive-headers/archive_entry.h
#
# 压缩过滤器全开：zstd / lz4 / xz(lzma) / bzip2 / gzip(zlib)。
# 其中 zstd、lz4、xz、bzip2 静态编入合并库；gzip 用 iOS SDK 的系统 zlib，
# xar 格式用 SDK 的系统 libxml2，字符集转换用系统 libiconv，
# zip AES-256 加密/解密用 CommonCrypto（libSystem 内置）。
# 因此 App 链接时除 libarchive.a 外还需：-lz -lxml2 -liconv
#
# 用法（GitHub Actions macos-26 或本机 Mac 均可）：
#   bash Scripts/build-libarchive.sh
set -euo pipefail
set -E
trap 'echo "::error::build-libarchive.sh 失败 line $LINENO: $BASH_COMMAND"' ERR
trap 'rc=$?; if [ $rc -ne 0 ]; then echo "::error::build-libarchive.sh exit $rc stage=${STAGE:-start}"; fi' EXIT

# 版本均为核对上游时的最新稳定版，下载后校验 SHA256 再解压。
LIBARCHIVE_VERSION="3.8.12"
LIBARCHIVE_SHA256="6f7a14d9988277aa115ef9b6c83a4aaae8e0ff0aa5861ed1e743dbd81f4d7454"
ZSTD_VERSION="1.6.0"
ZSTD_SHA256="2ba599ae2a257976278e7e71e998433a387bfd18aa7b78678229fd5d84f5e9b8"
LZ4_VERSION="1.12.0"
LZ4_SHA256="90da509d3f0e5d4c6457ab1046a32c986a8e0785ab899086df1cffbcc2220954"
XZ_VERSION="5.8.5"
XZ_SHA256="7393bd41ebac79c9817547f27b599a55db5574978f5902453f5a9e6665fec789"
BZIP2_VERSION="1.0.8"
BZIP2_SHA256="ab5a03176ee106d3f0fa90e381da478ddae405918153cca248e682cd0c4a2269"

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WORK="${RUNNER_TEMP:-/tmp}/tweakbox-libarchive"
PREFIX="$WORK/prefix"
SDK="$(xcrun --sdk iphoneos --show-sdk-path)"
CLANG="$(xcrun --sdk iphoneos --find clang)"
JOBS="$(sysctl -n hw.ncpu)"
export ZERO_AR_DATE=1

rm -rf "$WORK"
mkdir -p "$WORK/src" "$PREFIX"
cd "$WORK"

echo "SDK：$SDK"
echo "并行任务数：$JOBS"

# 下载源码包并校验，解压到 src/ 下，目录名即包名去掉 .tar.gz。
fetch() {
  local url="$1" sha="$2" file
  file="$(basename "$url")"
  echo "== 下载 $file =="
  curl -fL --retry 3 -o "$file" "$url"
  echo "$sha  $file" | shasum -a 256 -c -
  tar xzf "$file" -C src
}

fetch "https://github.com/libarchive/libarchive/releases/download/v$LIBARCHIVE_VERSION/libarchive-$LIBARCHIVE_VERSION.tar.gz" "$LIBARCHIVE_SHA256"
fetch "https://github.com/facebook/zstd/releases/download/v$ZSTD_VERSION/zstd-$ZSTD_VERSION.tar.gz" "$ZSTD_SHA256"
fetch "https://github.com/lz4/lz4/releases/download/v$LZ4_VERSION/lz4-$LZ4_VERSION.tar.gz" "$LZ4_SHA256"
fetch "https://github.com/tukaani-project/xz/releases/download/v$XZ_VERSION/xz-$XZ_VERSION.tar.gz" "$XZ_SHA256"
fetch "https://sourceware.org/pub/bzip2/bzip2-$BZIP2_VERSION.tar.gz" "$BZIP2_SHA256"

# 各依赖共用的交叉编译参数。
#
# CMAKE_SYSTEM_NAME 故意写 Darwin 而不是 iOS：libarchive 3.8.12 的 CMake 只在
# Darwin 分支探测 libSystem 的 CommonCrypto 摘要（ARCHIVE_CRYPTO_*_LIBSYSTEM），
# 写 iOS 会走非 Darwin 分支去找 OpenSSL/mbedtls，摘要实现一个都探不到。
# 真正的目标平台由 -target arm64-apple-ios18.0 与 iphoneos SDK 决定。
# 查找路径限定在自备 prefix 与 iOS SDK 内，防止误链宿主 Mac 的 Homebrew 库
# （ENABLE_* 探不到依赖时只会静默关掉对应过滤器，所以后面还要逐项断言）。
COMMON_CMAKE=(
  -G "Unix Makefiles"
  -DCMAKE_BUILD_TYPE=Release
  -DCMAKE_SYSTEM_NAME=Darwin
  -DCMAKE_SYSTEM_PROCESSOR=arm64
  -DCMAKE_OSX_SYSROOT="$SDK"
  -DCMAKE_OSX_ARCHITECTURES=arm64
  -DCMAKE_OSX_DEPLOYMENT_TARGET=18.0
  -DCMAKE_C_COMPILER="$CLANG"
  -DCMAKE_C_FLAGS="-target arm64-apple-ios18.0"
  -DCMAKE_POSITION_INDEPENDENT_CODE=ON
  -DCMAKE_INSTALL_PREFIX="$PREFIX"
  -DCMAKE_INSTALL_LIBDIR=lib
  -DCMAKE_FIND_ROOT_PATH="$PREFIX;$SDK"
  -DCMAKE_FIND_ROOT_PATH_MODE_PROGRAM=NEVER
  -DCMAKE_FIND_ROOT_PATH_MODE_LIBRARY=ONLY
  -DCMAKE_FIND_ROOT_PATH_MODE_INCLUDE=ONLY
  -DCMAKE_FIND_ROOT_PATH_MODE_PACKAGE=ONLY
  -DBUILD_TESTING=OFF
)

echo "== 编译 zstd $ZSTD_VERSION =="
STAGE="编译 zstd $ZSTD_VERSION"
echo "::notice::build-libarchive.sh $STAGE"
cmake -S "src/zstd-$ZSTD_VERSION/build/cmake" -B build-zstd "${COMMON_CMAKE[@]}" \
  -DZSTD_BUILD_STATIC=ON -DZSTD_BUILD_SHARED=OFF \
  -DZSTD_BUILD_PROGRAMS=OFF -DZSTD_BUILD_TESTS=OFF \
  -DZSTD_MULTITHREAD_SUPPORT=ON -DZSTD_LEGACY_SUPPORT=OFF
cmake --build build-zstd -j "$JOBS"
cmake --install build-zstd

echo "== 编译 lz4 $LZ4_VERSION =="
STAGE="编译 lz4 $LZ4_VERSION"
echo "::notice::build-libarchive.sh $STAGE"
cmake -S "src/lz4-$LZ4_VERSION/build/cmake" -B build-lz4 "${COMMON_CMAKE[@]}" \
  -DBUILD_SHARED_LIBS=OFF -DBUILD_STATIC_LIBS=ON \
  -DLZ4_BUILD_CLI=OFF -DLZ4_BUILD_LEGACY_LZ4C=OFF \
  -DLZ4_STATIC_MULTITHREAD=OFF
cmake --build build-lz4 -j "$JOBS"
cmake --install build-lz4

echo "== 编译 xz ${XZ_VERSION}（liblzma）=="
cmake -S "src/xz-$XZ_VERSION" -B build-xz "${COMMON_CMAKE[@]}" \
  -DBUILD_SHARED_LIBS=OFF \
  -DXZ_NLS=OFF -DXZ_DOC=OFF \
  -DXZ_TOOL_XZ=OFF -DXZ_TOOL_XZDEC=OFF -DXZ_TOOL_LZMADEC=OFF \
  -DXZ_TOOL_LZMAINFO=OFF -DXZ_TOOL_SCRIPTS=OFF -DXZ_TOOL_SYMLINKS=OFF
cmake --build build-xz -j "$JOBS"
cmake --install build-xz

echo "== 编译 bzip2 $BZIP2_VERSION =="
STAGE="编译 bzip2 $BZIP2_VERSION"
echo "::notice::build-libarchive.sh $STAGE"
# bzip2 上游只有手写 Makefile，没有 CMake；只编 libbz2.a，不编命令行工具。
make -C "src/bzip2-$BZIP2_VERSION" libbz2.a \
  CC="$CLANG -target arm64-apple-ios18.0 -isysroot $SDK" \
  CFLAGS="-O2 -Wall -D_FILE_OFFSET_BITS=64" \
  AR="$(xcrun --find ar)" RANLIB="$(xcrun --find ranlib)"
mkdir -p "$PREFIX/lib" "$PREFIX/include"
cp "src/bzip2-$BZIP2_VERSION/libbz2.a" "$PREFIX/lib/"
cp "src/bzip2-$BZIP2_VERSION/bzlib.h" "$PREFIX/include/"

ls -lh "$PREFIX/lib/"*.a

echo "== 编译 libarchive $LIBARCHIVE_VERSION =="
STAGE="编译 libarchive $LIBARCHIVE_VERSION"
echo "::notice::build-libarchive.sh $STAGE"
# 选项名以 3.8.12 源码 CMakeLists.txt 为准（注意 ENABLE_BZip2 的大小写）。
# 依赖路径全部预置到自备 prefix / iOS SDK，不让 CMake 自己去宿主上找；
# PkgConfig 直接禁用，避免它报出宿主 zstd 的路径。
cmake -S "src/libarchive-$LIBARCHIVE_VERSION" -B build-libarchive "${COMMON_CMAKE[@]}" \
  -DBUILD_SHARED_LIBS=OFF \
  -DENABLE_TAR=OFF -DENABLE_CPIO=OFF -DENABLE_CAT=OFF -DENABLE_UNZIP=OFF \
  -DENABLE_TEST=OFF -DENABLE_COVERAGE=OFF \
  -DENABLE_ZLIB=ON -DENABLE_BZip2=ON -DENABLE_LZMA=ON \
  -DENABLE_LZ4=ON -DENABLE_ZSTD=ON \
  -DENABLE_LZO=OFF -DENABLE_LIBB2=OFF \
  -DENABLE_OPENSSL=OFF -DENABLE_MBEDTLS=OFF -DENABLE_NETTLE=OFF \
  -DENABLE_MD=OFF -DENABLE_CNG=OFF \
  -DENABLE_LIBXML2=ON -DENABLE_EXPAT=OFF -DENABLE_BSDXML=OFF \
  -DENABLE_WIN32_XMLLITE=OFF \
  -DENABLE_ICONV=ON -DENABLE_XATTR=ON -DENABLE_ACL=ON \
  -DENABLE_PCREPOSIX=OFF -DENABLE_PCRE2POSIX=OFF -DENABLE_LIBGCC=OFF \
  -DPOSIX_REGEX_LIB=LIBC \
  -DCMAKE_DISABLE_FIND_PACKAGE_PkgConfig=TRUE \
  -DZLIB_INCLUDE_DIR="$SDK/usr/include" \
  -DZLIB_LIBRARY="$SDK/usr/lib/libz.tbd" \
  -DBZIP2_INCLUDE_DIR="$PREFIX/include" \
  -DBZIP2_LIBRARY="$PREFIX/lib/libbz2.a" \
  -DBZIP2_LIBRARY_RELEASE="$PREFIX/lib/libbz2.a" \
  -DLIBLZMA_INCLUDE_DIR="$PREFIX/include" \
  -DLIBLZMA_LIBRARY="$PREFIX/lib/liblzma.a" \
  -DLZ4_INCLUDE_DIR="$PREFIX/include" \
  -DLZ4_LIBRARY="$PREFIX/lib/liblz4.a" \
  -DZSTD_INCLUDE_DIR="$PREFIX/include" \
  -DZSTD_LIBRARY="$PREFIX/lib/libzstd.a" \
  -DLIBXML2_INCLUDE_DIR="$SDK/usr/include/libxml2" \
  -DLIBXML2_LIBRARY="$SDK/usr/lib/libxml2.tbd" \
  -DICONV_INCLUDE_DIR="$SDK/usr/include" \
  -DLIBICONV_PATH="$SDK/usr/lib/libiconv.tbd"

# ENABLE_* 探不到依赖只会静默降级，必须逐项断言 config.h，缺一项就报错停下。
echo "== 检查 libarchive 功能开关 =="
STAGE="检查 libarchive 功能开关"
echo "::notice::build-libarchive.sh $STAGE"
for macro in HAVE_LIBZ HAVE_LIBBZ2 HAVE_LIBLZMA HAVE_LIBLZ4 HAVE_LIBZSTD \
             HAVE_LIBXML2 HAVE_ICONV \
             ARCHIVE_CRYPTO_MD5_LIBSYSTEM ARCHIVE_CRYPTO_SHA1_LIBSYSTEM \
             ARCHIVE_CRYPTO_SHA256_LIBSYSTEM; do
  if grep -q "^#define $macro 1" build-libarchive/config.h; then
    echo "  $macro 已启用"
  else
    echo "::error::错误：$macro 未启用，对应过滤器/加密会缺失" >&2
    exit 1
  fi
done

cmake --build build-libarchive --target archive_static -j "$JOBS"

echo "== 合并静态库 =="
STAGE="合并静态库"
echo "::notice::build-libarchive.sh $STAGE"
mkdir -p "$ROOT/Vendor/libarchive" "$ROOT/Vendor/libarchive-headers"
OUT="$ROOT/Vendor/libarchive/libarchive.a"
xcrun libtool -static -o "$OUT" \
  build-libarchive/libarchive/libarchive.a \
  "$PREFIX/lib/libzstd.a" \
  "$PREFIX/lib/liblz4.a" \
  "$PREFIX/lib/liblzma.a" \
  "$PREFIX/lib/libbz2.a"
xcrun ranlib "$OUT"

echo "== 更新头文件 =="
STAGE="更新头文件"
echo "::notice::build-libarchive.sh $STAGE"
cp "src/libarchive-$LIBARCHIVE_VERSION/libarchive/archive.h" \
   "src/libarchive-$LIBARCHIVE_VERSION/libarchive/archive_entry.h" \
   "$ROOT/Vendor/libarchive-headers/"
cat > "$ROOT/Vendor/libarchive-headers/README.md" <<EOF
Headers and static library from libarchive v$LIBARCHIVE_VERSION, cross-compiled
for iOS arm64 (minimum iOS 18.0) by \`Scripts/build-libarchive.sh\`:

- \`Vendor/libarchive/libarchive.a\` merges libarchive $LIBARCHIVE_VERSION with
  zstd $ZSTD_VERSION, lz4 $LZ4_VERSION, xz/liblzma $XZ_VERSION and
  bzip2 $BZIP2_VERSION, all static.
- gzip uses the iOS SDK zlib, xar uses the SDK libxml2, charset conversion
  uses the SDK libiconv, and zip AES-256 uses CommonCrypto, so the app must
  also link \`-lz -lxml2 -liconv\`.
- Rebuild with \`bash Scripts/build-libarchive.sh\` on a Mac; it downloads the
  pinned upstream tarballs, verifies their SHA256, and rewrites this file.
EOF

echo "== 验证产物 =="
STAGE="验证产物"
echo "::notice::build-libarchive.sh $STAGE"
lipo -info "$OUT"
ls -lh "$OUT"
du -h "$OUT"
otool -l "$OUT" | grep -A 4 -m 1 LC_BUILD_VERSION || true

# 关键符号必须在合并库里有定义，缺了说明对应过滤器没编进去。
# 先把 nm 输出存下来再 grep，避免 grep -q 提前关管道让 nm 吃 SIGPIPE，
# 在 pipefail 下误报失败。
NM_DEFINED="$(nm "$OUT" 2>/dev/null)"
NM_UNDEFINED="$(nm -u "$OUT" 2>/dev/null)"
for sym in archive_read_support_filter_zstd archive_write_add_filter_zstd \
           archive_read_support_filter_lz4 archive_write_add_filter_lz4 \
           archive_read_support_filter_xz archive_write_add_filter_xz \
           archive_read_support_filter_bzip2 archive_write_add_filter_bzip2 \
           archive_read_support_filter_gzip archive_write_add_filter_gzip \
           archive_read_support_format_zip archive_write_set_format_zip \
           ZSTD_compressStream2 LZ4F_compressFrame lzma_easy_encoder \
           BZ2_bzCompressInit; do
  if grep -q " T _$sym\$" <<<"$NM_DEFINED"; then
    echo "  已定义 _$sym"
  else
    echo "::error::错误：合并库缺少符号 _$sym" >&2
    exit 1
  fi
done

# zip AES-256 走 CommonCrypto：这两个未定义符号必须存在，说明加密后端没被关掉。
for sym in CCCryptorCreateWithMode CCKeyDerivationPBKDF; do
  if grep -q "^_$sym\$" <<<"$NM_UNDEFINED"; then
    echo "  引用 CommonCrypto _$sym"
  else
    echo "::error::错误：未引用 _$sym，zip AES 加密后端可能缺失" >&2
    exit 1
  fi
done

echo "完成：$OUT"
echo "提醒：App 链接还需 -lz -lxml2 -liconv（gzip / xar / iconv 用系统库）"
