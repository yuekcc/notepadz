# Edit → Odin / CUI 迁移报告

目标：把微软 Edit（Rust，`Z:/playground/edit`）的编辑核心迁到 Odin，并用 CUI 1.5（C99，`Z:/playground/CUI-1.5.0`）写 GUI。核心库不依赖界面；GUI 用 CUI 应用层和绘制原语。

## 目录

- `src/edit_core/`：Odin 核心库（缓冲区、光标/选区、Unicode 分段与宽度、折行测量、撤销/重做、搜索替换、文件读写、行级高亮）。
- `src/driver/`：Odin 行式脚本驱动，与 Rust 参照驱动同协议。
- `ref_driver/`：Rust 参照驱动、LSH 基准工具（依赖原始 Edit crate）。
- `src/bench/`：轨迹回放与缓冲区原型基准。
- `src/proto_lookup/`、`src/proto_unicode/`、`src/proto_highlight/`：原型实验。
- `src/cui/`：手写 CUI C ABI 绑定子集与编译期布局断言。
- `src/gui/`：CUI GUI（自绘编辑区 + 核心库模型）。
- `src/proto_abi/`、`src/proto_window/`：ABI 布局导出、最小窗口。
- `tools/unicode-gen/`：原 unicode-gen 增加 `--lang=odin` 输出。
- `scripts/`：差分测试与验证脚本。
- `reports/`：全部实测输出与截图。
- `testdata/`：UCD 原始数据、UAX #29 官方测试、轨迹二进制、基准文件。

## 1. 参照系与差分

Rust 原版测试：`reports/rust_tests.txt`，93 passed。

Odin 核心测试：`reports/odin_tests.txt`，52 passed。移植项：

| 模块 | 数量 | 说明 |
|---|---:|---|
| buffer | 29 | 逐项移植 `buffer/mod.rs` 的 29 个测试（撤销/重做、组合、折行、覆盖、替换、缩进、移动行、换行格式等） |
| measurement | 16 | 折行、宽字符、Tab、分块、CRLF、视觉定位 |
| navigation | 3 | 词移动、跨块换行、选区 |
| utf8 | 2 | `Utf8Chars`、`utf8_decode_last` |
| unicode | 1 | `graphemes_may_join` |
| UAX #29 | 1 | 官方 `GraphemeBreakTest-16.0.0.txt`，1093/1093 行通过 |

差分测试：`./scripts/run_diff.sh`，结果见 `reports/diff_report.txt`。4 组脚本（basic/search/unicode/fileio）状态输出逐字节一致；fileio 的 11 个输出文件逐字节一致（含 UTF-8 BOM、UTF-16LE/BE、UTF-32LE/BE、GB18030、CRLF、换行归一化、撤销/重做）。

## 2. 原型实验与选择

数据文件均在 `reports/`。

### 2.1 缓冲区

轨迹：`assets/editing-traces/rustcode.json.zst` 解压后转存二进制 `testdata/rustcode.bin`。40,173 个 patch，51,509 个操作，`end_content` 65,218 字节。所有实现都断言最终内容等于 `end_content`。

| 实现 | 耗时 | 内存 | 结论 |
|---|---:|---:|---|
| 虚拟内存预留 + gap buffer | 0.912–1.040 ms | commit 196,608 B；预留 4 GiB 虚拟地址 | 推荐 |
| 可增长数组（连续内存） | 1,647 ms | cap 133,324 B | 每次替换搬移尾部，慢 |
| piece table（treap） | 22–24 ms | 活跃节点+文本 765,179 B | 可接受但比 gap 慢一个数量级 |
| 完整 TextBuffer 回放（Odin） | 40.8–41.8 ms | 同上 gap buffer | 与 Rust 对照用 |

Rust `cargo bench -- buffer`：最新一次 `reports/cargo_bench_buffer.txt` 为 GapBuffer 1.7747 ms、TextBuffer 25.067 ms、write_file 51.277 µs（1.18 GiB/s）；前一次为 1.3582 ms、20.427 ms、43.043 µs（1.41 GiB/s）。Odin gap buffer 比 Rust 更快；Odin TextBuffer 约为 Rust 的 0.6 倍速度（主要差在每次光标移动/测量的实现细节）。

选择 gap buffer。代价是 4 GiB 虚拟地址预留，Windows 64 位正常；已用 `VirtualAlloc/VirtualFree` 管理，小缓冲上限 128 KiB，大缓冲提交块 64 KiB。

轨迹断言输出：`reports/trace_bench.txt`。

### 2.2 行与字符查找：标量 vs SIMD

`reports/proto_lookup.txt`，对 65 KB 轨迹内容重复扫描：

