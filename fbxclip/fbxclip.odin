// Package fbxclip reads one take of an FBX file into an anim.Clip: the same data an
// .anim file holds, in memory. tools/fbx2anim writes it out with anim.clip_save; the
// sandbox plays FBX files straight from a dataset folder with it.
//
// The clip's skeleton is every FBX bone ("LimbNode"), named the Mixamo way
// (anim.mixamo_names), with each bone's world-space pose per frame: Y-up, metres,
// the clip's horizontal travel split off into a separate root-motion track
// (root_track: a straight line for loops, the hips' smoothed path for one-shots).
//
// Only tools link this package (it needs the ufbx library); a game loads .anim files.
package fbxclip

import "core:fmt"
import "core:math"
import "core:strings"

import "../anim"
import fbx "../ufbx"

MAX_BONES      :: 256
LOOP_DEGREES   :: 5    // a clip whose last pose is this close to its first (mean bone angle) loops
SMOOTH_SECONDS :: 0.15 // window of the travel curve's smoothing in one-shot clips
MIN_TRAVEL     :: 0.05 // metres: less net travel than this counts as none

// What else is known about a loaded take.
Info :: struct {
	takes:     int,    // animation takes (stacks) in the file
	take_name: string, // this take's name in the file (temp allocator)
	loops:     bool,   // the last pose matches the first
	still:     bool,   // nothing moves: an empty take (Mixamo files can carry one beside the real one)
	keyed:     bool,   // the time range came from the keyframes: the take's own range was shorter (Rokoko)
	tpose:     int,    // leading T-pose frames cut off (CMU and Rokoko exports start with one)
	core:      int,    // how many of anim.MIXAMO_CORE the skeleton has, after renaming
	bound:     bool,   // the file's rest pose wasn't somebody standing: taken from the skin instead (MoCap Online)
	renamed:   int,    // bones given a Mixamo name by anim.mixamo_names
}

Q :: [4]f64 // x, y, z, w
V :: [3]f64

@(private)
qmul :: proc(a, b: Q) -> Q {
	return {
		a.w*b.x + a.x*b.w + a.y*b.z - a.z*b.y,
		a.w*b.y - a.x*b.z + a.y*b.w + a.z*b.x,
		a.w*b.z + a.x*b.y - a.y*b.x + a.z*b.w,
		a.w*b.w - a.x*b.x - a.y*b.y - a.z*b.z,
	}
}

@(private)
qrot :: proc(q: Q, v: V) -> V {
	p := qmul(qmul(q, Q{v.x, v.y, v.z, 0}), Q{-q.x, -q.y, -q.z, q.w})
	return {p.x, p.y, p.z}
}

@(private)
Xform :: struct {
	t: V,
	r: Q,
	s: V,
}

// World transform of a node: its local transform (rest or animated at `time`)
// composed with every ancestor's, up to the scene root.
@(private)
world_of :: proc(an: ^fbx.Anim, n: ^fbx.Node, time: f64, animated: bool) -> Xform {
	l := fbx.evaluate_transform(an, n, time) if animated else n.local_transform
	x := Xform{t = l.translation, r = l.rotation, s = l.scale}
	if n.parent == nil {
		return x
	}
	p := world_of(an, n.parent, time, animated)
	return Xform{t = p.t + qrot(p.r, x.t * p.s), r = qmul(p.r, x.r), s = p.s * x.s}
}

@(private)
Pose64 :: struct {
	t: V,
	r: Q,
}

