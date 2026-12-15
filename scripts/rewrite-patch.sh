#!/bin/bash
# Rewrites a patch in patches/wine/ adapted to the WineHQ tree, used when rebasing:
# with the previous patches in the index (git add -A, no commit) and the patch
# applied by hand in the working tree, the tree vs. index diff is the adapted patch.
# Keeps the original header (author, date, subject, message) and adds the
# adaptation note before the diff. At the end, puts the result in the index.
#
# Usage: scripts/rewrite-patch.sh <file.patch> "<note>"
. "$(dirname "$0")/lib.sh"

patch="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
note="$2"
[ -f "$patch" ] || die "$1 not found"
[ -n "$note" ] || die "the adaptation note is missing"

cd "$WINE_SRC"
[ -z "$(git diff --name-only)" ] && die "the tree has no change beyond the index"
[ -z "$(find . -path ./.git -prune -o \( -name '*.rej' -o -name '*.orig' \) -print | head -1)" ] \
    || die ".rej/.orig files left in the tree"

new="$(mktemp)"
awk '/^---$/{exit} {print}' "$patch" > "$new"
printf '\n[wine-macos-arm64: %s]\n---\n' "$note" >> "$new"
git diff >> "$new"
mv "$new" "$patch"
git add -A
step "$(basename "$patch") rewritten"
