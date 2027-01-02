#!/bin/bash
# 交叉编译 Perl 为 iOS arm64 动态库，供 App 内嵌调用（Logos 预处理）。
# 产物：perl.tar.gz，内含与 deps/stage 一致的布局：
#   Vendor/perl.xcframework/ios-arm64/perl.framework/perl  动态库，入口 main，App 用 dlopen 调用
#   Resources/Perl/                                        瘦身后的模块目录（PERL5LIB 指向它）
#
# 方法：Perl 官方 Configure 的交叉编译在没有 targethost 时会跳过全部运行探针，
# 要求预先备好 config.sh / config.h（见 Configure 中 usecrosscompile 分支）。
# macOS arm64 与 iOS arm64 同属 darwin，ABI 与 libc 探针结果基本一致，
# 因此先在宿主原生 Configure 一份同版本 Perl，取其 config.sh 改写为 iOS 目标
# （编译器、archname、静态扩展清单、hostperl），再 Configure -S 只做文件展开、
# 不做任何探针，最后 make。构建期需要运行的 miniperl 由 Makefile 自动符号链接
# 到 hostperl（见 Makefile.SH 中 hostperl 分支），generate_uudmap 同理用宿主版。
#
# XS 扩展全部静态链接进动态库（static_ext），不产生 .so/.bundle：
# iOS 上无法加载未签名的动态库，现有 perl 包也是这个形态（Resources/Perl 无 auto/）。
# 运行时 XSLoader::load 找到的是 perlmain.c 里预注册的 boot_* 符号，不走 dlopen。
#
# 用法：bash Scripts/build-perl.sh [logos.pl 路径]
#   给出 logos.pl 路径时，额外用宿主 Perl + 瘦身模块目录跑一遍 Logos 做验证。
set -euo pipefail
set -E

VERSION="5.44.0"
ALIASED_VERSION="0.34"
DEPLOYMENT_TARGET="16.0"
WORK="${RUNNER_TEMP:-/tmp}/perl-build"
mkdir -p "$WORK"
cd "$WORK"

JOBS="$(sysctl -n hw.ncpu)"
SDK="$(xcrun --sdk iphoneos --show-sdk-path)"
echo "并行任务数：${JOBS}，iPhoneOS SDK：$SDK"

echo "== 下载 Perl $VERSION 与 aliased $ALIASED_VERSION =="
STAGE="下载 Perl $VERSION 与 aliased $ALIASED_VERSION"
echo "::notice::build-perl.sh $STAGE"
curl -fL -o "perl-$VERSION.tar.gz" \
  "https://www.cpan.org/src/5.0/perl-$VERSION.tar.gz"
curl -fL -o "aliased-$ALIASED_VERSION.tar.gz" \
  "https://cpan.metacpan.org/authors/id/E/ET/ETHER/aliased-$ALIASED_VERSION.tar.gz"
shasum -a 256 "perl-$VERSION.tar.gz" "aliased-$ALIASED_VERSION.tar.gz"

# ---------------------------------------------------------------- 宿主 Perl
# 用途：hostperl/miniperl（构建期运行）、generate_uudmap、config.sh 模板、验证。
echo "== 编译宿主 Perl =="
STAGE="编译宿主 Perl"
echo "::notice::build-perl.sh $STAGE"
rm -rf "perl-$VERSION" host-install
tar xf "perl-$VERSION.tar.gz"
mv "perl-$VERSION" host-src
HOST_PREFIX="$WORK/host-install"
(
  cd host-src
  # 不加 -Uusedl：宿主 config.sh 要当目标模板，usedl/dlsrc 须保持 darwin 默认，
  # 否则目标 DynaLoader 无 dl_dlopen.xs 可用。
  ./Configure -des \
    -Dprefix="$HOST_PREFIX" \
    -Dman1dir=none -Dman3dir=none
  make -j "$JOBS"
  make install
)
HOSTPERL="$HOST_PREFIX/bin/perl"
"$HOSTPERL" -e 'print "宿主 Perl $^V 就绪\n"'