// Load take `take` (0 = the first) of an FBX file as a clip named `name`. Free the clip
// with anim.clip_destroy. On failure the reason is in `err` (temp allocator).
load :: proc(path: string, name: string, take := 0, allocator := context.allocator) -> (clip: anim.Clip, info: Info, err: string, ok: bool) {
	opts := fbx.Load_Opts{}
	ferr := fbx.Error{}
	scene := fbx.load_file(strings.clone_to_cstring(path, context.temp_allocator), &opts, &ferr)
	if scene == nil {
		return {}, {}, fmt.tprintf("%s", ferr.description.data), false
	}
	defer fbx.free_scene(scene)

	info.takes = int(scene.anim_stacks.count)
	if info.takes == 0 do return {}, info, "no animation in file", false
	if take < 0 || take >= info.takes do return {}, info, fmt.tprintf("no take %d (the file has %d)", take, info.takes), false
	stack := scene.anim_stacks.data[take]
	info.take_name = strings.clone(string(stack.element.name.data), context.temp_allocator)

	// Bring everything to Y-up metres.
	basis := Q{0, 0, 0, 1}
	#partial switch scene.settings.axes.up {
	case .POSITIVE_Y:
	case .POSITIVE_Z:
		basis = Q{-math.SQRT_TWO / 2, 0, 0, math.SQRT_TWO / 2} // -90 deg around X: +Z up -> +Y up
	case:
		fmt.eprintfln("%s: up axis %v not handled, assuming +Y", path, scene.settings.axes.up)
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
	if len(bones) == 0 do return {}, info, "no bones in file", false
	nb := len(bones)
	parents := make([]int, nb, context.temp_allocator)
	for b, i in bones {
		parents[i] = -1
		for a := b.parent; a != nil && parents[i] < 0; a = a.parent {
			for other, j in bones {
				if other == a {
					parents[i] = j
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
	// The take's time range, unless its keyframes reach further: some exporters
	// (Rokoko Studio) write a one-frame range on a take that holds seconds of keys.
	begin, end := stack.time_begin, stack.time_end
	if kb, ke, has_keys := key_range(stack); has_keys && (kb < begin - 0.5 / fps || ke > end + 0.5 / fps) {
		begin, end = min(begin, kb), max(end, ke)
		info.keyed = true
	}
	duration := end - begin
	nf := max(int(math.round(duration * fps)) + 1, 2)

	to_pose :: proc(x: Xform, basis: Q, unit: f64) -> Pose64 {
		return Pose64{t = qrot(basis, x.t) * unit, r = qmul(basis, x.r)}
	}

	// Sample world poses.
	frames := make([]Pose64, nf * nb, context.temp_allocator)
	for f in 0 ..< nf {
		t := min(begin + f64(f) / fps, end)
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

	// Names: namespace dropped ("mixamorig:LeftArm" -> "LeftArm"), other skeletons'
	// names mapped onto Mixamo's.
	raw := make([]string, nb, context.temp_allocator)
	for b, i in bones do raw[i] = strings.clone(string(b.element.name.data), context.temp_allocator)
	names: []string
	names, info.renamed = anim.mixamo_names(raw, parents, allocator)
	defer delete(names, allocator) // the strings move into the clip
	info.core = anim.mixamo_core_count(names)

	// Calibration T-pose: CMU (cgspeed's BVH) and Rokoko exports put one T-pose frame
	// before the motion, which then jumps into its first real pose. Left in, it is the
	// clip's start: the loop test compares against it, and nothing can lead into it.
	info.tpose = tpose_lead(frames, nf, nb, names)
	if info.tpose > 0 {
		frames = frames[info.tpose * nb:]
		nf -= info.tpose
	}

	info.still = true
	still_check: for f in 1 ..< nf {
		for i in 0 ..< nb {
			a, b := frames[i], frames[f * nb + i]
			d := a.t - b.t
			dq := abs(a.r.x * b.r.x + a.r.y * b.r.y + a.r.z * b.r.z + a.r.w * b.r.w)
			if abs(d.x) + abs(d.y) + abs(d.z) > 1e-5 || dq < 1 - 1e-9 {
				info.still = false
				break still_check
			}
		}
	}

	// Root motion: the root bone's horizontal travel split off the bones (see
	// root_track). What's left stays on the bones, so pose + root motion reproduces
	// the original clip exactly.
	root: []V
	// Some skeletons (MoCap Online's) have a bone above the hips that stays behind while the
	// hips walk off: it is the hips that travel.
	for n, i in names do if n == "Hips" do root_bone = i
	root, info.loops = root_track(frames, nf, nb, root_bone, fps)

	to32 :: proc(p: Pose64) -> anim.Pose {
		return anim.Pose{
			t = {f32(p.t.x), f32(p.t.y), f32(p.t.z)},
			r = quaternion(w = f32(p.r.w), x = f32(p.r.x), y = f32(p.r.y), z = f32(p.r.z)),
		}
	}
	clip.name = strings.clone(name, allocator)
	clip.fps = f32(fps)
	clip.frame_count = nf
	clip.loop = .Loops if info.loops else .Once
	rest := make([]Xform, nb, context.temp_allocator)
	for b, i in bones do rest[i] = world_of(&stack.anim, b, 0, false)
	info.bound = !stands(rest, names) && rest_from_skin(scene, bones[:], parents, names, rest)
	clip.bones = make([]anim.Clip_Bone, nb, allocator)
	for x, i in rest do clip.bones[i] = {name = names[i], parent = parents[i], rest = to32(to_pose(x, basis, unit))}
	clip.root_motion = make([][3]f32, nf, allocator)
	for r, f in root do clip.root_motion[f] = {f32(r.x), f32(r.y), f32(r.z)}
	clip.frames = make([]anim.Pose, nf * nb, allocator)
	for f in 0 ..< nf {
		for i in 0 ..< nb {
			p := frames[f * nb + i]
			p.t -= root[f]
			clip.frames[f * nb + i] = to32(p)
		}
	}
	return clip, info, "", true
}

// Whether a rest pose is somebody standing: both legs straight (hip to ankle at least 95 %
// of the leg's length). True as well if the skeleton lacks the leg bones: nothing to tell by.
@(private)
stands :: proc(rest: []Xform, names: []string) -> bool {
	at :: proc(rest: []Xform, names: []string, n: string) -> (t: V, ok: bool) {
		for name, i in names do if name == n do return rest[i].t, true
		return
	}
	for side in ([2][3]string{{"LeftUpLeg", "LeftLeg", "LeftFoot"}, {"RightUpLeg", "RightLeg", "RightFoot"}}) {
		h, k := at(rest, names, side[0]) or_continue, at(rest, names, side[1]) or_continue
		a := at(rest, names, side[2]) or_continue
		if vlen(a - h) < 0.95 * (vlen(k - h) + vlen(a - k)) do return false
	}
	return true
}

// MoCap Online's files rest in whatever pose the exporter was left in: a stride, a crouch.
// The skin in them remembers the T-pose it was bound in, bone by bone; one it doesn't move
// keeps its place under its parent. Leaves `rest` alone and returns false if there is no
// skin or that pose doesn't stand either.
@(private)
rest_from_skin :: proc(scene: ^fbx.Scene, bones: []^fbx.Node, parents: []int, names: []string, rest: []Xform) -> bool {
	bind := make([]Maybe(Xform), len(bones), context.temp_allocator)
	for i in 0 ..< scene.skin_cluster.count {
		c := scene.skin_cluster.data[i]
		for b, j in bones do if b == c.bone_node {
			m := c.bind_to_world
			x := fbx.matrix_to_transform(&m)
			bind[j] = Xform{t = x.translation, r = x.rotation, s = x.scale}
		}
	}
	moved := make([]Xform, len(bones), context.temp_allocator)
	done := make([]bool, len(bones), context.temp_allocator)
	place :: proc(i: int, parents: []int, rest: []Xform, bind: []Maybe(Xform), moved: []Xform, done: []bool) {
		if done[i] do return
		done[i] = true
		moved[i] = rest[i]
		p := parents[i]
		if b, bound := bind[i].?; bound {
			moved[i] = b
		} else if p >= 0 {
			place(p, parents, rest, bind, moved, done)
			back := Q{-rest[p].r.x, -rest[p].r.y, -rest[p].r.z, rest[p].r.w}
			turn := qmul(moved[p].r, back)
			moved[i].t = moved[p].t + qrot(turn, rest[i].t - rest[p].t)
			moved[i].r = qmul(turn, rest[i].r)
		}
	}
	bound := 0
	for i in 0 ..< len(bones) {
		if bind[i] != nil do bound += 1
		place(i, parents, rest, bind, moved, done)
	}
	if bound == 0 || !stands(moved, names) do return false
	copy(rest, moved)
	return true
}

// How many frames at the start are a calibration T-pose: both arms straight (shoulder
// to hand at least 97 % of the arm's length), level (within about 11 degrees) and
// pointing opposite ways. 0 if the clip never leaves the T-pose (it is one: keep it) or
// the skeleton lacks the arm bones.
tpose_lead :: proc(frames: []Pose64, nf, nb: int, names: []string) -> int {
	find :: proc(names: []string, n: string) -> int {
		for name, i in names do if name == n do return i
		return -1
	}
	l := [3]int{find(names, "LeftArm"), find(names, "LeftForeArm"), find(names, "LeftHand")}
	r := [3]int{find(names, "RightArm"), find(names, "RightForeArm"), find(names, "RightHand")}
	for i in 0 ..< 3 do if l[i] < 0 || r[i] < 0 do return 0
	arm :: proc(frames: []Pose64, f, nb: int, b: [3]int) -> (dir: V, ok: bool) {
		a, e, h := frames[f * nb + b[0]].t, frames[f * nb + b[1]].t, frames[f * nb + b[2]].t
		v := h - a
		reach := math.sqrt(v.x * v.x + v.y * v.y + v.z * v.z)
		length := vlen(e - a) + vlen(h - e)
		if reach < 1e-6 || reach < 0.97 * length do return {}, false
		dir = v / reach
		return dir, abs(dir.y) < 0.2
	}
	n := 0
	for f in 0 ..< nf {
		dl, okl := arm(frames, f, nb, l)
		dr, okr := arm(frames, f, nb, r)
		if !okl || !okr || dl.x * dr.x + dl.y * dr.y + dl.z * dr.z > -0.9 do break
		n += 1
	}
	if n > nf - 2 do return 0 // never leaves it, or leaves it for a single frame
	return n
}

@(private)
vlen :: proc(v: V) -> f64 {return math.sqrt(v.x * v.x + v.y * v.y + v.z * v.z)}

// First and last keyframe time over every curve of the take's layers.
@(private)
key_range :: proc(stack: ^fbx.Anim_Stack) -> (begin, end: f64, ok: bool) {
	begin, end = max(f64), min(f64)
	for li in 0 ..< stack.layers.count {
		layer := stack.layers.data[li]
		for vi in 0 ..< layer.anim_values.count {
			for curve in layer.anim_values.data[vi].curves {
				if curve == nil || curve.keyframes.count == 0 do continue
				keys := curve.keyframes.data[:curve.keyframes.count]
				begin = min(begin, keys[0].time)
				end = max(end, keys[len(keys) - 1].time)
				ok = true
			}
		}
	}
	return
}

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
@(private)
root_track :: proc(frames: []Pose64, nf, nb, root_bone: int, fps: f64, closed := false) -> (root: []V, loops: bool) {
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
	loops = closed || math.to_degrees(angle / f64(nb)) < LOOP_DEGREES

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

// A file-name-safe form of a take name: lower case, letters, digits and '_'.
// "Armature|Walk Forward.001" -> "walk_forward_001".
take_slug :: proc(take_name: string, allocator := context.allocator) -> string {
	n := take_name
	if k := strings.last_index_byte(n, '|'); k >= 0 do n = n[k + 1:]
	b := strings.builder_make(allocator)
	gap := false
	for r in n {
		switch r {
		case 'a' ..= 'z', '0' ..= '9', 'A' ..= 'Z':
			if gap && strings.builder_len(b) > 0 do strings.write_byte(&b, '_')
			gap = false
			strings.write_rune(&b, r + ('a' - 'A') if r >= 'A' && r <= 'Z' else r)
		case:
			gap = true
		}
	}
	return strings.to_string(b)
}

// The names of the file's takes, in file order (temp allocator by default).
take_names :: proc(path: string, allocator := context.temp_allocator) -> (names: []string, ok: bool) {
	opts := fbx.Load_Opts{}
	ferr := fbx.Error{}
	scene := fbx.load_file(strings.clone_to_cstring(path, context.temp_allocator), &opts, &ferr)
	if scene == nil do return nil, false
	defer fbx.free_scene(scene)
	names = make([]string, scene.anim_stacks.count, allocator)
	for i in 0 ..< len(names) do names[i] = strings.clone(string(scene.anim_stacks.data[i].element.name.data), allocator)
	return names, true
}
