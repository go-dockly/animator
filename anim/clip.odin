// Package anim loads `.anim` clips (made by tools/fbx2anim) and retargets them
// onto any raylib model whose skeleton uses the same bone names.
package anim

import "core:fmt"
import "core:math"
import "core:slice"
import "core:strings"
import rl "vendor:raylib"

FORMAT_VERSION :: 1

// A bone pose in clip space: Y-up, metres, character facing +Z.
Pose :: struct {
	t: [3]f32,
	r: quaternion128,
}

Clip_Bone :: struct {
	name:   string, // without "mixamorig:"-style prefix
	parent: int,    // index into Clip.bones, -1 for the root
	rest:   Pose,   // world-space rest (T-)pose
}

// Whether a clip's last pose matches its first, as fbx2anim measured it (fbxclip's
// loop test). Files written before the converter stored it read as .Unknown.
Clip_Loop :: enum u8 {
	Unknown,
	Once,
	Loops,
}

// Bits of the header's flags word (was "reserved", always 0 before).
CLIP_FLAG_LOOP_TESTED :: 1 << 0 // the converter ran the loop test; CLIP_FLAG_LOOPS is its answer
CLIP_FLAG_LOOPS       :: 1 << 1

Clip :: struct {
	name:        string,
	fps:         f32,
	frame_count: int,
	bones:       []Clip_Bone,
	root_motion: [][3]f32, // per frame: horizontal travel since frame 0, metres
	frames:      []Pose,   // frame_count * len(bones) world poses, root motion removed
	loop:        Clip_Loop,
	// Per frame: heading turned since frame 0, radians about +Y (positive towards +X), the
	// turn clip_extract_turn took out of the bones. nil for clips that weren't.
	root_yaw:    []f32,
	legs:        int, // 1 + the index of the clip whose hips and legs this one plays on (clip_legs), 0 for its own; not saved
}

clip_duration :: proc(c: Clip) -> f32 {
	return f32(c.frame_count - 1) / c.fps
}

// The clip's travel speed in metres per second (0 for in-place clips).
clip_speed :: proc(c: Clip) -> f32 {
	d := c.root_motion[c.frame_count - 1]
	return math.sqrt(d.x * d.x + d.z * d.z) / clip_duration(c)
}

@(private)
Reader :: struct {
	data: []u8,
	off:  int,
	ok:   bool,
}

@(private)
read_u32 :: proc(r: ^Reader) -> u32 {
	if r.off + 4 > len(r.data) {
		r.ok = false
		return 0
	}
	b := r.data[r.off:]
	r.off += 4
	return u32(b[0]) | u32(b[1]) << 8 | u32(b[2]) << 16 | u32(b[3]) << 24
}

@(private)
read_f32 :: proc(r: ^Reader) -> f32 {
	return transmute(f32)read_u32(r)
}

@(private)
read_pose :: proc(r: ^Reader) -> Pose {
	p: Pose
	p.t = {read_f32(r), read_f32(r), read_f32(r)}
	x, y, z, w := read_f32(r), read_f32(r), read_f32(r), read_f32(r)
	p.r = quaternion(w = w, x = x, y = y, z = z)
	return p
}

// Loads one .anim file. Free with clip_destroy.
clip_load :: proc(path: string, allocator := context.allocator) -> (clip: Clip, ok: bool) {
	context.allocator = allocator
	cpath := strings.clone_to_cstring(path, context.temp_allocator)

	size: i32
	data := rl.LoadFileData(cpath, &size)
	if data == nil {
		fmt.eprintfln("anim: cannot read %s", path)
		return {}, false
	}
	defer rl.UnloadFileData(data)

	r := Reader{data = data[:size], ok = true}
	if size < 24 || string(r.data[:4]) != "ANIM" {
		fmt.eprintfln("anim: %s is not an .anim file", path)
		return {}, false
	}
	r.off = 4
	if version := read_u32(&r); version != FORMAT_VERSION {
		fmt.eprintfln("anim: %s is not a version %d .anim file", path, FORMAT_VERSION)
		return {}, false
	}
	clip.fps = read_f32(&r)
	clip.frame_count = int(read_u32(&r))
	nb := int(read_u32(&r))
	flags := read_u32(&r)
	if flags & CLIP_FLAG_LOOP_TESTED != 0 {
		clip.loop = .Loops if flags & CLIP_FLAG_LOOPS != 0 else .Once
	}
	if !r.ok || clip.fps <= 0 || clip.frame_count < 2 || nb <= 0 || nb > 256 ||
	   len(r.data) != 24 + nb * 64 + clip.frame_count * 12 + clip.frame_count * nb * 28 {
		fmt.eprintfln("anim: %s is truncated or corrupt", path)
		return {}, false
	}

	clip.name = strings.clone(string(rl.GetFileNameWithoutExt(cpath)))
	clip.bones = make([]Clip_Bone, nb)
	for &b in clip.bones {
		name := strings.truncate_to_byte(string(r.data[r.off:r.off + 32]), 0)
		b.name = strings.clone(name)
		r.off += 32
		b.parent = int(cast(i32)read_u32(&r))
		b.rest = read_pose(&r)
	}
	clip.root_motion = make([][3]f32, clip.frame_count)
	for &m in clip.root_motion {
		m = {read_f32(&r), read_f32(&r), read_f32(&r)}
	}
	clip.frames = make([]Pose, clip.frame_count * nb)
	for &p in clip.frames {
		p = read_pose(&r)
	}
	return clip, r.ok
}

