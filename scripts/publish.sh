#!/bin/bash
# Publishes a release on GitHub: tag v<version> on HEAD, with the notarized
# package, the sources bundle (made here by sources.sh, so it names the commit
# being published) and their .sha256 files. Run after release.sh, with this
# repository committed and pushed; then commit and push the tap, which
# release.sh has already pointed at the new version.
#
# Usage: scripts/publish.sh
. "$(dirname "$0")/lib.sh"
require gh git

VERSION="${WINE_TAG#wine-}"
NAME="wine-devel-$VERSION-macos-arm64"
SRC_NAME="wine-devel-$VERSION-sources"
TAG="v$VERSION"
for f in "$DIST/$NAME.tar.xz" "$DIST/$NAME.tar.xz.sha256"; do
    [ -f "$f" ] || die "$f is missing: run scripts/release.sh"
done

[ -z "$(git -C "$ROOT" status --porcelain)" ] || die "commit the changes first (versions.env included)"
git -C "$ROOT" fetch -q origin
git -C "$ROOT" merge-base --is-ancestor HEAD origin/main || die "push HEAD to origin/main first"
! gh release view "$TAG" -R "$GITHUB_REPO" >/dev/null 2>&1 || die "release $TAG already exists"

bash "$ROOT/scripts/sources.sh"
FILES=("$DIST/$NAME.tar.xz" "$DIST/$NAME.tar.xz.sha256" "$DIST/$SRC_NAME.tar" "$DIST/$SRC_NAME.tar.sha256")

SHA=$(cut -d' ' -f1 "$DIST/$NAME.tar.xz.sha256")
NOTES="$BUILD/release-notes.md"
cat > "$NOTES" <<EOF
Native arm64 build of Wine $VERSION (WineHQ development branch) for macOS 27 or later on Apple silicon: no Rosetta 2. x86 and x64 Windows programs run through FEX. Signed with a Developer ID and notarized by Apple.

\`\`\`sh
brew install --cask iagodpassos/tap/wine-arm64@devel
\`\`\`

**Built from**
- Wine [\`$WINE_TAG\`](https://gitlab.winehq.org/wine/wine/-/tags/$WINE_TAG), with the [patches/wine](https://github.com/$GITHUB_REPO/tree/$TAG/patches/wine) series (from Mach9 \`$WINE_PATCHES_TAG\`)
- FEX [\`${FEX_COMMIT:0:10}\`](${FEX_REPO%.git}/commit/$FEX_COMMIT)
- libinotify-kqueue $LIBINOTIFY_VERSION

**Files**
- \`$NAME.tar.xz\`: the package (SHA-256 \`$SHA\`)
- \`$SRC_NAME.tar\`: the source of everything in the package

If this build is useful to you, a ⭐ on the repository helps more people find it.
EOF

step "Publishing $TAG on $GITHUB_REPO"
gh release create "$TAG" -R "$GITHUB_REPO" --target "$(git -C "$ROOT" rev-parse HEAD)" \
    --title "Wine $VERSION for Apple silicon" --notes-file "$NOTES" "${FILES[@]}"
step "Published: https://github.com/$GITHUB_REPO/releases/tag/$TAG"
echo "    Now commit and push Casks/wine-arm64@devel.rb in the tap."