# ---------------------------------------------------------------- iOS 目标
echo "== 准备 iOS 交叉编译 =="
STAGE="准备 iOS 交叉编译"
echo "::notice::build-perl.sh $STAGE"
rm -rf target-src
tar xf "perl-$VERSION.tar.gz"
mv "perl-$VERSION" target-src

# 编译器包装脚本：config.sh 的 cc/ld/ar 等保持单一路径，
# 避免 ExtUtils::MakeMaker 解析带参数的命令时出问题。
mkdir -p "$WORK/tools"
cat > "$WORK/tools/ios-clang" <<EOF
#!/bin/sh
exec xcrun --sdk iphoneos clang -arch arm64 \\
  -isysroot "$SDK" -miphoneos-version-min=$DEPLOYMENT_TARGET "\$@"
EOF
for tool in ar ranlib nm; do
  cat > "$WORK/tools/ios-$tool" <<EOF
#!/bin/sh
exec xcrun --sdk iphoneos $tool "\$@"
EOF
done
chmod +x "$WORK/tools/"*

# 只保留 Logos 需要的 XS，全部静态链接；其余 XS 一律不构建（dynamic_ext 置空）。
STATIC_EXT="Cwd Digest/MD5 Fcntl IO List/Util re"
# 纯 Perl 扩展只构建依赖闭包内的：Logos 直接用的
# FindBin、Digest、Getopt/Long、Module/Load、Module/Load/Conditional，
# 以及它们传递依赖的 Carp、Exporter、Params/Check、Locale/Maketext(::Simple)、
# Module/Metadata、Text/ParseWords、File/Find、I18N/LangTags、version、Errno 等。
NONXS_EXT="Carp Digest Errno Exporter File/Find FindBin Getopt/Long \
I18N/LangTags Locale/Maketext Locale/Maketext/Simple Module/Load \
Module/Load/Conditional Module/Metadata Params/Check Text/ParseWords \
XSLoader base constant ExtUtils/Miniperl if lib parent version"

TARGET_PREFIX="$WORK/target-prefix"
python3 - "$WORK/host-src/config.sh" "$WORK/target-src/config.sh" <<PYEOF
import re, sys

src, dst = sys.argv[1], sys.argv[2]
text = open(src).read()

# 安装路径整体换成目标前缀（设备上不存在也无妨，运行时靠 PERL5LIB 找模块；
# 换掉是为了不让 Config.pm 里留宿主路径）。hostperl 等在下面单独写回。
text = text.replace("$HOST_PREFIX", "$TARGET_PREFIX")

values = {
    "cc": "$WORK/tools/ios-clang",
    "ld": "$WORK/tools/ios-clang",
    "ar": "$WORK/tools/ios-ar",
    "full_ar": "$WORK/tools/ios-ar",
    "ranlib": "$WORK/tools/ios-ranlib",
    "nm": "$WORK/tools/ios-nm",
    "archname": "arm64-darwin-2level",
    "myuname": "arm64 ios",
    "usecrosscompile": "define",
    "targetarch": "arm64-apple-ios",
    "hostperl": "$HOSTPERL",
    "perl": "$HOSTPERL",
    "hostgenerate": "$WORK/host-src/generate_uudmap",
    "usedl": "define",
    "dlsrc": "dl_dlopen.xs",
    "useshrplib": "undef",
    "static_ext": "$STATIC_EXT",
    "dynamic_ext": " ",
    "nonxs_ext": "$NONXS_EXT",
    "extensions": "$STATIC_EXT $NONXS_EXT",
    # 宿主的库/头搜索路径不能带进 iOS 构建
    "libpth": " ",
    "loclibpth": " ",
    "locincpth": " ",
    "incpth": " ",
    "glibpth": " ",
    # iOS SDK 无 sys/random.h 与 getentropy（macOS 探针结果不能带入）
    "i_sysrandom": "undef",
    "d_getentropy": "undef",
}
for key, value in values.items():
    text, n = re.subn(rf"^{key}='[^']*'$", f"{key}='{value}'", text, flags=re.M)
    if n != 1:
        sys.exit(f"config.sh 中 {key} 出现 {n} 次，无法改写")

