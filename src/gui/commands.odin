package main

import "core:strings"
import "core:sys/windows"
import cui "../cui"
import ec "../edit_core"
import hl "../highlight"

Cond :: enum u8 {
    Has_File,
    Has_Selection,
    Editable,
}

Menu_Group :: enum u8 {
    None,
    File,
    Edit,
    View,
    Help,
}

Shortcut :: struct {
    mods: i32,
    key: i32,
    label: string,
}

Command_Id :: enum u8 {
    NewFile,
    OpenFile,
    OpenFolder,
    SaveFile,
    SaveAs,
    ReopenWithEncoding,
    SaveWithEncoding,
    Quit,
    Undo,
    Redo,
    Cut,
    Copy,
    Paste,
    SelectAll,
    ClearSelection,
    Find,
    Replace,
    FindNext,
    ToggleOvertype,
    ToggleReadOnly,
    MoveLineUp,
    MoveLineDown,
    DeleteDuplicateLines,
    DeleteBlankLines,
    SortLinesAsc,
    SortLinesDesc,
    UpperCase,
    LowerCase,
    TitleCase,
    JsonPretty,
    JsonMinify,
    FormatDocument,
    FormatSelection,
    IndentSpaces,
    IndentTabs,
    ConvertIndentSpaces,
    ConvertIndentTabs,
    IndentIncrease,
    IndentDecrease,
    ChangeLanguage,
    ChangeLineEnding,
    ChangeEncoding,
    GoToLine,
    GoToFile,
    CommandPalette,
    ToggleWordWrap,
    CopyPath,
    CopyRelativePath,
    OpenInTerminal,
    RevealInExplorer,
    ToggleMenuBar,
    About,
}

Command :: struct {
    id: Command_Id,
    code: string,
    title: string,
    english: string,
    keywords: string,
    menu_group: Menu_Group,
    menu_label: string,
    shortcut: Shortcut,
    shortcut_alt: Shortcut,
    conds: bit_set[Cond],
    run: proc(g: ^GUI, ui: ^cui.CUI_Ctx),
}

NO_SHORTCUT :: Shortcut{}

