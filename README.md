<p align="center">
  <img src="docs/images/icon.svg" width="128" alt="A wine glass inside a chip">
</p>

<h1 align="center">wine-macos-arm64</h1>

<p align="center">
  <b>Windows programs on Apple silicon, without Rosetta 2.</b><br>
  A native arm64 build of Wine for macOS, with FEX inside to run x86 and x64
  Windows code, signed with a Developer ID, notarized by Apple and installed
  with Homebrew.
</p>

<p align="center">
  <a href="https://github.com/iagodpassos/wine-macos-arm64/releases/latest"><img
    alt="Latest release" src="https://img.shields.io/github/v/release/iagodpassos/wine-macos-arm64"></a>
  <img alt="macOS 27 or later, on Apple silicon"
    src="https://img.shields.io/badge/platform-macOS%2027%2B%20%7C%20Apple%20silicon-lightgrey">
  <img alt="Notarized by Apple"
    src="https://img.shields.io/badge/Gatekeeper-notarized-brightgreen">
  <a href="LICENSE"><img alt="License: LGPL 2.1 or later"
    src="https://img.shields.io/badge/license-LGPL--2.1--or--later-blue"></a>
</p>

<p align="center">
  <a href="#install"><img alt="Install with Homebrew"
    src="https://img.shields.io/badge/brew%20install-wine--arm64@devel-1f1f22?style=for-the-badge&logo=homebrew&logoColor=white"></a>
  <a href="https://github.com/iagodpassos/wine-macos-arm64/releases/latest"><img
    alt="Download for macOS"
    src="https://img.shields.io/badge/Download-macOS-1f1f22?style=for-the-badge&logo=apple&logoColor=white"></a>
</p>

![A terminal: the Homebrew install, the wine binary reported as arm64, and a
32-bit and a 64-bit x86 Windows program printing their greetings](docs/images/readme-hero.svg)

> [!NOTE]
> This is an **unofficial** build. It is not made, distributed or endorsed by
> WineHQ, CodeWeavers or the Mach9 project. Problems with it belong here, not in
> their bug trackers.

## What it does

Apple has said that macOS 27 is the last release where Rosetta 2 runs
everything; after it, only a subset meant for older games stays. Homebrew's
Wine casks are x86_64 builds that run under Rosetta, and they have been
disabled for failing Gatekeeper's checks. This project builds Wine as an arm64
program instead, so it keeps working when Rosetta goes away.

- **Native, top to bottom**: the `wine` loader, `wineserver` and every Unix
  library are arm64 Mach-O. Nothing in the package needs Rosetta.
