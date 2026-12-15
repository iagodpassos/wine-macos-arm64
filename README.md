# wine-macos-arm64

**Native arm64** Wine for macOS 27+, without Rosetta 2, packaged for Homebrew.
**Unofficial** build: it is not distributed or endorsed by WineHQ.

- Base: [WineHQ](https://gitlab.winehq.org/wine/wine) (devel branch, tag in `versions.env`).
- On top: the series in `patches/wine/`, the essentials of
  [athei/mach9](https://github.com/athei/mach9) (Alexander Theißen) to run x86/x64 Windows code
  through [FEX](https://github.com/FEX-Emu/FEX) on macOS: loader with 4K pages, ARM64EC, WoW64,
  threads and networking. The gaming parts (DXMT, vkd3d, msync, compatdb, fullscreen) are left out.
- Focus: applications and the command line (`wine program.exe`, `cargo test` with `runner = "wine"`), not games.

## Requirements

- macOS 27 or newer on Apple silicon. The loader does not start on macOS 26: its `__PAGEZERO`
  covers the region where macOS 26 places the dyld shared cache.
- To build: Xcode/CLT 27, Homebrew with `bison freetype gnutls pkg-config mingw-w64`, and the
  llvm-mingw version from `versions.env` in `~/Library/Caches/wine-arm64/`.
- To sign: a Developer ID Application certificate and a **Developer ID** provisioning profile for the
  App ID in `BUNDLE_ID`, with the *Cross-architecture Compatibility Framework* capability
  (`com.apple.developer.cross-architecture-support`). Without that entitlement macOS kills the
  loader as soon as it starts.
- To notarize: a notarytool keychain profile (`xcrun notarytool store-credentials wine-notary`).

## Usage

```sh
scripts/release.sh                 # the WINE_TAG in versions.env
scripts/release.sh wine-12.0-rc2   # switches the tag and runs everything
```

The steps, which also run on their own: `build-fex.sh` → `build-wine.sh` → `bundle.sh` →
`sign.sh` → `test.sh` → `notarize.sh`. The artifact goes to `dist/`.

When a patch does not apply to a new tag: apply it by hand in `src/wine`, with the previous ones
already applied and in the index (`git add -A`), and run
`scripts/rewrite-patch.sh patches/wine/<n>.patch "<note>"`. The rebase in the latest `mach9-v*` tag
of `athei/wine` serves as a guide.

## Licenses

Wine: LGPL 2.1+. FEX: MIT. Patches and script excerpts that come from Mach9: zlib, with a notice in
the files. The package bundles FreeType (FTL/GPL) and GnuTLS with its dependencies (LGPL), and
wineserver statically links [libinotify-kqueue](https://github.com/libinotify-kqueue/libinotify-kqueue)
(MIT), built from its release tarball for directory change notifications. The licenses are in
`share/licenses/`.
