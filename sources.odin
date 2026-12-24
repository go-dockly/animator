package main

// Files: FBX clips straight from a folder (assets/game_ready/ by default, or -source=DIR, such
// as a downloaded dataset), without converting them first. The folder is listed
// recursively when the sandbox starts; a file is only read when it is selected. A file
// with several takes gets one row per take once it has been opened.

import "core:fmt"
import "core:os"
import "core:slice"
import "core:strings"

import "anim"
import "fbxclip"

DEFAULT_SOURCE_DIR :: "assets/game_ready"
TAKES_TABLE        :: "assets/takes/cuts.tsv"

Source_File :: struct {
	path:  string, // as opened
	rel:   string, // relative to the source folder
	group: string, // folder part of rel, "" at the top
	label: string, // file name without extension, plus the take's name in multi-take files
	take:  int,
	takes: int,    // 0 until the file has been opened
}

// The selected file, read and retargeted onto the model.
Source_Clip :: struct {
	row:  int, // index into Sandbox.files, -1 if none loaded
	ok:   bool,
	err:  string,
	clip: anim.Clip,
	rt:   anim.Retarget,
	info: fbxclip.Info,
	take: string, // take name
}

// How many files of assets/game_ready/ and cuts of assets/takes/ have no clip yet, and the first of them.
unconverted :: proc(clips: []anim.Clip) -> (n: int, one: string) {
	files := anim.files_list(DEFAULT_SOURCE_DIR, ".fbx", false)
	defer anim.files_destroy(files)
	next: for path in files {
		name := os.stem(path)
		for c in clips do if c.name == name do continue next
		if n == 0 do one = fmt.tprint(name)
		n += 1
	}
	// And of the clips cut out of assets/takes/.
	text, err := os.read_entire_file(TAKES_TABLE, context.temp_allocator)
	if err != nil do return
	cuts, _ := fbxclip.cuts_parse(string(text), context.temp_allocator)
	next_cut: for cut in cuts {
		for c in clips do if c.name == cut.name do continue next_cut
		if n == 0 do one = fmt.tprint(cut.name)
		n += 1
	}
	return
}

// Every .fbx under dir, sorted by path, folders first-come grouped.
list_sources :: proc(dir: string) -> [dynamic]Source_File {
	rows := make([dynamic]Source_File)
	files := anim.files_list(dir, ".fbx", true)
	defer anim.files_destroy(files)
	prefix := strings.trim_right(dir, "/\\")
	for full in files {
		rel := full
		if strings.has_prefix(rel, prefix) do rel = strings.trim_left(rel[len(prefix):], "/\\")
		if strings.has_prefix(rel, TRASH_DIR + "/") || strings.has_prefix(rel, TRASH_DIR + "\\") do continue
		path := strings.clone(full)
		rel = path[len(path) - len(rel):]
		group := ""
		if k := strings.last_index_any(rel, "/\\"); k >= 0 do group = rel[:k]
		base := rel[len(group):]
		base = strings.trim_left(base, "/\\")
		if k := strings.last_index_byte(base, '.'); k > 0 do base = base[:k]
		append(&rows, Source_File{path = path, rel = rel, group = group, label = base})
	}
	slice.sort_by(rows[:], proc(a, b: Source_File) -> bool {
		// Top-level files first, then folder by folder.
		if (a.group == "") != (b.group == "") do return a.group == ""
		if a.group != b.group do return strings.to_lower(a.group, context.temp_allocator) < strings.to_lower(b.group, context.temp_allocator)
		return strings.to_lower(a.label, context.temp_allocator) < strings.to_lower(b.label, context.temp_allocator)
	})
	return rows
}

sources_destroy :: proc(s: ^Sandbox) {
	source_unload(s)
	for r in s.files {
		if r.take == 0 {
			delete(r.path)
		}
		if r.takes > 1 do delete(r.label)
	}
	delete(s.files)
}

@(private = "file")
source_unload :: proc(s: ^Sandbox) {
	src := &s.src
	if src.row >= 0 {
		anim.retarget_destroy(&src.rt)
		anim.clip_destroy(&src.clip)
	}
	delete(src.err)
	delete(src.take)
	src^ = {row = -1}
}

