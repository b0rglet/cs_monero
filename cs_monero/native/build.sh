#!/usr/bin/env bash
# Builds monero_c's wallet library for one target, the way this repository's
# tools do (tools/dart/bin/prepare_monero_c.dart, then monero_c's
# build_single.sh), with the compilers and the pinned inputs dnix provides
# in place of a clone, the build machine's compilers, and downloads.
#
# dnix runs it from this directory with the target's compilers on PATH and:
#   DNIX_TARGET        the Rust-style triple being built
#   DNIX_SOURCES       the inputs dnix.json pins, each under its own name
#   DNIX_OUT           where the library goes, named $DNIX_LIBRARY_FILE
#   DNIX_JOBS          how many jobs to run at once
#   CC CXX AR RANLIB   the target's compilers and archiver, by name
#   CC_FOR_BUILD ...   the same for the build machine; NM, STRIP, LD for both
set -euo pipefail

recipe=$PWD
sources=$DNIX_SOURCES
jobs=${DNIX_JOBS:-1}

# monero_c names its builds by GNU triple; cs_monero builds these.
case "$DNIX_TARGET" in
  x86_64-unknown-linux-gnu) host=x86_64-linux-gnu arch=x86_64 os=linux ;;
  aarch64-linux-android) host=aarch64-linux-android arch=aarch64 os=android ;;
  armv7-linux-androideabi) host=armv7a-linux-androideabi arch=armv7a os=android ;;
  x86_64-linux-android) host=x86_64-linux-android arch=x86_64 os=android ;;
  x86_64-pc-windows-gnullvm) host=x86_64-w64-mingw32 arch=x86_64 os=mingw32 ;;
  aarch64-apple-darwin) host=aarch64-apple-darwin arch=aarch64 os=darwin ;;
  x86_64-apple-darwin) host=x86_64-apple-darwin arch=x86_64 os=darwin ;;
  aarch64-apple-ios) host=aarch64-apple-ios arch=aarch64 os=ios ;;
  *) echo "cs_monero has no monero_c build for $DNIX_TARGET" >&2; exit 1 ;;
esac

root=$TMPDIR/monero_c
depends=$root/contrib/depends
# The Android API level the compilers build for: floors.android in
# dnix.json, which a build script is not told.
api=21

# git only applies patches here; nothing of the machine's configuration may
# change how. The tree is built from pinned archives, not a clone, so
# monero's build finds no commit to name its version after and calls it
# 0.18.4.0-unknown; a clone patched with `git am` names it after a commit
# made on the spot, different on every machine. git must not find a
# repository above the build directory instead.
export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null
export GIT_CEILING_DIRECTORIES=$TMPDIR

########################################################################
# 1. The source tree prepare_monero_c.dart leaves: monero_c at its pinned
#    commit, monero and its submodules at the commits monero_c's patches
#    record, those patches, and this repository's own.
########################################################################
mkdir -p "$root"
cp -R "$sources/monero_c/." "$root/"
rmdir "$root/monero" 2>/dev/null || true
mkdir -p "$root/monero"
cp -R "$sources/monero/." "$root/monero/"
chmod -R u+w "$root"

# monero_c's apply_patches.sh: `git am --whitespace=fix`, which applies
# as `git apply --whitespace=fix` does. A source archive has neither
# .gitmodules nor the submodule entries the patches move; the submodules
# are put in place below at the commits those entries end at.
(
  cd "$root/monero"
  for patch in ../patches/monero/*.patch; do
    git apply --whitespace=fix \
      --exclude=.gitmodules \
      --exclude=external/randomx --exclude=external/bc-ur \
      --exclude=external/polyseed --exclude=external/utf8proc \
      "$patch"
  done
)
for module in miniupnp randomx rapidjson supercop trezor-common bc-ur polyseed utf8proc; do
  rm -rf "$root/monero/external/$module"
  mkdir -p "$root/monero/external/$module"
  cp -R "$sources/external-$module/." "$root/monero/external/$module/"
done
chmod -R u+w "$root/monero/external"
touch "$root/monero/.patch-applied"

# prepare_monero_c.dart's own step.
(cd "$root" && git apply --whitespace=nowarn "$recipe/patches/fix-monero-av.patch")

# Not in the hand build, and each patch says why: monero's own later fix
# for the compiler the Linux and Windows libraries are built with here,
# and a Windows link without an option the linker here does not take.
(cd "$root" && git apply "$recipe/patches/monero-std-make-unsigned.patch")
(cd "$root" && git apply "$recipe/patches/monero_c-windows-section-alignment.patch")

########################################################################
# 2. contrib/depends, as build_single.sh runs it: `env -i PATH=... make
#    HOST=...`. Most overrides go on the
#    command line, where make lets it override them:
#    - the compilers and archivers are dnix's, for the target and for the
#      build machine, instead of whatever gcc the machine has;
#    - the tarballs are the pinned ones, already here, so nothing is
#      downloaded;
#    - ccache (GITIAN=1 leaves it out) and the Android NDK download are
#      not built: dnix's compilers are the same NDK, r28c, at API 21.
########################################################################
tarballs=$TMPDIR/depends-sources
mkdir -p "$tarballs"
for file in "$sources"/*; do
  [ -f "$file" ] && ln -sfn "$(readlink -f "$file")" "$tarballs/${file##*/}"
