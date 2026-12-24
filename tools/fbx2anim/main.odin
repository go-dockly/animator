// fbx2anim converts Mixamo / Meshy FBX animation clips into `.anim` files.
//
//     odin run tools/fbx2anim -- assets/game_ready assets/anims
//
// Then the clips cut out of long takes: each line of takes/cuts.tsv beside the input folder
// (assets/takes/cuts.tsv) is one (fbxclip/cut.odin).
//
// Every .fbx in the input folder becomes <name>.anim in the output folder; a file
// with several takes becomes one <name>_<take>.anim per take. Reading the FBX is
// fbxclip.load (shared with the sandbox, which plays FBX files directly); writing is
// anim.clip_save. An .anim holds the clip's skeleton (bone names, rest pose) and, per
// frame, each bone's world-space pose: Y-up, metres, with the clip's horizontal travel
// split off into a separate root-motion track. No mesh, no character: the game
// retargets the clip onto any character whose bones share the same names
// (see anim/retarget.odin), so one clip serves every character. Bones of other
// skeletons (Unreal, CMU, Biped, Rokoko) are renamed to Mixamo's (anim/bones.odin).
//
// File layout (little-endian), version 1:
//     "ANIM" u32 version, f32 fps, u32 frame_count, u32 bone_count, u32 flags
//     flags: bit 0 the loop test ran, bit 1 the clip loops (anim.CLIP_FLAG_*). Files
//     from before the loop bit have 0 there; anim.Clip.loop reads them as .Unknown.
//     bone_count  x { [32]u8 name, i32 parent, f32 rest[7] }      // rest: tx ty tz qx qy qz qw
//     frame_count x { f32 root[3] }                                 // root motion, metres
//     frame_count x bone_count x { f32 pose[7] }                    // world pose, root motion removed
package fbx2anim

import "core:fmt"
import "core:os"
import "core:strings"

import "../../anim"
import "../../fbxclip"

// Convert every take of one file in which something moves. Returns how many takes
// converted and failed.
convert :: proc(in_path, out_dir, stem: string) -> (ok, failed: int) {
	Take :: struct {
		clip: anim.Clip,
		info: fbxclip.Info,
		take: int,
	}
	moving := make([dynamic]Take, context.temp_allocator)
	defer for &m in moving do anim.clip_destroy(&m.clip)
	for take := 0; ; take += 1 {
		clip, info, err, loaded := fbxclip.load(in_path, stem, take)
		if !loaded {
			if take == 0 {
				fmt.eprintfln("%s: %s, skipped", in_path, err)
				failed += 1
			}
			break
		}
		append(&moving, Take{clip, info, take})
		if take + 1 >= info.takes do break
	}
	// Drop takes in which nothing moves (Mixamo files can carry an empty "Take 001"
	// beside the real one), unless nothing moves anywhere: then it's a held pose.
	any_moving := false
	for m in moving do if !m.info.still do any_moving = true
	if any_moving {
		for i := len(moving) - 1; i >= 0; i -= 1 {
			if !moving[i].info.still do continue
			fmt.printfln("%s: take %q doesn't move, skipped", in_path, moving[i].info.take_name)
			anim.clip_destroy(&moving[i].clip)
			ordered_remove(&moving, i)
		}
	} else if len(moving) > 1 {
		for i in 1 ..< len(moving) do anim.clip_destroy(&moving[i].clip)
		resize(&moving, 1)
	}

	for m in moving {
		clip, info := m.clip, m.info
		name := stem
		if len(moving) > 1 {
			slug := fbxclip.take_slug(info.take_name, context.temp_allocator)
			name = fmt.tprintf("%s_%s", stem, slug if slug != "" else fmt.tprintf("%d", m.take + 1))
		}
		out_path := fmt.tprintf("%s/%s.anim", out_dir, name)
		if !anim.clip_save(clip, out_path) {
			failed += 1
			continue
		}
		ok += 1
		travel := clip.root_motion[clip.frame_count - 1]
		fmt.printfln("%-28s %4d frames @ %2.0f fps, %3d bones, travel (%.2f, %.2f) m%s%s%s",
			out_path, clip.frame_count, clip.fps, len(clip.bones), travel.x, travel.z, ", pose (nothing moves)" if info.still else "" if info.loops else ", one-shot",
			fmt.tprintf(", %d bones renamed", info.renamed) if info.renamed > 0 else "",
			fmt.tprintf(", %d T-pose frame%s cut", info.tpose, "" if info.tpose == 1 else "s") if info.tpose > 0 else "",
			", rest pose from the skin" if info.bound else "")
		if info.core < len(anim.MIXAMO_CORE) {
			fmt.eprintfln("%s: only %d of %d core Mixamo bones found; it will retarget partly", out_path, info.core, len(anim.MIXAMO_CORE))
		}
	}
	return
}

// The clips of a folder of long takes, by its cuts.tsv. No such folder, none.
cut_takes :: proc(folder, out_dir: string) -> (ok, failed: int) {
	dir := strings.clone(folder)
	defer delete(dir)
	text, read_err := os.read_entire_file(fmt.tprintf("%s/cuts.tsv", dir), context.allocator)
	if read_err != nil do return
	defer delete(text)
	cuts, err := fbxclip.cuts_parse(string(text))
	defer delete(cuts)
	if err != "" {
		fmt.eprintfln("%s/cuts.tsv: %s", dir, err)
		failed += 1
	}
	take: anim.Clip // the one read last: a table sorted by take reads each once
	defer anim.clip_destroy(&take)
	for c in cuts {
		free_all(context.temp_allocator)
		if take.name != c.take {
			anim.clip_destroy(&take)
			load_err: string
			loaded: bool
			take, _, load_err, loaded = fbxclip.load(fmt.tprintf("%s/%s.fbx", dir, c.take), c.take)
			if !loaded {
				fmt.eprintfln("%s: %s.fbx: %s", c.name, c.take, load_err)
				failed += 1
				continue
			}
		}
		clip, info, why := fbxclip.cut(take, c.name, c.from, c.to, c.loop)
		defer anim.clip_destroy(&clip)
		out_path := fmt.tprintf("%s/%s.anim", out_dir, c.name)
		if why != "" || !anim.clip_save(clip, out_path) {
			fmt.eprintfln("%s: %s: %s", c.name, c.take, why)
			failed += 1
			continue
		}
		ok += 1
		fmt.printfln("%-28s %4d frames @ %2.0f fps, %.2f - %.2f s of %s%s", out_path, clip.frame_count, clip.fps, info.from, info.to, c.take,
			fmt.tprintf(", closed %.0f cm apart", info.gap * 100) if c.loop else "")
	}
	return
}

main :: proc() {
	if len(os.args) != 3 {
		fmt.eprintln("usage: odin run tools/fbx2anim -- <fbx folder> <output folder>")
		os.exit(1)
	}
	in_dir, out_dir := os.args[1], os.args[2]

	if !os.is_dir(in_dir) {
		fmt.eprintfln("input folder %s not found", in_dir)
		os.exit(1)
	}
	if !os.is_dir(out_dir) do os.make_directory_all(out_dir)

	files := anim.files_list(in_dir, ".fbx")
	defer anim.files_destroy(files)

	ok, failed := 0, 0
	for path in files {
		k, f := convert(path, out_dir, os.stem(path))
		ok += k
		failed += f
		free_all(context.temp_allocator)
	}
	k, f := cut_takes(fmt.tprintf("%s/../takes", in_dir), out_dir)
	ok += k
	failed += f
	fmt.printfln("converted %d clip(s), %d failed", ok, failed)
	if failed > 0 {
		os.exit(1)
	}
}
