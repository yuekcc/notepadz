#!/usr/bin/env bash
set -euo pipefail

root=$(cd "$(dirname "$0")" && pwd)
cd "$root"

odin_bin=${ODIN:-odin}
clang=${CLANG:-/d/app/mingw64/bin/clang}
tool_dir=$(dirname "$clang")
ld_path=$tool_dir/ld.exe
out=${OUT:-build/notepadz.exe}

release=0
for arg in "$@"; do
    case "$arg" in
        --release) release=1 ;;
        *) echo "unknown option: $arg" >&2; exit 2 ;;
    esac
done

mkdir -p "$(dirname "$out")"

if [[ ! -f build/cui_clang/libcui.a ]] || [[ -n "$(find third_party/cui -newer build/cui_clang/libcui.a -print -quit)" ]]; then
    build/build_cui_clang.sh
fi

"$clang" -c src/win_shim.S -o build/win_shim.o
"$tool_dir/windres" src/notepad.rc -O coff -o build/notepad_icon.o
"$clang" -O2 -std=gnu99 -I third_party/cui/include -I third_party/cui/src -c src/cui/cui_shim.c -o build/cui_shim.o

odin_args=(build src/gui -build-mode:obj -use-single-module -out:build/gui.obj)
if [[ $release == 1 ]]; then
    odin_args+=(-o:speed)
fi
odin_args+=(-subsystem:windows)
"$odin_bin" "${odin_args[@]}"

"$clang" -municode -mwindows \
    build/gui.obj build/cui_clang/libcui.a build/win_shim.o build/cui_shim.o build/notepad_icon.o \
    --ld-path="$ld_path" \
    -o "$out" \
    -luser32 -lgdi32 -lopengl32 -lshell32 -limm32 -ldwmapi -lcomdlg32 -lole32 -luuid -ladvapi32 -lpsapi -lbcrypt -lntdll

echo "built $out"