- **x86 and x64 Windows programs**: they run through
  [FEX](https://github.com/FEX-Emu/FEX), loaded by Wine the way Windows on Arm
  loads its own emulator: 32-bit programs under WoW64, 64-bit programs as
  ARM64EC.
- **Trusted by Gatekeeper**: signed with a Developer ID, with the hardened
  runtime, and notarized by Apple. No `xattr -d com.apple.quarantine`, no
  right-click and Open.
- **Made for apps and the command line**: `wine program.exe`, small utilities
  in the menu bar, and `cargo test` with `runner = "wine"` for Rust code
  cross-compiled to Windows. Games are not a goal (see the [FAQ](#faq)).
- **Upstream Wine, plus only what it takes**: each release is a WineHQ tag from
  the development branch, with a short series of patches from Mach9 for FEX on
  macOS; the gaming parts are left out.
- **Directory change notifications work**: `wineserver` is built with
  [libinotify-kqueue](https://github.com/libinotify-kqueue/libinotify-kqueue),
  so `ReadDirectoryChangesW`, `FindFirstChangeNotification` and the file
  watchers built on them see changes as they happen.

## What it was tested with

Each release goes through [`scripts/test.sh`](scripts/test.sh) before it is
notarized: `wine --version`, a new prefix with `wineboot`, `cmd /c ver`, an
i386 and an x86-64 program, and a directory change notification. On top of
that, the first release was put to daily use with:

| Program | Kind | Result |
| --- | --- | --- |
| [BareTail Pro](https://www.baremetalsoft.com/baretail/) | PE32 (i386), GUI | works |
| A menu bar utility that moves the mouse | PE32 (i386), GUI, tray icon | works |
| A Rust workspace: `cargo test --target x86_64-pc-windows-gnu` | PE32+ (x86-64), console | 908 tests pass, the same as on x86_64 Wine under Rosetta |
| [Tesseract](https://github.com/tesseract-ocr/tesseract) 5.4 | PE32+ (x86-64), console | prints its version and lists its models |

If you try something else, an issue saying what works and what does not is
welcome.

## Install

macOS 27 or later, on Apple silicon.

### Homebrew

```sh
brew install --cask iagodpassos/tap/wine-arm64@devel
```

It installs `wine`, `wineserver`, `wineboot`, `winecfg`, `regedit`,
`msiexec`, `winepath` and the other usual commands. It takes the place of
Homebrew's own Wine casks, which have to be uninstalled first.

### By hand

Download `wine-devel-<version>-macos-arm64.tar.xz` and its `.sha256` from the
[latest release](https://github.com/iagodpassos/wine-macos-arm64/releases/latest),
then check and unpack it anywhere:

```sh
shasum -a 256 -c wine-devel-*-macos-arm64.tar.xz.sha256
tar -xf wine-devel-*-macos-arm64.tar.xz
wine-devel-*-macos-arm64/bin/wine --version
```

The package is self-contained: Wine, FEX and the libraries they need travel
inside it, and nothing has to be installed from Homebrew.

## Usage

```sh
wine program.exe                          # in the default prefix, ~/.wine
WINEPREFIX=~/.wine-work wine setup.exe    # in a prefix of its own
wine cmd                                  # the Windows command prompt
winecfg                                   # Windows version, drives, graphics
```

The first command in a new prefix creates it, which takes a few seconds. Wine
then offers to download Wine Mono, which .NET programs need; it can be
declined, or skipped with `WINEDLLOVERRIDES="mscoree,mshtml=" wineboot -u`.

To run the tests of a Rust project built for Windows, add to
`.cargo/config.toml`:

```toml
[target.x86_64-pc-windows-gnu]
runner = "wine"
```

and run `cargo test --target x86_64-pc-windows-gnu`.

## How it works

```mermaid
flowchart LR
    exe32["x86 program<br/>(PE32)"]
    exe64["x64 program<br/>(PE32+)"]
    wow["WoW64<br/>+ xtajit.dll (FEX)"]
    ec["ARM64EC<br/>+ xtajit64.dll (FEX)"]
    nt["Wine's arm64 ntdll<br/>and Windows DLLs"]
    unix["wine loader, wineserver<br/>and Unix libraries (arm64)"]
    mac["macOS"]
    exe32 --> wow --> nt
    exe64 --> ec --> nt
    nt --> unix --> mac
```

Wine's own Windows DLLs are built for arm64 and ARM64EC, so only the
program's own x86 code goes through FEX, which translates it to arm64 as it
runs; calls into Windows APIs leave the emulator and run natively.

Running translated code takes an entitlement that Apple restricts,
`com.apple.developer.cross-architecture-support`. macOS honors it only in a
binary signed with a Developer ID provisioning profile whose App ID has the
*Cross-architecture Compatibility Framework* capability; without it, the
loader is killed as it starts. That is why this has to be a signed build, and
why the loader's bundle identifier is `io.github.iagodpassos.wine` rather than
Wine's own.

## What is in a release

| Piece | Where it comes from |
| --- | --- |
| Wine | the [WineHQ](https://gitlab.winehq.org/wine/wine) tag in [`versions.env`](versions.env), from the development branch |
| Patches | the series in [`patches/wine/`](patches/wine), taken from [Mach9](https://github.com/athei/mach9) by Alexander Theißen: loader with 4K pages, x86 through FEX, W^X page flips, ARM64EC and WoW64 fixes, threads and networking on macOS. Each keeps its author and says where it came from |
| FEX | the Mach9 fork of FEX, at the commit in `versions.env` |
| Bundled libraries | FreeType, GnuTLS and what they need, from Homebrew, in `lib/external/` |
| libinotify-kqueue | its release tarball, linked into `wineserver` |

Left out on purpose: the Mach9 parts made for games (DXMT, vkd3d, msync,
compatibility databases, fullscreen and retina modes, game controllers),
X11, Vulkan and GStreamer.

Every release also carries `wine-devel-<version>-sources.tar`: the Wine tag,
this repository as it was built, libinotify-kqueue, and the source of each
bundled library with the Homebrew formula that built it.

## Building from source

What it takes:

- macOS 27 and Xcode 27 or its Command Line Tools, on Apple silicon;
- Homebrew, with `bison cmake ninja pkg-config freetype gnutls mingw-w64 jq xz`;
- [llvm-mingw](https://github.com/mstorsjo/llvm-mingw), the version in
  `versions.env`, which the scripts download and check;
- to sign: a *Developer ID Application* certificate in the keychain and a
  Developer ID provisioning profile in `signing/`, for an App ID with the
  capability above (set `BUNDLE_ID` and `TEAM_ID` in `versions.env` to yours);
- to notarize: a notarytool profile, made once with
  `xcrun notarytool store-credentials wine-notary`.

```sh
scripts/release.sh                  # build, sign, test and notarize the WINE_TAG in versions.env
scripts/release.sh wine-12.0-rc3    # move to another WineHQ tag first
```

The steps also run on their own, in this order: `build-fex.sh`,
`build-wine.sh`, `bundle.sh`, `sign.sh`, `test.sh`, `notarize.sh`. A build
takes about an hour and 10 GB of disk; the package lands in `dist/`. Then
`scripts/publish.sh` gathers the sources and publishes the GitHub release.

When a patch no longer applies to a new tag, apply it by hand in `src/wine`
on top of the ones before it and run
`scripts/rewrite-patch.sh patches/wine/<n>.patch "<what changed>"`. The rebase
in the latest `mach9-v*` tag of [athei/wine](https://github.com/athei/wine)
is a good guide.

## FAQ

<details>
<summary><b>Why the development branch?</b></summary>

No stable release of Wine has everything this build needs yet. A cask for the
stable branch will follow Wine 12.0, expected in January.
</details>

<details>
<summary><b>Will my games run?</b></summary>

Probably not well. Direct3D goes through wined3d on OpenGL only, without
Vulkan, DXMT or D3DMetal, and the patches for games were left out. For games,
look at [Mach9](https://github.com/athei/mach9), where most of the work this
build relies on comes from, or at CrossOver.
</details>

<details>
<summary><b>Why does Gatekeeper show a person's name?</b></summary>

The build is signed with the Developer ID of its maintainer, Iago Passos
(team JVS32G322B): the entitlement FEX needs only comes with one. To check a
copy:

```sh
codesign -dv --verbose=2 "$(readlink -f "$(which wine)")"
spctl -a -vv -t exec "$(readlink -f "$(which wine)")"
```
</details>

<details>
<summary><b>Does it work on macOS 26 or on an Intel Mac?</b></summary>

No. The arm64 loader needs macOS 27: on macOS 26 the memory it reserves at
start overlaps where the system puts the dyld shared cache. On an Intel Mac,
use an x86_64 build of Wine.
</details>

<details>
<summary><b>Can it use the prefix of another Wine?</b></summary>

A prefix is a plain folder, so it can open one, but a prefix made by an
x86_64 build of Wine may hold DLLs this one does not expect. A new prefix,
with `WINEPREFIX`, is the safe way.
</details>

<details>
<summary><b>How often does it update?</b></summary>

Wine's development branch tags a release about every two weeks. Each one is
built, tested and notarized here before the cask moves to it, and
`brew upgrade` picks it up.
</details>

## Support

If this build saves you time, you can
[buy me a coffee](https://buymeacoffee.com/iagodpassos), or give the
repository a star. Most of the work in it comes from
[Wine](https://www.winehq.org), [Mach9](https://github.com/athei/mach9) and
[FEX](https://github.com/FEX-Emu/FEX): consider supporting them too.

<details>
<summary><b>Donate in crypto</b></summary>

**Bitcoin (BTC)**
```
bc1q6zqluhqta4lud8vmzepdfxyp87ags3yf6htfau
```

**Solana (SOL)**
```
FR2ncB2yHZQ1pB6KmwjWu7hsuM2hNY2xqCQC8GQjUAuP
```

**Ethereum (ETH)**
```
0xF82f53D4D38471b44A00D1e55e61325A1b268D48
```

**Monero (XMR)**
```
47JW4qR9z8RCSLBLqYiRN6hDg4QwZs1ad9XdzsziVWXD4fKyeUhCw6xdSQZ9Tp41dPbcfGGoCNuH2FaUyPGVsVJNQVBHDAb
```
</details>

## License

This repository, its scripts and its patches are under the
[GNU Lesser General Public License 2.1 or later](LICENSE), as Wine is. Parts of
the scripts are adapted from Mach9's, Copyright (c) Alexander Theißen, under
the zlib license, as noted in the files.

The package holds Wine (LGPL 2.1 or later), FEX (MIT), libinotify-kqueue
(MIT), FreeType (FreeType License), GnuTLS, Nettle, GMP, libtasn1, libidn2,
libunistring and gettext (LGPL), p11-kit (BSD), libpng (libpng License) and
Brotli (MIT). Their license texts are in `share/licenses/` inside it, and their
sources are attached to each release.
