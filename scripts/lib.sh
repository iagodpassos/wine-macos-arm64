# Shared functions and paths. Sourced with `. scripts/lib.sh` from any script.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
. "$ROOT/versions.env"

CACHE="${WINE_ARM64_CACHE:-$HOME/Library/Caches/wine-arm64}"
MINGW_DIR="$CACHE/llvm-mingw-$LLVM_MINGW_VERSION-ucrt-macos-universal"

SRC="$ROOT/src"
BUILD="$ROOT/build"
DIST="$ROOT/dist"

WINE_SRC="$SRC/wine"
FEX_SRC="$SRC/FEX"

# Where the Wine build puts the modules of each side.
PE64_DIR=aarch64-windows
UNIX_DIR=aarch64-unix

export MACOSX_DEPLOYMENT_TARGET="$MACOS_FLOOR"

step() { printf '==> %s\n' "$*"; }
die() { printf 'Error: %s\n' "$*" >&2; exit 1; }

require() { # <command>...: aborts if any of them is not on the PATH
    local c
    for c in "$@"; do command -v "$c" >/dev/null || die "$c not found"; done
}
