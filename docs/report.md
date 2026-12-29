# Edit → Odin / CUI 迁移报告

目标：把微软 Edit（Rust，`Z:/playground/edit`）的编辑核心迁到 Odin，并用 CUI 1.6（C99，`third_party/cui`）写 GUI。核心库不依赖界面；GUI 用 CUI 应用层和绘制原语。

## 目录

- `src/edit_core/`：Odin 核心库（缓冲区、光标/选区、Unicode 分段与宽度、折行测量、撤销/重做、搜索替换、文件读写、设置解析）。
- `src/highlight/`：语法高亮包（LSH 字节码运行时、`Highlighter`、检查点缓存、glob 文件关联和生成的 `definitions.odin`），不依赖 `edit_core`。
- `tools/lsh-gen/`：LSH 编译器（Odin 实现），读取 `third_party/lsh/definitions/` 生成 `src/highlight/definitions.odin`。
- `third_party/lsh/definitions/`：从 Edit 原版复制的 30 个语言定义和 `utility.lsh`。
- `src/driver/`：Odin 行式脚本驱动，与 Rust 参照驱动同协议。
- `ref_driver/`：Rust 参照驱动、LSH 基准工具（依赖原始 Edit crate）。
- `src/bench/`：轨迹回放与缓冲区原型基准。
- `src/cui/`：手写 CUI C ABI 绑定子集与编译期布局断言。
- `src/gui/`：CUI GUI（自绘编辑区 + 核心库模型）。
- `tools/unicode-gen/`：Unicode 表生成工具（Odin 实现，支持 `--lang=c|rust|odin`）。
- `docs/`：迁移报告。实测输出可重定向到 `build/` 下的临时文件。
- `testdata/`：UCD 原始数据、UAX #29 官方测试、轨迹二进制、基准文件、高亮语料 `highlighting-tests/` 及其期望输出 `highlighting-tests.expected`。

## 1. 参照系

Rust 原版测试：93 passed。

Odin 测试：92 passed（`src/edit_core` 78 + `src/quick` 5 + `src/highlight` 9）。移植与后续扩展项：

| 模块 | 数量 | 说明 |
|---|---:|---|
| buffer / 行索引 / 读写 / 查找 | 40 | 移植 `buffer/mod.rs` 的测试（撤销/重做、组合、折行、覆盖、替换、缩进、移动行、换行格式、autoIndent/trimAutoWhitespace、搜索无结果后编辑等），另含多块行索引与跨 gap/随机编辑一致性、非空 gap buffer 扩容、窗口化查找跨窗口/跨 gap、流式读写各编码与 `write_file_bytes` 字节一致性、跨 4 MiB 代理对边界、跨 1 MiB CRLF 保存边界、原子覆盖保存、失败读取不清空原文档、多批次 Replace All 撤销重做往返 |
| measurement | 17 | 折行、宽字符、Tab、分块、CRLF、视觉定位、折行 EOF lookahead |
| navigation | 3 | 词移动、跨块换行、选区 |
| utf8 | 2 | `Utf8Chars`、`utf8_decode_last` |
| unicode | 1 | `graphemes_may_join` |
| highlight | 9 | glob 匹配、文件关联、跨行状态、Markdown 内嵌语言、检查点缓存与失效、31 个语料 golden 对比，另含超长行跨 chunk 偏移对齐、分帧预算回放收敛与检查点抽稀压缩 |
| settings | 1 | settings.json 解析（默认值、注释、非法值） |
| transforms | 11 | 排序/去重/删空行、大小写与词首、缩进转换、尾随空白、JSON/JSONC 美化压缩（注释、转义与选区范围）、批量撤销与光标/选区落点 |
| quick | 5 | 两种 fuzzy 打分、边界/连续奖励、`.gitignore` 文件索引（嵌套规则、否定、目录规则）、最近打开加权 |
| UAX #29 | 1 | 官方 `GraphemeBreakTest-16.0.0.txt`，1093/1093 行通过 |

### 1.1 移植 LSH

按原版完整移植 LSH：

