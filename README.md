# notepadz

面向 Windows 的轻量文本编辑器。编辑核心用 Odin 实现并移植自微软 Edit（v2.1.0）的 Rust 核心，界面使用 CUI 1.6 与自绘编辑区。

## 功能

- 折行（按 grapheme 簇测量宽度）、覆盖模式、撤销/重做
- 快速输入：命令面板、转到文件、转到行共用同一输入控件，支持 fuzzy 匹配、最近打开优先、文件类型图标与相对路径，并按模式记住上次查询；命令面板显示中文+英文标题，只列出当前可用命令；转到文件索引按项目 `.gitignore` 枚举真实文件树并在后台线程构建
- 统一命令注册表：菜单、快捷键与命令面板共用一张表（id、标题、关键词、快捷键、可用条件、执行函数）；文本变换为不依赖界面的 `edit_core` 批量操作（行上下移动、删除重复行/空行、升降序、大小写/词首大写、JSON/JSONC 美化压缩、格式化、缩进转换），单条撤销可恢复
- 查找与替换：区分大小写、全词匹配、正则（Odin 标准库 `core:text/regex` 引擎）
- 语法高亮：完整移植原版 LSH 字节码运行时，支持 30 种语言（C、C++、C#、Diff、Fish、F#、GNU asm、GNU Make、Git Commit/Rebase Message、Go、Ignore、Java、JavaScript、JSON、LSH、Lua、Markdown、Odin、PowerShell、Properties、Python、Ruby、Rust、Shell Script、SQL、TOML、XML、YAML、Zig）；按 1024 行间距保存状态检查点（总数有上限），远跳回放按每帧行数与时间预算分帧推进
- 大文件与 IO：gap buffer 预留 64 GiB 虚拟地址、按 64 KiB 提交物理页（支持非空动态扩容，杜绝 4 GiB 静默截断）；512 KiB 分块行索引与单块局部增量更新；文件分块流式读取、临时文件原子替换保存；字面量查找用 SSE2 扫描（不复制全文），全部替换分批聚合后一次应用；≥32 MiB 文件在后台线程异步打开（状态栏显示进度、Esc 取消）
- 编码读写：UTF-8、UTF-8 BOM、UTF-16LE/BE、UTF-32LE/BE、GB18030，保留原换行格式（LF/CRLF/CR）；支持通过编码重新打开/保存
- 只读切换、复制路径/相对路径、在资源管理器中显示、在外部终端打开文件所在目录
- 原生文件对话框、剪贴板、输入法候选窗跟随光标
- 自绘标题栏与窗口控制按钮、DWM 圆角阴影、应用图标；菜单栏默认隐藏，可通过命令面板或视图菜单的“显示/隐藏菜单栏”切换
- 退出前提示保存未保存的更改
- 读取 `%APPDATA%\notepadz\settings.json` 持久化设置

## 快捷键

| 快捷键 | 操作 |
|---|---|
| Ctrl+O / Ctrl+S / Ctrl+Shift+S | 打开 / 保存 / 另存为 |
| Ctrl+Z / Ctrl+Y / Ctrl+Shift+Z | 撤销 / 重做 |
| Ctrl+F / Ctrl+H / Ctrl+R | 查找 / 替换 |
| Ctrl+A / Ctrl+C / Ctrl+X / Ctrl+V | 全选 / 复制 / 剪切 / 粘贴 |
| Ctrl+P / Ctrl+Shift+P / Ctrl+G | 转到文件 / 命令面板 / 转到行 |
| Alt+Up / Alt+Down | 向上 / 向下移动行 |
| Shift+Alt+F | 格式化文件 |
| Ctrl+W / Alt+Z | 折行开关 |
| Ctrl+T / Ctrl+Q | 覆盖模式 / 退出 |
| 方向键 / Home / End / PageUp / PageDown | 移动光标；Ctrl+左右按词移动，Ctrl+Home/End 到文档首尾，按住 Shift 扩展选区 |
| Tab / Shift+Tab | 缩进 / 反缩进（由命令注册表分派） |

查找栏内 `Aa`、`W`、`.*` 分别切换区分大小写、全词、正则；替换栏中 Ctrl+Enter 全部替换。编辑区双击选中一个词，按住拖动按词扩展选区。

快速输入：Ctrl+P 输入文件名或路径（相对当前项目/文件目录，遵守 `.gitignore`，最近打开优先并标“最近打开”），Ctrl+G 输入行号跳转，Ctrl+Shift+P 搜索可执行命令。面板显示中文+英文命令标题，只列出当前可用命令，执行后关闭；按模式记住上次查询，再次打开会预填旧查询，直接输入可替换旧查询。上下键选择、Enter 执行、Esc 取消，列表右侧显示结果数量。完整命令集合（含 JSON 美化/压缩、删除重复行/空行、排序、大小写转换、缩进转换、更改语言/行尾/编码、只读切换、复制路径、打开终端、资源管理器显示、显示/隐藏菜单栏等）在命令面板中搜索；菜单项与快捷键共用同一注册表。菜单栏默认不显示，显示后可从视图菜单或命令面板再次隐藏。

## 设置

`%APPDATA%\notepadz\settings.json`，支持注释与尾逗号（JSONC），启动时读取；解析失败时使用默认值并在状态栏提示。

```jsonc
{
  // keep 或 none
  "editor.autoIndent": "keep",
  "editor.trimAutoWhitespace": true,
  "editor.scrollBeyondLastLine": true
}
```

## 主题