cmd_new_file :: proc(g: ^GUI, ui: ^cui.CUI_Ctx) { _ = ui; gui_new_file(g) }
cmd_open_file :: proc(g: ^GUI, ui: ^cui.CUI_Ctx) { _ = ui; gui_open_dialog(g) }
cmd_open_folder :: proc(g: ^GUI, ui: ^cui.CUI_Ctx) { _ = ui; gui_open_folder(g) }
cmd_save_file :: proc(g: ^GUI, ui: ^cui.CUI_Ctx) { _ = ui; gui_save(g) }
cmd_save_as :: proc(g: ^GUI, ui: ^cui.CUI_Ctx) { _ = ui; gui_save_as(g) }
cmd_reopen_encoding :: proc(g: ^GUI, ui: ^cui.CUI_Ctx) { _ = ui; open_encoding_picker(g, .Reopen) }
cmd_save_encoding :: proc(g: ^GUI, ui: ^cui.CUI_Ctx) { _ = ui; open_encoding_picker(g, .Save) }
cmd_quit :: proc(g: ^GUI, ui: ^cui.CUI_Ctx) { _ = ui; gui_request_quit(g) }
cmd_undo :: proc(g: ^GUI, ui: ^cui.CUI_Ctx) {
    _ = ui
    gui_undo_redo(g, false)
    set_status(g, "Undo")
}
cmd_redo :: proc(g: ^GUI, ui: ^cui.CUI_Ctx) {
    _ = ui
    gui_undo_redo(g, true)
    set_status(g, "Redo")
}
cmd_cut :: proc(g: ^GUI, ui: ^cui.CUI_Ctx) { gui_copy_cut(g, ui, true) }
cmd_copy :: proc(g: ^GUI, ui: ^cui.CUI_Ctx) { gui_copy_cut(g, ui, false) }
cmd_paste :: proc(g: ^GUI, ui: ^cui.CUI_Ctx) { gui_paste(g, ui) }
cmd_select_all :: proc(g: ^GUI, ui: ^cui.CUI_Ctx) {
    _ = ui
    ec.text_buffer_select_all(&g.buf)
    set_status(g, "Selected all")
}
cmd_clear_selection :: proc(g: ^GUI, ui: ^cui.CUI_Ctx) {
    _ = ui
    ec.text_buffer_clear_selection(&g.buf)
    set_status(g, "Selection cleared")
}
cmd_find :: proc(g: ^GUI, ui: ^cui.CUI_Ctx) {
    _ = ui
    g.find_open = true
    g.replace_open = false
    g.focus_field = 1
    set_status(g, "Find")
}
cmd_replace :: proc(g: ^GUI, ui: ^cui.CUI_Ctx) {
    _ = ui
    g.find_open = true
    g.replace_open = true
    g.focus_field = 1
    set_status(g, "Replace")
}
cmd_find_next :: proc(g: ^GUI, ui: ^cui.CUI_Ctx) { _ = ui; gui_find_next(g) }
cmd_toggle_overtype :: proc(g: ^GUI, ui: ^cui.CUI_Ctx) {
    _ = ui
    ec.text_buffer_set_overtype(&g.buf, !ec.text_buffer_is_overtype(&g.buf))
    set_status(g, ec.text_buffer_is_overtype(&g.buf) ? "Overtype" : "Insert")
}
cmd_toggle_read_only :: proc(g: ^GUI, ui: ^cui.CUI_Ctx) {
    _ = ui
    g.read_only = !g.read_only
    set_status(g, g.read_only ? "Read-only" : "Writable")
}
cmd_move_line_up :: proc(g: ^GUI, ui: ^cui.CUI_Ctx) {
    _ = ui
    ec.text_buffer_move_selected_lines(&g.buf, .Up)
    set_status(g, "Moved line up")
}
cmd_move_line_down :: proc(g: ^GUI, ui: ^cui.CUI_Ctx) {
    _ = ui
    ec.text_buffer_move_selected_lines(&g.buf, .Down)
    set_status(g, "Moved line down")
}
cmd_delete_dup :: proc(g: ^GUI, ui: ^cui.CUI_Ctx) {
    _ = ui
    set_status(g, ec.text_buffer_delete_duplicate_lines(&g.buf) ? "Deleted duplicate lines" : "No changes")
}
cmd_delete_blank :: proc(g: ^GUI, ui: ^cui.CUI_Ctx) {
    _ = ui
    set_status(g, ec.text_buffer_delete_blank_lines(&g.buf) ? "Deleted blank lines" : "No changes")
}
cmd_sort_asc :: proc(g: ^GUI, ui: ^cui.CUI_Ctx) {
    _ = ui
    set_status(g, ec.text_buffer_sort_lines(&g.buf, .Ascending) ? "Sorted ascending" : "No changes")
}
cmd_sort_desc :: proc(g: ^GUI, ui: ^cui.CUI_Ctx) {
    _ = ui
    set_status(g, ec.text_buffer_sort_lines(&g.buf, .Descending) ? "Sorted descending" : "No changes")
}
cmd_upper :: proc(g: ^GUI, ui: ^cui.CUI_Ctx) {
    _ = ui
    set_status(g, ec.text_buffer_transform_case(&g.buf, .Upper) ? "Uppercased" : "No changes")
}
cmd_lower :: proc(g: ^GUI, ui: ^cui.CUI_Ctx) {
    _ = ui
    set_status(g, ec.text_buffer_transform_case(&g.buf, .Lower) ? "Lowercased" : "No changes")
}
cmd_title :: proc(g: ^GUI, ui: ^cui.CUI_Ctx) {
    _ = ui
    set_status(g, ec.text_buffer_transform_case(&g.buf, .Title) ? "Title case" : "No changes")
}
cmd_json_pretty :: proc(g: ^GUI, ui: ^cui.CUI_Ctx) {
    _ = ui
    set_status(g, ec.text_buffer_json_format(&g.buf, false) ? "Formatted JSON" : "Invalid JSON or no changes")
}
cmd_json_minify :: proc(g: ^GUI, ui: ^cui.CUI_Ctx) {
    _ = ui
    set_status(g, ec.text_buffer_json_format(&g.buf, true) ? "Minified JSON" : "Invalid JSON or no changes")
}
cmd_format_document :: proc(g: ^GUI, ui: ^cui.CUI_Ctx) {
    _ = ui
    set_status(g, ec.text_buffer_format_whitespace(&g.buf) ? "Formatted document" : "No changes")
}
cmd_format_selection :: proc(g: ^GUI, ui: ^cui.CUI_Ctx) {
    _ = ui
    set_status(g, ec.text_buffer_format_whitespace(&g.buf, true) ? "Formatted selection" : "No changes")
}
cmd_indent_spaces :: proc(g: ^GUI, ui: ^cui.CUI_Ctx) {
    _ = ui
    ec.text_buffer_set_indent_with_tabs(&g.buf, false)
    set_status(g, "Indent with spaces")
}
cmd_indent_tabs :: proc(g: ^GUI, ui: ^cui.CUI_Ctx) {
    _ = ui
    ec.text_buffer_set_indent_with_tabs(&g.buf, true)
    set_status(g, "Indent with tabs")
}
cmd_convert_indent_spaces :: proc(g: ^GUI, ui: ^cui.CUI_Ctx) {
    _ = ui
    set_status(g, ec.text_buffer_convert_indent(&g.buf, false) ? "Converted to spaces" : "No changes")
}
cmd_convert_indent_tabs :: proc(g: ^GUI, ui: ^cui.CUI_Ctx) {
    _ = ui
    set_status(g, ec.text_buffer_convert_indent(&g.buf, true) ? "Converted to tabs" : "No changes")
}
cmd_indent_increase :: proc(g: ^GUI, ui: ^cui.CUI_Ctx) {
    _ = ui
    ec.text_buffer_indent_change(&g.buf, 1)
}
cmd_indent_decrease :: proc(g: ^GUI, ui: ^cui.CUI_Ctx) {
    _ = ui
    ec.text_buffer_indent_change(&g.buf, -1)
}
cmd_change_language :: proc(g: ^GUI, ui: ^cui.CUI_Ctx) { _ = ui; open_picker(g, .Language) }
cmd_change_line_ending :: proc(g: ^GUI, ui: ^cui.CUI_Ctx) { _ = ui; open_picker(g, .LineEnding) }
cmd_change_encoding :: proc(g: ^GUI, ui: ^cui.CUI_Ctx) { _ = ui; open_encoding_picker(g, .Set) }
cmd_go_to_line :: proc(g: ^GUI, ui: ^cui.CUI_Ctx) { _ = ui; open_quick(g, .Lines) }
cmd_go_to_file :: proc(g: ^GUI, ui: ^cui.CUI_Ctx) { _ = ui; open_quick(g, .Files) }
cmd_command_palette :: proc(g: ^GUI, ui: ^cui.CUI_Ctx) { _ = ui; open_quick(g, .Commands) }
cmd_toggle_wrap :: proc(g: ^GUI, ui: ^cui.CUI_Ctx) { _ = ui; toggle_wrap(g) }
cmd_copy_path :: proc(g: ^GUI, ui: ^cui.CUI_Ctx) { gui_copy_current_path(g, ui, false) }
cmd_copy_relative_path :: proc(g: ^GUI, ui: ^cui.CUI_Ctx) { gui_copy_current_path(g, ui, true) }
cmd_open_in_terminal :: proc(g: ^GUI, ui: ^cui.CUI_Ctx) { _ = ui; gui_open_in_terminal(g) }
cmd_reveal_in_explorer :: proc(g: ^GUI, ui: ^cui.CUI_Ctx) { _ = ui; gui_reveal_in_explorer(g) }
cmd_toggle_menu_bar :: proc(g: ^GUI, ui: ^cui.CUI_Ctx) {
    _ = ui
    g.menu_visible = !g.menu_visible
    if !g.menu_visible do g.menu_open = .None
    set_status(g, g.menu_visible ? "Menu bar shown" : "Menu bar hidden")
}
cmd_about :: proc(g: ^GUI, ui: ^cui.CUI_Ctx) {
    _ = ui
    g.menu_open = .None
    g.about_open = true
}