- 编译器：`tools/lsh-gen/` 移植 `crates/lsh/src/compiler/` 的 frontend、regex、IR、optimizer、backend（DFS 线性化、活跃性分析、线性扫描寄存器分配和重定位）与代码生成器，输出 `src/highlight/definitions.odin`。与 Rust 原版 `lsh compile` 的输出逐项对比一致：字节码 41829 字节、106 个 charset、670 个字符串、30 个语言入口、124 条文件关联、22 种高亮种类。
- 运行时与适配：`src/highlight/runtime.odin` 移植字节码解释器与状态快照/恢复，`highlighter.odin` 移植逐行读取与偏移换算，`cache.odin` 移植每 1024 行检查点和按行失效，`glob.odin` / `language.odin` 移植文件关联；`edit_core` 记录编辑、撤销重做和读取文件时的起始变化行，供 GUI 失效缓存。
- 验证：`testdata/highlighting-tests/` 的 31 个语料中，30 个有定义的语言与原版 `lsh render` 的逐行输出逐字节一致；`batch.bat` 与原版一致无对应定义。该结果固化为 golden 测试。

### 1.2 对齐 Edit v2.1.0

基准：从 `800c01c`（迁移起点）同步到 `c1c3a54`（v2.1.0 后 1 个 CI 提交）。本次同步的内容：

- `autoIndent` / `trimAutoWhitespace`：`Text_Buffer` 新增开关与自动缩进空白记录，写入换行时复制缩进，在自动缩进空白以外的位置编辑、退格取消缩进、剪切或移动行时裁掉该空白，裁剪并入同一撤销步；GUI 按设置默认开启。
- 折行 EOF 光标移动：lookahead 从 `offset` 重新迭代并记录 `offset_lookahead`，修复文本末尾重复测量最后一个字符簇以及视觉目标落在宽字符中间时漏算该簇。
- 搜索无结果后编辑：`no_matches` 仅在 `buffer_generation` 未变时生效，替换路径忽略 `no_matches` 状态，编辑后重新搜索。
- 高亮新增 fish、GNU Make、GNU asm 三种语言，`.desktop` 归入 properties，并修正 properties 的节头与 `key[下标]` 识别；共 30 种语言。
- settings.json：读取 `%APPDATA%\notepadz\settings.json`（JSONC，支持注释与尾逗号），支持 `editor.autoIndent`（`keep`/`none`，默认 `keep`）、`editor.trimAutoWhitespace`（默认 `true`）、`editor.scrollBeyondLastLine`（默认 `true`）；解析失败时使用默认值并在状态栏右侧提示。`scrollBeyondLastLine=false` 时视口底部不再留空。
- 不适用的上游改动：文档切换保留滚动位置（notepadz 单文档）、glob 文件关联（无 glob 引擎与设置项）、UTF-8 BOM 重开（读取路径已处理 `UTF-8 BOM`）、翻译、版本号与 CI。

## 2. 原型实验与选择

实测数据如下。

### 2.1 缓冲区

轨迹：`assets/editing-traces/rustcode.json.zst` 解压后转存二进制 `testdata/rustcode.bin`。40,173 个 patch，51,509 个操作，`end_content` 65,218 字节。所有实现都断言最终内容等于 `end_content`。

| 实现 | 耗时 | 内存 | 结论 |
|---|---:|---:|---|
| 虚拟内存预留 + gap buffer | 0.912–1.040 ms | commit 196,608 B；预留 4 GiB 虚拟地址 | 推荐 |
| 可增长数组（连续内存） | 1,647 ms | cap 133,324 B | 每次替换搬移尾部，慢 |
| piece table（treap） | 22–24 ms | 活跃节点+文本 765,179 B | 可接受但比 gap 慢一个数量级 |
| 完整 TextBuffer 回放（Odin） | 40.8–41.8 ms | 同上 gap buffer | 与 Rust 对照用 |

Rust `cargo bench -- buffer`：最新一次实测为 GapBuffer 1.7747 ms、TextBuffer 25.067 ms、write_file 51.277 µs（1.18 GiB/s）；前一次为 1.3582 ms、20.427 ms、43.043 µs（1.41 GiB/s）。Odin gap buffer 比 Rust 更快；Odin TextBuffer 约为 Rust 的 0.6 倍速度（主要差在每次光标移动/测量的实现细节）。

选择 gap buffer。代价是 4 GiB 虚拟地址预留，Windows 64 位正常；已用 `VirtualAlloc/VirtualFree` 管理，小缓冲上限 128 KiB，大缓冲提交块 64 KiB。

轨迹断言输出由 `trace_bench` 程序打印。

### 2.2 行与字符查找：标量 vs SIMD

对 65 KB 轨迹内容重复扫描：

- 换行扫描：标量 81.995 ms（2,276 MiB/s），SSE2 `#simd`/`core:simd/x86` 12.715 ms（14,675 MiB/s），6.45×。
- 逐行步进 200 遍：标量 14.276 ms，SSE2 3.058 ms，4.67×。
- 把 SSE2 版 `lines_fwd` 放回核心库后，TextBuffer 轨迹回放从 45.753 ms 降到 40.795 ms（约 11%）。

