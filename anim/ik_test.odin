package anim

import "core:math/linalg"
import "core:testing"

// Hips and two legs (thigh, shin, foot, toes), knees bent a little forward (+Z);
// the hips bob 5 cm over the clip, the feet stay planted.
@(private = "file")
leg_clip :: proc() -> Clip {
	names := []string{"Hips", "LeftUpLeg", "LeftLeg", "LeftFoot", "LeftToeBase", "RightUpLeg", "RightLeg", "RightFoot", "RightToeBase", "Spine"}
	parents := []int{-1, 0, 1, 2, 3, 0, 5, 6, 7, 0}
	nb, nf := len(names), 9
	c := Clip{name = "legs", fps = 10, frame_count = nf}
	c.bones = make([]Clip_Bone, nb, allocator = context.temp_allocator)
	c.frames = make([]Pose, nf * nb, allocator = context.temp_allocator)
	c.root_motion = make([][3]f32, nf, allocator = context.temp_allocator)
	for f in 0 ..< nf {
		bob := f32(f % 3) * 0.025
		for s in 0 ..< 2 {
			x: f32 = 0.1 if s == 0 else -0.1
			hip := [3]f32{x, 0.9 - bob, 0}
			foot := [3]f32{x, 0.1, 0}
			// The knee: half way, pushed forward so the leg lengths stay 0.42 / 0.42.
			mid := (hip + foot) / 2
			half := linalg.length(hip - foot) / 2
			knee := mid + [3]f32{0, 0, linalg.sqrt(max(0.42 * 0.42 - half * half, 0))}
			base := 1 + s * 4
			c.frames[f * nb + base + 0] = {t = hip, r = 1}
			c.frames[f * nb + base + 1] = {t = knee, r = 1}
			c.frames[f * nb + base + 2] = {t = foot, r = 1}
			c.frames[f * nb + base + 3] = {t = foot + {0, -0.05, 0.12}, r = 1}
		}
		c.frames[f * nb + 0] = {t = {0, 1 - bob, 0}, r = 1}
		c.frames[f * nb + 9] = {t = {0, 1.3 - bob, 0}, r = 1}
	}
	for i in 0 ..< nb do c.bones[i] = {name = names[i], parent = parents[i], rest = c.frames[i]}
	return c
}

@(private = "file")
at :: proc(c: Clip, f: int, name: string) -> [3]f32 {
	return c.frames[f * len(c.bones) + find_clip_bone(c, name)].t
}

@(private = "file")
tuned :: proc(c: Clip, f: proc(t: ^Tune)) -> Clip {
	t := TUNE_DEFAULT
	f(&t)
	return clip_tuned(c, t, allocator = context.temp_allocator)
}

@(test)
height_moves_the_body_and_keeps_the_feet :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	c := leg_clip()
	low := tuned(c, proc(t: ^Tune) {t.height = 25}) // 15 cm lower
	for f in 0 ..< c.frame_count {
		testing.expect(t, abs(at(low, f, "Hips").y - (at(c, f, "Hips").y - 0.15)) < 1e-4)
		for side in ([]string{"Left", "Right"}) {
			foot := side == "Left" ? "LeftFoot" : "RightFoot"
			toe := side == "Left" ? "LeftToeBase" : "RightToeBase"
			thigh := side == "Left" ? "LeftUpLeg" : "RightUpLeg"
			shin := side == "Left" ? "LeftLeg" : "RightLeg"
			testing.expectf(t, linalg.length(at(low, f, foot) - at(c, f, foot)) < 1e-4, "frame %d %s moved", f, foot)
			testing.expect(t, linalg.length(at(low, f, toe) - at(c, f, toe)) < 1e-4)
			// Bone lengths kept, and the knee still bends forward, now further.
			testing.expect(t, abs(linalg.length(at(low, f, shin) - at(low, f, thigh)) - 0.42) < 1e-3)
			testing.expect(t, abs(linalg.length(at(low, f, foot) - at(low, f, shin)) - 0.42) < 1e-3)
			testing.expect(t, at(low, f, shin).z > at(c, f, shin).z + 0.05)
		}
	}
	// Higher than the legs reach: legs straight, feet as close as they get.
	high := tuned(c, proc(t: ^Tune) {t.height = 100})
	testing.expect(t, abs(linalg.length(at(high, 0, "LeftFoot") - at(high, 0, "LeftUpLeg")) - 0.84) < 1e-3)
}

