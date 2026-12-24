#!/usr/bin/env bash
set -euo pipefail

root=$(cd "$(dirname "$0")" && pwd)
cd "$root"

odin_bin=${ODIN:-odin}
clang=${CLANG:-/d/app/mingw64/bin/clang}
ld_path=$(dirname "$clang")/ld.exe
out=${OUT:-build/notepadz.exe}

mkdir -p "$(dirname "$out")"

if [[ ! -f build/cui_clang/libcui.a ]]; then
    build/build_cui_clang.sh
fi

"$clang" -c src/win_shim.S -o build/win_shim.o

"$odin_bin" build src/gui \
    -build-mode:obj \
    -out:build/gui.obj \
    -o:speed \
    -subsystem:windows

"$clang" -municode -mwindows \
    build/gui.obj build/cui_clang/libcui.a build/win_shim.o \
    --ld-path="$ld_path" \
    -o "$out" \
    -luser32 -lgdi32 -lopengl32 -lshell32 -limm32 -ldwmapi -lcomdlg32 -lole32 -ladvapi32 -lpsapi -lbcrypt

echo "built $out"
