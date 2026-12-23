package anim

import "core:os"
import "core:slice"
import "core:strings"

// Every file in a folder whose name ends in `ext` (".fbx", any case), and with
// `subfolders` in those below it, sorted; the folder's own path in front. Paths and
// slice are the caller's (files_destroy). Nothing if there is no such folder.
files_list :: proc(folder, ext: string, subfolders := false, allocator := context.allocator) -> []string {
	add :: proc(out: ^[dynamic]string, folder, ext: string, subfolders: bool) {
		infos, err := os.read_all_directory_by_path(folder, context.allocator)
		if err != nil do return
		defer os.file_info_slice_delete(infos, context.allocator)
		for f in infos {
			path := strings.concatenate({strings.trim_right(folder, "/\\"), "/", f.name})
			dir := f.type == .Directory || (f.type == .Symlink && os.is_dir(path))
			tail := f.name[max(len(f.name) - len(ext), 0):]
			if !dir && strings.equal_fold(tail, ext) {
				append(out, path)
				continue
			}
			if dir && subfolders do add(out, path, ext, true)
			delete(path)
		}
	}
	context.allocator = allocator
	out := make([dynamic]string)
	add(&out, folder, ext, subfolders)
	shrink(&out)
	slice.sort(out[:])
	return out[:]
}

files_destroy :: proc(files: []string, allocator := context.allocator) {
	for f in files do delete(f, allocator)
	delete(files, allocator)
}
