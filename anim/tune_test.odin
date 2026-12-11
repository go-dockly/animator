package anim

import "core:math"
import "core:math/linalg"
import "core:testing"

// Hips, spine, and two arms of upper arm + forearm + hand, standing with the arms
// hanging; the body walks +Z and turns 90 degrees left over the clip, the left
// forearm swings forward.
@(private = "file")
arm_clip :: proc() -> Clip {
	names := []string{"Hips", "Spine", "LeftArm", "LeftForeArm", "LeftHand", "RightArm", "RightForeArm", "RightHand"}
	parents := []int{-1, 0, 1, 2, 3, 1, 5, 6}
	rest := [][3]f32{{0, 1, 0}, {0, 1.4, 0}, {0.2, 1.4, 0}, {0.2, 1.1, 0}, {0.2, 0.85, 0}, {-0.2, 1.4, 0}, {-0.2, 1.1, 0}, {-0.2, 0.85, 0}}
	nb, nf := len(names), 11
	c := Clip{name = "arms", fps = 10, frame_count = nf}
	c.bones = make([]Clip_Bone, nb, allocator = context.temp_allocator)
	for i in 0 ..< nb do c.bones[i] = {name = names[i], parent = parents[i], rest = {t = rest[i], r = 1}}
	c.frames = make([]Pose, nf * nb, allocator = context.temp_allocator)
	c.root_motion = make([][3]f32, nf, allocator = context.temp_allocator)
	for f in 0 ..< nf {
		k := f32(f) / f32(nf - 1)
		turn := linalg.quaternion_angle_axis_f32(k * math.PI / 2, {0, 1, 0})
		swing := linalg.quaternion_angle_axis_f32(-k, {1, 0, 0}) // forearm forward
		for i in 0 ..< nb {
			p := linalg.mul(turn, rest[i] - rest[0]) + rest[0]
			r := turn
			if i == 4 { // left hand follows the swung forearm
				p = linalg.mul(turn, rest[3] - rest[0] + linalg.mul(swing, rest[4] - rest[3])) + rest[0]
				r = turn * swing
			}
			if i == 3 do r = turn * swing
			c.frames[f * nb + i] = {t = p, r = r}
		}
		c.root_motion[f] = {0, 0, 2 * k}
	}
	return c
}

@(private = "file")
pos :: proc(c: Clip, f: int, name: string) -> [3]f32 {
	return c.frames[f * len(c.bones) + find_clip_bone(c, name)].t
}

@(test)
default_tune_changes_nothing :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	c := arm_clip()
	out := clip_tuned(c, TUNE_DEFAULT, allocator = context.temp_allocator)
	testing.expect(t, tune_is_default(TUNE_DEFAULT))
	testing.expect_value(t, out.frame_count, c.frame_count)
	testing.expect_value(t, out.fps, c.fps)
	for p, i in c.frames do testing.expect(t, out.frames[i] == p)
}

@(test)
trim_keeps_a_range_and_restarts_root_motion :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	c := arm_clip()
	out := clip_tuned(c, Tune{overdrive = 50, arm_space = 50, arm_height = 50, intensity = 50, height = 50, elbow = 50, trim = {2, 7}}, allocator = context.temp_allocator)
	testing.expect_value(t, out.frame_count, 6)
	testing.expect(t, out.frames[0] == c.frames[2 * len(c.bones)])
	testing.expect_value(t, out.root_motion[0], [3]f32{})
	testing.expect(t, abs(out.root_motion[5].z - 1.0) < 1e-5) // frames 2..7 of a 2 m walk over 10 frames
	// Out-of-range trims are clamped and always keep two frames.
	first, last := tune_range(Tune{trim = {50, 3}}, 11)
	testing.expect_value(t, first, 2)
	testing.expect_value(t, last, 3)
}

@(test)
overdrive_scales_speed :: proc(t: ^testing.T) {
	testing.expect_value(t, tune_speed(Tune{overdrive = 50}), 1)
	testing.expect_value(t, tune_speed(Tune{overdrive = 100}), 2)
	testing.expect_value(t, tune_speed(Tune{overdrive = 0}), 0.5)
}

