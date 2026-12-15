#!/bin/bash
# Assembles the self-contained package in build/bundle/wine-devel-<version>-macos-arm64
# from build/stage (make install) and build/fex-dist:
#   - only what runs: no headers, import libraries or build tools;
#   - FEX as xtajit.dll (i386 under WoW64) and xtajit64.dll (x86_64 through ARM64EC);
#   - FreeType and GnuTLS, with their dependencies, in lib/external, with no reference to Homebrew;
#   - bin/wine and lib/wine/aarch64-unix/wine as links to the loader in wine.app.
# Signs nothing: that is sign.sh's job.
#
# Layout adapted from bin/bundle-wine.sh of Mach9 (https://github.com/athei/mach9),
# Copyright (c) Alexander Theißen, zlib license.
. "$(dirname "$0")/lib.sh"

STAGE="$BUILD/stage"
FEX_DIST="$BUILD/fex-dist"
VERSION="${WINE_TAG#wine-}"
NAME="wine-devel-$VERSION-macos-arm64"
OUT="$BUILD/bundle/$NAME"
BREW="$(brew --prefix)"

[ -x "$STAGE/bin/wineserver" ] || die "no build/stage: run scripts/build-wine.sh"
[ -f "$FEX_DIST/$PE64_DIR/libwow64fex.dll" ] || die "no build/fex-dist: run scripts/build-fex.sh"
APP="$STAGE/lib/wine/$UNIX_DIR/wine.app"
[ -f "$APP/Contents/MacOS/wine" ] && [ ! -L "$APP/Contents/MacOS/wine" ] || die "make install did not leave the loader in $APP"

step "Copying the stage to $OUT"
rm -rf "$OUT"
mkdir -p "$OUT"
ditto "$STAGE/bin" "$OUT/bin"
ditto "$STAGE/lib" "$OUT/lib"
ditto "$STAGE/share/wine" "$OUT/share/wine"

# Development tools (winegcc, widl, wrc...) and import libraries are not part of
# what the cask ships.
for f in function_grep.pl widl winebuild winecpp winedump wineg++ winegcc winemaker wmc wrc; do
    rm -f "$OUT/bin/$f"
done
find "$OUT/lib" -type f -name '*.a' -delete
rm -rf "$OUT/include"

step "FEX"
for file in libwow64fex.dll libarm64ecfex.dll; do
    cp "$FEX_DIST/$PE64_DIR/$file" "$OUT/lib/wine/$PE64_DIR/"
done
cp "$FEX_DIST/$PE64_DIR/libwow64fex.dll" "$OUT/lib/wine/$PE64_DIR/xtajit.dll"
cp "$FEX_DIST/$PE64_DIR/libarm64ecfex.dll" "$OUT/lib/wine/$PE64_DIR/xtajit64.dll"
cp "$FEX_DIST/$UNIX_DIR/libwow64fex.so" "$FEX_DIST/$UNIX_DIR/libarm64ecfex.so" "$OUT/lib/wine/$UNIX_DIR/"

# The build uses -g: ~2 GB of DWARF in the PE files. --strip-all keeps the DOS
# stub, which holds the "Wine builtin DLL" marker that makes Wine treat the DLL
# as its own; if it goes away, the package is useless (the strip_pe check of Mach9).
step "Stripping symbols from the PE files"
export LLVM_STRIP="$MINGW_DIR/bin/llvm-strip"
find "$OUT/lib/wine/$PE64_DIR" "$OUT/lib/wine/i386-windows" -type f -print0 \
    | xargs -0 -P "$(sysctl -n hw.ncpu)" -n 64 sh -c '
        for f; do
            marker=0
            head -c 128 "$f" | grep -qa "Wine builtin DLL" && marker=1
            "$LLVM_STRIP" --strip-all "$f" 2>/dev/null || { echo "    not stripped: ${f##*/lib/wine/}"; continue; }
            if [ "$marker" = 1 ] && ! head -c 128 "$f" | grep -qa "Wine builtin DLL"; then
                echo "    lost the builtin marker: $f"; exit 255
            fi
        done' _ || die "strip broke a PE file"