界面与语法高亮配色由 `src/data/themes/light_modern.json` 定义，格式参考 VS Code 主题文件：`colors` 使用 VS Code 颜色键，`tokenColors` 按高亮类别作用域（如 `comment`、`keyword.control`）指定前景色。文件通过 `data` 包的 `#load` 内嵌到可执行文件，启动时解析一次；解析失败会报错退出。

## 目录

- `src/edit_core/`：Odin 编辑核心库（缓冲区、光标与选区、Unicode 表、折行测量、撤销/重做、搜索替换、文件读写、设置解析、批量文本变换），不依赖界面
- `src/quick/`：fuzzy 打分器与遵守 `.gitignore` 的文件索引，不依赖界面
- `src/data/`：内嵌数据文件（`themes/light_modern.json` 等），通过 `#load` 编入二进制
- `src/highlight/`：LSH 高亮运行时、检查点缓存、文件关联与生成的语言定义
- `src/gui/`：CUI GUI（自绘编辑区、标题栏、输入法定位）
- `src/cui/`：CUI 的 C ABI 绑定子集与编译期布局断言
- `src/driver/`：行式脚本驱动，与 Rust 参照驱动同协议
- `src/bench/`：轨迹回放、fuzzy/索引、批量变换与 JSON 保真度、命令可用性策略基准
- `tools/lsh-gen/`：LSH 编译器，生成 `src/highlight/definitions.odin`
- `tools/unicode-gen/`：Unicode 表生成工具
- `third_party/cui/`：CUI 1.6 源码；`third_party/lsh/definitions/`：30 个语言定义
- `ref_driver/`：Rust 参照驱动（依赖原版 Edit crate）
- `testdata/`：UCD 数据、UAX #29 官方测试、高亮语料与 golden 输出、基准文件、命令面板对照集 `command-palette/` 与 `.gitignore` 夹具
- `docs/report.md`：迁移报告与实测数据

## 构建

环境：Windows x64、Odin、MinGW clang（默认 `/d/app/mingw64/bin/clang`，可用环境变量 `CLANG` 覆盖）、内置的 CUI 源码。

```sh
./build.sh
./build.sh --release
```

脚本先构建 `build/cui_clang/libcui.a`（`build/build_cui_clang.sh`），再用 `odin build -build-mode:obj` 生成目标文件并由 clang 链接为 `build/notepadz.exe`。默认不传优化选项，传入 `--release` 时使用 `-o:speed`。`ODIN` 环境变量可覆盖 Odin 可执行文件，`OUT` 可覆盖输出路径。

字体默认使用 Maple Mono Normal NL NF CN，找不到时回退到等线（Deng.ttf）。

## 测试

```sh
odin test src/edit_core
odin test src/quick
odin test src/highlight
```

覆盖缓冲区、测量、导航、UTF-8、Unicode 分段（UAX #29 官方测试 1093/1093）、设置解析、批量变换（排序/去重/大小写/缩进/JSONC、单步撤销与落点）、fuzzy 打分与 `.gitignore` 文件索引、LSH 高亮与文件关联。当前共 92 项：`edit_core` 78、`quick` 5、`highlight` 9。

重新生成语言定义（修改 `third_party/lsh/definitions/` 后）：

```sh
odin build tools/lsh-gen -out:build/lsh-gen.exe -o:speed
./build/lsh-gen.exe third_party/lsh/definitions src/highlight/definitions.odin
```

GUI 自测与基准：

```sh
./build/notepadz.exe <file>                          # 打开文件
./build/notepadz.exe --selftest <file>               # 无窗口编辑/查找自测
./build/notepadz.exe --selftest-quick <file>         # 命令面板/转行/只读自测
./build/notepadz.exe --selftest-quick-file <file>    # Ctrl+P 转到文件自测
./build/notepadz.exe --bench 300 testdata/large_3mb.rs
./build/notepadz.exe --bench-palette 300 testdata/large_3mb.rs
./build/notepadz.exe --root . --bench-palette-files 300 testdata/large_3mb.rs
./tools/bench-command-palette.sh                     # 对照集与全部实验基准
```

## 已知限制

- 搜索正则使用 Odin 标准库 `core:text/regex`：最多 9 个捕获组，不支持环视与反向引用，`\b`/`\w` 按 ASCII 判定；全词匹配按 Unicode 词字符边界校验，`.` 不匹配换行。
- CUI 文本绘制不支持粗体、斜体、下划线、删除线。
- 超过 32768 字节的单行不参与高亮（该行的跨行词法状态也不推进）；`files.associations` 尚未支持。
- 可编辑缓冲区为全内存驻留，大文件稳定态物理内存约为文件大小的 1 倍，尚未提供只读内存映射模式；>32 MiB 文件后台打开期间暂停编辑类输入。
- GUI 绘制对宽字符与组合字符的列宽按码点近似。
- `settings.json` 中键名带点号需写成完整字符串，如 `"editor.autoIndent"`。
- 命令面板只显示可用命令（不可用命令在菜单中置灰，面板执行后关闭并记住上次查询）；未实现拆分编辑器、在文件中查找/替换，仅注册了现有可执行命令。命令面板显示中文+英文标题，无拼音索引；不做分组。
- JSON 美化/压缩保留 JSONC 注释和数字/转义写法，只校验括号与字符串配对，不做完整 JSON 语法校验。
- 转到文件的根目录优先用“打开目录”设置的项目目录，否则用当前文件目录（未打开文件时用工作目录）；索引遵守 `.gitignore`，跳过符号链接。
- 只读状态只在当前窗口有效，打开或新建文件时重置；有选区时只作用于选区（行操作按选区覆盖的完整行，大小写/JSON 按精确选区），无选区时处理全文；“词首字母大写”只处理英文 ASCII 字母。

详细设计取舍与性能数据见 [docs/report.md](docs/report.md)。
