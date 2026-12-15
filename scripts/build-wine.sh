#!/bin/bash
# Builds ARM64 Wine for macOS: the WineHQ tag from versions.env with the
# patches/wine/ series on top, for the arm64ec, aarch64 and i386 targets (the PE
# side through llvm-mingw). Installs into build/stage. The real signing is done
# by sign.sh: here the loader comes out ad hoc signed and without a profile.
#
# Usage: scripts/build-wine.sh [--clean]
# Configure flags adapted from bin/build-wine.sh and bin/lib/profile.sh of Mach9
# (https://github.com/athei/mach9), Copyright (c) Alexander Theißen, zlib license.
. "$(dirname "$0")/lib.sh"

CLEAN=0
[ "${1:-}" = "--clean" ] && CLEAN=1

require git make pkg-config
BREW="$(brew --prefix)"
BISON="$BREW/opt/bison/bin/bison"
[ -x "$BISON" ] || die "bison >= 3 not found at $BISON (brew install bison)"
for triple in aarch64-w64-mingw32 arm64ec-w64-mingw32 i686-w64-mingw32; do
    [ -x "$MINGW_DIR/bin/$triple-clang" ] || die "llvm-mingw in $MINGW_DIR has no $triple target"
done

STAGE="$BUILD/stage"

step "Wine source: $WINE_TAG"
if [ ! -d "$WINE_SRC/.git" ]; then
    GIT_TERMINAL_PROMPT=0 git clone -q --depth 1 --branch "$WINE_TAG" "$WINE_REPO" "$WINE_SRC"
fi
current=$(git -C "$WINE_SRC" describe --tags --exact-match HEAD 2>/dev/null || true)
if [ "$current" != "$WINE_TAG" ]; then
    GIT_TERMINAL_PROMPT=0 git -C "$WINE_SRC" fetch -q --depth 1 origin "refs/tags/$WINE_TAG:refs/tags/$WINE_TAG"
    git -C "$WINE_SRC" checkout -q --detach "$WINE_TAG"
fi

