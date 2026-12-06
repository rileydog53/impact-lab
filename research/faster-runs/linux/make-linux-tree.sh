#!/bin/bash
# Makes a throwaway Linux build tree of Impact Lab's headless targets from a git revision.
#   research/faster-runs/linux/make-linux-tree.sh <git-rev> <dest-dir>
# Benchmark scaffolding only: nothing here changes the repository. It
#  - exports <git-rev> into <dest-dir> (git archive, no .git),
#  - adds a small `simd` stand-in module (simd.swift beside this script),
#  - wraps Apple-only imports (CoreGraphics, CoreText, ImageIO, UniformTypeIdentifiers) in canImport,
#  - swaps Darwin for Glibc, drops CryptoKit (the manifest's scene hash reads "linux-no-cryptokit"),
#  - adapts getrusage for Glibc, builds ImpactCheck in Swift 5 language mode (Glibc stdout is a global),
#  - stubs the two image checks that need CoreGraphics,
#  - writes a Package.swift without the SwiftUI app target.
set -euo pipefail
rev="$1"; dest="$2"; here="$(cd "$(dirname "$0")" && pwd)"; repo="$(git -C "$here" rev-parse --show-toplevel)"
rm -rf "$dest"; mkdir -p "$dest"
git -C "$repo" archive "$rev" | tar -x -C "$dest"
# The simd stand-in always comes from the working tree, so before and after builds use the same one.
mkdir -p "$dest/Sources/simd"; cp "$here/simd.swift" "$dest/Sources/simd/simd.swift"
rm -rf "$dest/Sources/ImpactLab"
for f in $(grep -rl -E '^import (CoreGraphics|CoreText|ImageIO|UniformTypeIdentifiers|Darwin|CryptoKit)$' "$dest/Sources"); do
  perl -0pi -e 's/^import (CoreGraphics|CoreText|ImageIO|UniformTypeIdentifiers)$/#if canImport($1)\nimport $1\n#endif/mg;
                s/^import Darwin$/import Glibc/mg; s/^import CryptoKit$//mg' "$f"
done
perl -pi -e 's/SHA256\.hash\(data: data\)\.map \{ String\(format: "%02x", \$0\) \}\.joined\(\)/"linux-no-cryptokit"/' \
  "$dest/Sources/ImpactCheck/HeadlessRun.swift"
grep -rl 'getrusage(RUSAGE_SELF' "$dest/Sources" | xargs -r perl -pi -e 's/getrusage\(RUSAGE_SELF,/getrusage(Int32(RUSAGE_SELF.rawValue),/g'
for f in SmoothFieldCheck PlaybackPacing; do
  p="$dest/Sources/ImpactCheck/$f.swift"; { echo '#if canImport(CoreGraphics)'; cat "$p"; echo '#else'; 
    if [ $f = SmoothFieldCheck ]; then
      echo 'func smoothFieldCheck(snapshot: String?) throws { fatalError("smooth-field check needs CoreGraphics (macOS)") }'
      echo 'func resultsExportCheck(directory: String) throws { fatalError("results-export check needs CoreGraphics (macOS)") }'
    else
      echo 'func playbackPacingCheck(extra: [String] = []) throws { fatalError("playback pacing check needs CoreGraphics (macOS)") }'
    fi; echo '#endif'; } > "$p.new"; mv "$p.new" "$p"
done
cat > "$dest/Package.swift" <<'PKG'
// swift-tools-version: 6.0
import PackageDescription
let package = Package(
    name: "ImpactLabLinux",
    targets: [
        .target(name: "simd"),
        .target(name: "CClipper2", exclude: ["README.md", "vendor/LICENSE"], cxxSettings: [.headerSearchPath("vendor/include")]),
        .target(name: "ImpactGeometry", dependencies: ["CClipper2", "simd"]),
        .target(name: "ImpactPhysics", dependencies: ["ImpactGeometry", "simd"]),
        // Swift 5 mode here only: Glibc's stdout/stderr globals are not concurrency-safe under Swift 6 checking.
        .executableTarget(name: "ImpactCheck", dependencies: ["ImpactPhysics", "ImpactGeometry", "simd"],
                          swiftSettings: [.swiftLanguageMode(.v5)]),
    ],
    cxxLanguageStandard: .cxx17
)
PKG
echo "linux tree for $(git -C "$repo" rev-parse --short "$rev") at $dest"
