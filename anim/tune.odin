package anim

// Tuning a clip the way Mixamo's sliders do, before it is retargeted:
//
//   overdrive  0..100, 50 = as recorded. Playback speed: x0.5 at 0, x2 at 100
//              (twice as fast every 50). Root motion speeds up with it.
//   arm_space  0..100, 50 = as recorded. Swings both arms away from the body (above
//              50) or towards it (below), up to 30 degrees, around the body's own
//              forward axis, so a broad character's arms clear its sides.
//   trim       first and last frame kept (last -1 = the end); root motion starts at
//              zero again.
//   mirror     left and right swapped: the clip as seen in a mirror.
//
// Mixamo's other sliders (Height, Extension, ...) are made per animation by its own
// motion synthesis (how high the seat is, how far the punch reaches); a recorded clip
// has nothing to drive them.
//
// clip_tuned works in clip space (Y-up, facing +Z) on the world-space poses, so the
// result is an ordinary clip: it retargets, saves (clip_save) and plays like any other.

import "core:math"
import "core:math/linalg"

Tune :: struct {
	overdrive: f32,
	arm_space: f32,
	trim:      [2]int,
	mirror:    bool,
}

TUNE_DEFAULT :: Tune{overdrive = 50, arm_space = 50, trim = {0, -1}}
ARM_SPACE_MAX_DEGREES :: 30

tune_is_default :: proc(t: Tune) -> bool {
	return t.overdrive == 50 && t.arm_space == 50 && t.trim[0] <= 0 && t.trim[1] < 0 && !t.mirror
}

// Playback speed factor for an overdrive value.
tune_speed :: proc(t: Tune) -> f32 {
	return math.pow(2, (t.overdrive - 50) / 50)
}

tune_arm_degrees :: proc(t: Tune) -> f32 {
	return (t.arm_space - 50) / 50 * ARM_SPACE_MAX_DEGREES
}

// The frames a trim keeps, clamped to the clip.
tune_range :: proc(t: Tune, frame_count: int) -> (first, last: int) {
	last = frame_count - 1 if t.trim[1] < 0 else clamp(t.trim[1], 1, frame_count - 1)
	first = clamp(t.trim[0], 0, last - 1)
	return
}

// Mirror a world-space pose across the clip's X = 0 plane.
@(private)
mirror_pose :: proc(p: Pose) -> Pose {
	return Pose{t = {-p.t.x, p.t.y, p.t.z}, r = quaternion(w = p.r.w, x = p.r.x, y = -p.r.y, z = -p.r.z)}
}

// A tuned copy of the clip. Free it with clip_destroy.
clip_tuned :: proc(clip: Clip, t: Tune, allocator := context.allocator) -> (out: Clip) {
	nb := len(clip.bones)
	first, last := tune_range(t, clip.frame_count)
	nf := last - first + 1

	out.name = clip.name
	out.fps = clip.fps * tune_speed(t)
	out.frame_count = nf
	out.bones = make([]Clip_Bone, nb, allocator)
	out.root_motion = make([][3]f32, nf, allocator)
	out.frames = make([]Pose, nf * nb, allocator)
	for b, i in clip.bones do out.bones[i] = Clip_Bone{name = b.name, parent = b.parent, rest = b.rest}
	copy(out.frames, clip.frames[first * nb:(last + 1) * nb])
	for f in 0 ..< nf do out.root_motion[f] = clip.root_motion[first + f] - clip.root_motion[first]

	if t.mirror {
		// Each bone takes its counterpart's pose, mirrored; middle bones their own.
		other := make([]int, nb, context.temp_allocator)
		for b, i in clip.bones {
			other[i] = i
			if name, ok := mirror_bone_name(b.name); ok {
				if j := find_clip_bone(clip, name); j >= 0 do other[i] = j
			}
		}
		for i in 0 ..< nb do out.bones[i].rest = mirror_pose(clip.bones[other[i]].rest)
		row := make([]Pose, nb, context.temp_allocator)
		for f in 0 ..< nf {
			frame := out.frames[f * nb:(f + 1) * nb]
			copy(row, frame)
			for i in 0 ..< nb do frame[i] = mirror_pose(row[other[i]])
			out.root_motion[f].x = -out.root_motion[f].x
		}
	}

	if deg := tune_arm_degrees(t); deg != 0 {
		arms_out(&out, math.to_radians(deg))
	}

	// Names stay the source clip's strings: clone them so the copy owns its own.
	for &b in out.bones do b.name = clone_string(b.name, allocator)
	out.name = clone_string(clip.name, allocator)
	return
}

@(private)
clone_string :: proc(s: string, allocator := context.allocator) -> string {
	b := make([]u8, len(s), allocator)
	copy(b, s)
	return string(b)
}

// Swing each arm (LeftArm, RightArm and everything under them) away from the body by
// `angle` radians, around the body's forward axis, every frame.
@(private)
arms_out :: proc(clip: ^Clip, angle: f32) {
	hips := find_clip_bone(clip^, "Hips")
	la := find_clip_bone(clip^, "LeftArm")
	ra := find_clip_bone(clip^, "RightArm")
	if hips < 0 || la < 0 || ra < 0 do return
	nb := len(clip.bones)

	// Which bones hang under each arm.
	under := make([]int, nb, context.temp_allocator) // 1 left arm, 2 right arm, 0 neither
	for i in 0 ..< nb {
		for a := i; a >= 0; a = clip.bones[a].parent {
			if a == la do under[i] = 1
			if a == ra do under[i] = 2
			if under[i] != 0 do break
		}
	}
	rest_hips := clip.bones[hips].rest.r
	rest_left := clip.bones[la].rest.t - clip.bones[ra].rest.t
	rest_left.y = 0
	rest_left = linalg.normalize(rest_left)

	for f in 0 ..< clip.frame_count {
		frame := clip.frames[f * nb:(f + 1) * nb]
		body := frame[hips].r * (1 / rest_hips) // the body's turn since the rest pose
		up := linalg.mul(body, [3]f32{0, 1, 0})
		left := linalg.mul(body, rest_left)
		for side in 1 ..= 2 {
			out_dir := left if side == 1 else -left
			axis := linalg.normalize(linalg.cross(out_dir, up))
			q := linalg.quaternion_angle_axis_f32(angle, axis)
			pivot := frame[la if side == 1 else ra].t
			for i in 0 ..< nb {
				if under[i] != side do continue
				frame[i].t = pivot + linalg.mul(q, frame[i].t - pivot)
				frame[i].r = linalg.normalize(q * frame[i].r)
			}
		}
	}
}
