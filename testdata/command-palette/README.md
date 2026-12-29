# 命令面板对照集

- `commands.tsv`：60 条命令，列依次为 `id`、`title`、`keywords`（用于打分的中英文别名）。其中 51 条是编写对照集时 `src/gui/commands.odin` 实际注册的命令（后续注册表新增菜单栏开关），另外 9 条取自任务参考列表（拆分、在文件中替换等，仅用于语料规模对照）。
- `queries.tsv`：67 条人工标注查询，列依次为 `query`、`expected_id`（期望排在首位的命令）。
- `files.txt`：仓库按 `.gitignore` 过滤后的文件快照（830 条），由 `./build/quick_bench.exe --dump-files . > testdata/command-palette/files.txt` 生成。
- `file_queries.tsv`：34 条人工标注查询，列依次为 `query`、`expected_paths`（`|` 分隔，表示任一相关文件都算命中）。
- `file_queries.tsv` 的标注方法是：查询针对仓库里具体文件，允许多个相关文件都算命中；命令查询包含中文、英文和少量模糊缩写。

基准程序在 `src/bench/`：`quick_bench.odin`（打分器与索引）、`transform_bench.odin`（批量变换与 JSON 保真度）、`palette_policy_bench.odin`（不可用命令呈现策略）。一键运行见 `tools/bench-command-palette.sh`。
