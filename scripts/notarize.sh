#!/bin/bash
# Notarizes the signed package, staples the ticket to the loader and builds the
# cask artifact in dist/: wine-devel-<version>-macos-arm64.tar.xz and its .sha256.
# The credential comes from the keychain: xcrun notarytool store-credentials <profile>.
#
# Usage: scripts/notarize.sh [notarytool-profile]   (default: wine-notary)
. "$(dirname "$0")/lib.sh"
require xcrun jq

NOTARY="${1:-wine-notary}"
VERSION="${WINE_TAG#wine-}"
NAME="wine-devel-$VERSION-macos-arm64"
OUT="$BUILD/bundle/$NAME"
APP="$OUT/lib/wine/$UNIX_DIR/wine.app"
NOTARY_DIR="$BUILD/notary"
codesign --verify --strict "$APP" 2>/dev/null || die "the loader is not signed: run scripts/sign.sh"

mkdir -p "$NOTARY_DIR" "$DIST"
step "Submitting for notarization ($NOTARY)"
rm -f "$NOTARY_DIR/$NAME.zip"
ditto -c -k --keepParent "$OUT" "$NOTARY_DIR/$NAME.zip"
xcrun notarytool submit "$NOTARY_DIR/$NAME.zip" --keychain-profile "$NOTARY" --wait \
    --output-format json > "$NOTARY_DIR/submission.json"
id=$(jq -r '.id' "$NOTARY_DIR/submission.json")
status=$(jq -r '.status' "$NOTARY_DIR/submission.json")
xcrun notarytool log "$id" --keychain-profile "$NOTARY" "$NOTARY_DIR/log-$id.json" >/dev/null 2>&1 || true
if [ "$status" != Accepted ]; then
    jq -r '.issues[]? | "    \(.severity): \(.path): \(.message)"' "$NOTARY_DIR/log-$id.json" 2>/dev/null | head -30
    die "notarization $id ended as $status (log in $NOTARY_DIR/log-$id.json)"
fi
echo "    $id: $status"

step "Stapling the ticket to the loader"
xcrun stapler staple "$APP"
xcrun stapler validate "$APP"

step "Building the artifact"
rm -f "$DIST/$NAME.tar.xz" "$DIST/$NAME.tar.xz.sha256"
COPYFILE_DISABLE=1 tar --no-mac-metadata -C "$BUILD/bundle" -cJf "$DIST/$NAME.tar.xz" "$NAME"
(cd "$DIST" && shasum -a 256 "$NAME.tar.xz" > "$NAME.tar.xz.sha256")

step "Gatekeeper on a downloaded copy (quarantined, as brew leaves it)"
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
tar -xJf "$DIST/$NAME.tar.xz" -C "$T"
xattr -r -w com.apple.quarantine "0081;$(printf '%x' "$(date +%s)");curl;" "$T/$NAME"
spctl -a -vvv -t exec "$T/$NAME/lib/wine/$UNIX_DIR/wine.app" 2>&1 | sed 's/^/    /'
spctl -a -t exec "$T/$NAME/lib/wine/$UNIX_DIR/wine.app" 2>/dev/null || die "Gatekeeper rejected the loader"
if command -v gktool >/dev/null; then
    gktool scan "$T/$NAME/lib/wine/$UNIX_DIR/wine.app" 2>&1 | sed 's/^/    /'
fi
step "Done: $DIST/$NAME.tar.xz ($(cut -d' ' -f1 "$DIST/$NAME.tar.xz.sha256"))"