- 换行扫描：标量 81.995 ms（2,276 MiB/s），SSE2 `#simd`/`core:simd/x86` 12.715 ms（14,675 MiB/s），6.45×。
- 逐行步进 200 遍：标量 14.276 ms，SSE2 3.058 ms，4.67×。
- 把 SSE2 版 `lines_fwd` 放回核心库后，TextBuffer 轨迹回放从 45.753 ms 降到 40.795 ms（约 11%）。

选择 SIMD 行查找（SSE2 基础指令，尾部用标量处理）。代价：只覆盖 x86_64；本次目标平台是 Windows x64。

### 2.3 Unicode 表

从 UCD 16.0.0 原始分组 XML（`testdata/ucd.nounihan.grouped.xml`）生成。工具是 `tools/unicode-gen`（原工具增加 `--lang=odin`），命令：

```
unicode-gen --lang=odin --extended --line-breaks testdata/ucd.nounihan.grouped.xml > src/edit_core/tables.odin
```

表大小 17,688 字节（STAGE0 544×u16、STAGE1 2355×u16、STAGE2 4079×u16、STAGE3 1752×u16、grapheme/line-break join 规则）。`reports/proto_unicode.txt`：查询 5.88 ns/次，文本吞吐 251 MiB/s。官方 UAX #29 一致性：1093/1093 行通过。另用属性表上的完整 UAX #29 规则实现了 `grapheme_break_before`，避免生成表的近似规则在 GB9c/GB11 上漏判。

保留生成的查找表，不在运行时读取 UCD。代价：增加一个生成工具和约 17 KB 表；表布局与 Rust 原版逐项相同。

### 2.4 编辑区接法

同一个 3 MiB 文件 `testdata/large_3mb.rs`，隐藏窗口、软件渲染，200/300 帧进程 CPU 时间与工作集：

| 方案 | CPU ms/帧 | 工作集 | 功能覆盖 |
|---|---:|---:|---|
| `cui_code_editor`（C 基准） | 5.94 | 21.1 MB（固定 8 MB 缓冲） | 有撤销/重做；无折行；查找只支持字面量；无替换/正则；内置 9 种语言高亮；容量固定 |
| 自绘 canvas + Odin 核心模型 | 0.52 | 28.1 MB | 折行、撤销/重做、查找替换（大小写/全词/正则）、27 种语言行级高亮、UTF-8/UTF-16/UTF-32/GB18030 读写、原生文件对话框 |

选择自绘 canvas + 核心模型。代价：自己实现绘制、命中测试、输入处理和滚动；多约 7 MB 工作集（核心保存完整文档并带渲染缓存）。数据见 `reports/gui_bench.txt`、`reports/cui_code_editor_bench.txt`。

### 2.5 语法高亮

27 个语料，`reports/lsh_bench.txt`、`reports/cui_hl_bench.txt`、`reports/odin_hl_bench.txt`：

| 方案 | 覆盖 | 每 80 行成本 |
|---|---:|---:|
| 移植 LSH（Rust 原版实测） | 26/27（`batch.bat` 无对应定义） | 0.087 ms |
| CUI 内置分词器 | 9/27（c、cpp、go、js、json、python、rust、shell、sql） | 全语料 0.039 ms；支持语言 0.070 ms |
| Odin 简化行级着色 | 27/27 | 0.047–0.051 ms |

选择简化行级着色，放在核心库 `src/edit_core/highlight.odin`，GUI 只画可见行。代价：无法做到 LSH 的完整状态机和高精度多行结构；块注释只跟踪同一行内和简单跨行，语言关键字表是精简版。

### 2.6 C ABI 绑定与最小窗口

`src/cui/cui.odin` 手写绑定实际用到的子集（应用、输入、绘制、canvas、文件对话框、剪贴板、事件钩子、技能测量等）。C 侧输出见 `reports/c_abi_layout2.txt`，Odin 输出见 `reports/odin_abi_layout.txt`，74 行 `sizeof/offsetof` 全部相同（`reports/abi_match.txt`）。`src/cui/layout_asserts.odin` 中的 `#assert` 在编译期检查同样布局。

最小窗口：`src/proto_window/main.odin` 创建 640×360 的 CUI 窗口，canvas 绘制文字/色块，运行 20 帧后退出并保存截图 `reports/min_window.png`（91 KB）。

链接注意：Odin 在 Windows 上用 MSVC 链接器，CUI 静态库需要用 MSVC（本次用 BuildTools cl，`/MT`）编译；MinGW GCC/Clang 产出的静态库与 Odin 链接时出现 COMDAT/section size 不兼容。构建批处理在 `build/build_cui_msvc.bat`。代价：CUI 需按 MSVC/静态 CRT 重编译，C 结构体变形时要更新断言。

## 3. GUI 验收

构建命令：

```
./build.sh
```