# The source tree is ours alone: the tag with the whole series applied by git
# apply, with no commits, and the bundle id replaced. Applying again touches the
# date of every file in the series (and of configure), and make would rebuild
# almost everything; hence the stamp: the series + the bundle id, and the diff
# they left in the tree. If it matches the last build, the tree is left alone.
WINE_BUILD="$BUILD/wine"
STAMP="$WINE_BUILD/.series"
tree_state() {
    git -C "$WINE_SRC" add -A
    { cat "$ROOT"/patches/wine/*.patch; echo "$WINE_TAG $BUNDLE_ID"; } | shasum -a 256 | cut -c1-64
    git -C "$WINE_SRC" diff --cached --binary HEAD | shasum -a 256 | cut -c1-64
}
if [ "$CLEAN" -eq 0 ] && [ -f "$STAMP" ] && [ "$(tree_state)" = "$(cat "$STAMP")" ]; then
    step "patches/wine/ already applied (stamp matches)"
else
    step "Applying patches/wine/"
    git -C "$WINE_SRC" reset -q --hard
    git -C "$WINE_SRC" clean -fdxq
    for p in "$ROOT"/patches/wine/*.patch; do
        git -C "$WINE_SRC" apply --whitespace=nowarn "$p" || die "$(basename "$p") does not apply on top of $WINE_TAG"
    done
    # The Developer ID profile only grants the entitlement to its own App ID, and
    # the loader embeds this Info.plist (-sectcreate) at link time.
    sed -i '' "s|<string>org\.winehq\.wine</string>|<string>$BUNDLE_ID</string>|" "$WINE_SRC/loader/wine_info.plist.in"
    grep -q "<string>$BUNDLE_ID</string>" "$WINE_SRC/loader/wine_info.plist.in" || die "bundle id not replaced"
    mkdir -p "$WINE_BUILD"
    tree_state > "$STAMP"
fi

if [ "$CLEAN" -eq 1 ]; then
    rm -rf "$STAGE"
    find "$WINE_BUILD" -mindepth 1 ! -name .series -delete
fi
mkdir -p "$WINE_BUILD"

# libinotify-kqueue gives wineserver inotify on macOS, which is what backs
# directory change notifications (ReadDirectoryChangesW, FindFirstChangeNotification).
# Without it a program waiting for a file to show up in a folder waits forever.
# Homebrew does not have it, so it is built here from the release tarball, as a
# static library: wineserver carries it and the package needs no extra dylib.
DEPS="$BUILD/deps"
INOTIFY_TGZ="$CACHE/libinotify-$LIBINOTIFY_VERSION.tar.gz"
if [ "$(cat "$DEPS/libinotify.version" 2>/dev/null)" != "$LIBINOTIFY_VERSION" ]; then
    step "libinotify-kqueue $LIBINOTIFY_VERSION"
    mkdir -p "$CACHE"
    [ -f "$INOTIFY_TGZ" ] || curl -fsSL -o "$INOTIFY_TGZ" \
        "https://github.com/libinotify-kqueue/libinotify-kqueue/releases/download/$LIBINOTIFY_VERSION/libinotify-$LIBINOTIFY_VERSION.tar.gz"
    echo "$LIBINOTIFY_SHA256  $INOTIFY_TGZ" | shasum -a 256 -c --status \
        || die "$(basename "$INOTIFY_TGZ") does not match LIBINOTIFY_SHA256"
    rm -rf "$DEPS" "$BUILD/libinotify"
    mkdir -p "$BUILD/libinotify"
    tar -xzf "$INOTIFY_TGZ" -C "$BUILD/libinotify" --strip-components 1
    (
        cd "$BUILD/libinotify"
        ./configure --quiet --prefix="$DEPS" --disable-shared --enable-static CC="clang -arch arm64"
        make -j"$(sysctl -n hw.ncpu)" >/dev/null
        make install >/dev/null
    )
    cp "$BUILD/libinotify/LICENSE" "$DEPS/libinotify-LICENSE"
    echo "$LIBINOTIFY_VERSION" > "$DEPS/libinotify.version"
fi
[ -f "$DEPS/lib/libinotify.a" ] && [ -f "$DEPS/include/sys/inotify.h" ] \
    || die "libinotify-kqueue is not installed in $DEPS"

# Every optional dependency is off, except the ones turned back on here, so that
# an extra package in Homebrew does not change what the build ships. FreeType and
# GnuTLS are bundled (bundle.sh), libinotify is linked statically (above);
# CoreAudio, OpenCL and PCSC are Apple frameworks.
# --without-opengl only turns off EGL (X11/Wayland, or the Mesa that Mach9
# builds): winemac.drv links -framework OpenGL on its own, and the apps' OpenGL
# goes through its CGL. No GStreamer, Vulkan or SDL: they belong to the
# multimedia and gaming stack.
OPTIONS=(
    --with-coreaudio --with-freetype --with-gnutls --with-opencl --without-opengl
    --with-pcsclite PCSCLITE_LIBS="-framework PCSC"
    --with-inotify INOTIFY_CFLAGS="-I$DEPS/include" INOTIFY_LIBS="-L$DEPS/lib -linotify"
    --without-alsa --without-capi --without-cups --without-dbus --without-ffmpeg
    --without-fontconfig --without-gettext --without-gphoto --without-gssapi
    --without-gstreamer --without-hwloc --without-krb5
    --without-netapi --without-oss --without-pcap --without-pulse --without-sane
    --without-sdl --without-udev --without-usb --without-v4l2 --without-va
    --without-vulkan --without-wayland --without-x --without-xcomposite
    --without-xcursor --without-xfixes --without-xinerama --without-xinput
    --without-xinput2 --without-xrandr --without-xrender --without-xshape
    --without-xshm --without-xxf86vm
)

# Wine loads FreeType and GnuTLS by dlopen of the SONAME that configure writes to
# config.h. Pointed at lib/external relative to lib/wine/aarch64-unix, the
# package does not depend on Homebrew. The value goes in as an autoconf cache
# variable, not by editing config.h afterwards (like Mach9's patch_sonames):
# make regenerates config.h when configure changes its date, and the edit would
# be lost; the variable stays in config.status and comes back on every --recheck.
SONAMES=()
for pkg in freetype gnutls; do
    name=$(otool -D "$BREW/opt/$pkg/lib/lib$pkg.dylib" | awk 'NR == 2 {print $1}')
    [ -n "$name" ] || die "lib$pkg.dylib not found in $BREW/opt/$pkg (brew install $pkg)"
    SONAMES+=("ac_cv_lib_soname_$pkg=@loader_path/../../external/${name##*/}")
done

cd "$WINE_BUILD"
if [ ! -f Makefile ]; then
    step "configure"
    "$WINE_SRC/configure" \
        --prefix="$STAGE" \
        --host=aarch64-apple-darwin \
        --disable-tests \
        --enable-archs=arm64ec,aarch64,i386 \
        --with-mingw="$MINGW_DIR/bin/clang" \
        "${OPTIONS[@]}" \
        "${SONAMES[@]}" \
        CC="clang -arch arm64" \
        BISON="$BISON" \
        PKG_CONFIG_PATH="$BREW/lib/pkgconfig" \
        CPPFLAGS="-I$BREW/include" \
        LDFLAGS="-L$BREW/lib" \
        CODESIGN_IDENTITY=- PROVISIONING_PROFILE=
fi

CONFIG_H="$WINE_BUILD/include/config.h"
check_sonames() {
    local def
    for def in SONAME_LIBFREETYPE SONAME_LIBGNUTLS; do
        grep -q "^#define $def \"@loader_path/../../external/" "$CONFIG_H" \
            || die "$def in config.h does not point to lib/external: $(grep "$def" "$CONFIG_H")"
    done
}
check_sonames
# configure only warns when it does not find inotify; here it is an error.
grep -q '^#define HAVE_SYS_INOTIFY_H 1' "$CONFIG_H" && grep -q '^INOTIFY_LIBS = .*-linotify' Makefile \
    || die "configure did not pick up libinotify (see $WINE_BUILD/config.log)"
grep -E '^#define SONAME_LIB' "$CONFIG_H" | sed 's/^/    /' || true

step "make"
make -j"$(sysctl -n hw.ncpu)"
# if make regenerated config.h, the value must have survived
check_sonames

step "make install into $STAGE"
rm -rf "$STAGE"
make install >/dev/null
step "Wine ready in $STAGE: $("$STAGE/bin/wine" --version 2>/dev/null || echo 'no wine --version (loader not signed yet)')"
