#!/bin/bash
# Signs the package in build/bundle with the Developer ID and the profile in signing/:
#   - every Mach-O outside the loader: Developer ID, hardened runtime, secure timestamp;
#   - the loader (lib/wine/aarch64-unix/wine.app): the embedded profile and the
#     entitlements ARM64 Wine needs, among them the restricted
#     com.apple.developer.cross-architecture-support, which only works with the profile.
# Without that entitlement the kernel does not let Wine reserve the low memory
# that i386 code uses, and FEX does not get x86 memory ordering (TSO).
#
# Entitlement set and checks adapted from bin/bundle-wine.sh of Mach9
# (https://github.com/athei/mach9), Copyright (c) Alexander Theißen, zlib.
. "$(dirname "$0")/lib.sh"

VERSION="${WINE_TAG#wine-}"
OUT="$BUILD/bundle/wine-devel-$VERSION-macos-arm64"
APP="$OUT/lib/wine/$UNIX_DIR/wine.app"
[ -f "$APP/Contents/MacOS/wine" ] || die "no package in $OUT: run scripts/bundle.sh"

profiles=("$ROOT"/signing/*.provisionprofile)
[ -f "${profiles[0]}" ] || die "no profile in signing/ (Developer ID for the App ID $BUNDLE_ID)"
[ ${#profiles[@]} -eq 1 ] || die "more than one profile in signing/"
PROFILE="${profiles[0]}"

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
security cms -D -i "$PROFILE" > "$TMP/profile.plist" 2>/dev/null || die "$PROFILE is not a signed profile"
pb() { /usr/libexec/PlistBuddy -c "Print :$1" "$TMP/profile.plist" 2>/dev/null; }

step "Checking the profile"
expires=$(plutil -extract ExpirationDate raw -o - "$TMP/profile.plist")
[[ "$expires" > "$(date -u +%Y-%m-%dT%H:%M:%SZ)" ]] || die "the profile expired on $expires"
[ "$(pb Entitlements:com.apple.developer.cross-architecture-support)" = true ] \
    || die "the profile does not grant com.apple.developer.cross-architecture-support"
[ "$(pb ProvisionsAllDevices)" = true ] || die "the profile is not a Developer ID one (ProvisionsAllDevices)"
TEAM=$(pb TeamIdentifier:0)
[ -z "$TEAM_ID" ] || [ "$TEAM_ID" = "$TEAM" ] || die "the profile belongs to team $TEAM, and versions.env says $TEAM_ID"
[ "$(pb Entitlements:com.apple.application-identifier)" = "$TEAM.$BUNDLE_ID" ] \
    || die "the profile is for App ID $(pb Entitlements:com.apple.application-identifier), not $TEAM.$BUNDLE_ID"
[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP/Contents/Info.plist")" = "$BUNDLE_ID" ] \
    || die "the loader was built with another bundle id (run build-wine.sh again)"

# The identity is picked by SHA-1, among the certificates the profile lists:
# macOS rejects the profile on a signature made by any other one.
certs=" "
i=0
while c=$(plutil -extract "DeveloperCertificates.$i" raw -o - "$TMP/profile.plist" 2>/dev/null); do
    certs="$certs$(printf '%s' "$c" | base64 --decode | shasum -a 1 | cut -d' ' -f1 | tr a-f A-F) "
    i=$((i + 1))
done
ID=""
while read -r sha; do
    case "$certs" in *" $sha "*) ID="$sha"; break ;; esac
done < <(security find-identity -v -p codesigning | awk -v t="($TEAM)\"" '/Developer ID Application/ && index($0, t) {print $2}')
[ -n "$ID" ] || die "no Developer ID Application of team $TEAM in the keychain is among the profile's"
ID_NAME=$(security find-identity -v -p codesigning | awk -v id="$ID" '$2 == id { sub(/^[^"]*"/, ""); sub(/"$/, ""); print; exit }')
echo "    $ID_NAME, profile valid until $expires"

step "Signing the Mach-O files outside the loader"
find "$OUT" -path "$APP" -prune -o -type f \
    -exec sh -c 'for f; do if file -b "$f" | grep -q "^Mach-O"; then printf "%s\0" "$f"; fi; done' _ {} + > "$TMP/machos"
total=$(tr -cd '\0' < "$TMP/machos" | wc -c | tr -d ' ')
xargs -0 -n 40 codesign --force --options runtime --timestamp --sign "$ID" < "$TMP/machos" 2>&1 \
    | grep -v ': replacing existing signature$' || true
echo "    $total files"

step "Signing the loader ($BUNDLE_ID)"
cp "$PROFILE" "$APP/Contents/embedded.provisionprofile"
ENTS="$TMP/entitlements.plist"
/usr/libexec/PlistBuddy \
    -c "Add :com.apple.application-identifier string $TEAM.$BUNDLE_ID" \
    -c "Add :com.apple.developer.team-identifier string $TEAM" \
    -c 'Add :com.apple.developer.cross-architecture-support bool true' \
    -c 'Add :com.apple.security.custom-x18-abi-toggle bool true' \
    -c 'Add :com.apple.security.cs.allow-jit bool true' \
    -c 'Add :com.apple.security.cs.disable-executable-page-protection bool true' \
    -c 'Add :com.apple.security.cs.disable-library-validation bool true' \
    "$ENTS" >/dev/null
# Why, besides the profile (see the LOADER_RUNTIME_ENTITLEMENTS comment in Mach9):
#   custom-x18-abi-toggle           ntdll turns on the x18 ABI while running Windows code (patch 0017)
#   cs.allow-jit                    FEX code buffers are MAP_JIT
#   cs.disable-executable-page-protection
#                                   Windows code expects PAGE_EXECUTE_READWRITE pages
#   cs.disable-library-validation   unix modules and external libraries are loaded by dlopen
codesign --force --options runtime --timestamp --sign "$ID" --entitlements "$ENTS" "$APP"

step "Verifying"
codesign --verify --strict "$APP"
info=$(codesign -dvv "$APP" 2>&1)
grep -q '^CodeDirectory.*flags=.*runtime' <<< "$info" || die "the loader came out without hardened runtime"
grep -q '^Timestamp=' <<< "$info" || die "the loader came out without a secure timestamp"
grep -qxF "TeamIdentifier=$TEAM" <<< "$info" || die "the loader is not signed by team $TEAM"
codesign -d --entitlements - --xml "$APP" 2>/dev/null | grep -q cross-architecture-support \
    || die "the loader came out without the cross-architecture-support entitlement"
errors=0
while IFS= read -r -d '' f; do
    codesign --verify --strict "$f" 2>/dev/null || { echo "    does not verify: $f"; errors=1; }
done < "$TMP/machos"
[ "$errors" -eq 0 ] || die "some Mach-O files do not verify"
step "Package signed: $OUT"