done

# depends' recipes call the build machine's tools by these names.
native=$TMPDIR/build-machine/bin
mkdir -p "$native"
# shim <directory> <name> <command>: <name> in <directory> runs <command>.
shim() {
  printf '#!/bin/sh\nexec %s "$@"\n' "$3" > "$1/$2"
  chmod +x "$1/$2"
}
shim "$native" gcc "$CC_FOR_BUILD"
shim "$native" cc "$CC_FOR_BUILD"
shim "$native" g++ "$CXX_FOR_BUILD"
shim "$native" c++ "$CXX_FOR_BUILD"
shim "$native" ar "$AR_FOR_BUILD"
shim "$native" ranlib "$RANLIB_FOR_BUILD"
shim "$native" nm "$NM"
shim "$native" strip "$STRIP"
shim "$native" ld "$LD"
if [ "$(uname -s)" = Darwin ]; then
  # The pinned Darwin builder uses invalid ": =" assignments and probes
  # xcrun even for non-Apple targets in the Nix sandbox. dnix supplies all
  # the tools and NUM_CORES, so skip both xcrun and the sysctl probe.
  printf '%s\n' 'build_darwin_SHA256SUM = sha256sum' 'darwin_native_toolchain =' \
    > "$depends/builders/darwin.mk"
  sed -i '/NUM_CORES := .*sysctl/d' "$depends/Makefile"
fi
if [ "$os" = mingw32 ]; then
  # A Windows package's configure looks for the resource compiler under
  # the target's name, and only under it: Boost's build takes a plain
  # windres to mean that the machine it runs on is Windows.
  shim "$native" "$host-windres" "$WINDRES"
fi
# The sandbox has /bin/sh and nothing else of a system: no /usr/bin/env and
# no /bin/bash for a script's first line to name, as OpenSSL's Configure
# does. depends unpacks each tarball with tar; this one then points the
# scripts at the tools on PATH, as nixpkgs does to every source it builds.
cat > "$native/tar" <<EOF
#!$(command -v bash)
"$(command -v tar)" "\$@" || exit
case " \$* " in *" --strip-components=1 "*) ;; *) exit 0 ;; esac
find . -type f -perm -u+x -exec grep -lEZ -m1 '^#! */(usr/bin/env|bin/bash)( |\$)' {} + \\
  | xargs -0 -r sed -i -E \\
    -e '1s,^#! */usr/bin/env ,#!$(command -v env) ,' \\
    -e '1s,^#! */bin/bash( |\$),#!$(command -v bash)\1,'
EOF
chmod +x "$native/tar"
path=$native:$PATH

# autoreconf finds pkg-config's and libtool's macros beside the tools.
aclocal_path=
IFS=: read -r -a entries <<< "$PATH"
for entry in "${entries[@]}"; do
  if [ -d "$entry/../share/aclocal" ]; then
    aclocal_path=${aclocal_path:+$aclocal_path:}$(cd "$entry/../share/aclocal" && pwd)
  fi
done

# A configure script given --host tries to run what it compiled to learn
# whether it is cross-compiling, and the answer would depend on the machine:
# a Linux program runs on a Linux builder outside a sandbox and nowhere
# else. Every target build is a cross build; the build machine's own
# packages are configured without --host.
site=$TMPDIR/config.site
cat > "$site" <<'EOF'
if test -n "$host_alias"; then cross_compiling=yes; fi
EOF
# The committed Linux and Windows libraries were compiled by GCC 13, which
# has no -std=gnu23 for a configure script to settle on. A newer script
# (unbound ships one) takes it where the compiler has it, and unbound's
# stand-ins for what Windows lacks are C that C23 no longer accepts. The
# NDK's clang had the option then as now, so Android is left to choose.
case $os in
  linux|mingw32) echo 'ac_cv_prog_cc_c23=no' >> "$site" ;;