ALL_COMMANDS := [?]Command{
    {.NewFile, "new_file", "新建文件", "New File", "new file", .File, "新建(N)", Shortcut{cui.CUI_MOD_PRIMARY, cui.CUI_KEY_N, "Ctrl+N"}, NO_SHORTCUT, {}, cmd_new_file},
    {.OpenFile, "open_file", "打开文件", "Open File", "open file", .File, "打开(O)", Shortcut{cui.CUI_MOD_PRIMARY, cui.CUI_KEY_O, "Ctrl+O"}, NO_SHORTCUT, {}, cmd_open_file},
    {.OpenFolder, "open_folder", "打开目录", "Open Folder", "open folder project", .File, "打开目录", NO_SHORTCUT, NO_SHORTCUT, {}, cmd_open_folder},
    {.SaveFile, "save_file", "保存文件", "Save File", "save", .File, "保存(S)", Shortcut{cui.CUI_MOD_PRIMARY, cui.CUI_KEY_S, "Ctrl+S"}, NO_SHORTCUT, {}, cmd_save_file},
    {.SaveAs, "save_as", "另存为", "Save As", "save as", .File, "另存为(A)", Shortcut{cui.CUI_MOD_PRIMARY | cui.CUI_MOD_SHIFT, cui.CUI_KEY_S, "Ctrl+Shift+S"}, NO_SHORTCUT, {}, cmd_save_as},
    {.ReopenWithEncoding, "reopen_with_encoding", "通过编码重新打开", "Reopen with Encoding", "reopen encoding", .None, "", NO_SHORTCUT, NO_SHORTCUT, {.Has_File}, cmd_reopen_encoding},
    {.SaveWithEncoding, "save_with_encoding", "通过编码保存", "Save with Encoding", "save encoding", .None, "", NO_SHORTCUT, NO_SHORTCUT, {.Has_File, .Editable}, cmd_save_encoding},
    {.Quit, "quit", "退出", "Quit", "quit exit", .File, "退出(X)", Shortcut{cui.CUI_MOD_PRIMARY, cui.CUI_KEY_Q, "Ctrl+Q"}, NO_SHORTCUT, {}, cmd_quit},
    {.Undo, "undo", "撤销", "Undo", "undo", .Edit, "撤销(U)", Shortcut{cui.CUI_MOD_PRIMARY, cui.CUI_KEY_Z, "Ctrl+Z"}, NO_SHORTCUT, {.Editable}, cmd_undo},
    {.Redo, "redo", "重做", "Redo", "redo", .Edit, "重做(R)", Shortcut{cui.CUI_MOD_PRIMARY, cui.CUI_KEY_Y, "Ctrl+Y"}, Shortcut{cui.CUI_MOD_PRIMARY | cui.CUI_MOD_SHIFT, cui.CUI_KEY_Z, "Ctrl+Shift+Z"}, {.Editable}, cmd_redo},
    {.Cut, "cut", "剪切", "Cut", "cut", .Edit, "剪切(T)", Shortcut{cui.CUI_MOD_PRIMARY, cui.CUI_KEY_X, "Ctrl+X"}, NO_SHORTCUT, {.Editable, .Has_Selection}, cmd_cut},
    {.Copy, "copy", "复制", "Copy", "copy", .Edit, "复制(C)", Shortcut{cui.CUI_MOD_PRIMARY, cui.CUI_KEY_C, "Ctrl+C"}, NO_SHORTCUT, {.Has_Selection}, cmd_copy},
    {.Paste, "paste", "粘贴", "Paste", "paste", .Edit, "粘贴(P)", Shortcut{cui.CUI_MOD_PRIMARY, cui.CUI_KEY_V, "Ctrl+V"}, NO_SHORTCUT, {.Editable}, cmd_paste},
    {.SelectAll, "select_all", "全选", "Select All", "select all", .Edit, "全选(A)", Shortcut{cui.CUI_MOD_PRIMARY, cui.CUI_KEY_A, "Ctrl+A"}, NO_SHORTCUT, {}, cmd_select_all},
    {.ClearSelection, "clear_selection", "清除选区", "Clear Selection", "clear selection", .None, "", NO_SHORTCUT, NO_SHORTCUT, {.Has_Selection}, cmd_clear_selection},
    {.Find, "find", "查找", "Find", "find search", .Edit, "查找(F)", Shortcut{cui.CUI_MOD_PRIMARY, cui.CUI_KEY_F, "Ctrl+F"}, NO_SHORTCUT, {}, cmd_find},
    {.Replace, "replace", "替换", "Replace", "replace", .Edit, "替换(L)", Shortcut{cui.CUI_MOD_PRIMARY, cui.CUI_KEY_H, "Ctrl+H"}, Shortcut{cui.CUI_MOD_PRIMARY, cui.CUI_KEY_R, "Ctrl+R"}, {}, cmd_replace},
    {.FindNext, "find_next", "查找下一个", "Find Next", "find next", .None, "", NO_SHORTCUT, NO_SHORTCUT, {}, cmd_find_next},
    {.ToggleOvertype, "toggle_overtype", "切换覆盖模式", "Toggle Overtype", "overtype insert", .None, "", Shortcut{cui.CUI_MOD_PRIMARY, cui.CUI_KEY_T, "Ctrl+T"}, NO_SHORTCUT, {}, cmd_toggle_overtype},
    {.ToggleReadOnly, "toggle_read_only", "切换只读", "Toggle Read-Only", "read only readonly", .None, "", NO_SHORTCUT, NO_SHORTCUT, {}, cmd_toggle_read_only},
    {.MoveLineUp, "move_line_up", "向上移动行", "Move Line Up", "move line up 上移 向上移动", .None, "", Shortcut{cui.CUI_MOD_ALT, cui.CUI_KEY_UP, "Alt+Up"}, NO_SHORTCUT, {.Editable}, cmd_move_line_up},
    {.MoveLineDown, "move_line_down", "向下移动行", "Move Line Down", "move line down 下移 向下移动", .None, "", Shortcut{cui.CUI_MOD_ALT, cui.CUI_KEY_DOWN, "Alt+Down"}, NO_SHORTCUT, {.Editable}, cmd_move_line_down},
    {.DeleteDuplicateLines, "delete_duplicate_lines", "删除重复行", "Delete Duplicate Lines", "delete duplicate lines dedupe 去重 重复行", .None, "", NO_SHORTCUT, NO_SHORTCUT, {.Editable}, cmd_delete_dup},
    {.DeleteBlankLines, "delete_blank_lines", "删除空行", "Delete Blank Lines", "delete blank lines 空行", .None, "", NO_SHORTCUT, NO_SHORTCUT, {.Editable}, cmd_delete_blank},
    {.SortLinesAsc, "sort_lines_asc", "按升序排列行", "Sort Lines Ascending", "sort lines ascending 升序", .None, "", NO_SHORTCUT, NO_SHORTCUT, {.Editable}, cmd_sort_asc},
    {.SortLinesDesc, "sort_lines_desc", "按降序排列行", "Sort Lines Descending", "sort lines descending 降序", .None, "", NO_SHORTCUT, NO_SHORTCUT, {.Editable}, cmd_sort_desc},
    {.UpperCase, "upper_case", "转换为大写", "Convert to Uppercase", "uppercase upper case 大写", .None, "", NO_SHORTCUT, NO_SHORTCUT, {.Editable}, cmd_upper},
    {.LowerCase, "lower_case", "转换为小写", "Convert to Lowercase", "lowercase lower case 小写", .None, "", NO_SHORTCUT, NO_SHORTCUT, {.Editable}, cmd_lower},
    {.TitleCase, "title_case", "转换为词首字母大写", "Convert to Title Case", "title case capitalize 词首 首字母", .None, "", NO_SHORTCUT, NO_SHORTCUT, {.Editable}, cmd_title},
    {.JsonPretty, "json_pretty", "美化 JSON", "Format JSON", "format json beautify pretty 美化 格式化", .None, "", NO_SHORTCUT, NO_SHORTCUT, {.Editable}, cmd_json_pretty},
    {.JsonMinify, "json_minify", "压缩 JSON", "Minify JSON", "minify json compact 压缩", .None, "", NO_SHORTCUT, NO_SHORTCUT, {.Editable}, cmd_json_minify},
    {.FormatDocument, "format_document", "格式化文件", "Format Document", "format document", .None, "", Shortcut{cui.CUI_MOD_ALT | cui.CUI_MOD_SHIFT, cui.CUI_KEY_F, "Shift+Alt+F"}, NO_SHORTCUT, {.Editable}, cmd_format_document},
    {.FormatSelection, "format_selection", "格式化所选内容", "Format Selection", "format selection", .None, "", NO_SHORTCUT, NO_SHORTCUT, {.Editable, .Has_Selection}, cmd_format_selection},
    {.IndentSpaces, "indent_spaces", "使用空格缩进", "Indent Using Spaces", "indent spaces", .None, "", NO_SHORTCUT, NO_SHORTCUT, {}, cmd_indent_spaces},
    {.IndentTabs, "indent_tabs", "使用制表符缩进", "Indent Using Tabs", "indent tabs", .None, "", NO_SHORTCUT, NO_SHORTCUT, {}, cmd_indent_tabs},
    {.ConvertIndentSpaces, "convert_indent_spaces", "将缩进转换为空格", "Convert Indentation to Spaces", "convert indentation spaces", .None, "", NO_SHORTCUT, NO_SHORTCUT, {.Editable}, cmd_convert_indent_spaces},
    {.ConvertIndentTabs, "convert_indent_tabs", "将缩进转换为制表符", "Convert Indentation to Tabs", "convert indentation tabs", .None, "", NO_SHORTCUT, NO_SHORTCUT, {.Editable}, cmd_convert_indent_tabs},
    {.IndentIncrease, "indent_increase", "增加缩进", "Increase Indent", "indent increase", .None, "", Shortcut{0, cui.CUI_KEY_TAB, "Tab"}, NO_SHORTCUT, {.Editable}, cmd_indent_increase},
    {.IndentDecrease, "indent_decrease", "减少缩进", "Decrease Indent", "indent decrease outdent unindent", .None, "", Shortcut{cui.CUI_MOD_SHIFT, cui.CUI_KEY_TAB, "Shift+Tab"}, NO_SHORTCUT, {.Editable}, cmd_indent_decrease},
    {.ChangeLanguage, "change_language", "更改文件的语言", "Change Language Mode", "change language mode", .None, "", NO_SHORTCUT, NO_SHORTCUT, {}, cmd_change_language},
    {.ChangeLineEnding, "change_line_ending", "更改行尾序列", "Change End of Line Sequence", "change line ending eol", .None, "", NO_SHORTCUT, NO_SHORTCUT, {}, cmd_change_line_ending},
    {.ChangeEncoding, "change_encoding", "更改文件编码", "Change File Encoding", "change encoding", .None, "", NO_SHORTCUT, NO_SHORTCUT, {}, cmd_change_encoding},
    {.GoToLine, "go_to_line", "转到行", "Go to Line", "go to line goto 跳转 行号", .View, "转到行", Shortcut{cui.CUI_MOD_PRIMARY, cui.CUI_KEY_G, "Ctrl+G"}, NO_SHORTCUT, {}, cmd_go_to_line},
    {.GoToFile, "go_to_file", "转到文件", "Go to File", "go to file quick open 跳转 文件", .View, "转到文件", Shortcut{cui.CUI_MOD_PRIMARY, cui.CUI_KEY_P, "Ctrl+P"}, NO_SHORTCUT, {}, cmd_go_to_file},
    {.CommandPalette, "command_palette", "命令面板", "Command Palette", "command palette 命令面板", .View, "命令面板", Shortcut{cui.CUI_MOD_PRIMARY | cui.CUI_MOD_SHIFT, cui.CUI_KEY_P, "Ctrl+Shift+P"}, NO_SHORTCUT, {}, cmd_command_palette},
    {.ToggleWordWrap, "toggle_word_wrap", "切换自动换行", "Toggle Word Wrap", "toggle word wrap 自动换行", .View, "自动换行(W)", Shortcut{cui.CUI_MOD_PRIMARY, cui.CUI_KEY_W, "Ctrl+W"}, Shortcut{cui.CUI_MOD_ALT, cui.CUI_KEY_Z, "Alt+Z"}, {}, cmd_toggle_wrap},
    {.CopyPath, "copy_path", "复制路径", "Copy Path", "copy path", .None, "", NO_SHORTCUT, NO_SHORTCUT, {.Has_File}, cmd_copy_path},
    {.CopyRelativePath, "copy_relative_path", "复制相对路径", "Copy Relative Path", "copy relative path 相对路径", .None, "", NO_SHORTCUT, NO_SHORTCUT, {.Has_File}, cmd_copy_relative_path},
    {.OpenInTerminal, "open_in_terminal", "在外部终端打开文件所在目录", "Open in External Terminal", "open in terminal", .None, "", NO_SHORTCUT, NO_SHORTCUT, {.Has_File}, cmd_open_in_terminal},
    {.RevealInExplorer, "reveal_in_explorer", "在文件资源管理器中显示", "Reveal in File Explorer", "reveal in explorer file manager", .None, "", NO_SHORTCUT, NO_SHORTCUT, {.Has_File}, cmd_reveal_in_explorer},
    {.ToggleMenuBar, "toggle_menu_bar", "显示/隐藏菜单栏", "Toggle Menu Bar", "menu bar 菜单栏 显示 隐藏", .View, "切换菜单栏", NO_SHORTCUT, NO_SHORTCUT, {}, cmd_toggle_menu_bar},
    {.About, "about", "关于", "About", "about", .Help, "关于(A)", NO_SHORTCUT, NO_SHORTCUT, {}, cmd_about},
}

