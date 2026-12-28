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

Odin 测试：65 passed（`src/edit_core` 58 + `src/highlight` 7）。移植项：

| 模块 | 数量 | 说明 |
|---|---:|---|
| buffer | 33 | 逐项移植 `buffer/mod.rs` 的测试（撤销/重做、组合、折行、覆盖、替换、缩进、移动行、换行格式、autoIndent/trimAutoWhitespace、搜索无结果后编辑等） |
| measurement | 17 | 折行、宽字符、Tab、分块、CRLF、视觉定位、折行 EOF lookahead |
| navigation | 3 | 词移动、跨块换行、选区 |
| utf8 | 2 | `Utf8Chars`、`utf8_decode_last` |
| unicode | 1 | `graphemes_may_join` |
| highlight | 7 | glob 匹配、文件关联、跨行状态、Markdown 内嵌语言、检查点缓存与失效、31 个语料 golden 对比 |
| settings | 1 | settings.json 解析（默认值、注释、非法值） |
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

选择自绘 canvas + 核心模型。代价：自己实现绘制、命中测试、输入处理和滚动；多约 7 MB 工作集（核心保存完整文档并带渲染缓存）。数据见上述基准运行输出。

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

GUI 只为可见逻辑行取高亮：每帧用新的 `Highlighter` 配合 `Highlighter_Cache` 从最近检查点回放到目标行，编辑时按 `edit_core` 报告的变化行失效检查点。代价：代码量增加约 5000 行 Odin；在 `testdata/large_3mb.rs` 的 `--bench` 中整帧 CPU 仍在毫秒级（进程计时分辨率有限，多次测量在 0.3–1.3 ms/帧之间波动），工作集约 47 MB。

### 2.6 C ABI 绑定与最小窗口

`src/cui/cui.odin` 手写绑定实际用到的子集（应用、输入、绘制、canvas、文件对话框、剪贴板、事件钩子、技能测量等）。C 侧与 Odin 侧各 74 行 `sizeof/offsetof` 全部相同。`src/cui/layout_asserts.odin` 中的 `#assert` 在编译期检查同样布局。

链接注意：C 侧用 `/d/app/mingw64/bin/clang`（MinGW，UCRT）编译 `build/cui_clang/libcui.a`，Odin 用 `-build-mode:obj` 只生成目标文件，最终由同一个 clang 以 `-municode -mwindows` 链接；`src/win_shim.S` 提供 Odin 目标文件需要的 `__chkstk` 和 `_fltused`。CUI 构建脚本在 `build/build_cui_clang.sh`。代价：C 结构体变形时要更新断言。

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

## 4. 当前默认的产品选择（待确认）

本次为了完成可运行交付先用了以下默认值；如需调整请告诉我：

- 保留功能：折行、覆盖模式、搜索替换、多语言高亮、原生文件对话框、撤销/重做。
- 界面风格：CUI 深色主题、蓝色强调色、单窗口自绘编辑区。
- 快捷键：Windows 常见方案（上列）。
- 设置持久化：已实现，读取 `%APPDATA%\notepadz\settings.json`（JSONC），启动时生效；支持 `editor.autoIndent`、`editor.trimAutoWhitespace`、`editor.scrollBeyondLastLine`。
- 界面语言：仅英文界面字符串。
- 终端 TUI：未移植（按“GUI 用不到的不移植”）。
- 目标平台：Windows 11 x64（CUI Win32 后端，自动优先 OpenGL、失败回退软件渲染）。

## 5. 已知限制

- 搜索正则使用 Odin 标准库 `core:text/regex`（Thompson NFA 虚拟机）：支持字符类、`\d`/`\w`/`\s`、分组与 `(?:...)`、`|`、`* + ? {m,n}` 及惰性量词、`^`/`$` 多行与 `\b`，最多 9 个捕获组；不支持环视与反向引用，`\b`/`\w` 按 ASCII 判定，`.` 不匹配换行；多行 `^`/`$` 与全词边界由核心层预处理和后校验实现。
- 高亮已移植原版 LSH；CUI 文本绘制不支持粗体、斜体、下划线、删除线属性，`markup.bold`/`markup.italic` 等无独立颜色，`markup.link`/`markup.strikethrough` 仅按颜色显示。
- 与原版一致，超过 32768 字节的单行不参与高亮；`settings.json` 的 `files.associations` 尚未支持。
- GUI 绘制对宽字符/组合字符的列宽按码点近似；折行和光标定位由核心的 grapheme 测量负责。
- Odin TextBuffer 回放比 Rust bench 慢约 1.6 倍；gap buffer 本身比 Rust 快。

## 6. 复现命令

```
cd Z:/projects/notepadz
odin test src/edit_core
odin test src/highlight
odin build tools/lsh-gen -out:build/lsh-gen.exe -o:speed
build/lsh-gen.exe third_party/lsh/definitions src/highlight/definitions.odin
odin build src/driver -out:build/odin_driver.exe -o:speed
odin build src/bench -out:build/trace_bench.exe -o:speed && ./build/trace_bench.exe
./build.sh
./build/notepadz.exe --bench 300 testdata/large_3mb.rs
./build/notepadz.exe --selftest <file>
```