选择 SIMD 行查找（SSE2 基础指令，尾部用标量处理）。代价：只覆盖 x86_64；本次目标平台是 Windows x64。

### 2.3 Unicode 表

从 UCD 16.0.0 原始分组 XML（`testdata/ucd.nounihan.grouped.xml`）生成。工具是 `tools/unicode-gen`（Odin 实现），命令：

```
odin build tools/unicode-gen -out:build/unicode-gen.exe -o:speed
build/unicode-gen.exe --lang=odin --extended --line-breaks testdata/ucd.nounihan.grouped.xml > src/edit_core/tables.odin
```

表大小 17,688 字节（STAGE0 544×u16、STAGE1 2355×u16、STAGE2 4079×u16、STAGE3 1752×u16、grapheme/line-break join 规则）。实测：查询 5.88 ns/次，文本吞吐 251 MiB/s。官方 UAX #29 一致性：1093/1093 行通过。另用属性表上的完整 UAX #29 规则实现了 `grapheme_break_before`，避免生成表的近似规则在 GB9c/GB11 上漏判。

保留生成的查找表，不在运行时读取 UCD。代价：增加一个生成工具和约 17 KB 表；表布局与 Rust 原版逐项相同。

### 2.4 编辑区接法

同一个 3 MiB 文件 `testdata/large_3mb.rs`，隐藏窗口、软件渲染，200/300 帧进程 CPU 时间与工作集：

| 方案 | CPU ms/帧 | 工作集 | 功能覆盖 |
|---|---:|---:|---|
| `cui_code_editor`（C 基准） | 5.94 | 21.1 MB（固定 8 MB 缓冲） | 有撤销/重做；无折行；查找只支持字面量；无替换/正则；内置 9 种语言高亮；容量固定 |
| 自绘 canvas + Odin 核心模型 | 0.52 | 28.1 MB | 折行、撤销/重做、查找替换（大小写/全词/正则）、30 种语言行级高亮、UTF-8/UTF-16/UTF-32/GB18030 读写、原生文件对话框 |

选择自绘 canvas + 核心模型。代价：自己实现绘制、命中测试、输入处理和滚动；多约 7 MB 工作集。后续优化已移除 GUI 的整文件渲染镜像，见 2.5 节末段。

### 2.5 语法高亮

原型阶段对比过三种方案（27 个语料）：

| 方案 | 覆盖 | 每 80 行成本 |
|---|---:|---:|
| 移植 LSH（Rust 原版实测） | 26/27（`batch.bat` 无对应定义） | 0.087 ms |
| CUI 内置分词器 | 9/27（c、cpp、go、js、json、python、rust、shell、sql） | 全语料 0.039 ms；支持语言 0.070 ms |
| Odin 简化行级着色 | 27/27 | 0.047–0.051 ms |

最终按“移植原版 LSH 实现”改为完整移植：编译器 `tools/lsh-gen`、运行时与缓存都在 `src/highlight/`，语言定义放在 `third_party/lsh/definitions/`，共 30 种语言、22 种高亮种类。重新生成定义：

```
odin build tools/lsh-gen -out:build/lsh-gen.exe -o:speed
build/lsh-gen.exe third_party/lsh/definitions src/highlight/definitions.odin
```

GUI 只为可见逻辑行取高亮：使用跨帧复用的 `Highlighter` 配合 `Highlighter_Cache` 从最近检查点回放到目标行，编辑时按 `edit_core` 报告的变化行失效检查点，并在影响行早于高亮器当前行号时重置高亮器状态。

大文件后续优化（同机实测，`--release`）：

