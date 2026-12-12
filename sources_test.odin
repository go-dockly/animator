package main

import "core:os"
import "core:strings"
import "core:testing"
import rl "vendor:raylib"

// A temporary source folder holding copies of one game_ready clip (whichever comes
// first: the clips get renamed, the test shouldn't care).
@(private = "file")
make_source :: proc(t: ^testing.T, dir: string, names: []string) -> bool {
	os.remove_all(dir)
	if os.make_directory_all(strings.concatenate({dir, "/FBX"}, context.temp_allocator)) != nil do return false
	files := rl.LoadDirectoryFilesEx("assets/game_ready", ".fbx", false)
	defer rl.UnloadDirectoryFiles(files)
	if !testing.expect(t, files.count > 0, "no clips in assets/game_ready") do return false
	data, err := os.read_entire_file(string(files.paths[0]), context.temp_allocator)
	if !testing.expect(t, err == nil, "sample missing") do return false
	for n in names {
		if os.write_entire_file(strings.concatenate({dir, "/FBX/", n, ".fbx"}, context.temp_allocator), data) != nil do return false
	}
	return true
}

@(private = "file")
rels :: proc(s: ^Sandbox) -> string {
	b := strings.builder_make(context.temp_allocator)
	for r in s.files do strings.write_string(&b, strings.concatenate({r.rel, " "}, context.temp_allocator))
	return strings.to_string(b)
}

@(test)
rename_trash_and_undo :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	DIR :: "/tmp/animator_sources_test"
	dir := DIR
	if !make_source(t, dir, {"a", "b", "c"}) do return
	defer os.remove_all(dir)

	s: Sandbox
	s.src_dir = dir
	s.files = list_sources(dir)
	s.src.row = -1
	s.rename_row = -1
	defer {
		sources_destroy(&s)
		for op in s.undo {
			delete(op.from)
			delete(op.to)
		}
		delete(s.undo)
		delete(s.edit_msg)
	}
	testing.expect_value(t, rels(&s), "FBX/a.fbx FBX/b.fbx FBX/c.fbx ")
	select_file(&s, 1)

	// Rename in place, and the selection follows the file.
	file_rename(&s, "walk_fwd_1")
	testing.expect(t, s.edit_ok, s.edit_msg)
	testing.expect_value(t, rels(&s), "FBX/a.fbx FBX/c.fbx FBX/walk_fwd_1.fbx ")
	testing.expect_value(t, s.files[s.file].rel, "FBX/walk_fwd_1.fbx")
	testing.expect(t, os.exists(DIR + "/FBX/walk_fwd_1.fbx") && !os.exists(DIR + "/FBX/b.fbx"))

	// A path moves it into a (new) chain folder.
	file_rename(&s, "ladder_up/10_enter_1")
	testing.expect(t, s.edit_ok, s.edit_msg)
	testing.expect_value(t, s.files[s.file].rel, "ladder_up/10_enter_1.fbx")

	// Bad names and clashes are refused and change nothing.
	file_rename(&s, "bad name")
	testing.expect(t, !s.edit_ok)
	select_file(&s, 0) // FBX/a
	file_rename(&s, "c")
	testing.expect(t, !s.edit_ok, "renaming onto an existing file must fail")
	testing.expect(t, os.exists(DIR + "/FBX/a.fbx"))

	// Trash: the file leaves the listing, the next one is selected.
	file_trash(&s)
	testing.expect(t, s.edit_ok, s.edit_msg)
	testing.expect_value(t, rels(&s), "FBX/c.fbx ladder_up/10_enter_1.fbx ")
	testing.expect_value(t, s.files[s.file].rel, "FBX/c.fbx")
	testing.expect(t, os.exists(DIR + "/_trash/FBX/a.fbx"))

	// Undo, newest first.
	file_undo(&s)
	testing.expect_value(t, rels(&s), "FBX/a.fbx FBX/c.fbx ladder_up/10_enter_1.fbx ")
	testing.expect_value(t, s.files[s.file].rel, "FBX/a.fbx")
	file_undo(&s)
	file_undo(&s)
	testing.expect_value(t, rels(&s), "FBX/a.fbx FBX/b.fbx FBX/c.fbx ")
	file_undo(&s)
	testing.expect(t, !s.edit_ok, "nothing left to undo")

	log, _ := os.read_entire_file(DIR + "/_changes.log", context.temp_allocator)
	testing.expect_value(t, strings.count(string(log), "\n"), 6) // 2 renames, 1 trash, 3 undos
}

@(test)
file_names_are_checked :: proc(t: ^testing.T) {
	testing.expect_value(t, check_file_name("prone_rifle_crawl_fwd_1"), "")
	testing.expect_value(t, check_file_name("ladder_up/10_enter_1"), "")
	testing.expect(t, check_file_name("") != "")
	testing.expect(t, check_file_name("a b") != "")
	testing.expect(t, check_file_name("/abs") != "")
	testing.expect(t, check_file_name("x//y") != "")
	testing.expect(t, check_file_name("_trash/x") != "")
	testing.expect(t, check_file_name("über") != "")
}