# 去掉宿主探针带入的 macOS 版本下限与 /usr/local 路径，
# iOS 版本下限已由 ios-clang 包装脚本统一给出。
for key in ("ccflags", "cppflags", "ldflags", "lddlflags", "ccdlflags"):
    def clean(m):
        flags = m.group(1)
        flags = re.sub(r"-mmacosx-version-min=\S+", "", flags)
        flags = re.sub(r"-[IL]/usr/local/\S+", "", flags)
        return f"{key}='{flags.strip()}'"
    text = re.sub(rf"^{key}='([^']*)'$", clean, text, flags=re.M)

open(dst, "w").write(text)
print("config.sh 已改写为 iOS 目标")
PYEOF

(
  cd target-src
  # -S：只按 config.sh 展开 config.h / Makefile / cflags 等，不跑任何探针
  ./Configure -S
  # darwin 分支的 Makefile 不走 hostperl，构建期会直接运行 iOS 版 miniperl，
  # 在宿主上必然 Bad CPU type；把构建期 perl 全部指向宿主版。
  python3 - <<'PYEOF'
import re
text = open("Makefile").read()
text = re.sub(r"^MINIPERL = .*$", "MINIPERL = $(HOST_PERL) -Ilib -I.", text, flags=re.M)
text = re.sub(r"^RUN_PERL = .*$", "RUN_PERL = $(HOST_PERL) -Ilib -I.", text, flags=re.M)
text = text.replace("./miniperl$(HOST_EXE_EXT) -w", "$(HOST_PERL) -w")
open("Makefile", "w").write(text)
print("Makefile 已指向宿主 Perl")
PYEOF
  # 先单独生成 buildcustomize.pl（此规则把 ./miniperl 符号链接到 hostperl），
  # 避免并行 make 时其他任务抢在符号链接建好之前调用 ./miniperl。
  make lib/buildcustomize.pl
  # 扩展构建会直接 exec ../../miniperl，换成宿主版符号链接
  rm -f miniperl
  ln -s "$HOSTPERL" miniperl
  # depend 阶段并行会竞态创建 generate_uudmap 符号链接，先串行跑完
  make depend
  make -j "$JOBS"
)

# ---------------------------------------------------------------- 打包动态库
echo "== 链接 perl 动态库 =="
STAGE="链接 perl 动态库"
echo "::notice::build-perl.sh $STAGE"
# make 产物是可执行文件；按现有包的形态用同一批对象重链为动态库，
# 入口仍是 perlmain.c 的 main，符号默认全部导出。
cd "$WORK/target-src"
EXT_ARCHIVES="$(find lib/auto -name '*.a' | sort)"
echo "静态扩展归档："
echo "$EXT_ARCHIVES"
PERLLIBS="$(sed -n "s/^perllibs='\(.*\)'/\1/p" config.sh)"
"$WORK/tools/ios-clang" -dynamiclib \
  -install_name @rpath/perl.framework/perl \
  -o "$WORK/perl.dylib" \
  perlmain.o libperl.a $EXT_ARCHIVES libperl.a \
  $(cat ext.libs) $PERLLIBS
strip -x "$WORK/perl.dylib"
file "$WORK/perl.dylib"
otool -L "$WORK/perl.dylib"
for symbol in _main _boot_Cwd _boot_Digest__MD5 _boot_Fcntl _boot_IO _boot_List__Util; do
  nm -gU "$WORK/perl.dylib" | grep -q " T $symbol\$" \
    || { echo "::error::缺少导出符号 $symbol"; exit 1; }
  echo "导出符号 $symbol 存在"
done