脚本会先通过 `build/build_cui_msvc.bat` 构建缺失的 `build/cui_msvc/cui.lib`，再用 `odin build src/gui` 生成 `build/edit-gui.exe`（`-subsystem:windows`，运行时不显示控制台窗口）。

标题栏为自绘（`src/gui/titlebar.odin` 与 `src/gui/render.odin`）：去掉系统标题栏，保留原生拖动、双击最大化/还原、边缘缩放和 DWM 圆角阴影；绘制标题文字与最小化/最大化/关闭按钮，按钮悬停有高亮（关闭按钮为红色），标题栏区域通过 `WM_NCHITTEST` 返回 `HTCAPTION` 交给系统处理拖动。最大化时按工作区和边框尺寸修正客户区，不遮挡任务栏。

截图：`CUI_SCREENSHOT=reports/gui_screenshot.png CUI_SCREENSHOT_FRAMES=15 ./build/edit-gui.exe testdata/fixtures/sample.rs`，得到 `reports/gui_screenshot.png`（1375×900，138 KB）。

自测（隐藏窗口、软件渲染，通过 CUI 输入 API 注入按键/文本）：打开文件 → Ctrl+Home → 输入 `XYZ` → Ctrl+Z 撤销 → Ctrl+Y 重做 → Ctrl+H 打开替换栏 → 输入 `alpha` → Tab 切到替换框 → 输入 `OMEGA` → Ctrl+Enter 全部替换 → Ctrl+S 保存。

输入 `alpha\nbeta\n` 后的实际字节为 `58595a4f4d4547410a626574610a`（`XYZOMEGA\nbeta\n`）；CRLF 输入得到 `58595a4f4d4547410d0a626574610d0a`（换行保持 CRLF）。状态栏分别显示 `Ln 1, Col 9 | UTF-8 | LF | wrap on | saved` 和 `... CRLF ...`。见 `reports/gui_selftest.txt`、`reports/gui_selftest_crlf.txt`。

GUI 快捷键：Ctrl+O 打开、Ctrl+S 保存、Ctrl+Shift+S 另存为、Ctrl+Z 撤销、Ctrl+Y/Ctrl+Shift+Z 重做、Ctrl+F 查找、Ctrl+H 替换、Ctrl+A 全选、Ctrl+C/X/V 剪贴板、Ctrl+W 折行开关、Ctrl+T 覆盖模式、Ctrl+Q 退出；方向/Home/End/PageUp/PageDown、Shift 扩展选区、Tab/Shift+Tab 缩进；查找栏支持 Aa/W/.* 切换。

## 4. 当前默认的产品选择（待确认）

本次为了完成可运行交付先用了以下默认值；如需调整请告诉我：

- 保留功能：折行、覆盖模式、搜索替换、多语言高亮、原生文件对话框、撤销/重做。
- 界面风格：CUI 深色主题、蓝色强调色、单窗口自绘编辑区。
- 快捷键：Windows 常见方案（上列）。
- 设置持久化：未实现（每次启动默认值）。
- 界面语言：仅英文界面字符串。
- 终端 TUI：未移植（按“GUI 用不到的不移植”）。
- 目标平台：Windows 11 x64（CUI Win32 后端，自动优先 OpenGL、失败回退软件渲染）。

## 5. 已知限制

- 搜索正则引擎是自实现子集（字面量、`.`、字符类、分组、`^`/`$` 多行、`|`、`* + ? {m,n}`、`\b`/`\d`/`\w`/`\s`、ASCII 大小写不敏感），不覆盖 ICU 全部语法。
- 高亮为简化行级实现，精确度低于 LSH。
- GUI 绘制对宽字符/组合字符的列宽按码点近似；折行和光标定位由核心的 grapheme 测量负责。
- Odin TextBuffer 回放比 Rust bench 慢约 1.6 倍；gap buffer 本身比 Rust 快。
- `src/proto_window` 的 249 ms/帧包含启动阶段；正式帧数据以 `--bench` 300 帧结果为准。

## 6. 复现命令

```
cd Z:/projects/edit-cui
odin test src/edit_core
odin build src/driver -out:build/odin_driver.exe -o:speed
odin build src/bench -out:build/trace_bench.exe -o:speed && ./build/trace_bench.exe
./scripts/run_diff.sh
odin build src/proto_abi -out:build/proto_abi.exe -extra-linker-flags:"user32.lib gdi32.lib opengl32.lib shell32.lib imm32.lib dwmapi.lib comdlg32.lib ole32.lib advapi32.lib psapi.lib"
./build/proto_abi.exe > reports/odin_abi_layout.txt
./build.sh
./build/edit-gui.exe --bench 300 testdata/large_3mb.rs
./build/edit-gui.exe --selftest <file>
```