@(test)
mirror_swaps_sides :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	c := arm_clip()
	m := clip_tuned(c, Tune{overdrive = 50, arm_space = 50, arm_height = 50, intensity = 50, height = 50, elbow = 50, trim = {0, -1}, mirror = true}, allocator = context.temp_allocator)
	for f in ([]int{0, 5, 10}) {
		// The mirrored right hand is where the left hand was, reflected across X = 0.
		l := pos(c, f, "LeftHand")
		r := pos(m, f, "RightHand")
		testing.expectf(t, linalg.length(r - [3]f32{-l.x, l.y, l.z}) < 1e-5, "frame %d: %v vs %v", f, r, l)
	}
	testing.expect(t, abs(m.root_motion[10].x + c.root_motion[10].x) < 1e-6)
	// Twice is the original.
	mm := clip_tuned(m, Tune{overdrive = 50, arm_space = 50, arm_height = 50, intensity = 50, height = 50, elbow = 50, trim = {0, -1}, mirror = true}, allocator = context.temp_allocator)
	for p, i in c.frames {
		q := mm.frames[i]
		testing.expect(t, linalg.length(q.t - p.t) < 1e-5 && abs(abs(linalg.dot(q.r, p.r)) - 1) < 1e-5)
	}
	other, ok := mirror_bone_name("thigh_l")
	testing.expect(t, ok && other == "thigh_r")
	other, ok = mirror_bone_name("lShldr")
	testing.expect(t, ok && other == "rShldr")
	other, ok = mirror_bone_name("Bip01 L Calf")
	testing.expect(t, ok && other == "Bip01 R Calf")
	_, ok = mirror_bone_name("Spine1")
	testing.expect(t, !ok)
	_, ok = mirror_bone_name("LowerBack")
	testing.expect(t, !ok)
}

@(test)
arm_space_swings_hands_away_from_the_body :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	c := arm_clip()
	wide := clip_tuned(c, Tune{overdrive = 50, arm_space = 100, arm_height = 50, intensity = 50, height = 50, elbow = 50, trim = {0, -1}}, allocator = context.temp_allocator)
	narrow := clip_tuned(c, Tune{overdrive = 50, arm_space = 0, arm_height = 50, intensity = 50, height = 50, elbow = 50, trim = {0, -1}}, allocator = context.temp_allocator)
	// How far each hand is out to its side: along the body's left axis (shoulder to
	// shoulder, which arm space doesn't move), at the start and after the 90 degree
	// turn, so the swing must follow the body.
	side :: proc(c, orig: Clip, f: int, hand: string) -> f32 {
		left := linalg.normalize(pos(orig, f, "LeftArm") - pos(orig, f, "RightArm"))
		d := linalg.dot(pos(c, f, hand) - pos(c, f, "Spine"), left)
		return d if hand == "LeftHand" else -d
	}
	for f in ([]int{0, 10}) {
		for hand in ([]string{"LeftHand", "RightHand"}) {
			testing.expectf(t, side(wide, c, f, hand) > side(c, c, f, hand) + 0.1, "frame %d %s not wider", f, hand)
			testing.expectf(t, side(narrow, c, f, hand) < side(c, c, f, hand) - 0.1, "frame %d %s not narrower", f, hand)
		}
	}
	// The upper arm's joint stays put; the arm only swings around it.
	testing.expect(t, linalg.length(pos(wide, 10, "LeftArm") - pos(c, 10, "LeftArm")) < 1e-5)
}

@(test)
a_tuned_clip_saves_and_loads :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	c := arm_clip()
	tuned := clip_tuned(c, Tune{overdrive = 75, arm_space = 80, arm_height = 60, intensity = 70, height = 40, elbow = 60, trim = {1, 9}, mirror = true})
	defer clip_destroy(&tuned)
	path := "/tmp/animator_tuned_test.anim"
	testing.expect(t, clip_save(tuned, path))
	back, ok := clip_load(path)
	if !testing.expect(t, ok) do return
	defer clip_destroy(&back)
	testing.expect_value(t, back.frame_count, 9)
	testing.expect(t, abs(back.fps - 10 * math.pow(f32(2), 0.5)) < 1e-4)
	for p, i in tuned.frames do testing.expect(t, back.frames[i] == p)
	for b, i in tuned.bones do testing.expect_value(t, back.bones[i].name, b.name)
}

