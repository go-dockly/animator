package main

// Files: FBX clips straight from a folder (assets/fbx/ by default, or -source=DIR, such
// as a downloaded dataset), without converting them first. The folder is listed
// recursively when the sandbox starts; a file is only read when it is selected. A file
// with several takes gets one row per take once it has been opened.

import "core:fmt"
import "core:slice"
import "core:strings"
import rl "vendor:raylib"

import "anim"
import "fbxclip"

DEFAULT_SOURCE_DIR :: "assets/fbx"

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

// Every .fbx under dir, sorted by path, folders first-come grouped.
list_sources :: proc(dir: string) -> [dynamic]Source_File {
	rows := make([dynamic]Source_File)
	cdir := strings.clone_to_cstring(dir, context.temp_allocator)
	if !rl.DirectoryExists(cdir) do return rows
	files := rl.LoadDirectoryFilesEx(cdir, ".fbx", true)
	defer rl.UnloadDirectoryFiles(files)
	prefix := strings.trim_right(dir, "/\\")
	for i in 0 ..< files.count {
		path := strings.clone(string(files.paths[i]))
		rel := path
		if strings.has_prefix(rel, prefix) do rel = strings.trim_left(rel[len(prefix):], "/\\")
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
	rt, rt_ok := anim.retarget(s.model, src.clip)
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
	case .Chain:
	}
	return nil
}
