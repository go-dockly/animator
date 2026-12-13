package anim

// Tuning a clip the way Mixamo's sliders do, before it is retargeted:
//
//   overdrive  0..100, 50 = as recorded. Playback speed: x0.5 at 0, x2 at 100
//              (twice as fast every 50). Root motion speeds up with it.
//   arm_space  0..100, 50 = as recorded. Swings both arms away from the body (above
//              50) or towards it (below), up to 30 degrees, around the body's own
//              forward axis, so a broad character's arms clear its sides.
//   arm_height 0..100, 50 = as recorded. Swings both arms forward and up (above 50)
//              or back and down (below), up to 30 degrees, around the body's own
//              sideways axis: a carry held higher, a wave raised.
//   intensity  0..100, 50 = as recorded. Every bone's movement around its average
//              pose in the clip, relative to its parent, scaled: 0 holds the average
//              pose, 100 doubles every swing (Mixamo's "enthusiasm" in general form).
//              The hips keep their rotation, since it carries the body's heading;
//              their bob and sway scale with the rest. Feet can slide where the
//              motion changes them.
//   height     0..100, 50 = as recorded. The whole body lower (below 50) or higher,
//              up to 30 cm, with the feet kept on their recorded paths by leg IK
//              (ik.odin): a deeper crouch, a lower sit, straighter legs.
//   elbow      0..100, 50 = as recorded. Each elbow swivelled around the line from
//              shoulder to hand, up to 180 degrees either way, the hand staying
//              exactly where it was: 0 or 100 flips the elbows (Mixamo's "flip
//              elbow"), anything between moves them partway.
//   lock_feet  each plant of a foot (slower than PLANT_SPEED for PLANT_SECONDS or
//              longer) held on one spot, where it stood on average, easing in and
//              out over PLANT_EASE: slides in the recording itself are taken out.
//              Implies keep_feet.
//   keep_feet  the feet stay on their recorded paths whatever else is tuned
//              (intensity, arms), so they don't lift or slide. Height always does.
//   trim       first and last frame kept (last -1 = the end); root motion starts at
//              zero again.
//   mirror     left and right swapped: the clip as seen in a mirror.
//
// Mixamo's other sliders (Height, Extension, Wave Over, ...) are made per animation by
// its own motion synthesis (how high the seat is, how far the punch reaches); a
// recorded clip has nothing to drive them.
//
// Pins (clip_tuned's `pins`) come last: a hand or foot moved by an offset, or held on
// one point, over a range of frames, easing in and out over PIN_EASE seconds; the arm
// or leg follows by two-bone IK. The sandbox makes them by dragging a hand or foot.
//
// clip_tuned works in clip space (Y-up, facing +Z) on the world-space poses, so the
// result is an ordinary clip: it retargets, saves (clip_save) and plays like any other.

import "core:math"
import "core:math/linalg"

Tune :: struct {
	overdrive:  f32,
	arm_space:  f32,
	arm_height: f32,
	intensity:  f32,
	height:     f32,
	elbow:      f32,
	keep_feet:  bool,
	lock_feet:  bool,
	trim:       [2]int,
	mirror:     bool,
}

TUNE_DEFAULT :: Tune{overdrive = 50, arm_space = 50, arm_height = 50, intensity = 50, height = 50, elbow = 50, trim = {0, -1}}
HEIGHT_MAX_METRES :: 0.3
PLANT_SPEED   :: 0.15 // m/s: a foot slower than this is planted...
PLANT_SECONDS :: 0.2  // ...when it stays that slow this long
PLANT_EASE    :: 0.17 // seconds to ease into and out of a lock
ARM_SPACE_MAX_DEGREES :: 30

tune_is_default :: proc(t: Tune) -> bool {
	return t.overdrive == 50 && t.arm_space == 50 && t.arm_height == 50 && t.intensity == 50 &&
		t.height == 50 && t.elbow == 50 && !t.keep_feet && !t.lock_feet && t.trim[0] <= 0 && t.trim[1] < 0 && !t.mirror
}

// Playback speed factor for an overdrive value.
tune_speed :: proc(t: Tune) -> f32 {
	return math.pow(2, (t.overdrive - 50) / 50)
}

tune_arm_degrees :: proc(t: Tune) -> f32 {
	return (t.arm_space - 50) / 50 * ARM_SPACE_MAX_DEGREES
}

tune_arm_height_degrees :: proc(t: Tune) -> f32 {
	return (t.arm_height - 50) / 50 * ARM_SPACE_MAX_DEGREES
}

tune_height_metres :: proc(t: Tune) -> f32 {
	return (t.height - 50) / 50 * HEIGHT_MAX_METRES
}