command_available :: proc "contextless" (g: ^GUI, cmd: ^Command) -> bool {
    if .Has_File in cmd.conds && !g.has_file do return false
    if .Has_Selection in cmd.conds && !g.buf.selection_has do return false
    if .Editable in cmd.conds && (g.read_only || g.open_job != nil) do return false
    return true
}

shortcut_matches :: proc(ui: ^cui.CUI_Ctx, sc: Shortcut) -> bool {
    if sc.key == 0 do return false
    return cui.cui_shortcut(ui, sc.mods, sc.key)
}

run_command :: proc(g: ^GUI, ui: ^cui.CUI_Ctx, cmd: ^Command) -> bool {
    if !command_available(g, cmd) {
        set_status_fmt(g, "不可用: %s", cmd.title)
        return false
    }
    cmd.run(g, ui)
    return true
}

dispatch_shortcut_commands :: proc(g: ^GUI, ui: ^cui.CUI_Ctx) -> bool {
    for &cmd in ALL_COMMANDS {
        if shortcut_matches(ui, cmd.shortcut) || shortcut_matches(ui, cmd.shortcut_alt) {
            if g.find_open && g.focus_field != 0 && (cmd.id == .IndentIncrease || cmd.id == .IndentDecrease) {
                return false
            }
            if command_available(g, &cmd) {
                cmd.run(g, ui)
            }
            return true
        }
    }
    return false
}

