#!/bin/bash
# Pipeline for one release: (optionally) switches the WineHQ tag, checks the
# patch series, builds FEX and Wine, assembles the package, signs, tests,
# notarizes and updates version/sha256 of the cask in the local clone of the tap.
# Stops at the first step that fails, before any artifact reaches dist/.
# Publishing is a separate step: scripts/publish.sh.
#
# Usage: scripts/release.sh [wine-<version>]   (no argument: the WINE_TAG in versions.env)
. "$(dirname "$0")/lib.sh"

CASK="${WINE_CASK:-$(brew --repository)/Library/Taps/iagodpassos/homebrew-tap/Casks/wine-arm64@devel.rb}"

if [ $# -ge 1 ] && [ "$1" != "$WINE_TAG" ]; then
    new_tag="$1"
    GIT_TERMINAL_PROMPT=0 git ls-remote --exit-code --tags "$WINE_REPO" "refs/tags/$new_tag" >/dev/null \
        || die "tag $new_tag does not exist in $WINE_REPO"
    step "Switching WINE_TAG: $WINE_TAG -> $new_tag"
    sed -i '' "s|^WINE_TAG=.*|WINE_TAG=$new_tag|" "$ROOT/versions.env"
    . "$ROOT/versions.env"
fi

# Before building, the whole series against the tag: applies what it can and
# lists everything that did not apply, instead of stopping at the first conflict.
step "Checking patches/wine/ on top of $WINE_TAG"
if [ ! -d "$WINE_SRC/.git" ]; then
    GIT_TERMINAL_PROMPT=0 git clone -q --depth 1 --branch "$WINE_TAG" "$WINE_REPO" "$WINE_SRC"
fi
if [ "$(git -C "$WINE_SRC" describe --tags --exact-match HEAD 2>/dev/null || true)" != "$WINE_TAG" ]; then
    git -C "$WINE_SRC" reset -q --hard
    GIT_TERMINAL_PROMPT=0 git -C "$WINE_SRC" fetch -q --depth 1 origin "refs/tags/$WINE_TAG:refs/tags/$WINE_TAG"
    git -C "$WINE_SRC" checkout -q --detach "$WINE_TAG"
fi
git -C "$WINE_SRC" reset -q --hard
git -C "$WINE_SRC" clean -fdxq
failed=()
for p in "$ROOT"/patches/wine/*.patch; do
    git -C "$WINE_SRC" apply --whitespace=nowarn "$p" 2>/dev/null || failed+=("$(basename "$p")")
done
git -C "$WINE_SRC" reset -q --hard
git -C "$WINE_SRC" clean -fdxq
if [ ${#failed[@]} -gt 0 ]; then
    printf '    does not apply: %s\n' "${failed[@]}"
    echo "    Rebase: apply it by hand, run scripts/rewrite-patch.sh and use the latest"
    echo "    mach9-v* tag of github.com/athei/wine as a guide."
    die "${#failed[@]} patch(es) do not apply on top of $WINE_TAG"
fi

if [ "$(cat "$BUILD/fex-dist/COMMIT" 2>/dev/null)" != "$FEX_COMMIT" ]; then
    bash "$ROOT/scripts/build-fex.sh"
else
    step "FEX $FEX_COMMIT already built"
fi
bash "$ROOT/scripts/build-wine.sh" --clean
bash "$ROOT/scripts/bundle.sh"
bash "$ROOT/scripts/sign.sh"
bash "$ROOT/scripts/test.sh"
bash "$ROOT/scripts/notarize.sh"

VERSION="${WINE_TAG#wine-}"
SHA=$(cut -d' ' -f1 "$DIST/wine-devel-$VERSION-macos-arm64.tar.xz.sha256")
if [ -f "$CASK" ]; then
    step "Updating $(basename "$CASK"): $VERSION"
    sed -i '' -e "s|^  version \".*\"|  version \"$VERSION\"|" -e "s|^  sha256 .*|  sha256 \"$SHA\"|" "$CASK"
    grep -E '^  (version|sha256) ' "$CASK" | sed 's/^/    /'
else
    echo "    Cask not found at $CASK: version \"$VERSION\", sha256 \"$SHA\""
fi
step "Release $VERSION ready"
echo "    Next: commit and push this repository, run scripts/publish.sh, then commit"
echo "    and push the cask in the tap (only the file has changed so far)."
