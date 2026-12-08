// fbx2anim converts Mixamo / Meshy FBX animation clips into `.anim` files.
//
//     odin run tools/fbx2anim -- assets/fbx assets/anims
//
// Every .fbx in the input folder becomes <name>.anim in the output folder.
// An .anim holds the clip's skeleton (bone names, rest pose) and, per frame,
// each bone's world-space pose: Y-up, metres, with the clip's horizontal travel
// split off into a separate root-motion track (root_track: a straight line for
// loops, the hips' smoothed path for one-shots). No mesh, no character: the game
// retargets the clip onto any character whose bones share the same names
// (see anim/retarget.odin), so one clip serves every character.
//
// File layout (little-endian), version 1:
//     "ANIM" u32 version, f32 fps, u32 frame_count, u32 bone_count, u32 reserved
//     bone_count  x { [32]u8 name, i32 parent, f32 rest[7] }      // rest: tx ty tz qx qy qz qw
//     frame_count x { f32 root[3] }                                 // root motion, metres
//     frame_count x bone_count x { f32 pose[7] }                    // world pose, root motion removed
package fbx2anim

import "core:fmt"
import "core:math"
import "core:os"
import "core:strings"
import rl "vendor:raylib"

import fbx "../../ufbx"

FORMAT_VERSION :: 1
MAX_BONES :: 256
NAME_LEN :: 32

Q :: [4]f64 // x, y, z, w
V :: [3]f64

qmul :: proc(a, b: Q) -> Q {
	return {
		a.w*b.x + a.x*b.w + a.y*b.z - a.z*b.y,
		a.w*b.y - a.x*b.z + a.y*b.w + a.z*b.x,
		a.w*b.z + a.x*b.y - a.y*b.x + a.z*b.w,
		a.w*b.w - a.x*b.x - a.y*b.y - a.z*b.z,
	}
}

qrot :: proc(q: Q, v: V) -> V {
	p := qmul(qmul(q, Q{v.x, v.y, v.z, 0}), Q{-q.x, -q.y, -q.z, q.w})
	return {p.x, p.y, p.z}
}

Xform :: struct {
	t: V,
	r: Q,
	s: V,
}

// World transform of a node: its local transform (rest or animated at `time`)
// composed with every ancestor's, up to the scene root.
world_of :: proc(anim: ^fbx.Anim, n: ^fbx.Node, time: f64, animated: bool) -> Xform {
	l := fbx.evaluate_transform(anim, n, time) if animated else n.local_transform
	x := Xform{t = l.translation, r = l.rotation, s = l.scale}
	if n.parent == nil {
		return x
	}
	p := world_of(anim, n.parent, time, animated)
	return Xform{t = p.t + qrot(p.r, x.t * p.s), r = qmul(p.r, x.r), s = p.s * x.s}
}

// "mixamorig:LeftArm" and "mixamorig1:LeftArm" both become "LeftArm".
strip_prefix :: proc(name: string) -> string {
	if i := strings.last_index_byte(name, ':'); i >= 0 {
		return name[i + 1:]
	}
	return name
}

put_u32 :: proc(buf: ^[dynamic]u8, v: u32) {
	b := transmute([4]u8)v
	append(buf, ..b[:])
}
put_i32 :: proc(buf: ^[dynamic]u8, v: i32) {
	b := transmute([4]u8)v
	append(buf, ..b[:])
}
put_f32 :: proc(buf: ^[dynamic]u8, v: f32) {
	b := transmute([4]u8)v
	append(buf, ..b[:])
}

Pose :: struct {
	t: V,
	r: Q,
}