menu_command_count :: proc "contextless" (menu: Menu_Group) -> int {
    n := 0
    for &cmd in ALL_COMMANDS {
        if cmd.menu_group == menu do n += 1
    }
    return n
}

menu_command_at :: proc "contextless" (menu: Menu_Group, index: int) -> ^Command {
    n := 0
    for &cmd in ALL_COMMANDS {
        if cmd.menu_group == menu {
            if n == index do return &cmd
            n += 1
        }
    }
    return nil
}

command_shortcut_label :: proc "contextless" (cmd: ^Command) -> string {
    if len(cmd.shortcut.label) > 0 do return cmd.shortcut.label
    return cmd.shortcut_alt.label
}

ENCODING_NAMES := [?]string{
    "UTF-8",
    "UTF-8 BOM",
    "UTF-16LE",
    "UTF-16BE",
    "UTF-32LE",
    "UTF-32BE",
    "GB18030",
}

Encoding_Action :: enum u8 { Set, Reopen, Save }

open_encoding_picker :: proc(g: ^GUI, action: Encoding_Action) {
    g.encoding_action = action
    open_picker(g, .Encoding)
}

gui_reopen_with_encoding :: proc(g: ^GUI, enc: string) -> bool {
    if !g.has_file do return false
    if ec.text_buffer_is_dirty(&g.buf) {
        set_status(g, "Unsaved changes: save first")
        return false
    }
    path := string(g.filename[:])
    if !ec.text_buffer_read_file_path(&g.buf, path, enc, true) {
        set_status_fmt(g, "Reopen failed: %s", enc)
        return false
    }
    g.lang_auto = true
    g.lang_id = hl.language_id_for_path(path)
    g.top_line = 0
    g.h_scroll = 0
    hl.cache_clear(&g.hl_cache)
    hl.highlighter_reset(&g.hl_state)
    g.hl_lang_index = -2
    set_status_fmt(g, "Reopened as %s", ec.text_buffer_encoding(&g.buf))
    return true
}

