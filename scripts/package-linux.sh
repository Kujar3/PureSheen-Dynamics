#!/usr/bin/env bash
# Packages a Linux Release build (see .github/workflows/linux.yml) into one .tar.xz with every plugin:
#   <out>/PureSheen-Complete-<version>-Linux.tar.xz
#     VST3/*.vst3, CLAP/*.clap, Standalone/PureSheen Dynamics, Claude connector (optional)/PureSheenBridge
#     and its note, Claude connector (optional)/About the connector (any MCP client).txt,
#     How to install.txt, install-plugin.sh, LICENSE.txt, THIRD-PARTY-NOTICES.txt
# Checks that every binary is a Linux shared object for the machine it was built for and fails if one is missing.
#
#   scripts/package-linux.sh [buildDir=build-linux] [outDir=dist]
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
build="${1:-build-linux}"
out="${2:-dist}"
case "$build" in /*) ;; *) build="$root/$build" ;; esac
case "$out" in /*) ;; *) out="$root/$out" ;; esac

version="$(sed -n 's/^project(PureSheen VERSION \([0-9.]*\).*/\1/p' "$root/CMakeLists.txt")"
[ -n "$version" ] || { echo "FAILED: no version in CMakeLists.txt"; exit 1; }

# The machine the objects were built for, taken from the suite's VST3 binary and compared with every other one.
suiteBinary() { echo "$build/PureSheen_artefacts/Release/VST3/PureSheen Dynamics.vst3/Contents/x86_64-linux/PureSheen Dynamics.so"; }
machine="$(LC_ALL=C readelf -h "$(suiteBinary)" 2>/dev/null | sed -n 's/.*Machine: *\(.*\)/\1/p')" || true
[ -n "$machine" ] || { echo "FAILED: no Linux VST3 build in $build (build it first)"; exit 1; }

stage="$out/PureSheen-Complete-$version-Linux"
rm -rf "$stage"
mkdir -p "$stage/VST3" "$stage/CLAP" "$stage/Standalone" "$stage/Claude connector (optional)"

# The binary inside a .vst3 bundle sits in a folder named after the machine, x86_64-linux on an Intel/AMD box, and is
# called <name>.so there.
binaryIn() {
    local bundle="$1" found
    found="$(find "$bundle/Contents" -maxdepth 2 -name "*.so" -type f | head -n 1)"
    [ -n "$found" ] || return 1
    echo "$found"
}

check() {
    local f="$1" m
    m="$(LC_ALL=C readelf -h "$f" 2>/dev/null | sed -n 's/.*Machine: *\(.*\)/\1/p')" || true
    [ "$m" = "$machine" ] || { echo "FAILED: $f is for $m, the rest is $machine"; exit 1; }
}

count=0
while IFS=, read -r id name code rest; do
    id="${id%$'\r'}"
    [ -n "$id" ] || continue
    if [ "$id" = "suite" ]; then target="PureSheen"; else target="PureSheen_$id"; fi
    art="$build/${target}_artefacts/Release"

    [ -d "$art/VST3/$name.vst3" ] || { echo "FAILED: no VST3 for $name ($art/VST3)"; exit 1; }
    cp -a "$art/VST3/$name.vst3" "$stage/VST3/$name.vst3"
    bin="$(binaryIn "$stage/VST3/$name.vst3")" || { echo "FAILED: $name.vst3 holds no .so"; exit 1; }
    check "$bin"

    if [ -f "$art/CLAP/$name.clap" ]; then
        cp -a "$art/CLAP/$name.clap" "$stage/CLAP/$name.clap"
        check "$stage/CLAP/$name.clap"
    fi
    count=$((count + 1))
done < <(tail -n +2 "$root/installer/products.csv")

suiteArt="$build/PureSheen_artefacts/Release"
if [ -f "$suiteArt/Standalone/PureSheen Dynamics" ]; then
    cp -a "$suiteArt/Standalone/PureSheen Dynamics" "$stage/Standalone/PureSheen Dynamics"
    chmod +x "$stage/Standalone/PureSheen Dynamics"
    check "$stage/Standalone/PureSheen Dynamics"
fi

bridge="$build/PureSheenBridge_artefacts/Release/PureSheenBridge"
if [ -f "$bridge" ]; then
    cp -a "$bridge" "$stage/Claude connector (optional)/PureSheenBridge"
    chmod +x "$stage/Claude connector (optional)/PureSheenBridge"
    check "$stage/Claude connector (optional)/PureSheenBridge"
fi
# The connector answers to any MCP client, not only Claude; the note says so and gives the setup.
if [ -f "$root/docs/claude-connector.md" ]; then
    cp "$root/docs/claude-connector.md" "$stage/Claude connector (optional)/About the connector (any MCP client).txt"
fi

cp "$root/installer/Linux-How-to-install.txt" "$stage/How to install.txt"
cp "$root/scripts/install-plugin.sh" "$stage/install-plugin.sh"
chmod +x "$stage/install-plugin.sh"
cp "$root/LICENSE" "$stage/LICENSE.txt"
cp "$root/installer/THIRD-PARTY-NOTICES.txt" "$stage/THIRD-PARTY-NOTICES.txt"

tarball="$out/PureSheen-Complete-$version-Linux.tar.xz"
rm -f "$tarball"
# -3 and two threads: level 6 (the xz default) needs about a minute per plugin on a busy machine, and the download
# only grows by a couple of megabytes.
tar -cf - -C "$out" "$(basename "$stage")" | xz -T2 -3 > "$tarball"
echo "Packaged $count plugins ($machine): $tarball"