convert :: proc(in_path: string, out_path: string) -> bool {
	opts := fbx.Load_Opts{}
	err := fbx.Error{}
	scene := fbx.load_file(strings.clone_to_cstring(in_path, context.temp_allocator), &opts, &err)
	if scene == nil {
		fmt.eprintfln("%s: %s", in_path, err.description.data)
		return false
	}
	defer fbx.free_scene(scene)

	if scene.anim_stacks.count == 0 {
		fmt.eprintfln("%s: no animation in file, skipped", in_path)
		return false
	}
	stack := scene.anim_stacks.data[0]

	// Bring everything to Y-up metres.
	basis := Q{0, 0, 0, 1}
	#partial switch scene.settings.axes.up {
	case .POSITIVE_Y:
	case .POSITIVE_Z:
		basis = Q{-math.SQRT_TWO / 2, 0, 0, math.SQRT_TWO / 2} // -90 deg around X: +Z up -> +Y up
	case:
		fmt.eprintfln("%s: up axis %v not handled, assuming +Y", in_path, scene.settings.axes.up)
	}
	unit := scene.settings.unit_meters
	if unit <= 0 {
		unit = 0.01
	}

	// Bones: every node with a bone attribute (FBX "LimbNode").
	bones := make([dynamic]^fbx.Node, 0, 128, context.temp_allocator)
	for i in 0 ..< scene.nodes.count {
		n := scene.nodes.data[i]
		if n.bone != nil && len(bones) < MAX_BONES {
			append(&bones, n)
		}
	}
	if len(bones) == 0 {
		fmt.eprintfln("%s: no bones in file, skipped", in_path)
		return false
	}
	nb := len(bones)
	parents := make([]i32, nb, context.temp_allocator)
	for b, i in bones {
		parents[i] = -1
		for a := b.parent; a != nil && parents[i] < 0; a = a.parent {
			for other, j in bones {
				if other == a {
					parents[i] = i32(j)
					break
				}
			}
		}
	}
	root_bone := 0
	for p, i in parents {
		if p < 0 {
			root_bone = i
			break
		}
	}

	fps := scene.settings.frames_per_second
	if fps <= 0 {
		fps = 30
	}
	duration := stack.time_end - stack.time_begin
	nf := max(int(math.round(duration * fps)) + 1, 2)

	to_pose :: proc(x: Xform, basis: Q, unit: f64) -> Pose {
		return Pose{t = qrot(basis, x.t) * unit, r = qmul(basis, x.r)}
	}

	// Sample world poses.
	frames := make([]Pose, nf * nb, context.temp_allocator)
	for f in 0 ..< nf {
		t := min(stack.time_begin + f64(f) / fps, stack.time_end)
		for b, i in bones {
			p := to_pose(world_of(&stack.anim, b, t, true), basis, unit)
			if f > 0 {
				// Keep quaternions in the same hemisphere as the previous frame so they interpolate the short way.
				prev := frames[(f - 1) * nb + i].r
				if prev.x * p.r.x + prev.y * p.r.y + prev.z * p.r.z + prev.w * p.r.w < 0 {
					p.r = -p.r
				}
			}
			frames[f * nb + i] = p
		}
	}

	// Root motion: the root bone's horizontal travel split off the bones (see
	// root_track). What's left stays on the bones, so pose + root motion reproduces
	// the original clip exactly.
	root, loops := root_track(frames, nf, nb, root_bone, fps)
	for f in 0 ..< nf {
		for i in 0 ..< nb {
			frames[f * nb + i].t -= root[f]
		}
	}

	// Write.
	buf := make([dynamic]u8, 0, 24 + nb * 64 + nf * 12 + nf * nb * 28, context.temp_allocator)
	append(&buf, "ANIM")
	put_u32(&buf, FORMAT_VERSION)
	put_f32(&buf, f32(fps))
	put_u32(&buf, u32(nf))
	put_u32(&buf, u32(nb))
	put_u32(&buf, 0)
	for b, i in bones {
		name: [NAME_LEN]u8
		copy(name[:NAME_LEN - 1], strip_prefix(string(b.element.name.data)))
		append(&buf, ..name[:])
		put_i32(&buf, parents[i])
		rest := to_pose(world_of(&stack.anim, b, 0, false), basis, unit)
		for c in rest.t do put_f32(&buf, f32(c))
		for c in rest.r do put_f32(&buf, f32(c))
	}
	for r in root {
		for c in r do put_f32(&buf, f32(c))
	}
	for p in frames {
		for c in p.t do put_f32(&buf, f32(c))
		for c in p.r do put_f32(&buf, f32(c))
	}
	if !rl.SaveFileData(strings.clone_to_cstring(out_path, context.temp_allocator), raw_data(buf), i32(len(buf))) {
		fmt.eprintfln("%s: could not write", out_path)
		return false
	}

	travel := root[nf - 1]
	fmt.printfln("%-28s %4d frames @ %2.0f fps, %3d bones, travel (%.2f, %.2f) m%s",
		out_path, nf, fps, nb, travel.x, travel.z, "" if loops else ", one-shot")
	return true
}

