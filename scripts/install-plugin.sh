#!/usr/bin/env bash
# Installs the Linux build the way scripts/install-plugin.ps1 installs the Windows build: one copy of each plugin in a
# staging folder, and a symbolic link to it in every folder the hosts scan, so an update replaces one copy.
# Every module the build or package holds is installed (the suite plus the nineteen single modules), because a host
# that scans these folders should find all of them, not only the suite.
#
#   scripts/install-plugin.sh [--from DIR] [--dest-root DIR] [--system] [--only vst3|clap]
#
#   --from DIR       where the plugins come from: a build directory (default: build-linux) or a folder extracted from
#                    the Linux package (a folder with VST3/ and CLAP/ inside)
#   --dest-root DIR  staging folder instead of the default; its vst3/ and clap/ subfolders are linked into as well
#   --system         stage in /usr/local/lib and link into the all-users scan folders; that needs root, so the script
#                    prints the sudo command instead of running it when the folder is not writable
#   --only vst3      install only the VST3, or only the CLAP
#
# Without --system everything stays in the user's own folders ($XDG_DATA_HOME, ~/.vst3, ~/.clap) and needs no root.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
from="$root/build-linux"
destRoot=""
system=0
only=""

while [ $# -gt 0 ]; do
    case "$1" in
        --from) from="$2"; shift 2 ;;
        --dest-root) destRoot="$2"; shift 2 ;;
        --system) system=1; shift ;;
        --only) only="$2"; shift 2 ;;
        -h|--help) sed -n "2,16p" "$0"; exit 0 ;;
        *) echo "unknown option: $1 (try --help)" >&2; exit 2 ;;
    esac
done

case "$only" in ""|vst3|clap) ;; *) echo "--only takes vst3 or clap" >&2; exit 2 ;; esac

# A path given on the command line is taken as it is (relative to the current folder); only the default lives in the
# repository next to this script.
if [ "$from" != "$root/build-linux" ]; then
    wanted="$from"
    from="$(cd "$wanted" 2>/dev/null && pwd)" || { echo "no such folder: $wanted" >&2; exit 1; }
fi