- gap buffer：大缓冲虚拟预留改为 64 GiB（按需提交物理页，预留本身不占 RAM）；`gap_buffer_try_reserve` 支持非空扩容，`replace`/`allocate_gap` 失败返回错误且不改文档，消除旧版 4 GiB 静默截断。保存改为写同目录临时文件后 `MoveFileExW` 原子替换。
- 分块行索引（`src/edit_core/line_index.odin`）：按行首边界把文档切成目标 512 KiB 的块，只存每块 `{start_off, end_off, start_line, line_count}`（不存逐行偏移数组）。单块内部小编辑只统计插入/删除片段的换行数并原地更新块头，不扫块内文本；跨块改动按块 SIMD 重建。`goto_line_start` 对相邻 ±16 行用局部扫描、远跳用索引定位；`cursor_move_to_offset_internal` 前方 ≤1024 字节直接测量。65 KB 轨迹回放（51,509 操作）在本机为 39.8 ms（HEAD 基线 37.9 ms）。
- 流式读写：打开用 4 MiB 块流式读入临时 `Text_Buffer`（非 UTF-8 处理跨块不完整编码单元与 UTF-16 高代理项），读入过程中不整份 flatten，成功后交换到文档；统计换行与 CRLF 复用行索引和 SSE2 扫描。≥32 MiB 文件在 GUI 由后台线程加载（状态栏显示进度，Esc 取消），窗口立即显示，主线程完成后再交换。
- 查找与全部替换：字面量搜索用 SSE2 首尾字节过滤 + `memcmp` 比较（`#no_bounds_check`），直接在 gap buffer 上以 1 MiB 窗口搜索（跨窗口、跨 gap 重叠处理），交互式查找不再整份复制文档；正则查找在同一缓冲代内缓存一份连续文本。全部替换分两阶段：先在未修改的文档上收集全部匹配及替换结果，再按 ≤32 KiB 或 ≤512 项分批预构造撤销记录并一次性替换文档、重建一次行索引。110 MB 文本替换 100 万个匹配实测约 0.61 s，单次撤销/重做约 0.11 s。
- 高亮预算与检查点上限：`cache_parse_line_budget` 每次调用限制回放行数，GUI 每帧共享 4096 行与 5 ms 回放预算（内部按 ≤256 行步进并检查耗时）；追赶到目标行之前的可见行先用默认色绘制并请求下一帧，已定位的可见行当帧正常着色。检查点按 `logical_pos_y` 排序、二分查找，超过 4096 个时抽稀保留一半。同时修复了超过 32 KiB 的单行跨 gap 时 `h.offset` 未对齐到换行导致后续行号与偏移错位的旧问题。
- 实测（4,400,540,047 字节、36,070,002 逻辑行的合成 `.log`，默认 Plain Text，`--bench`）：HEAD 基线总耗时约 15.1 s（60 帧），工作集 8513.8 MB、峰值 12433.0 MB，且文档被截断到 4 GiB；优化后总耗时约 4.2 s（含后台打开与 120 帧渲染），工作集 4250.7 MB、峰值 4254.4 MB，字节与行数完整，末尾标记查找约 0.53 s，Ctrl+End 跳转亚毫秒。512 MiB Rust 文件（启用高亮）直接跳到第 500 万行时按每帧 5 ms 预算分帧追赶，追赶完成后 40 个可见行 span 与从头顺序解析结果完全一致。`testdata/large_3mb.rs` `--bench 300` 在本机 HEAD 为 0.365 ms/帧、63.4 MB 工作集，优化后同量级（约 0.2–0.4 ms/帧计时粒度波动、约 56 MB 工作集）。初始渲染与 selftest 第 35 帧截图与基线逐像素一致。

### 2.6 C ABI 绑定与最小窗口

`src/cui/cui.odin` 手写绑定实际用到的子集（应用、输入、绘制、canvas、文件对话框、剪贴板、事件钩子、技能测量等）。C 侧与 Odin 侧各 74 行 `sizeof/offsetof` 全部相同。`src/cui/layout_asserts.odin` 中的 `#assert` 在编译期检查同样布局。

链接注意：C 侧用 `/d/app/mingw64/bin/clang`（MinGW，UCRT）编译 `build/cui_clang/libcui.a`，Odin 用 `-build-mode:obj` 只生成目标文件，最终由同一个 clang 以 `-municode -mwindows` 链接；`src/win_shim.S` 提供 Odin 目标文件需要的 `__chkstk` 和 `_fltused`。CUI 构建脚本在 `build/build_cui_clang.sh`。代价：C 结构体变形时要更新断言。

### 2.7 快速输入与命令面板

对照集在 `testdata/command-palette/`：60 条命令（编写对照集时实际注册 51 条 + 参考列表 9 条，后续新增“显示/隐藏菜单栏”未改对照集）、67 条命令查询、830 个按 `.gitignore` 枚举的仓库文件、34 条文件查询。基准脚本 `tools/bench-command-palette.sh`，语料说明见 `testdata/command-palette/README.md`。

**(a) fuzzy 打分器与最近打开**：命令侧每查询对 60 条候选排序，文件侧对 830 条路径排序。

