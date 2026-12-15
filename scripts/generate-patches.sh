#!/bin/bash
# Regenerates patches/wine/ from the Mach9 commits (athei/wine) that make Wine
# run x86 code through FEX on ARM64 macOS. Only the core goes in: FEX, memory,
# loader, threads and networking on macOS. The Mach9 gaming graphics stack
# (compatdb, DXMT/mtld3d, wined3d/vkd3d, msync, joystick, fullscreen) stays out.
#
# Usage: scripts/generate-patches.sh <mach9-tag>   (e.g. mach9-v0.8.0)
# The patch order is Mach9's, on top of the WineHQ tag in versions.env.
. "$(dirname "$0")/lib.sh"
require gh awk

MACH9_REF="${1:?usage: scripts/generate-patches.sh <mach9-tag, e.g. mach9-v0.8.0>}"

# Titles, not SHAs: the author rebases onto every WineHQ rc, and the SHA changes
# with each Mach9 release; the title stays. Order does not matter here: Mach9's
# order is the one used.
CORE=(
    # loader: exec with 4K pages and a low reserve on arm64 macOS
    "loader: Exec with 4K pages and check the low reserve on arm64 macOS."
    # ntdll: two memory area bugs from 11.20
    "ntdll: Fix two memory area bugs from wine-11.20."
    # ntdll: runs x86 code through FEX on arm64 macOS
    "ntdll: Run x86 code through FEX on arm64 macOS."
    # ntdll: ARM64 leave_handler without thread data
    "ntdll: Don't use missing thread data in the ARM64 leave_handler()."
    # server: STATUS_PARTIAL_COPY on writes to read-only memory on macOS
    "server: Return STATUS_PARTIAL_COPY for writes to read-only memory on macOS."
    # ntdll: RtlIsEcCode() above the highest user address
    "ntdll: Return FALSE from RtlIsEcCode() above the highest user address."
    # ntdll: QUEUE_USER_APC_CALLBACK_DATA_CONTEXT on ARM64
    "ntdll: Support QUEUE_USER_APC_CALLBACK_DATA_CONTEXT on ARM64."
    # server: pending polls when a connect fails under kqueue
    "server: Complete pending polls when a connect fails under kqueue."
    # wininet: non-blocking connect
    "wininet: Connect in non-blocking mode in try_create_connect_socket()."
    # dnsapi: does not resolve a .local hostname when the DLL loads
    "dnsapi: Don't resolve a .local hostname when the DLL loads."
    # ntdll: releases the mutexes when a thread dies in a server call
    "ntdll: Unlock fd_cache_mutex and virtual_mutex when a thread is killed in a server call."
    # ntdll: fd_cache_mutex in NtDuplicateObject() only to close the source
    "ntdll: Hold fd_cache_mutex in NtDuplicateObject() only to close the source."
    # ntdll: LDT selector queries on ARM64
    "ntdll: Answer LDT selector queries on ARM64 as a host without an LDT does."
    # ntdll: exec+write pages become writable before the server/kernel writes them
    "ntdll: Flip exec+write pages to writable before the server or the kernel writes them."
    # server, ntdll: ends a thread killed inside a unix call
    "server, ntdll: End a thread killed inside a unix call when the call returns."
    # ntdll: skips the thread attach of a 64-bit thread in a wow64 process
    "ntdll: Skip the thread attach of a 64-bit thread in a wow64 process."
    # ntdll: x18 ABI when raising exceptions (needs the custom-x18-abi-toggle entitlement)
    "ntdll: Turn on the x18 ABI when raising exceptions on ARM64 macOS."
    # ntdll: keeps the macOS main thread running after the server ended it
    "ntdll: Keep the macOS main thread running after the server ended it."
    # server: exe at its base when relocations cannot be applied
    "server: Keep an exe at its base when its relocations cannot be applied."
    # ntdll: loads/closes unix libs outside of virtual_mutex
    "ntdll: Load and close builtin unix libraries outside of virtual_mutex."
    # ntdll: async I/O into an unaligned IO_STATUS_BLOCK
    "ntdll: Complete async I/O into an unaligned IO_STATUS_BLOCK."
    # ntdll: an exit thunk of its own for an ARM64EC caller without one
    "ntdll: Use an exit thunk of its own for an ARM64EC caller without one."
    # server: one second for a process that closed its socket to exit; without it
    # the macOS exit() (CoreAnalytics handlers) gets SIGKILL and the exit code is
    # lost, which breaks `cargo test` (came in with mach9-v0.8.0)
    "server: Give a process that closed its socket a second to exit."
    # Dropped: "opengl32: Use the 64-bit TEB in the WoW64 thread detach." went into
    # WineHQ in 12.0-rc2 (9ee2ea762c, "opengl32: Get WOW64 teb in wow64_thread_detach().").
)

base=$(gh api "repos/wine-mirror/wine/git/ref/tags/$WINE_TAG" --jq '.object.sha')
base=$(gh api "repos/wine-mirror/wine/git/tags/$base" --jq '.object.sha' 2>/dev/null || echo "$base")
step "Commits of $WINE_PATCHES_REPO in $MACH9_REF on top of $WINE_TAG ($base)"

list=$(gh api "repos/$WINE_PATCHES_REPO/compare/$base...$MACH9_REF?per_page=250" \
    --jq '.commits[] | .sha + "\t" + (.commit.message | split("\n")[0])')
[ -n "$list" ] || die "the comparison returned no commits"

dest="$ROOT/patches/wine"
rm -f "$dest"/*.patch
n=0
found=()
while IFS=$'\t' read -r sha title; do
    for core in "${CORE[@]}"; do
        [ "$core" = "$title" ] || continue
        n=$((n + 1))
        name=$(printf '%s' "$title" | sed 's/[^A-Za-z0-9]\{1,\}/-/g; s/^-//; s/-$//' | cut -c1-60)
        file=$(printf '%s/%04d-%s.patch' "$dest" "$n" "$name")
        gh api -H 'Accept: application/vnd.github.patch' "repos/$WINE_PATCHES_REPO/commits/$sha" > "$file"
        found+=("$title")
        printf '    %04d %s %s\n' "$n" "${sha:0:10}" "$title"
    done
done <<< "$list"

for core in "${CORE[@]}"; do
    present=0
    for a in "${found[@]}"; do [ "$a" = "$core" ] && present=1; done
    [ "$present" -eq 1 ] || die "not in $MACH9_REF on top of $WINE_TAG: $core"
done
step "$n patches in patches/wine/"
