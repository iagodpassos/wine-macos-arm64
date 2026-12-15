#!/bin/bash
# Builds the sources bundle of a release: everything needed to rebuild what the
# package ships, as the LGPL asks. dist/wine-devel-<version>-sources.tar holds
#   - wine-<version>.tar.xz: the WineHQ tag, untouched (git archive);
#   - wine-macos-arm64.tar.gz: this repository as built (patches and scripts);
#   - libinotify-<version>.tar.gz: the release tarball linked into wineserver;
#   - libraries/: the upstream source of each library bundled in lib/external,
#     next to the Homebrew formula that built it (build flags and any patches);
#   - SOURCES.txt: where each piece came from.
# FEX (MIT) is not included: its source is at FEX_COMMIT in FEX_REPO.
#
# Usage: scripts/sources.sh
. "$(dirname "$0")/lib.sh"
require brew jq curl git xz

VERSION="${WINE_TAG#wine-}"
NAME="wine-devel-$VERSION-macos-arm64"
OUT="$BUILD/bundle/$NAME"
LIC="$OUT/share/licenses"
[ -d "$LIC" ] || die "no package in $OUT: run scripts/bundle.sh"
SRC_NAME="wine-devel-$VERSION-sources"
STAGE_DIR="$BUILD/sources/$SRC_NAME"
DOWNLOADS="$CACHE/sources"

rm -rf "$BUILD/sources"
mkdir -p "$STAGE_DIR/libraries" "$DOWNLOADS" "$DIST"
MANIFEST="$STAGE_DIR/SOURCES.txt"
cat > "$MANIFEST" <<EOF
Sources of $NAME.tar.xz
https://github.com/$GITHUB_REPO

To rebuild the package, unpack wine-macos-arm64.tar.gz and follow its README
(scripts/release.sh); the scripts fetch the same pieces listed here.

EOF
entry() { printf '%-44s %s\n' "$1" "$2" >> "$MANIFEST"; }

step "Wine $WINE_TAG"
git -C "$WINE_SRC" archive --prefix="wine-$VERSION/" "$WINE_TAG" | xz -T0 > "$STAGE_DIR/wine-$VERSION.tar.xz"
entry "wine-$VERSION.tar.xz" "$WINE_REPO, tag $WINE_TAG ($(git -C "$WINE_SRC" rev-parse "$WINE_TAG^{commit}"))"

step "This repository"
# git stash create snapshots the working tree without touching it, so the archive
# is what was built even when release.sh has just bumped versions.env.
snapshot=$(git -C "$ROOT" stash create)
git -C "$ROOT" archive --prefix="wine-macos-arm64/" "${snapshot:-HEAD}" | gzip -9 > "$STAGE_DIR/wine-macos-arm64.tar.gz"
entry "wine-macos-arm64.tar.gz" "https://github.com/$GITHUB_REPO, commit $(git -C "$ROOT" rev-parse HEAD)$([ -n "$snapshot" ] && echo ' plus uncommitted changes')"

step "libinotify-kqueue $LIBINOTIFY_VERSION"
cp "$CACHE/libinotify-$LIBINOTIFY_VERSION.tar.gz" "$STAGE_DIR/"
entry "libinotify-$LIBINOTIFY_VERSION.tar.gz" "https://github.com/libinotify-kqueue/libinotify-kqueue, release $LIBINOTIFY_VERSION (MIT)"

step "Bundled libraries"
# bundle.sh leaves one license folder per Homebrew formula it took a library from.
for dir in "$LIC"/*/; do
    pkg=$(basename "$dir")
    json=$(brew info --json=v2 "$pkg")
    installed=$(jq -r '.formulae[0].installed[0].version' <<< "$json")
    stable=$(jq -r '.formulae[0].versions.stable' <<< "$json")
    # the source must be the one the bundled binary was built from
    [ "${installed%_*}" = "$stable" ] \
        || die "$pkg: $installed is installed but the formula now builds $stable; rebuild the package first"
    url=$(jq -r '.formulae[0].urls.stable.url' <<< "$json")
    sha=$(jq -r '.formulae[0].urls.stable.checksum' <<< "$json")
    base=$(basename "$url")
    case "$base" in "$pkg"*) ;; *) base="$pkg-$base" ;; esac
    [ -f "$DOWNLOADS/$base" ] || curl -fsSL -o "$DOWNLOADS/$base" "$url"
    echo "$sha  $DOWNLOADS/$base" | shasum -a 256 -c --status || die "$base does not match the formula's sha256"
    cp "$DOWNLOADS/$base" "$STAGE_DIR/libraries/"
    # every keg keeps the exact formula that installed it
    formula="$(brew --cellar)/$pkg/$installed/.brew/$pkg.rb"
    [ -f "$formula" ] || die "$formula not found"
    cp "$formula" "$STAGE_DIR/libraries/$pkg.rb"
    entry "libraries/$base" "$url ($(jq -r '.formulae[0].license' <<< "$json"))"
    echo "    $pkg $installed"
done

{
    echo
    echo "Not included:"
    entry "FEX (MIT)" "$FEX_REPO, commit $FEX_COMMIT"
} >> "$MANIFEST"

step "Packing"
rm -f "$DIST/$SRC_NAME.tar" "$DIST/$SRC_NAME.tar.sha256"
COPYFILE_DISABLE=1 tar --no-mac-metadata -C "$BUILD/sources" -cf "$DIST/$SRC_NAME.tar" "$SRC_NAME"
(cd "$DIST" && shasum -a 256 "$SRC_NAME.tar" > "$SRC_NAME.tar.sha256")
step "Sources ready: $DIST/$SRC_NAME.tar ($(du -h "$DIST/$SRC_NAME.tar" | cut -f1))"