path_dirname :: proc "contextless" (path: string) -> string {
    i := len(path)
    for i > 0 {
        c := path[i - 1]
        if c == '/' || c == '\\' {
            if i - 1 == 0 do return path[:1]
            return path[:i - 1]
        }
        i -= 1
    }
    return "."
}

path_basename :: proc "contextless" (path: string) -> string {
    i := len(path)
    for i > 0 {
        c := path[i - 1]
        if c == '/' || c == '\\' do return path[i:]
        i -= 1
    }
    return path
}

ascii_lower_byte :: proc "contextless" (c: u8) -> u8 {
    if c >= 'A' && c <= 'Z' do return c + 32
    return c
}

path_starts_with :: proc "contextless" (path, prefix: string) -> bool {
    if len(prefix) == 0 || len(path) < len(prefix) do return false
    for i in 0 ..< len(prefix) {
        a, b := path[i], prefix[i]
        if a == '\\' do a = '/'
        if b == '\\' do b = '/'
        when ODIN_OS == .Windows {
            a = ascii_lower_byte(a)
            b = ascii_lower_byte(b)
        }
        if a != b do return false
    }
    return true
}

path_relative_to :: proc(root, path: string, allocator := context.allocator) -> string {
    if len(root) == 0 do return strings.clone(path, allocator)
    r := root
    for len(r) > 1 && (r[len(r) - 1] == '/' || r[len(r) - 1] == '\\') {
        r = r[:len(r) - 1]
    }
    if !path_starts_with(path, r) do return strings.clone(path, allocator)
    i := len(r)
    if i < len(path) && (path[i] == '/' || path[i] == '\\') do i += 1
    if i >= len(path) do return strings.clone(path, allocator)
    return strings.clone(path[i:], allocator)
}