| 场景 | 打分器 | 关键词/别名或最近打开 | top-1 | top-3 | 每查询耗时 |
|---|---|---:|---:|---:|---:|
| 命令 | 贪心 | 无 | 68.7% | 68.7% | 0.012 ms |
| 命令 | 贪心 | 有 | 97.0% | 100.0% | 0.035 ms |
| 命令 | 动态规划 | 无 | 68.7% | 68.7% | 0.053 ms |
| 命令 | 动态规划 | 有 | 97.0% | 100.0% | 0.083 ms |
| 文件 | 贪心 | 无 | 85.3% | 85.3% | 0.82 ms |
| 文件 | 贪心 | 有 | 97.1% | 100.0% | 0.82 ms |
| 文件 | 动态规划 | 无 | 97.1% | 97.1% | 2.42 ms |
| 文件 | 动态规划 | 有 | 100.0% | 100.0% | 2.42 ms |

结论：命令与文件都选贪心打分。命令侧贪心与动态规划命中率相同、耗时约 0.4 倍；文件侧动态规划冷启动更好，但慢约 3 倍。加“最近打开”加权后贪心文件 top-1 从 85.3% 提到 97.1%、top-3 100%，因此采用贪心 + 最近打开加权。关键词别名影响明显：命令查询中英文查询 top-1 从 0% 提到 90%，中文查询同时补中文同义词后 top-1 从 97.9% 提到 100%。按用户决定，命令面板现在同时显示中文标题与英文标题（例如“新建文件  New File”），两者都参与匹配；命令按模式记住上次查询，再次打开时预填，第一次输入会替换旧查询。

**(b) 批量变换与 JSON 方案**：文本语料 100,000 行 / 3,393,400 字节，JSON 语料 100,000 行 / 3,188,839 字节。`峰值` 为 Odin 分配器跟踪的临时与撤销分配，`提交` 为 gap buffer 已提交虚拟内存。

| 操作 | 耗时 | 峰值内存 | 提交内存 | 结果 |
|---|---:|---:|---:|---|
| 升序排序 | 18.00 ms | 16.10 MB | 6.50 MB | 100,001 行 |
| 降序排序 | 16.64 ms | 15.05 MB | 6.50 MB | 100,001 行 |
| 删除重复行 | 8.06 ms | 13.31 MB | 6.50 MB | 84,831 B / 2,497 行 |
| 删除空行 | 11.51 ms | 16.58 MB | 6.50 MB | 99,801 行 |
| 转大写 | 59.65 ms | 12.95 MB | 6.50 MB | 100,001 行 |
| 转小写 | 83.15 ms | 12.95 MB | 6.50 MB | 100,001 行 |
| 词首大写 | 74.19 ms | 12.95 MB | 6.50 MB | 100,001 行 |
| 缩进转制表符 | 10.29 ms | 14.66 MB | 6.50 MB | 3,094,000 B |
| 缩进转空格 | 10.93 ms | 17.04 MB | 6.50 MB | 3,393,400 B（制表符语料 3,094,000 B） |
| 去尾随空白 | 9.01 ms | 14.76 MB | 6.50 MB | 3,193,800 B |
| JSON 美化 | 55.57 ms | 71.53 MB | 13.56 MB | 7,088,761 B / 499,993 行 |
| JSON 压缩 | 44.61 ms | 62.37 MB | 6.12 MB | 3,088,839 B / 1 行 |

所有操作一次批量替换、单条撤销记录即可恢复，3 MiB 规模全部低于 100 ms；JSON 美化的 token 与输出临时占用最高（峰值约 71.5 MB）。实现上排序改为 `slice.sort_by`（O(n log n)），去重使用哈希表（O(n)）。

JSON 保真度对比（仓库内两份真实文件）：

| 文件 | 原始 | 完整解析回写 | 只重排空白 |
|---|---|---|---|
| `src/data/themes/light_modern.json` | 3,697 B，严格 JSON，无注释 | 语义相等；非空白字节不等（键顺序/格式变化） | 语义相等；非空白字节完全一致 |
| `testdata/highlighting-tests/json.json` | 851 B，JSONC，17 处注释、`\u` 转义、指数数字 | 语义相等；非空白字节不等；注释 17→0 | 语义相等；非空白字节完全一致；注释 17→17 |

结论：选“只重排空白”方案。完整解析再回写会丢注释、改键顺序和数字/转义写法；只重排空白保留所有非空白 token，JSONC 注释原样保留，括号或字符串不配对时拒绝修改。完整语法校验未做（见已知限制）。

**(c) 面板帧耗时、工作集与文件枚举**：要求 3 MiB `testdata/large_3mb.rs`，隐藏窗口、软件渲染、600 帧，两次运行范围。