select_file :: proc(s: ^Sandbox, i: int) {
	if s.mode != .File || s.file != i do tune_reset(s)
	s.mode, s.file, s.t, s.held_end = .File, i, 0, 0
	s.playing = true
	if s.src.row == i do return
	source_unload(s)

	row := &s.files[i]
	src := &s.src
	src.row = i
	clip, info, err, ok := fbxclip.load(row.path, row.label, row.take)
	if !ok {
		src.err = strings.clone(err)
		src.row = -1
		return
	}
	src.clip, src.info = clip, info
	src.take = strings.clone(info.take_name)
	rt, rt_ok := anim.retarget(s.model.skeleton, src.clip)
	if !rt_ok {
		anim.clip_destroy(&src.clip)
		src.err = strings.clone("could not retarget onto the model")
		src.row = -1
		return
	}
	src.rt, src.ok = rt, true
	if len(s.clips) == 0 do s.rig.to_world = 1 / rt.correction

	// First time this file is opened: one row per take.
	if row.takes == 0 {
		row.takes = info.takes
		if info.takes > 1 {
			names, _ := fbxclip.take_names(row.path)
			base := row.label
			for k := info.takes - 1; k >= 0; k -= 1 {
				label := fmt.aprintf("%s · %s", base, names[k] if k < len(names) else fmt.tprintf("take %d", k + 1))
				if k == 0 {
					s.files[i].label = label
					s.files[i].takes = info.takes
				} else {
					r := s.files[i]
					r.take, r.label = k, label
					inject_at(&s.files, i + 1, r)
				}
			}
		}
	}
}

// The clip and retarget playing in Clip or File mode, nil in Chain mode or when the
// selected file didn't load.
current_rt :: proc(s: ^Sandbox) -> ^anim.Retarget {
	switch s.mode {
	case .Clip:
		if len(s.rig.rts) == 0 do return nil
		return &s.rig.rts[s.clip]
	case .File:
		if !s.src.ok do return nil
		return &s.src.rt
	case .Chain, .Scene:
	}
	return nil
}

// ---- Sorting a dataset: rename and trash, with undo ----
//
// Renaming moves the file (every take of it) to a new name in the source folder; a
// name with '/' in it is a path from the source folder, so files can be moved into
// chain folders ("ladder_up/10_enter_1"). Trash moves it to _trash/ in the source
// folder, which the listing skips, so nothing is ever deleted. Every change is
// appended to _changes.log in the source folder, and U undoes the last one.

TRASH_DIR :: "_trash"
CHANGES_LOG :: "_changes.log"

File_Op_Kind :: enum {
	Rename,
	Trash,
}

File_Op :: struct {
	kind:     File_Op_Kind,
	from, to: string, // relative to the source folder
}

// Letters, digits, '_', '-', and '/' between parts. Returns why not, or "".
check_file_name :: proc(name: string) -> string {
	if name == "" do return "empty name"
	if name[0] == '/' || name[len(name) - 1] == '/' do return "no '/' at the start or end"
	if strings.contains(name, "//") do return "no empty folder names"
	if strings.has_prefix(name, TRASH_DIR) do return "that's the trash folder"
	for r in name {
		switch r {
		case 'a' ..= 'z', 'A' ..= 'Z', '0' ..= '9', '_', '-', '/':
		case:
			return fmt.tprintf("'%c' not allowed: letters, digits, _ - and / only", r)
		}
	}
	return ""
}

// The file name without folder and extension.
file_stem :: proc(rel: string) -> string {
	base := rel
	if k := strings.last_index_any(base, "/\\"); k >= 0 do base = base[k + 1:]
	if k := strings.last_index_byte(base, '.'); k > 0 do base = base[:k]
	return base
}

@(private = "file")
file_ext :: proc(rel: string) -> string {
	if k := strings.last_index_byte(rel, '.'); k > 0 && !strings.contains_any(rel[k:], "/\\") do return rel[k:]
	return ".fbx"
}

@(private = "file")
abs_path :: proc(s: ^Sandbox, rel: string) -> string {
	return fmt.tprintf("%s/%s", strings.trim_right(s.src_dir, "/\\"), rel)
}

// Move a file within the source folder, creating folders on the way.
@(private = "file")
move_file :: proc(s: ^Sandbox, from, to: string) -> string {
	dst := abs_path(s, to)
	if os.exists(dst) do return fmt.tprintf("%s already exists", to)
	if k := strings.last_index_any(dst, "/\\"); k > 0 {
		if err := os.make_directory_all(dst[:k]); err != nil && !os.is_dir(dst[:k]) {
			return fmt.tprintf("cannot make folder for %s: %v", to, err)
		}
	}
	if err := os.rename(abs_path(s, from), dst); err != nil do return fmt.tprintf("cannot move %s: %v", from, err)
	return ""
}