# Where the plugins live. The package keeps them in VST3/ and CLAP/ straight away; a build directory keeps each
# target's plugins in its own <target>_artefacts/Release folder, and there are twenty of those. Every one of them is
# collected, so a build directory installs all modules just like the package does - taking only the suite's folder
# left the nineteen single modules in the package with no way to install them.
roots=()
for c in "$from" "$from"/*_artefacts/Release; do
    if [ -d "$c/VST3" ] || [ -d "$c/CLAP" ]; then roots+=("$c"); fi
done
if [ ${#roots[@]} -eq 0 ]; then
    echo "No plugins found under $from" >&2
    echo "Build them first:  cmake --build build-linux --target PureSheen_VST3 PureSheen_CLAP" >&2
    exit 1
fi
art="${roots[0]}"

# Every module that is there, in either layout (a build directory keeps them under
# <target>_artefacts/Release/VST3 and .../CLAP, the package keeps them in VST3/ and CLAP/). The names hold spaces, so
# the glob goes into a null-separated array; nullglob only for the length of it, because the rest of the script relies
# on an unmatched glob being an error rather than nothing.
vst3All=()
clapAll=()
shopt -s nullglob
for r in "${roots[@]}"; do
    if [ "$only" != clap ]; then for c in "$r"/VST3/*.vst3; do vst3All+=("$c"); done; fi
    if [ "$only" != vst3 ]; then for c in "$r"/CLAP/*.clap; do clapAll+=("$c"); done; fi
done
shopt -u nullglob
if [ ${#vst3All[@]} -eq 0 ] && [ ${#clapAll[@]} -eq 0 ]; then
    echo "No PureSheen *.vst3 / *.clap in $art/VST3 or $art/CLAP" >&2
    echo "Build them first:  cmake --build build-linux --target PureSheen_VST3 PureSheen_CLAP" >&2
    exit 1
fi

dataHome="${XDG_DATA_HOME:-$HOME/.local/share}"
if [ -n "$destRoot" ]; then
    stageRoot="$destRoot"
elif [ "$system" = 1 ]; then
    stageRoot="/usr/local/lib"
else
    stageRoot="$dataHome"
fi
stage="$stageRoot/PureSheen-Dynamics"

# The scan folders of the hosts on Linux (the CLAP and VST3 search paths; the hosts with a folder of their own - Helm 2,
# Hybrid 3 - can be pointed at the staging folder instead). Empty ones are created; a folder that cannot be created is
# skipped with a line, so a missing Reaper directory never fails the install.
vst3Dirs=("$HOME/.vst3" "$dataHome/vst3")
clapDirs=("$HOME/.clap" "$dataHome/clap")
if [ "$system" = 1 ]; then vst3Dirs+=("/usr/local/lib/vst3" "/usr/lib/vst3"); clapDirs+=("/usr/local/lib/clap" "/usr/lib/clap"); fi
if [ -n "$destRoot" ]; then vst3Dirs+=("$destRoot/vst3"); clapDirs+=("$destRoot/clap"); fi

if ! mkdir -p "$stage" 2>/dev/null || [ ! -w "$stage" ]; then
    echo "$stage cannot be written to, so nothing was installed." >&2
    echo "For all users run:  sudo $0 --system${only:+ --only $only}"
    echo "or for this user only (no root):  $0${only:+ --only $only}"
    exit 1
fi

# One copy in the staging folder: the new one goes in under a temporary name and is renamed over the old one, so a
# half-copied plugin is never what the host finds.
installCopy() {
    local src="$1" name="$2"
    local tmp="$stage/.$name.new.$$"
    rm -rf "$tmp"
    mkdir -p "$stage"
    cp -a "$src" "$tmp"
    local old="$stage/$name.old.$$"
    if [ -e "$stage/$name" ]; then mv "$stage/$name" "$old"; fi
    mv "$tmp" "$stage/$name"
    echo "installed: $stage/$name"
    if [ -e "$old" ]; then rm -rf "$old"; fi
}

# A link in each scan folder, the old one kept until the new one is in place (a plugin the host still has loaded
# cannot always be unlinked; then the old copy stays under its .old name and the host has to be restarted).
linkInto() {
    local dir="$1" target="$2" name="$3"
    mkdir -p "$dir" 2>/dev/null || { echo "  skipped, cannot create $dir"; return; }
    if [ -e "$dir/$name" ] || [ -L "$dir/$name" ]; then
        local backup="$dir/$name.puresheen-old.$$"
        mv "$dir/$name" "$backup" 2>/dev/null || { echo "  skipped $dir: $name is in use (close the host and run again)"; return; }
        ln -s "$target" "$dir/$name"
        if [ -e "$dir/$name" ]; then
            rm -rf "$backup"
        else
            mv "$backup" "$dir/$name" 2>/dev/null || true
            echo "  kept the previous $name in $dir"
            return
        fi
    else
        ln -s "$target" "$dir/$name"
    fi
    echo "  linked $dir/$name"
}

echo "Installing from $from"
echo "read ${#roots[@]} plugin folder(s)"
echo "Plugins go to $stage"

count=0
for src in "${vst3All[@]}"; do
    name="$(basename "$src")"
    installCopy "$src" "$name"
    for d in "${vst3Dirs[@]}"; do linkInto "$d" "$stage/$name" "$name"; done
    count=$((count + 1))
done
for src in "${clapAll[@]}"; do
    name="$(basename "$src")"
    installCopy "$src" "$name"
    for d in "${clapDirs[@]}"; do linkInto "$d" "$stage/$name" "$name"; done
    count=$((count + 1))
done
echo "$count plugin(s) staged in $stage"

# The Claude connector: the plugin looks for the helper in /usr/local/bin or next to its registration folder
# (src/plugin/Bridge.cpp, findHelper), so put it in whichever of those this install can write to.
bridge="$from/PureSheenBridge_artefacts/Release/PureSheenBridge"
[ -f "$bridge" ] || bridge="$from/Claude connector (optional)/PureSheenBridge"   # the layout of the Linux package
[ -f "$bridge" ] || bridge="$art/../PureSheenBridge_artefacts/Release/PureSheenBridge"
if [ -f "$bridge" ]; then
    helperDir="$dataHome/PureSheen Dynamics"
    if [ "$system" = 1 ]; then helperDir="/usr/local/bin"; fi
    if mkdir -p "$helperDir" 2>/dev/null && cp "$bridge" "$helperDir/PureSheenBridge" 2>/dev/null; then
        chmod +x "$helperDir/PureSheenBridge"
        echo "connector helper: $helperDir/PureSheenBridge"
    else
        echo "connector helper not installed (Claude bridge); for this user:  cp \"$bridge\" \"$dataHome/PureSheen Dynamics/PureSheenBridge\""
    fi
fi

echo
echo "Done. Point the host at these folders if it does not scan them already:"
if [ "$only" != clap ]; then echo "  VST3:  ${vst3Dirs[0]}   (Reaper: default path; Helm 2 / Hybrid 3: set a VST3 search path)"; fi
if [ "$only" != vst3 ]; then echo "  CLAP:  ${clapDirs[0]}   (Reaper: Preferences > Extensions > CLAP plug-in search paths)"; fi
echo "The plugins are also usable straight from $stage (run the standalone build from the build folder)."