| 方案 | 每帧工作耗时 | 输入窗口每帧 | 最大单帧工作耗时 | 工作集 |
|---|---:|---:|---:|---:|
| 基线（无面板） | 0.364–0.369 ms | 0.34–0.44 ms | 1.40–1.56 ms | 56.40–56.42 MB |
| 命令面板打开并输入 | 0.369 ms | 0.40–0.42 ms | 1.80–1.91 ms | 56.87–56.93 MB |
| 转到文件打开并输入（830 文件，后台索引） | 0.400–0.407 ms | 2.02–2.08 ms | 5.91–6.27 ms | 57.32–57.35 MB |

文件索引同步构建：仓库 830 个文件 14.76 ms，合成 3,000 个文件 33.69 ms；GUI 后台线程中仓库索引为 22.1–22.4 ms，主线程输入帧最大值仍为约 6.3 ms。结论：选后台线程索引并缓存结果。命令面板开销接近噪声（工作集 +0.5 MB）；转到文件每次输入重排 830 项约 2 ms，最坏约 6.3 ms，仍在 16.7 ms 帧预算内；同步索引在 3,000 文件时会超过一帧，故不选。

**(d) 不可用命令的呈现策略**：用命令语料在 4 种上下文（无文件可编辑、有文件可编辑、有选区、只读且有选区）下模拟 67 条查询，比较“隐藏”“置灰且键盘跳过”“置灰可选但回车无效”。

| 策略 | 到可用目标平均下移次数 | 首项回车成功 | 不可用命令用户可见 | 首项回车落空 | 平均可选死项 |
|---|---:|---:|---:|---:|---:|
| 隐藏 | 0.03 | 97.3% | 0% | 0% | 0.0 |
| 置灰且键盘跳过 | 0.03 | 97.3% | 100% | 0% | 0.0 |
| 置灰可选但回车无效 | 0.04 | 96.4% | 100% | 21.1% | 1.0 |

结论：置灰可选最差，只读场景首项回车落空率 47.8%，没有收益；“隐藏”和“置灰且跳过”击键次数与首项成功相同，后者能让用户看到命令存在但当前不可用。该实验只测代理指标，真实操作效率需要用户测试。按用户决定，命令面板隐藏当前不可用的命令；菜单仍保留条目并置灰显示。

## 3. GUI 验收

构建命令：

```
./build.sh
```

脚本会先通过 `build/build_cui_clang.sh` 构建缺失的 `build/cui_clang/libcui.a`，再用 `odin build -build-mode:obj` 生成目标文件并由 clang 链接为 `build/notepadz.exe`（`-subsystem:windows`，运行时不显示控制台窗口）；传入 `--release` 时才添加 `-o:speed`。

图标由 `src/notepad.ico` 提供，`src/notepad.rc` 以资源 ID 1 引用它，`build.sh` 用 `windres` 编译成 `build/notepad_icon.o` 一起链接进 exe；CUI 在创建窗口时加载该资源作为窗口与任务栏图标。

标题栏为自绘（`src/gui/titlebar.odin` 与 `src/gui/render.odin`）：去掉系统标题栏，保留原生拖动、双击最大化/还原、边缘缩放和 DWM 圆角阴影；绘制标题文字与最小化/最大化/关闭按钮，按钮悬停有高亮（关闭按钮为红色），标题栏区域通过 `WM_NCHITTEST` 返回 `HTCAPTION` 交给系统处理拖动。最大化时按工作区和边框尺寸修正客户区，不遮挡任务栏。自绘标题栏窗口拦截 `WM_NCPAINT`、`WM_NCACTIVATE` 以及未文档化的 `WM_NCUAHDRAWCAPTION`/`WM_NCUAHDRAWFRAME`，避免打开原生文件对话框使窗口进入禁用状态时，系统把默认标题栏画回客户区。

输入法定位（`src/gui/ime.odin`）：自绘编辑区与查找/替换框每帧按光标位置调用 IMM32（组合窗口 `CFS_POINT`、候选窗 `CFS_CANDIDATEPOS` 与 `CFS_EXCLUDE`，并设置隐藏系统插入符），在 `WM_IME_STARTCOMPOSITION` 时重新应用，使中文输入法的候选窗跟随光标而不是停在客户区左上角。

截图：`CUI_SCREENSHOT=build/gui_screenshot.png CUI_SCREENSHOT_FRAMES=15 ./build/notepadz.exe testdata/fixtures/sample.rs`，得到 `build/gui_screenshot.png`（1375×900，138 KB）。