@(test)
keep_feet_holds_them_under_intensity :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	c := leg_clip()
	loose := tuned(c, proc(t: ^Tune) {t.intensity = 100})
	kept := tuned(c, proc(t: ^Tune) {t.intensity = 100; t.keep_feet = true})
	moved := false
	for f in 0 ..< c.frame_count {
		if linalg.length(at(loose, f, "LeftFoot") - at(c, f, "LeftFoot")) > 1e-3 do moved = true
		testing.expect(t, linalg.length(at(kept, f, "LeftFoot") - at(c, f, "LeftFoot")) < 1e-4)
		testing.expect(t, linalg.length(at(kept, f, "RightFoot") - at(c, f, "RightFoot")) < 1e-4)
	}
	testing.expect(t, moved, "intensity alone should move the feet (the bob doubles)")
}

@(test)
elbow_swivel_keeps_the_hand :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	c := leg_clip() // no arms: nothing to do, nothing breaks
	_ = tuned(c, proc(t: ^Tune) {t.elbow = 100})

	// One arm, bent 90 degrees, elbow pointing down.
	names := []string{"Hips", "LeftArm", "LeftForeArm", "LeftHand"}
	parents := []int{-1, 0, 1, 2}
	pts := [][3]f32{{0, 1, 0}, {0.2, 1.4, 0}, {0.5, 1.4, 0}, {0.5, 1.4, 0.3}}
	a := Clip{name = "arm", fps = 10, frame_count = 2}
	a.bones = make([]Clip_Bone, 4, allocator = context.temp_allocator)
	a.frames = make([]Pose, 8, allocator = context.temp_allocator)
	a.root_motion = make([][3]f32, 2, allocator = context.temp_allocator)
	for i in 0 ..< 4 {
		a.bones[i] = {name = names[i], parent = parents[i], rest = {t = pts[i], r = 1}}
		a.frames[i] = {t = pts[i], r = 1}
		a.frames[4 + i] = {t = pts[i], r = 1}
	}
	flip := tuned(a, proc(t: ^Tune) {t.elbow = 100}) // 180 degrees
	testing.expect(t, linalg.length(at(flip, 0, "LeftHand") - at(a, 0, "LeftHand")) < 1e-5)
	testing.expect(t, flip.frames[3].r == a.frames[3].r)
	// The elbow is mirrored across the shoulder-hand line.
	sh, hd := at(a, 0, "LeftArm"), at(a, 0, "LeftHand")
	mid := (sh + hd) / 2
	e0, e1 := at(a, 0, "LeftForeArm"), at(flip, 0, "LeftForeArm")
	axis := linalg.normalize(hd - sh)
	off0 := (e0 - mid) - axis * linalg.dot(e0 - mid, axis)
	off1 := (e1 - mid) - axis * linalg.dot(e1 - mid, axis)
	testing.expectf(t, linalg.length(off0 + off1) < 1e-4, "elbow %v -> %v", e0, e1)
	same := tuned(a, proc(t: ^Tune) {t.elbow = 50})
	for p, i in a.frames do testing.expect(t, same.frames[i] == p)
}