LOOP_DEGREES :: 5     // a clip whose last pose is this close to its first (mean bone angle) loops
SMOOTH_SECONDS :: 0.15 // window of the travel curve's smoothing in one-shot clips
MIN_TRAVEL :: 0.05    // metres: less net travel than this counts as none

// The root-motion track: the root bone's horizontal travel, frame by frame. Its net
// travel (first frame to last) is always exact; how it gets there depends on the clip.
//
// A loop (run, walk, strafe: the last pose matches the first) travels in a straight
// line at constant speed, so a character driven by it keeps an even pace and the
// stride's bob and sway stay on the bones.
//
// A one-shot (run_stop, walk_start, jump_down, fall_roll) follows the hips along its
// direction of travel, smoothed over SMOOTH_SECONDS so single steps don't jerk it: the
// root slows down and speeds up with the body. Spread evenly instead, run_stop's root
// would move at 0.9 m/s while the body brakes from 3.3 m/s, and the difference would
// sit in the pose, where crossfades into and out of the clip show it. Sideways
// movement off the line of travel stays on the bones either way.
root_track :: proc(frames: []Pose, nf, nb, root_bone: int, fps: f64) -> (root: []V, loops: bool) {
	root = make([]V, nf, context.temp_allocator)
	first := frames[root_bone].t
	last := frames[(nf - 1) * nb + root_bone].t
	net := [2]f64{last.x - first.x, last.z - first.z}
	dist := math.sqrt(net.x * net.x + net.y * net.y)

	// Loop test: the mean angle between each bone's first and last rotation.
	angle: f64 = 0
	for b in 0 ..< nb {
		q0, q1 := frames[b].r, frames[(nf - 1) * nb + b].r
		d := abs(q0.x * q1.x + q0.y * q1.y + q0.z * q1.z + q0.w * q1.w)
		angle += 2 * math.acos(min(d, 1))
	}
	loops = math.to_degrees(angle / f64(nb)) < LOOP_DEGREES

	if loops || dist < MIN_TRAVEL {
		for f in 0 ..< nf {
			k := f64(f) / f64(nf - 1)
			root[f] = V{net.x * k, 0, net.y * k}
		}
		return
	}

	// Distance along the line of travel, per frame, then a moving average whose
	// window shrinks towards the ends so the first and last frame stay exact.
	dir := net / dist
	along := make([]f64, nf, context.temp_allocator)
	for f in 0 ..< nf {
		p := frames[f * nb + root_bone].t
		along[f] = (p.x - first.x) * dir.x + (p.z - first.z) * dir.y
	}
	half := max(int(SMOOTH_SECONDS * fps / 2), 1)
	for f in 0 ..< nf {
		h := min(half, f, nf - 1 - f)
		sum: f64 = 0
		for k in -h ..= h do sum += along[f + k]
		d := sum / f64(2 * h + 1)
		root[f] = V{dir.x * d, 0, dir.y * d}
	}
	return
}

main :: proc() {
	if len(os.args) != 3 {
		fmt.eprintln("usage: odin run tools/fbx2anim -- <fbx folder> <output folder>")
		os.exit(1)
	}
	in_dir, out_dir := os.args[1], os.args[2]
	rl.SetTraceLogLevel(.WARNING)

	in_c := strings.clone_to_cstring(in_dir)
	out_c := strings.clone_to_cstring(out_dir)
	if !rl.DirectoryExists(in_c) {
		fmt.eprintfln("input folder %s not found", in_dir)
		os.exit(1)
	}
	if !rl.DirectoryExists(out_c) {
		_ = rl.MakeDirectory(out_c)
	}

	files := rl.LoadDirectoryFilesEx(in_c, ".fbx", false)
	defer rl.UnloadDirectoryFiles(files)

	ok, failed := 0, 0
	for i in 0 ..< files.count {
		path := string(files.paths[i])
		stem := string(rl.GetFileNameWithoutExt(files.paths[i]))
		out_path := fmt.tprintf("%s/%s.anim", out_dir, stem)
		if convert(path, out_path) {
			ok += 1
		} else {
			failed += 1
		}
		free_all(context.temp_allocator)
	}
	fmt.printfln("converted %d clip(s), %d failed", ok, failed)
	if failed > 0 {
		os.exit(1)
	}
}
