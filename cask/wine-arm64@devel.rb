cask "wine-arm64@devel" do
  version "12.0-rc2"
  sha256 :no_check

  # Native arm64 Wine, built from github.com/wine-mirror/wine with the patch
  # series from github.com/athei/mach9 (FEX to run x86 code), signed with a
  # Developer ID and notarized. Private phase: the artifact comes from this
  # repository's scripts/release.sh.
  url "file:///Users/iagod/Fontes/OpenSource/wine-macos-arm64/dist/wine-devel-#{version}-macos-arm64.tar.xz"
  name "Wine ARM64 (devel)"
  desc "Compatibility layer to run Windows programs, native build for Apple silicon"
  homepage "https://www.winehq.org/"

  livecheck do
    skip "Local build: scripts/release.sh"
  end

  conflicts_with cask: [
    "wine-stable",
    "wine@devel",
    "wine@staging",
  ]
  depends_on arch: :arm64
  depends_on macos: :golden_gate # the arm64 loader requires macOS 27; for casks the comparison is ">="

  %w[
    msidb
    msiexec
    notepad
    regedit
    regsvr32
    wine
    wineboot
    winecfg
    wineconsole
    winedbg
    winefile
    winemine
    winepath
    wineserver
  ].each do |b|
    binary "wine-devel-#{version}-macos-arm64/bin/#{b}"
  end

  # No ~/.wine: the prefix belongs to the user and survives a change of build.
  zap trash: "~/Library/Saved Application State/io.github.iagodpassos.wine.savedState"
end
