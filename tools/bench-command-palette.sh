#!/usr/bin/env bash
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root"

odin build src/bench/quick_bench.odin -file -out:build/quick_bench.exe -o:speed
odin build src/bench/transform_bench.odin -file -out:build/transform_bench.exe -o:speed
odin build src/bench/palette_policy_bench.odin -file -out:build/palette_policy_bench.exe -o:speed

echo "== fuzzy 打分器（命令 / 文件）=="
./build/quick_bench.exe

echo "== 文件索引枚举（同步） =="
./build/quick_bench.exe --index-bench . 5
if [[ ! -d build/bench_tree ]]; then
    for d in $(seq -w 0 29); do
        mkdir -p "build/bench_tree/d$d"
        for f in $(seq -w 0 99); do
            : > "build/bench_tree/d$d/f$f.txt"
        done
    done
fi
./build/quick_bench.exe --index-bench build/bench_tree 3

echo "== 批量变换与 JSON 保真度 =="
./build/transform_bench.exe

echo "== 命令可用性呈现策略 =="
./build/palette_policy_bench.exe

if [[ -x build/notepadz.exe ]]; then
    echo "== 3 MiB 文件帧耗时与工作集 =="
    ./build/notepadz.exe --bench 200 testdata/large_3mb.rs
    ./build/notepadz.exe --bench-palette 200 testdata/large_3mb.rs
    ./build/notepadz.exe --root . --bench-palette-files 200 testdata/large_3mb.rs
else
    echo "跳过 GUI 帧基准：先运行 ./build.sh"
fi