OUT="$WORK/perl-stage"
rm -rf "$OUT"
mkdir -p "$OUT/Vendor/perl.xcframework/ios-arm64/perl.framework" \
         "$OUT/Resources/Perl"
cp "$WORK/perl.dylib" \
   "$OUT/Vendor/perl.xcframework/ios-arm64/perl.framework/perl"
cat > "$OUT/Vendor/perl.xcframework/ios-arm64/perl.framework/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleDevelopmentRegion</key>
	<string>en</string>
	<key>CFBundleExecutable</key>
	<string>perl</string>
	<key>CFBundleIdentifier</key>
	<string>com.tweakbox.perl</string>
	<key>CFBundleInfoDictionaryVersion</key>
	<string>6.0</string>
	<key>CFBundleName</key>
	<string>perl</string>
	<key>CFBundlePackageType</key>
	<string>FMWK</string>
	<key>CFBundleShortVersionString</key>
	<string>$VERSION</string>
	<key>CFBundleSupportedPlatforms</key>
	<array>
		<string>iPhoneOS</string>
	</array>
	<key>CFBundleVersion</key>
	<string>1</string>
	<key>MinimumOSVersion</key>
	<string>$DEPLOYMENT_TARGET</string>
	<key>UIDeviceFamily</key>
	<array>
		<integer>1</integer>
		<integer>2</integer>
	</array>
	<key>UIRequiredDeviceCapabilities</key>
	<array>
		<string>arm64</string>
	</array>
</dict>
</plist>
EOF
cat > "$OUT/Vendor/perl.xcframework/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>AvailableLibraries</key>
	<array>
		<dict>
			<key>LibraryIdentifier</key>
			<string>ios-arm64</string>
			<key>LibraryPath</key>
			<string>perl.framework</string>
			<key>SupportedArchitectures</key>
			<array>
				<string>arm64</string>
			</array>
			<key>SupportedPlatform</key>
			<string>ios</string>
		</dict>
	</array>
	<key>CFBundlePackageType</key>
	<string>XFWK</string>
	<key>XCFrameworkFormatVersion</key>
	<string>1.0</string>
</dict>
</plist>
EOF

# ---------------------------------------------------------------- 瘦身模块目录
echo "== 收取瘦身模块目录 =="
STAGE="收取瘦身模块目录"
echo "::notice::build-perl.sh $STAGE"
# 只收依赖闭包内的 .pm（XS 已静态链接，不需要 auto/ 下的任何文件）。
# unicore（约 26 MB）不收：Logos 的正则与源码处理不依赖 Unicode 属性表；
# 若将来 .x 源码里出现 \p{...} 之类用法，需要再把 unicore 加回来。
KEEP=(
  strict.pm warnings.pm warnings/register.pm utf8.pm feature.pm vars.pm
  lib.pm base.pm parent.pm constant.pm overload.pm overloading.pm if.pm re.pm
  Carp.pm Exporter.pm Exporter/Heavy.pm XSLoader.pm DynaLoader.pm
  Config.pm Config_heavy.pl Errno.pm
  FindBin.pm Cwd.pm
  File/Basename.pm File/Spec.pm File/Spec/Unix.pm File/Spec/Functions.pm
  File/Find.pm
  Digest.pm Digest/base.pm Digest/MD5.pm
  Module/Load.pm Module/Load/Conditional.pm Module/Metadata.pm
  Params/Check.pm Locale/Maketext.pm Locale/Maketext/Simple.pm
  I18N/LangTags.pm I18N/LangTags/Detect.pm I18N/LangTags/List.pm
  Getopt/Long.pm Text/ParseWords.pm
  Scalar/Util.pm List/Util.pm
  IO.pm IO/Handle.pm IO/File.pm IO/Seekable.pm
  FileHandle.pm Symbol.pm SelectSaver.pm Fcntl.pm
  version.pm version/regex.pm
)
for module in "${KEEP[@]}"; do
  if [ ! -f "lib/$module" ]; then
    echo "::error::构建产物缺少模块 lib/$module"
    exit 1
  fi
  mkdir -p "$OUT/Resources/Perl/$(dirname "$module")"
  cp "lib/$module" "$OUT/Resources/Perl/$module"
