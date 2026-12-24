package highlight

language_index_for_id :: proc(id: string) -> int {
    for lang, i in LANGUAGES {
        if lang.id == id do return i
    }
    return -1
}

language_for_id :: proc(id: string) -> (Language, bool) {
    idx := language_index_for_id(id)
    if idx < 0 do return Language{}, false
    return LANGUAGES[idx], true
}

language_index_for_path :: proc(path: string) -> int {
    for assoc in FILE_ASSOCIATIONS {
        if glob_match(assoc.pattern, path) do return assoc.language
    }
    return -1
}

language_id_for_path :: proc(path: string) -> string {
    idx := language_index_for_path(path)
    if idx < 0 do return ""
    return LANGUAGES[idx].id
}