自测（隐藏窗口、软件渲染，通过 CUI 输入 API 注入按键/文本）：打开文件 → Ctrl+Home → 输入 `XYZ` → Ctrl+Z 撤销 → Ctrl+Y 重做 → Ctrl+H 打开替换栏 → 输入 `alpha` → Tab 切到替换框 → 输入 `OMEGA` → Ctrl+Enter 全部替换 → Ctrl+S 保存。

输入 `alpha\nbeta\n` 后的实际字节为 `58595a4f4d4547410a626574610a`（`XYZOMEGA\nbeta\n`）；CRLF 输入得到 `58595a4f4d4547410d0a626574610d0a`（换行保持 CRLF）。状态栏分别显示 `Ln 1, Col 9 | UTF-8 | LF | wrap on | saved` 和 `... CRLF ...`。

GUI 快捷键：Ctrl+O 打开、Ctrl+S 保存、Ctrl+Shift+S 另存为、Ctrl+Z 撤销、Ctrl+Y/Ctrl+Shift+Z 重做、Ctrl+F 查找、Ctrl+H 替换、Ctrl+A 全选、Ctrl+C/X/V 剪贴板、Ctrl+W 折行开关、Ctrl+T 覆盖模式、Ctrl+Q 退出；方向/Home/End/PageUp/PageDown、Shift 扩展选区、Tab/Shift+Tab 缩进；查找栏支持 Aa/W/.* 切换。编辑区双击选中一个词，双击后按住拖动按词扩展选区（连击判定用 CUI 的 `click_count`，0.4 秒且位移小于 5 px 内算连击；词边界由核心 `word_select` 决定）。

快速输入与命令注册表验收（隐藏窗口、CUI 输入注入）：

- 命令注册表 `src/gui/commands.odin` 共 52 条命令；菜单项、快捷键与命令面板均从同一张表读取（id、标题、关键词、快捷键、可用条件、执行函数）。菜单中不可用命令置灰，快捷键执行前检查可用条件。菜单栏默认隐藏，可通过命令面板或视图菜单的“显示/隐藏菜单栏”切换；隐藏时编辑区、查找栏、快速输入和输入法定位上移 30 px。
- 快速输入自测：先 `printf 'b\na\nb\n' > build/quick_test.txt`，再运行 `./build/notepadz.exe --selftest-quick build/quick_test.txt`。依次经命令面板执行升序、删除重复行、转大写，再经转到行跳到第 2 行，切换只读后输入 `X`（应被忽略）再切回可写，保存；随后 Ctrl+Home 回到首行，再按 Ctrl+G 并直接回车，验证记住上次查询“2”可重新跳到第 2 行；再经命令面板搜索“菜单栏”切换两次。实际输出 `cursor=0,1 read_only=false menu_visible=false`，文件字节 `410a420a`（`A\nB\n`），`dirty=false`。
- 转到文件自测：在 `build/qt_dir/` 放置 `alpha.txt`（`alpha\n`）与 `beta.txt`（`beta\nmore\n`），运行 `./build/notepadz.exe --selftest-quick-file build/qt_dir/alpha.txt`，Ctrl+P 输入 `beta` 回车后打开 `build/qt_dir/beta.txt`，缓冲区为 `beta\nmore\n`。文件索引遵守根 `.gitignore`、嵌套 `.gitignore`、否定规则与目录规则（`odin test src/quick`）。
- IME 候选窗跟随快速输入光标（`ime_caret_rect` 优先返回快速输入框位置）。

GUI 快捷键补充：Ctrl+P 转到文件、Ctrl+Shift+P 命令面板、Ctrl+G 转到行、Ctrl+R 等价于 Ctrl+H 替换、Alt+Up/Down 移动行、Shift+Alt+F 格式化文件、Tab/Shift+Tab 仍为缩进/反缩进（现已由命令注册表统一分派）。

## 4. 当前默认的产品选择（待确认）

本次为了完成可运行交付先用了以下默认值；如需调整请告诉我：

- 保留功能：折行、覆盖模式、搜索替换、多语言高亮、原生文件对话框、撤销/重做。
- 界面风格：CUI 深色主题、蓝色强调色、单窗口自绘编辑区。
- 快捷键：Windows 常见方案（上列）。
- 设置持久化：已实现，读取 `%APPDATA%\notepadz\settings.json`（JSONC），启动时生效；支持 `editor.autoIndent`、`editor.trimAutoWhitespace`、`editor.scrollBeyondLastLine`。
- 界面语言：中文菜单与状态栏，命令面板同时显示中英文命令标题。
- 终端 TUI：未移植（按“GUI 用不到的不移植”）。
- 目标平台：Windows 11 x64（CUI Win32 后端，自动优先 OpenGL、失败回退软件渲染）。