esac

overrides=(
  "HOST=$host" "NUM_CORES=$jobs" "SOURCES_PATH=$tarballs" GITIAN=1
  "build_CC=$CC_FOR_BUILD" "build_CXX=$CXX_FOR_BUILD"
  "build_AR=$AR_FOR_BUILD" "build_RANLIB=$RANLIB_FOR_BUILD"
  "build_NM=$NM" "build_STRIP=$STRIP"
)
for scope in "${arch}_${os}" "$os"; do
  overrides+=(
    "${scope}_CC=$CC" "${scope}_CXX=$CXX" "${scope}_AR=$AR"
    "${scope}_RANLIB=$RANLIB" "${scope}_NM=$NM" "${scope}_STRIP=$STRIP"
  )
done

# The wallet links external/polyseed from the source tree. The second,
# unused copy under depends configures CMake for the build machine.
# Readline and ncurses are for the command-line tools.
sed -i -e '/^packages:=/s/ polyseed//g' -e 's/ ncurses readline//g' "$depends/packages/packages.mk"

# Build just the Boost components this Monero revision links. b2 stage
# already built the archives. Copy the headers as a tree to avoid a
# second b2 invocation that spawns a process for each header.
boost_libs=filesystem,thread,date_time,chrono,serialization,program_options,atomic
if [ "$os" = mingw32 ]; then boost_libs+=,locale; fi
overrides+=(
  "boost_config_libraries=$boost_libs"
  'boost_stage_cmds=mkdir -p $(boost_staging_prefix_dir)/include $(boost_staging_prefix_dir)/lib && cp -R boost $(boost_staging_prefix_dir)/include/ && cp stage/lib/*.a $(boost_staging_prefix_dir)/lib/'
)

# OpenSSL and Unbound embed configured paths as string literals. Stage
# fixed installation prefixes under depends' per-build directory.
# OpenSSL also records its compiler arguments, including the redundant
# -I pointing at that directory. It has no dependency headers to find.
overrides+=(
  openssl_cppflags=
  "openssl_config_opts_${arch}=--prefix=/ --openssldir=/etc/ssl --libdir=lib"
  'openssl_stage_cmds=$(MAKE) -j$(NUM_CORES) DESTDIR=$(openssl_staging_prefix_dir) install_dev'
  "unbound_config_opts_${arch}=--prefix=/"
  'unbound_stage_cmds=$(MAKE) -j$(NUM_CORES) DESTDIR=$(unbound_staging_prefix_dir) install'
)
# OpenSSL treats a zero epoch as the current time.
export SOURCE_DATE_EPOCH=1

# Trezor is disabled for the wallet. Its protoc and target protobuf
# libraries are unused, and the build-machine protoc asks Zig's macOS
# linker for the obsolete -bind_at_load flag.
overrides+=(hardware_native_packages= 'hardware_packages=hidapi libusb')
if [ "$os" = mingw32 ]; then
  # macOS /bin/sh treats the \r in Unbound's Windows root.key path as
  # a carriage return in echo. Use the same Bash as the Linux sandbox.
  overrides+=("unbound_config_env_mingw32=CONFIG_SHELL=$(command -v bash)")
  # depends builds ICU for the build machine. Boost.Locale uses iconv
  # here, so keep iconv and omit the host archives from the target link.
  overrides+=('mingw32_packages=sodium $(hardware_packages)')
  sed -i 's/set(ICU_LIBRARIES .*)/set(ICU_LIBRARIES iconv)/' "$root/monero/CMakeLists.txt"
fi

if [ "$os" != darwin ] && [ "$os" != ios ]; then
  # Darwin's default clang++ can be the Android target compiler. Bootstrap
  # b2 with the g++ shim for the build machine on every sandboxed host.
  # The macOS headers bundled with Zig provide POSIX dirent, but omit
  # the legacy sys/dir.h and struct direct aliases used by this b2.
  bootstrap='sed -i "s|<sys/dir.h>|<dirent.h>|;s|struct direct|struct dirent|" tools/build/src/engine/fileunix.cpp'
  bootstrap+=' && ./bootstrap.sh --with-toolset=gcc --with-libraries=$(boost_config_libraries)'
  overrides+=("boost_config_cmds=$bootstrap")
  # No Apple SDK is present in the sandbox, even on a Mac.
  sed -i '/^$(package)_ldflags_darwin=/d' "$depends/packages/boost.mk"