tune_elbow_degrees :: proc(t: Tune) -> f32 {
	return (t.elbow - 50) / 50 * 180
}

// Movement scale for an intensity value: 0 at 0, 1 at 50, 2 at 100.
tune_intensity :: proc(t: Tune) -> f32 {
	return t.intensity / 50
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

PIN_EASE :: 0.25 // seconds a pin takes to ease in before its range and out after

// A hand or foot moved over frames first..last (of the tuned, trimmed clip).
Pin :: struct {
	limb:        Limb,
	first, last: int,
	key:         int,    // the frame it was set at
	offset:      [3]f32, // clip metres
	// Held on one point (where the limb was at `key`, plus offset) instead of moved
	// along with its motion: a hand on a table, a foot on a step.
	fixed:       bool,
}

// A tuned copy of the clip. Free it with clip_destroy.
clip_tuned :: proc(clip: Clip, t: Tune, pins: []Pin = nil, allocator := context.allocator) -> (out: Clip) {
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
	if clip.root_yaw != nil {
		out.root_yaw = make([]f32, nf, allocator)
		for f in 0 ..< nf do out.root_yaw[f] = clip.root_yaw[first + f] - clip.root_yaw[first]
	}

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
			if out.root_yaw != nil do out.root_yaw[f] = -out.root_yaw[f]
		}
	}

	// The feet's recorded paths, for leg IK at the end.
	h := tune_height_metres(t)
	pin_feet := t.keep_feet || t.lock_feet || h != 0
	recorded: []Pose
	if pin_feet {
		recorded = make([]Pose, len(out.frames), context.temp_allocator)
		copy(recorded, out.frames)
	}

	// Intensity first: it works on the motion as recorded, before the arms are moved.
	if k := tune_intensity(t); k != 1 do scale_motion(&out, k)
	if h != 0 do for &p in out.frames do p.t.y += h
	out_deg, up_deg := tune_arm_degrees(t), tune_arm_height_degrees(t)
	if out_deg != 0 || up_deg != 0 {
		arms_swing(&out, math.to_radians(out_deg), math.to_radians(up_deg))
	}
	if e := tune_elbow_degrees(t); e != 0 do swivel_elbows(&out, math.to_radians(e))
	if pin_feet {
		shifts := plant_locks(out, recorded) if t.lock_feet else nil
		feet_to(&out, recorded, shifts)
	}
	for p in pins do apply_pin(&out, p)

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

// Swing each arm (LeftArm, RightArm and everything under them) every frame: `out`
// radians away from the body around its forward axis, then `up` radians forward and
// up around its sideways axis.
@(private)
arms_swing :: proc(clip: ^Clip, out, up: f32) {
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
		body_up := linalg.mul(body, [3]f32{0, 1, 0})
		left := linalg.mul(body, rest_left)
		for side in 1 ..= 2 {
			out_dir := left if side == 1 else -left
			q_out := linalg.quaternion_angle_axis_f32(out, linalg.normalize(linalg.cross(out_dir, body_up)))
			// Down (-up) turns towards forward around -left.
			q_up := linalg.quaternion_angle_axis_f32(up, -left)
			q := q_up * q_out
			pivot := frame[la if side == 1 else ra].t
			for i in 0 ..< nb {
				if under[i] != side do continue
				frame[i].t = pivot + linalg.mul(q, frame[i].t - pivot)
				frame[i].r = linalg.normalize(q * frame[i].r)
			}
		}
	}
}