gui_copy_current_path :: proc(g: ^GUI, ui: ^cui.CUI_Ctx, relative: bool) {
    if !g.has_file do return
    path := string(g.filename[:])
    text := path
    if relative {
        root := quick_effective_root(g)
        text = path_relative_to(root, path, context.temp_allocator)
    }
    cstr := strings.clone_to_cstring(text, context.temp_allocator)
    cui.cui_set_clipboard_text(ui, cstr)
    set_status_fmt(g, relative ? "Copied relative path: %s" : "Copied path: %s", text)
}

wstring_for :: proc(s: string) -> windows.wstring {
    return windows.utf8_to_wstring(s, context.temp_allocator)
}

gui_open_in_terminal :: proc(g: ^GUI) {
    if !g.has_file do return
    dir := path_dirname(string(g.filename[:]))
    exe := wstring_for("wt.exe")
    params := wstring_for(strings.concatenate({"-d \"", dir, "\""}, context.temp_allocator))
    res := windows.ShellExecuteW(nil, wstring_for("open"), exe, params, nil, windows.SW_SHOWNORMAL)
    if uintptr(res) <= 32 {
        params2 := wstring_for(strings.concatenate({"cd /d \"", dir, "\""}, context.temp_allocator))
        _ = windows.ShellExecuteW(nil, wstring_for("open"), wstring_for("cmd.exe"), params2, nil, windows.SW_SHOWNORMAL)
    }
    set_status_fmt(g, "Opened terminal: %s", dir)
}