### 4.1 快速输入与命令的产品选择（已确认）

已按用户决定执行：

1. 命令面板同时显示中文与英文标题（中文标题、英文标题、关键词都参与匹配），无拼音别名。
2. 面板隐藏当前不可用的命令；菜单保留条目并置灰。
3. 执行命令后关闭面板。
4. 按模式（命令面板、转到文件、转到行）记住上次查询；再次打开时预填旧查询，第一次输入或退格时替换/修改。
5. 转到文件用 Ctrl+P，命令面板用 Ctrl+Shift+P，转到行用 Ctrl+G。
6. 不做命令分组；命令图标为 `>`，文件图标为扩展名前两个字母。
7. 只读切换不随文件保留，打开或新建文件时重置为可写。
8. JSONC 保留注释（见 2.7(b)）。
9. 有选区时只作用于选区：行操作按选区覆盖的完整行处理，大小写/JSON 变换按精确选区字节；无选区时作用于全文。`格式化文件` 始终作用于全文，`格式化所选内容` 要求有选区。
10. “转换为词首字母大写”只处理英文 ASCII 字母；非英文字符原样保留并作为词边界；英文单词在非字母数字、下划线及“小写后接大写”的驼峰处断词。
11. 菜单栏默认不显示；可在命令面板搜索“显示/隐藏菜单栏”，或显示后从视图菜单的“切换菜单栏”重新隐藏。

## 5. 已知限制

- 搜索正则使用 Odin 标准库 `core:text/regex`（Thompson NFA 虚拟机）：支持字符类、`\d`/`\w`/`\s`、分组与 `(?:...)`、`|`、`* + ? {m,n}` 及惰性量词、`^`/`$` 多行与 `\b`，最多 9 个捕获组；不支持环视与反向引用，`\b`/`\w` 按 ASCII 判定，`.` 不匹配换行；多行 `^`/`$` 与全词边界由核心层预处理和后校验实现。
- 高亮已移植原版 LSH；CUI 文本绘制不支持粗体、斜体、下划线、删除线属性，`markup.bold`/`markup.italic` 等无独立颜色，`markup.link`/`markup.strikethrough` 仅按颜色显示。
- 与原版一致，超过 32768 字节的单行不参与高亮；`settings.json` 的 `files.associations` 尚未支持。
- GUI 绘制对宽字符/组合字符的列宽按码点近似；折行和光标定位由核心的 grapheme 测量负责。
- Odin TextBuffer 回放比 Rust bench 慢约 1.6 倍；gap buffer 本身比 Rust 快。
- 快速输入未实现拆分编辑器、在文件中查找/替换等命令；当前注册表只包含可执行命令，命令标题为中文，`keywords` 提供英文/中文同义词，但没有拼音索引。
- JSON 美化/压缩使用词法扫描与括号/字符串配对校验，不拒绝全部非法 JSON 语法（例如缺冒号或多余 token 可能被重排）；JSONC 注释会原样保留，压缩时行注释保留换行。
- “转换为词首字母大写”只转换英文 ASCII 字母，其他文字原样保留。
- 转到文件首次打开使用后台线程枚举项目目录；根目录优先用“打开目录”选定的项目，否则用当前文件所在目录，未打开文件时用进程工作目录；跳过符号链接，嵌套 `.gitignore` 支持常见的 `*`、`**`、`?`、`[]`、`!` 与目录规则。
- 只读切换仅作用于当前窗口状态，不随文件保存或恢复；快速输入的不可用命令目前不显示在列表中。

## 6. 复现命令

```
cd Z:/projects/notepadz
odin test src/edit_core
odin test src/quick
odin test src/highlight
odin build tools/lsh-gen -out:build/lsh-gen.exe -o:speed
build/lsh-gen.exe third_party/lsh/definitions src/highlight/definitions.odin
odin build src/driver -out:build/odin_driver.exe -o:speed
odin build src/bench -out:build/trace_bench.exe -o:speed && ./build/trace_bench.exe
./build.sh
./build/notepadz.exe --bench 300 testdata/large_3mb.rs
./build/notepadz.exe --bench-palette 300 testdata/large_3mb.rs
./build/notepadz.exe --root . --bench-palette-files 300 testdata/large_3mb.rs
./build/notepadz.exe --selftest <file>
./build/notepadz.exe --selftest-quick <file>
./build/notepadz.exe --selftest-quick-file <file>
./tools/bench-command-palette.sh
odin test src/quick
```