done
# aliased 不是 Perl 核心模块，单独取其 .pm
rm -rf "$WORK/aliased-$ALIASED_VERSION"
tar xf "$WORK/aliased-$ALIASED_VERSION.tar.gz" -C "$WORK"
cp "$WORK/aliased-$ALIASED_VERSION/lib/aliased.pm" "$OUT/Resources/Perl/aliased.pm"

# ---------------------------------------------------------------- 验证
echo "== 验证瘦身模块目录 =="
STAGE="验证瘦身模块目录"
echo "::notice::build-perl.sh $STAGE"
# 宿主 Perl 加载瘦身目录：.pm 必须全部来自瘦身目录（%INC 审计），
# XS 的 .bundle 只能来自宿主安装目录（设备上对应静态链接的 boot_*）。
HOST_ARCHLIB="$(dirname "$(find "$HOST_PREFIX/lib" -name Config.pm | head -1)")"
cat > "$WORK/verify.pl" <<'EOF'
use strict;
use warnings;
use FindBin;
use Digest::MD5 'md5_hex';
use Module::Load;
use Module::Load::Conditional 'can_load';
use Getopt::Long;
use Scalar::Util qw(blessed);
use aliased 'Digest::MD5' => 'MD5';

die "md5_hex 异常" unless md5_hex("tweakbox") eq "2b75398b61a83b233743a718d54d6070" && MD5->new;
die "blessed 异常" unless blessed(bless {}, "Foo") eq "Foo";
die "can_load 异常"
  unless can_load(modules => { "Digest::MD5" => undef });
my $flag = 0;
GetOptions("flag" => \$flag) or die "GetOptions 异常";

my $pruned = $ENV{PRUNED_PERL_LIB} or die "未设置 PRUNED_PERL_LIB";
my @outside = grep { index($INC{$_}, $pruned) != 0 } keys %INC;
if (@outside) {
  print "以下模块不是来自瘦身目录，说明清单有遗漏：\n";
  print "  $_ => $INC{$_}\n" for sort @outside;
  exit 1;
}
print "模块加载与 %INC 审计通过，共 ", scalar(keys %INC), " 个模块\n";
EOF
PRUNED_PERL_LIB="$OUT/Resources/Perl" \
PERL5LIB="$OUT/Resources/Perl:$HOST_ARCHLIB" \
  "$HOSTPERL" "$WORK/verify.pl"

if [ -n "${1:-}" ]; then
  echo "== 用宿主 Perl + 瘦身目录跑 Logos 验证 =="
  cat > "$WORK/sample.x" <<'EOF'
%hook SampleClass
- (void)sampleMethod {
	%orig;
}
%end
EOF
  PERL5LIB="$OUT/Resources/Perl:$HOST_ARCHLIB" \
    "$HOSTPERL" "$1" "$WORK/sample.x" > "$WORK/sample.m"
  grep -q "_logos_" "$WORK/sample.m" \
    || { echo "Logos 输出异常"; cat "$WORK/sample.m"; exit 1; }
  echo "Logos 验证通过"
fi

# ---------------------------------------------------------------- 汇总
echo "== 产物汇总 =="
STAGE="产物汇总"
echo "::notice::build-perl.sh $STAGE"
du -sh "$OUT/Vendor/perl.xcframework" "$OUT/Resources/Perl"
ls -lh "$OUT/Vendor/perl.xcframework/ios-arm64/perl.framework/perl"
echo "模块清单（共 $(find "$OUT/Resources/Perl" -type f | wc -l | tr -d ' ') 个文件）："
find "$OUT/Resources/Perl" -type f | sed "s|$OUT/Resources/Perl/||" | sort
tar czf "$WORK/perl.tar.gz" -C "$OUT" Vendor Resources
ls -lh "$WORK/perl.tar.gz"