// Scale every bone's movement around its average pose by k, relative to its parent
// (see Tune.intensity), then rebuild the world poses with the clip's own bone offsets.
@(private)
scale_motion :: proc(clip: ^Clip, k: f32) {
	nb, nf := len(clip.bones), clip.frame_count
	if nf < 2 do return
	hips := find_clip_bone(clip^, "Hips")

	// Parents before children.
	order := make([dynamic]int, 0, nb, context.temp_allocator)
	done := make([]bool, nb, context.temp_allocator)
	for len(order) < nb {
		progressed := false
		for b, i in clip.bones {
			if done[i] do continue
			if b.parent < 0 || b.parent >= nb || done[b.parent] {
				append(&order, i)
				done[i] = true
				progressed = true
			}
		}
		if !progressed do return // a parent cycle: leave the clip alone
	}

	// Local rotation (relative to the parent) and offset (in the parent's frame), per
	// frame; the root's are its world pose.
	local_r := make([]quaternion128, nf * nb, context.temp_allocator)
	local_t := make([][3]f32, nf * nb, context.temp_allocator)
	for f in 0 ..< nf {
		frame := clip.frames[f * nb:(f + 1) * nb]
		for b, i in clip.bones {
			p := b.parent
			if p < 0 || p >= nb {
				local_r[f * nb + i] = frame[i].r
				local_t[f * nb + i] = frame[i].t
			} else {
				inv := 1 / frame[p].r
				local_r[f * nb + i] = linalg.normalize(inv * frame[i].r)
				local_t[f * nb + i] = linalg.mul(inv, frame[i].t - frame[p].t)
			}
		}
	}

	for i in 0 ..< nb {
		root := clip.bones[i].parent < 0 || clip.bones[i].parent >= nb
		// Average rotation (all in the first frame's hemisphere) and position.
		first := local_r[i]
		sum: quaternion128
		mean_t: [3]f32
		for f in 0 ..< nf {
			q := local_r[f * nb + i]
			if linalg.dot(q, first) < 0 do q = -q
			sum.x += q.x
			sum.y += q.y
			sum.z += q.z
			sum.w += q.w
			mean_t += local_t[f * nb + i]
		}
		mean := linalg.normalize(sum)
		mean_t /= f32(nf)
		for f in 0 ..< nf {
			// The hips (or any root) keep their rotation: it is the body's heading.
			if i != hips && !root {
				d := (1 / mean) * local_r[f * nb + i]
				local_r[f * nb + i] = linalg.normalize(mean * quat_pow(d, k))
			}
			if i == hips || root {
				local_t[f * nb + i] = mean_t + (local_t[f * nb + i] - mean_t) * k
			}
		}
	}

	for f in 0 ..< nf {
		frame := clip.frames[f * nb:(f + 1) * nb]
		for i in order {
			p := clip.bones[i].parent
			if p < 0 || p >= nb {
				frame[i] = Pose{t = local_t[f * nb + i], r = local_r[f * nb + i]}
			} else {
				frame[i] = Pose{
					t = frame[p].t + linalg.mul(frame[p].r, local_t[f * nb + i]),
					r = linalg.normalize(frame[p].r * local_r[f * nb + i]),
				}
			}
		}
	}
}

// q to the power k: the same axis, k times the angle.
@(private)
quat_pow :: proc(q: quaternion128, k: f32) -> quaternion128 {
	q := q
	if q.w < 0 do q = -q
	v := [3]f32{q.x, q.y, q.z}
	s := linalg.length(v)
	if s < 1e-7 do return 1
	angle := 2 * math.atan2(s, q.w) * k
	axis := v / s
	return linalg.quaternion_angle_axis_f32(angle, axis)
}

// Leg IK: each foot (and its toes) back to where it is in `recorded`, every frame.
@(private)
feet_to :: proc(clip: ^Clip, recorded: []Pose, shifts: [][2][3]f32 = nil) {
	nb := len(clip.bones)
	for side, si in ([]string{"Left", "Right"}) {
		up := find_clip_bone(clip^, side == "Left" ? "LeftUpLeg" : "RightUpLeg")
		mid := find_clip_bone(clip^, side == "Left" ? "LeftLeg" : "RightLeg")
		end := find_clip_bone(clip^, side == "Left" ? "LeftFoot" : "RightFoot")
		if up < 0 || mid < 0 || end < 0 do continue
		under := ik_limb_map(clip^, up, mid, end)
		for f in 0 ..< clip.frame_count {
			frame := clip.frames[f * nb:(f + 1) * nb]
			was := recorded[f * nb:(f + 1) * nb]
			shift := shifts[f][si] if shifts != nil else {}
			ik_two_bone(frame, up, mid, end, under, was[end].t + shift)
			// The foot and toes exactly as recorded, moved by the lock (where IK
			// reached; out of reach, the foot hangs off the straight leg instead).
			if linalg.length(frame[end].t - (was[end].t + shift)) < 1e-3 {
				for i in 0 ..< nb do if under[i] == 3 do frame[i] = Pose{t = was[i].t + shift, r = was[i].r}
			}
		}
	}
}

// Swivel each elbow by `angle` radians around the line from shoulder to hand; the
// hand and fingers stay put. The right side turns the other way, so the two arms
// stay mirror images.
@(private)
swivel_elbows :: proc(clip: ^Clip, angle: f32) {
	nb := len(clip.bones)
	for side in ([]string{"Left", "Right"}) {
		up := find_clip_bone(clip^, side == "Left" ? "LeftArm" : "RightArm")
		mid := find_clip_bone(clip^, side == "Left" ? "LeftForeArm" : "RightForeArm")
		end := find_clip_bone(clip^, side == "Left" ? "LeftHand" : "RightHand")
		if up < 0 || mid < 0 || end < 0 do continue
		under := ik_limb_map(clip^, up, mid, end)
		a := angle if side == "Left" else -angle
		for f in 0 ..< clip.frame_count {
			frame := clip.frames[f * nb:(f + 1) * nb]
			pivot := frame[up].t
			axis := frame[end].t - pivot
			if linalg.dot(axis, axis) < 1e-10 do continue
			q := linalg.quaternion_angle_axis_f32(a, linalg.normalize(axis))
			for &p, i in frame {
				if under[i] != 1 && under[i] != 2 do continue
				p.t = pivot + linalg.mul(q, p.t - pivot)
				p.r = linalg.normalize(q * p.r)
			}
		}
	}
}