@(private = "file")
log_change :: proc(s: ^Sandbox, what, from, to: string) {
	path := abs_path(s, CHANGES_LOG)
	old, _ := os.read_entire_file(path, context.temp_allocator)
	line := fmt.tprintf("%s\t%s\t%s\n", what, from, to)
	if err := os.write_entire_file(path, strings.concatenate({string(old), line}, context.temp_allocator)); err != nil {
		fmt.eprintfln("cannot write %s: %v", path, err)
	}
}

@(private = "file")
set_message :: proc(s: ^Sandbox, ok: bool, msg: string) {
	delete(s.edit_msg)
	s.edit_msg = strings.clone(msg)
	s.edit_ok = ok
}

// List the folder again and select the row whose file is `rel` (its first take), or
// row `fallback` if it's gone.
@(private = "file")
sources_reload :: proc(s: ^Sandbox, rel: string, fallback: int) {
	keep := strings.clone(rel, context.temp_allocator)
	tune_reset(s)
	sources_destroy(s)
	s.files = list_sources(s.src_dir)
	s.src = {row = -1}
	s.rename_row = -1
	if len(s.files) == 0 do return
	for r, i in s.files do if r.rel == keep && r.take == 0 {
		select_file(s, i)
		return
	}
	select_file(s, clamp(fallback, 0, len(s.files) - 1))
}

// Rename the selected file to `name` (no extension; '/' makes it a path from the
// source folder).
file_rename :: proc(s: ^Sandbox, typed: string) {
	if s.mode != .File || s.file < 0 || s.file >= len(s.files) do return
	name := strings.trim_space(typed)
	if msg := check_file_name(name); msg != "" {
		set_message(s, false, msg)
		return
	}
	row := s.files[s.file]
	to := name if strings.contains(name, "/") else (fmt.tprintf("%s/%s", row.group, name) if row.group != "" else name)
	to = fmt.tprintf("%s%s", to, file_ext(row.rel))
	if to == row.rel do return
	from := strings.clone(row.rel, context.temp_allocator)
	if msg := move_file(s, from, to); msg != "" {
		set_message(s, false, msg)
		return
	}
	log_change(s, "rename", from, to)
	append(&s.undo, File_Op{.Rename, strings.clone(from), strings.clone(to)})
	set_message(s, true, fmt.tprintf("renamed to %s", to))
	sources_reload(s, to, s.file)
}

// Move the selected file to the trash folder and select the next one.
file_trash :: proc(s: ^Sandbox) {
	if s.mode != .File || s.file < 0 || s.file >= len(s.files) do return
	row := s.files[s.file]
	from := strings.clone(row.rel, context.temp_allocator)
	to := fmt.tprintf("%s/%s", TRASH_DIR, from)
	for n := 2; os.exists(abs_path(s, to)); n += 1 {
		to = fmt.tprintf("%s/%s_%d%s", TRASH_DIR, from[:len(from) - len(file_ext(from))], n, file_ext(from))
	}
	if msg := move_file(s, from, to); msg != "" {
		set_message(s, false, msg)
		return
	}
	log_change(s, "trash", from, to)
	append(&s.undo, File_Op{.Trash, strings.clone(from), strings.clone(to)})
	set_message(s, true, fmt.tprintf("trashed %s", from))
	// The next file: the first row after this file's takes.
	next := s.file
	for next > 0 && s.files[next - 1].path == row.path do next -= 1
	sources_reload(s, "", next)
}

// Undo the last rename or trash.
file_undo :: proc(s: ^Sandbox) {
	if len(s.undo) == 0 {
		set_message(s, false, "nothing to undo")
		return
	}
	op := pop(&s.undo)
	defer {
		delete(op.from)
		delete(op.to)
	}
	if msg := move_file(s, op.to, op.from); msg != "" {
		set_message(s, false, msg)
		return
	}
	log_change(s, "undo", op.to, op.from)
	set_message(s, true, fmt.tprintf("undid %s of %s", "rename" if op.kind == .Rename else "trash", op.from))
	sources_reload(s, op.from, s.file)
}