gui_reveal_in_explorer :: proc(g: ^GUI) {
    if !g.has_file do return
    path := string(g.filename[:])
    params := wstring_for(strings.concatenate({"/select,\"", path, "\""}, context.temp_allocator))
    _ = windows.ShellExecuteW(nil, wstring_for("open"), wstring_for("explorer.exe"), params, nil, windows.SW_SHOWNORMAL)
    set_status_fmt(g, "Revealed: %s", path)
}

gui_open_folder :: proc(g: ^GUI) {
    buf: [260]u16
    bi := windows.BROWSEINFOW{
        hwndOwner = cast(windows.HWND)cui.cui_app_native_window(g.app),
        pszDisplayName = &buf[0],
        lpszTitle = wstring_for("选择项目目录"),
        ulFlags = windows.BIF_RETURNONLYFSDIRS | windows.BIF_NEWDIALOGSTYLE,
    }
    pidl := windows.SHBrowseForFolderW(&bi)
    if pidl == nil do return
    ok := windows.SHGetPathFromIDListW(pidl, &buf[0])
    windows.CoTaskMemFree(pidl)
    if !ok do return
    path, _ := windows.wstring_to_utf8(windows.wstring(&buf[0]), -1, context.temp_allocator)
    if len(path) == 0 do return
    clear(&g.project_root)
    append(&g.project_root, ..transmute([]u8)path)
    quick_invalidate_index(g)
    set_status_fmt(g, "Folder: %s", path)
}