@(test)
two_bone_ik_reaches_a_target :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	c := leg_clip()
	nb := len(c.bones)
	frame := c.frames[:nb]
	up, mid, end := find_clip_bone(c, "LeftUpLeg"), find_clip_bone(c, "LeftLeg"), find_clip_bone(c, "LeftFoot")
	under := ik_limb_map(c, up, mid, end)
	target := frame[end].t + {0.1, 0.2, 0.15}
	ik_two_bone(frame, up, mid, end, under, target)
	testing.expect(t, linalg.length(frame[end].t - target) < 1e-4)
	testing.expect(t, abs(linalg.length(frame[mid].t - frame[up].t) - 0.42) < 1e-3)
	testing.expect(t, abs(linalg.length(frame[end].t - frame[mid].t) - 0.42) < 1e-3)
}

@(test)
lock_feet_takes_out_a_slide :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	c := leg_clip()
	nb := len(c.bones)
	// The left foot (and toes) skate 5 mm forward per frame while planted: 0.05 m/s.
	for f in 0 ..< c.frame_count {
		for name in ([]string{"LeftFoot", "LeftToeBase"}) do c.frames[f * nb + find_clip_bone(c, name)].t.z += f32(f) * 0.005
	}
	kept := tuned(c, proc(t: ^Tune) {t.keep_feet = true})
	locked := tuned(c, proc(t: ^Tune) {t.lock_feet = true})
	toe0 := at(locked, 0, "LeftToeBase")
	for f in 0 ..< c.frame_count {
		testing.expectf(t, linalg.length(at(locked, f, "LeftToeBase") - toe0) < 1e-3, "frame %d toe %v vs %v", f, at(locked, f, "LeftToeBase"), toe0)
		// keep feet follows the slide; the right foot never slid.
		testing.expect(t, linalg.length(at(kept, f, "LeftToeBase") - at(c, f, "LeftToeBase")) < 1e-4)
		testing.expect(t, linalg.length(at(locked, f, "RightToeBase") - at(c, f, "RightToeBase")) < 1e-4)
	}
	// On the slide's average spot.
	testing.expect(t, abs(toe0.z - (0.12 + 0.02)) < 1e-3)
}

@(test)
pins_move_or_hold_a_limb :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	c := leg_clip() // 9 frames at 10 fps: PIN_EASE is 3 frames
	off := [3]f32{0, 0.1, 0.05}
	moved := clip_tuned(c, TUNE_DEFAULT, {{limb = .Left_Foot, first = 4, last = 5, key = 4, offset = off}}, context.temp_allocator)
	for f in 4 ..= 5 {
		testing.expect(t, linalg.length(at(moved, f, "LeftFoot") - (at(c, f, "LeftFoot") + off)) < 1e-3)
		testing.expect(t, linalg.length(at(moved, f, "LeftToeBase") - (at(c, f, "LeftToeBase") + off)) < 1e-3)
	}
	// Eased: part of the way one frame out, untouched four frames out.
	d3 := linalg.length(at(moved, 3, "LeftFoot") - at(c, 3, "LeftFoot"))
	testing.expect(t, d3 > 0.01 && d3 < linalg.length(off) - 0.01)
	testing.expect(t, linalg.length(at(moved, 0, "LeftFoot") - at(c, 0, "LeftFoot")) < 1e-5)
	testing.expect(t, linalg.length(at(moved, 5, "RightFoot") - at(c, 5, "RightFoot")) < 1e-5)

	// Fixed: the body travels 10 cm a frame, the foot stays on its point (with root
	// motion) for the whole range.
	for f in 0 ..< c.frame_count do c.root_motion[f] = {0, 0, 0.1 * f32(f)}
	held := clip_tuned(c, TUNE_DEFAULT, {{limb = .Left_Foot, first = 2, last = 4, key = 2, fixed = true}}, context.temp_allocator)
	point := at(c, 2, "LeftFoot") + c.root_motion[2]
	for f in 2 ..= 4 {
		got := at(held, f, "LeftFoot") + held.root_motion[f]
		testing.expectf(t, linalg.length(got - point) < 1e-3, "frame %d: %v vs %v", f, got, point)
	}
}