fi

if [ "$os" = darwin ] || [ "$os" = ios ]; then
  # No hardware wallet or readline support is linked into the Apple
  # library.
  overrides+=(
    # Xcode 27 warns about the iOS 13 deployment target in libc++
    # headers. Keep preprocessor warnings visible under ZeroMQ's -Werror.
    'zeromq_cxxflags_ios=-std=c++11 -Wno-error=cpp'
    "${os}_LIBTOOL=/usr/bin/libtool"
    "${os}_native_packages=" "${os}_packages=sodium"
    "unbound_config_opts_${os}=ac_cv_func_SHA384_Init=yes"
  )
fi

if [ "$os" = android ]; then
  # OpenSSL's android-* configurations look for an NDK and name its clang
  # themselves: <triple><api>-clang, found on PATH under $ANDROID_NDK_ROOT.
  # This is that much of an NDK, with dnix's compilers under those names,
  # so OpenSSL records the same compiler name on every build machine.
  ndk=$TMPDIR/android-ndk
  ndk_bin=$ndk/toolchains/llvm/prebuilt/dnix/bin
  mkdir -p "$ndk_bin" "$ndk/meta"
  printf 'Pkg.Desc = Android NDK\nPkg.Revision = 28.2.13676358\n' > "$ndk/source.properties"
  printf '{\n  "min": %s,\n  "max": %s,\n  "aliases": {}\n}\n' "$api" "$api" > "$ndk/meta/platforms.json"
  shim "$ndk_bin" clang "$CC"
  shim "$ndk_bin" clang++ "$CXX"
  shim "$ndk_bin" "$host$api-clang" "$CC"
  shim "$ndk_bin" "$host$api-clang++" "$CXX"
  shim "$ndk_bin" llvm-ar "$AR"
  shim "$ndk_bin" llvm-ranlib "$RANLIB"
  path=$ndk_bin:$path
  # depends names an OpenSSL configuration for the two ARM targets and
  # none for x86_64, where OpenSSL then configures itself for whatever
  # machine runs the build. The committed library was built on x86-64
  # Linux and so has OpenSSL's linux-x86_64 in it, the AF_ALG engine that
  # configuration turns on included; this names it, so a build on another
  # machine gets the same. (android-x86_64 would be to this target what
  # android-arm64 is to arm64, and is not what the hand build produced.)
  overrides+=(
    android_native_packages= android_native_toolchain=
    "openssl_config_env_android=ANDROID_NDK_ROOT=$ndk"
    "openssl_build_env_android=ANDROID_NDK_ROOT=$ndk"
    "openssl_config_opts_x86_64_android=linux-x86_64"
    sodium_config_env_android=
  )
fi

# What the compiler wrappers and zig need, and nothing else of the caller's
# environment, as build_single.sh's `env -i`.
clean=(
  "PATH=$path" "HOME=$HOME" "TMPDIR=$TMPDIR" "CONFIG_SITE=$site"
  "ACLOCAL_PATH=$aclocal_path" "SOURCE_DATE_EPOCH=${SOURCE_DATE_EPOCH:-0}"
  "DNIX_BUILD_ROOT=${DNIX_BUILD_ROOT:-}" "DNIX_CC_ARGS=${DNIX_CC_ARGS:-}"
  CC=gcc CXX=g++
)
for variable in ZIG_GLOBAL_CACHE_DIR ZIG_LOCAL_CACHE_DIR XDG_CACHE_HOME ZERO_AR_DATE DEVELOPER_DIR; do
  if [ -n "${!variable:-}" ]; then clean+=("$variable=${!variable}"); fi
done

env -i "${clean[@]}" make -C "$depends" -j"$jobs" "${overrides[@]}"