@(private = "file")
with :: proc(f: proc(t: ^Tune)) -> Tune {
	t := TUNE_DEFAULT
	f(&t)
	return t
}

// The angle (degrees) between the left forearm's rotation relative to the upper arm
// at frame 0 and at frame f.
@(private = "file")
forearm_swing :: proc(c: Clip, f: int) -> f32 {
	nb := len(c.bones)
	ua, fa := find_clip_bone(c, "LeftArm"), find_clip_bone(c, "LeftForeArm")
	l0 := (1 / c.frames[ua].r) * c.frames[fa].r
	lf := (1 / c.frames[f * nb + ua].r) * c.frames[f * nb + fa].r
	return math.to_degrees(2 * math.acos(min(abs(linalg.dot(l0, lf)), 1)))
}

@(test)
intensity_scales_the_movement_and_keeps_the_heading :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	c := arm_clip()
	same := clip_tuned(c, with(proc(t: ^Tune) {t.intensity = 50}), allocator = context.temp_allocator)
	double := clip_tuned(c, with(proc(t: ^Tune) {t.intensity = 100}), allocator = context.temp_allocator)
	still := clip_tuned(c, with(proc(t: ^Tune) {t.intensity = 0}), allocator = context.temp_allocator)
	for p, i in c.frames do testing.expect(t, same.frames[i] == p)

	orig := forearm_swing(c, 10) // 57 degrees over the clip
	testing.expectf(t, abs(forearm_swing(double, 10) - 2 * orig) < 0.5, "double: %v vs %v", forearm_swing(double, 10), 2 * orig)
	testing.expectf(t, forearm_swing(still, 10) < 0.01, "still: %v", forearm_swing(still, 10))

	// The body still turns 90 degrees: the hips keep their rotation.
	hips := find_clip_bone(c, "Hips")
	nb := len(c.bones)
	for f in 0 ..< c.frame_count {
		testing.expect(t, double.frames[f * nb + hips].r == c.frames[f * nb + hips].r)
	}
	// Bones keep their lengths.
	for f in 0 ..< c.frame_count {
		a, b := pos(c, f, "LeftHand") - pos(c, f, "LeftForeArm"), pos(double, f, "LeftHand") - pos(double, f, "LeftForeArm")
		testing.expect(t, abs(linalg.length(a) - linalg.length(b)) < 1e-4)
	}
}

@(test)
arm_height_raises_the_arms_forward :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	c := arm_clip()
	high := clip_tuned(c, with(proc(t: ^Tune) {t.arm_height = 100}), allocator = context.temp_allocator)
	low := clip_tuned(c, with(proc(t: ^Tune) {t.arm_height = 0}), allocator = context.temp_allocator)
	// Forward is +Z at the start and -X after the 90 degree left turn... measured in the
	// body's own frame: forward = cross(left, up), left from shoulder to shoulder.
	fwd_of :: proc(c, orig: Clip, f: int, hand: string) -> f32 {
		left := linalg.normalize(pos(orig, f, "LeftArm") - pos(orig, f, "RightArm"))
		fwd := linalg.cross(left, [3]f32{0, 1, 0})
		return linalg.dot(pos(c, f, hand) - pos(c, f, "Spine"), fwd)
	}
	for f in ([]int{0, 10}) {
		for hand in ([]string{"LeftHand", "RightHand"}) {
			testing.expectf(t, fwd_of(high, c, f, hand) > fwd_of(c, c, f, hand) + 0.1, "frame %d %s not forward", f, hand)
			testing.expectf(t, fwd_of(low, c, f, hand) < fwd_of(c, c, f, hand) - 0.1, "frame %d %s not back", f, hand)
			testing.expectf(t, pos(high, f, hand).y > pos(c, f, hand).y, "frame %d %s not higher", f, hand)
		}
	}
}
