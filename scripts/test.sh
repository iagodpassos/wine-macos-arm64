#!/bin/bash
# Smoke test of the package: in a throwaway WINEPREFIX, Wine starts, cmd
# answers, and PE32 (i386, through FEX under WoW64) and PE32+ (x86_64, through
# FEX in ARM64EC) programs run and print what they should.
#
# Usage: scripts/test.sh [package-folder]   (default: the one in build/bundle)
. "$(dirname "$0")/lib.sh"
require i686-w64-mingw32-gcc x86_64-w64-mingw32-gcc

VERSION="${WINE_TAG#wine-}"
OUT="${1:-$BUILD/bundle/wine-devel-$VERSION-macos-arm64}"
WINE="$OUT/bin/wine"
[ -x "$WINE" ] || die "no $WINE"

T="$(mktemp -d)"
# Without mscoree and mshtml, wineboot does not open the Wine Mono and Gecko
# dialog, which waits for a click forever.
export WINEPREFIX="$T/prefix" WINEDEBUG=-all WINEDLLOVERRIDES="mscoree,mshtml="
export WINESERVER_TEST="$OUT/bin/wineserver"
trap '"$WINESERVER_TEST" -k 2>/dev/null || true; rm -rf "$T"' EXIT

passed=0; failed=0
# macOS has no timeout(1). The alarm lives in a parent perl, because Wine
# handles SIGALRM and would survive it. On timeout, wineserver -k also takes
# down the prefix's child processes, which hold the output and would hang $(...).
time_limit() {
    perl -e '
        my $secs = shift;
        my $pid = fork // die "fork: $!";
        if ($pid == 0) { exec @ARGV or die "exec: $!" }
        $SIG{ALRM} = sub {
            print "(took more than ${secs}s)\n";
            kill "KILL", $pid;
            system $ENV{WINESERVER_TEST}, "-k";
            exit 124;
        };
        alarm $secs;
        waitpid $pid, 0;
        exit($? & 127 ? 128 + ($? & 127) : $? >> 8);
    ' "$@"
}
check() { # <description> <expected in the output, or empty> <command...>: status 0 and the expected output
    local desc="$1" expected="$2" output st=0
    shift 2
    output=$(time_limit 300 "$@" 2>&1) || st=$?
    output=$(tr -d '\r' <<< "$output")
    if [ "$st" -eq 0 ] && { [ -z "$expected" ] || grep -qF -- "$expected" <<< "$output"; }; then
        echo "    ok    $desc"; passed=$((passed + 1))
    else
        echo "    FAIL  $desc (status $st)"; echo "$output" | tail -5 | sed 's/^/          /'; failed=$((failed + 1))
    fi
}

cat > "$T/hello.c" <<'C'
#include <stdio.h>
int main(void) { printf("hello from %d bits\n", (int)(sizeof(void *) * 8)); return 0; }
C
i686-w64-mingw32-gcc -O2 -o "$T/hello32.exe" "$T/hello.c"
x86_64-w64-mingw32-gcc -O2 -o "$T/hello64.exe" "$T/hello.c"

step "Testing $OUT"
check "wine --version" "wine-" "$WINE" --version
check "wineboot -u (creates the prefix)" "" "$WINE" wineboot -u
check "cmd /c ver" "Windows" "$WINE" cmd /c ver
check "PE32 i386 through FEX (WoW64)" "hello from 32 bits" "$WINE" "$T/hello32.exe"
check "PE32+ x86_64 through FEX (ARM64EC)" "hello from 64 bits" "$WINE" "$T/hello64.exe"

step "$passed passed, $failed failed"
[ "$failed" -eq 0 ]