########################################################################
# 3. The wallet library, with build_single.sh's own cmake command, and what
#    a build machine's own CMake and binutils would have settled unasked:
#    - the archiver, which depends' toolchain file does not name;
#    - the assembler monero's x86-64 wallet arithmetic is written for
#      (ASM-ATT), which CMake looks for as <prefix>as. Without one monero
#      falls back to C, silently, where the committed x86-64 libraries
#      have the assembly. The target's compiler assembles;
#    - where libsodium is. A stock CMake searches / and /usr, which the
#      toolchain file re-roots onto depends' prefix; nixpkgs' CMake
#      searches neither.
#    - what monero's -D_LIBCPP_ENABLE_CXX17_REMOVED_FEATURES stood for.
#      monero builds as C++17 and still derives from std::unary_function;
#      libc++ 20 and later answer only to the macros that one implied.
#      libstdc++, which the committed Linux and Windows libraries were
#      built with, never took the names away.
#    - no dependency file from the linker (CMAKE_LINK_DEPENDS_USE_LINKER),
#      which CMake asks a GNU-style linker for and zig's does not write.
#      dnix's own toolchain file says so; this build uses depends'.
#    Left out is the run path CMake gives a library in its build tree:
#    the directory depends was built in, which a loader would search on
#    whatever machine the library ends up on.
########################################################################
shim "$native" as "$CC -c -x assembler"
build=$root/monero_libwallet2_api_c/build/$host
mkdir -p "$build"
cd "$build"
toolchain=$depends/$host/share/toolchain.cmake
options=(-DCMAKE_BUILD_TYPE=Debug)
if [ "$os" = darwin ] || [ "$os" = ios ]; then
  # depends' toolchain hardcodes its own Apple target and SDK. Keep its
  # dependency prefix, and use the deployment target and SDK from dnix.
  toolchain=$CMAKE_TOOLCHAIN_FILE
  export CMAKE_POLICY_VERSION_MINIMUM=3.5
  options=(
    -DCMAKE_BUILD_TYPE=Release -DARCH=default -DSTATIC=ON
    -DBUILD_GUI_DEPS=ON -DMANUAL_SUBMODULES=ON
    -DBUILD_TESTS=OFF -DBUILD_DOCUMENTATION=OFF
    -DOPENSSL_ROOT_DIR="$depends/$host" -DBOOST_ROOT="$depends/$host"
    -DBoost_NO_SYSTEM_PATHS=ON -DCMAKE_DISABLE_FIND_PACKAGE_Git=ON
    -DCMAKE_SHARED_LINKER_FLAGS="$LDFLAGS -Wl,-dead_strip"
  )
  # CMake searches only SDK roots on iOS, even with CMAKE_PREFIX_PATH.
  if [ "$os" = ios ]; then
    options+=(-DCMAKE_FIND_ROOT_PATH="$depends/$host")
  fi
  # Link with the final install name so @rpath matches the staged dylib.
  printf '\nset_target_properties(wallet2_api_c PROPERTIES OUTPUT_NAME "%s" NO_SONAME OFF)\n' \
    "$DNIX_LIBRARY" >> ../../CMakeLists.txt
fi
removed=(AUTO_PTR BINDERS RANDOM_SHUFFLE UNARY_BINARY_FUNCTION UNEXPECTED_FUNCTIONS)
CXXFLAGS="$CXXFLAGS ${removed[*]/#/-D_LIBCPP_ENABLE_CXX17_REMOVED_}" \
PATH=$path cmake -G "Unix Makefiles" \
  -DCMAKE_TOOLCHAIN_FILE="$toolchain" "${options[@]}" \
  -DUSE_READLINE=OFF -DUSE_DEVICE_TREZOR=OFF \
  -DMONERO_FLAVOR=monero \
  -DHOST_ABI="$host" \
  -DCMAKE_AR="$(command -v "$AR")" \
  -DCMAKE_RANLIB="$(command -v "$RANLIB")" \
  -DCMAKE_ASM-ATT_COMPILER="$native/as" \
  -DCMAKE_PREFIX_PATH="$depends/$host" \
  -DCMAKE_LINK_DEPENDS_USE_LINKER=OFF \
  -DCMAKE_BUILD_WITH_INSTALL_RPATH=ON \
  ../..
# While it builds, monero configures one program of its own for the build
# machine (translations/generate_translations_header, an ExternalProject
# given no toolchain file). It must find a build machine's compiler and
# nothing of the target's, as it does in a developer's shell.
PATH=$path env -u CMAKE_TOOLCHAIN_FILE -u CMAKE_GENERATOR \
  -u CFLAGS -u CXXFLAGS -u LDFLAGS \
  CC="$CC_FOR_BUILD" CXX="$CXX_FOR_BUILD" \
  make -j"$jobs"

case "$os" in
  mingw32) built=libwallet2_api_c.dll ;;
  darwin|ios) built=$DNIX_LIBRARY_FILE ;;
  *) built=libwallet2_api_c.so ;;
esac
cp "$build/$built" "$DNIX_OUT/$DNIX_LIBRARY_FILE"