// For lock_feet: per frame and foot (left, right), how far to move it so each plant
// stays on one spot. A foot's place is its toe (or the foot bone) plus root motion;
// a plant is a run of frames slower than PLANT_SPEED lasting PLANT_SECONDS. Within
// one the foot goes to the plant's average place; around it the move eases in from
// and out to nothing over PLANT_EASE, from its value at the plant's ends.
@(private)
plant_locks :: proc(clip: Clip, recorded: []Pose) -> [][2][3]f32 {
	nb, nf := len(clip.bones), clip.frame_count
	shifts := make([][2][3]f32, nf, context.temp_allocator)
	min_frames := max(int(PLANT_SECONDS * clip.fps + 0.5), 2)
	ease := max(int(PLANT_EASE * clip.fps + 0.5), 1)
	for side, si in ([]string{"Left", "Right"}) {
		foot := find_clip_bone(clip, side == "Left" ? "LeftToeBase" : "RightToeBase")
		if foot < 0 do foot = find_clip_bone(clip, side == "Left" ? "LeftFoot" : "RightFoot")
		if foot < 0 do continue
		place := make([][3]f32, nf, context.temp_allocator)
		for f in 0 ..< nf do place[f] = recorded[f * nb + foot].t + clip.root_motion[f]
		weight := make([]f32, nf, context.temp_allocator)
		start := -1
		for f in 0 ..= nf {
			still := f > 0 && f < nf && linalg.length(place[f] - place[f - 1]) * clip.fps < PLANT_SPEED
			if still {
				if start < 0 do start = f - 1
				continue
			}
			if start >= 0 && f - start >= min_frames {
				first, last := start, f - 1
				mean: [3]f32
				for k in first ..= last do mean += place[k]
				mean /= f32(last - first + 1)
				for k in max(first - ease, 0) ..= min(last + ease, nf - 1) {
					w: f32 = 1
					if k < first do w = 1 - f32(first - k) / f32(ease + 1)
					if k > last do w = 1 - f32(k - last) / f32(ease + 1)
					w = w * w * (3 - 2 * w)
					if w <= weight[k] do continue
					weight[k] = w
					shifts[k][si] = (mean - place[clamp(k, first, last)]) * w
				}
			}
			start = -1
		}
	}
	return shifts
}

// The clip bones of a limb for IK: upper, middle, end.
limb_clip_bones :: proc(clip: Clip, limb: Limb) -> (upper, middle, end: int, ok: bool) {
	names := LIMB_CHAINS[limb]
	upper, middle, end = find_clip_bone(clip, names[0]), find_clip_bone(clip, names[1]), find_clip_bone(clip, names[2])
	return upper, middle, end, upper >= 0 && middle >= 0 && end >= 0
}

@(private)
apply_pin :: proc(clip: ^Clip, p: Pin) {
	up, mid, end, ok := limb_clip_bones(clip^, p.limb)
	nb, nf := len(clip.bones), clip.frame_count
	if !ok || nf == 0 do return
	under := ik_limb_map(clip^, up, mid, end)
	first, last := clamp(min(p.first, p.last), 0, nf - 1), clamp(max(p.first, p.last), 0, nf - 1)
	key := clamp(p.key, first, last)
	ease := max(int(PIN_EASE * clip.fps + 0.5), 1)
	// A fixed pin's point, in clip space with root motion.
	point := clip.frames[key * nb + end].t + clip.root_motion[key] + p.offset
	for f in max(first - ease, 0) ..= min(last + ease, nf - 1) {
		w: f32 = 1
		if f < first do w = 1 - f32(first - f) / f32(ease + 1)
		if f > last do w = 1 - f32(f - last) / f32(ease + 1)
		w = w * w * (3 - 2 * w)
		frame := clip.frames[f * nb:(f + 1) * nb]
		now := frame[end].t
		goal := point - clip.root_motion[f] if p.fixed else now + p.offset
		ik_two_bone(frame, up, mid, end, under, now + (goal - now) * w)
	}
}