// Writes a clip as an .anim file, the format clip_load reads. Bone names are cut to
// 31 bytes.
clip_save :: proc(clip: Clip, path: string) -> bool {
	nb, nf := len(clip.bones), clip.frame_count
	buf := make([dynamic]u8, 0, 24 + nb * 64 + nf * 12 + nf * nb * 28, context.temp_allocator)
	put_u32 :: proc(buf: ^[dynamic]u8, v: u32) {
		b := transmute([4]u8)v
		append(buf, ..b[:])
	}
	put_f32 :: proc(buf: ^[dynamic]u8, v: f32) {put_u32(buf, transmute(u32)v)}
	put_pose :: proc(buf: ^[dynamic]u8, p: Pose) {
		for c in p.t do put_f32(buf, c)
		put_f32(buf, p.r.x)
		put_f32(buf, p.r.y)
		put_f32(buf, p.r.z)
		put_f32(buf, p.r.w)
	}

	append(&buf, "ANIM")
	put_u32(&buf, FORMAT_VERSION)
	put_f32(&buf, clip.fps)
	put_u32(&buf, u32(nf))
	put_u32(&buf, u32(nb))
	flags: u32
	switch clip.loop {
	case .Unknown:
	case .Once:  flags |= CLIP_FLAG_LOOP_TESTED
	case .Loops: flags |= CLIP_FLAG_LOOP_TESTED | CLIP_FLAG_LOOPS
	}
	put_u32(&buf, flags)
	for b in clip.bones {
		name: [32]u8
		copy(name[:31], b.name)
		append(&buf, ..name[:])
		put_u32(&buf, u32(i32(b.parent)))
		put_pose(&buf, b.rest)
	}
	for m in clip.root_motion do for c in m do put_f32(&buf, c)
	for p in clip.frames do put_pose(&buf, p)

	if !rl.SaveFileData(strings.clone_to_cstring(path, context.temp_allocator), raw_data(buf), i32(len(buf))) {
		fmt.eprintfln("anim: cannot write %s", path)
		return false
	}
	return true
}

clip_destroy :: proc(clip: ^Clip, allocator := context.allocator) {
	context.allocator = allocator
	for b in clip.bones do delete(b.name)
	delete(clip.bones)
	delete(clip.root_motion)
	delete(clip.root_yaw)
	delete(clip.frames)
	delete(clip.name)
	clip^ = {}
}

// Loads every .anim in a folder, sorted by name.
clip_load_folder :: proc(folder: string, allocator := context.allocator) -> [dynamic]Clip {
	clips := make([dynamic]Clip, allocator)
	files := rl.LoadDirectoryFilesEx(strings.clone_to_cstring(folder, context.temp_allocator), ".anim", false)
	defer rl.UnloadDirectoryFiles(files)
	for i in 0 ..< files.count {
		if c, ok := clip_load(string(files.paths[i]), allocator); ok {
			append(&clips, c)
		}
	}
	// insertion sort by name: a few dozen clips
	for i in 1 ..< len(clips) {
		for j := i; j > 0 && clips[j].name < clips[j - 1].name; j -= 1 {
			clips[j], clips[j - 1] = clips[j - 1], clips[j]
		}
	}
	return clips
}

// Move the root bone's net vertical travel into the root-motion track, the way the
// converter does for horizontal travel. For clips where the whole body really rises or
// drops (ladders, climbing, stairs, jumping down), so they loop and chain in place.
// Don't use it on clips that only bend the legs (kneel_unarmed_to_stand_1, lie_unarmed_to_stand_2): there the
// feet stay on the ground and the root must not move. Call before retarget.
clip_extract_vertical :: proc(clip: ^Clip) {
	nb := len(clip.bones)
	nf := clip.frame_count
	if nb == 0 || nf < 2 do return
	root := 0
	for b, i in clip.bones {
		if b.parent < 0 {
			root = i
			break
		}
	}
	rise := clip.frames[(nf - 1) * nb + root].t.y - clip.frames[root].t.y
	for f in 0 ..< nf {
		dy := rise * f32(f) / f32(nf - 1)
		clip.root_motion[f].y += dy
		for i in 0 ..< nb do clip.frames[f * nb + i].t.y -= dy
	}
}

// Play the clip backwards: the last frame first, travelling and turning the other way. A
// crawl back becomes a crawl forward, getting up becomes lying down. Fine for slow moves
// without weight behind them; a jump or a fall backwards looks like film run in reverse.
clip_reverse :: proc(clip: ^Clip) {
	nb, nf := len(clip.bones), clip.frame_count
	if nf < 2 do return
	for f in 0 ..< nf / 2 {
		a, b := clip.frames[f * nb:(f + 1) * nb], clip.frames[(nf - 1 - f) * nb:(nf - f) * nb]
		for i in 0 ..< nb do a[i], b[i] = b[i], a[i]
	}
	end := clip.root_motion[nf - 1]
	slice.reverse(clip.root_motion)
	for &m in clip.root_motion do m -= end
	if clip.root_yaw != nil {
		turned := clip.root_yaw[nf - 1]
		slice.reverse(clip.root_yaw)
		for &y in clip.root_yaw do y -= turned
	}
}
