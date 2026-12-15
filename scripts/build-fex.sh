#!/bin/bash
# Builds FEX for ARM64 Wine on macOS:
#   libwow64fex.dll   aarch64 PE that runs i386 code under WoW64 (Wine loads it as xtajit.dll)
#   libarm64ecfex.dll ARM64EC PE that runs x86_64 code (Wine loads it as xtajit64.dll)
#   libwow64fex.so and libarm64ecfex.so, their macOS halves
# Output goes to build/fex-dist/{aarch64-windows,aarch64-unix}.
#
# Recipe adapted from bin/build-fex.sh of Mach9 (https://github.com/athei/mach9),
# Copyright (c) Alexander Theißen, zlib license.
. "$(dirname "$0")/lib.sh"

require cmake ninja git
for triple in aarch64-w64-mingw32 arm64ec-w64-mingw32; do
    [ -x "$MINGW_DIR/bin/$triple-clang" ] || die "llvm-mingw in $MINGW_DIR has no $triple target"
done
export PATH="$PATH:$MINGW_DIR/bin"

FEX_BUILD="$BUILD/fex"
FEX_DIST="$BUILD/fex-dist"

step "FEX $FEX_COMMIT from $FEX_REPO"
if [ ! -d "$FEX_SRC/.git" ]; then
    git init -q "$FEX_SRC"
    git -C "$FEX_SRC" remote add origin "$FEX_REPO"
fi
GIT_TERMINAL_PROMPT=0 git -C "$FEX_SRC" fetch --quiet --depth 1 origin "$FEX_COMMIT"
git -C "$FEX_SRC" checkout --quiet --detach FETCH_HEAD
git -C "$FEX_SRC" submodule update --init --recursive --depth 1
if git -C "$FEX_SRC" submodule status --recursive | grep -q '^[-+U]'; then
    die "FEX submodules do not match $FEX_COMMIT"
fi

for target in wow64 arm64ec; do
    case $target in
        wow64)   triple=aarch64-w64-mingw32 ;;
        arm64ec) triple=arm64ec-w64-mingw32 ;;
    esac
    step "FEX $target ($triple)"
    cmake -S "$FEX_SRC" -B "$FEX_BUILD/$target" -G Ninja \
        -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_TOOLCHAIN_FILE="$FEX_SRC/Data/CMake/toolchain_mingw.cmake" \
        -DMINGW_TRIPLE=$triple \
        -DCMAKE_INSTALL_LIBDIR="lib/wine/$PE64_DIR" \
        -DENABLE_LTO=False -DENABLE_ASSERTIONS=False -DENABLE_JEMALLOC_GLIBC_ALLOC=False \
        -DBUILD_TESTING=False -DTUNE_ARCH=generic -DTUNE_CPU=none -DRANGES_NATIVE=OFF \
        -DENABLE_CCACHE=OFF >/dev/null
    cmake --build "$FEX_BUILD/$target"
done

step "FEX unixlib (Apple clang, arm64)"
cmake -S "$FEX_SRC/Source/Windows/UnixLib" -B "$FEX_BUILD/unixlib" -G Ninja \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_C_COMPILER=/usr/bin/clang -DCMAKE_CXX_COMPILER=/usr/bin/clang++ \
    -DCMAKE_OSX_ARCHITECTURES=arm64 \
    -DCMAKE_OSX_DEPLOYMENT_TARGET="$MACOS_FLOOR" \
    -DCMAKE_INSTALL_LIBDIR="lib/wine/$UNIX_DIR" >/dev/null
cmake --build "$FEX_BUILD/unixlib"

step "Collecting the artifacts in $FEX_DIST"
inst="$FEX_BUILD/install"
rm -rf "$inst" "$FEX_DIST"
# DESTDIR, not just --prefix: the FEX AppConfig installs to an absolute path
# (/usr/local/share/fex-emu), which without DESTDIR would need sudo and litter the system.
for t in wow64 arm64ec unixlib; do
    DESTDIR="$inst" cmake --install "$FEX_BUILD/$t" --prefix / >/dev/null
done
mkdir -p "$FEX_DIST/$PE64_DIR" "$FEX_DIST/$UNIX_DIR" "$FEX_DIST/licenses"
for f in "$PE64_DIR/libwow64fex.dll" "$PE64_DIR/libarm64ecfex.dll" \
         "$UNIX_DIR/libwow64fex.so" "$UNIX_DIR/libarm64ecfex.so"; do
    [ -f "$inst/lib/wine/$f" ] || die "the FEX install has no lib/wine/$f"
    cp "$inst/lib/wine/$f" "$FEX_DIST/$f"
done
cp "$FEX_SRC/LICENSE" "$FEX_DIST/licenses/fex.txt"
git -C "$FEX_SRC" rev-parse HEAD > "$FEX_DIST/COMMIT"
step "FEX ready: $(cat "$FEX_DIST/COMMIT")"