step "External libraries"
EXT="$OUT/lib/external"
mkdir -p "$EXT"
# Starting point: the SONAMEs the build wrote to config.h.
queue=()
for def in SONAME_LIBFREETYPE SONAME_LIBGNUTLS; do
    name=$(sed -n "s|^#define $def \"@loader_path/../../external/\\(.*\\)\"\$|\\1|p" "$BUILD/wine/include/config.h")
    [ -n "$name" ] || die "config.h has no $def pointing to lib/external"
    queue+=("$BREW/lib/$name")
done
seen=" "
kegs=" "
while [ ${#queue[@]} -gt 0 ]; do
    lib="${queue[0]}"; queue=("${queue[@]:1}")
    real="$(readlink -f "$lib")"
    name="$(basename "$lib")"
    case "$seen" in *" $name "*) continue ;; esac
    seen="$seen$name "
    # The keg (Cellar/<package>/<version>) is where the licenses come from, further down.
    keg="${real%/lib/*}"
    case "$kegs" in *" $keg "*) ;; *) kegs="$kegs$keg " ;; esac
    cp "$real" "$EXT/$name"
    chmod u+w "$EXT/$name"
    # Dependencies outside the system join the queue and get resolved next to it.
    while read -r dep; do
        case "$dep" in
            "$BREW"/*|/usr/local/*)
                queue+=("$dep")
                install_name_tool -change "$dep" "@loader_path/$(basename "$dep")" "$EXT/$name" 2>/dev/null
                ;;
            @rpath/*|@loader_path/*)
                target="$(basename "$dep")"
                queue+=("$(dirname "$real")/$target")
                install_name_tool -change "$dep" "@loader_path/$target" "$EXT/$name" 2>/dev/null
                ;;
        esac
    done < <(otool -L "$EXT/$name" | awk 'NR>1 {print $1}')
    install_name_tool -id "@loader_path/$name" "$EXT/$name" 2>/dev/null
    # install_name_tool invalidates the signature, and on arm64 dyld does not load
    # code without a valid signature: ad hoc here, the Developer ID comes in sign.sh.
    codesign --force --sign - "$EXT/$name" 2>/dev/null
done
echo "    $(cd "$EXT" && echo *)"

step "Loader entry points"
rm -f "$OUT/lib/wine/$UNIX_DIR/wine" "$OUT/bin/wine"
ln -s wine.app/Contents/MacOS/wine "$OUT/lib/wine/$UNIX_DIR/wine"
ln -s "../lib/wine/$UNIX_DIR/wine.app/Contents/MacOS/wine" "$OUT/bin/wine"

step "Licenses"
LIC="$OUT/share/licenses"
mkdir -p "$LIC"
cp "$WINE_SRC/COPYING.LIB" "$LIC/wine-COPYING.LIB"
cp "$WINE_SRC/LICENSE" "$LIC/wine-LICENSE"
cp "$FEX_DIST/licenses/fex.txt" "$LIC/fex-LICENSE"
cp "$BUILD/deps/libinotify-LICENSE" "$LIC/libinotify-LICENSE"
# One folder per bundled library, with the licenses its keg ships.
for keg in $kegs; do
    pkg="$(basename "$(dirname "$keg")")"
    found=0
    for l in "$keg"/COPYING* "$keg"/LICENSE* "$keg"/LICENCE* "$keg"/docs/LICENSE* "$keg"/share/doc/*/COPYING* "$keg"/share/doc/*/LICENSE*; do
        [ -f "$l" ] || continue
        mkdir -p "$LIC/$pkg"
        cp "$l" "$LIC/$pkg/"
        found=1
    done
    [ "$found" -eq 1 ] || echo "    warning: $pkg has no license file in its keg ($keg)"
done

step "Checking for leaks to Homebrew and to the build tree"
leaked=0
while read -r f; do
    if otool -L "$f" 2>/dev/null | awk 'NR>1 {print $1}' | grep -qE "^($BREW|/usr/local|$ROOT)/"; then
        echo "    $f:"; otool -L "$f" | awk 'NR>1 {print "      " $1}' | grep -E "($BREW|/usr/local|$ROOT)/"
        leaked=1
    fi
done < <(find "$OUT" -type f -exec sh -c 'for f; do if file -b "$f" | grep -q "^Mach-O"; then echo "$f"; fi; done' _ {} +)
[ "$leaked" -eq 0 ] || die "some Mach-O files point to Homebrew or to the build tree"

du -sh "$OUT" | awk '{print "==> Package ready: " $1}'
echo "$OUT"
