#!/usr/bin/env bash
set -euo pipefail

root=$(cd "$(dirname "$0")" && pwd)
cd "$root"

odin_bin=${ODIN:-odin}
out=${OUT:-build/edit-gui.exe}

mkdir -p "$(dirname "$out")"

if [[ ! -f build/cui_msvc/cui.lib ]]; then
    if ! command -v cmd.exe >/dev/null 2>&1; then
        echo "missing build/cui_msvc/cui.lib; build CUI with build/build_cui_msvc.bat first" >&2
        exit 1
    fi
    cmd.exe //c "build\\build_cui_msvc.bat"
fi

"$odin_bin" build src/gui \
    -out:"$out" \
    -o:speed \
    -subsystem:windows \
    -extra-linker-flags:"user32.lib gdi32.lib opengl32.lib shell32.lib imm32.lib dwmapi.lib comdlg32.lib ole32.lib advapi32.lib psapi.lib"

echo "built $out"
