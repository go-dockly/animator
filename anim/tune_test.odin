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
	c.bones = make([]Clip_Bone, nb, context.temp_allocator)
	for i in 0 ..< nb do c.bones[i] = {name = names[i], parent = parents[i], rest = {t = rest[i], r = 1}}
	c.frames = make([]Pose, nf * nb, context.temp_allocator)
	c.root_motion = make([][3]f32, nf, context.temp_allocator)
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
	out := clip_tuned(c, TUNE_DEFAULT, context.temp_allocator)
	testing.expect(t, tune_is_default(TUNE_DEFAULT))
	testing.expect_value(t, out.frame_count, c.frame_count)
	testing.expect_value(t, out.fps, c.fps)
	for p, i in c.frames do testing.expect(t, out.frames[i] == p)
}

@(test)
trim_keeps_a_range_and_restarts_root_motion :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	c := arm_clip()
	out := clip_tuned(c, Tune{overdrive = 50, arm_space = 50, trim = {2, 7}}, context.temp_allocator)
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
	m := clip_tuned(c, Tune{overdrive = 50, arm_space = 50, trim = {0, -1}, mirror = true}, context.temp_allocator)
	for f in ([]int{0, 5, 10}) {
		// The mirrored right hand is where the left hand was, reflected across X = 0.
		l := pos(c, f, "LeftHand")
		r := pos(m, f, "RightHand")
		testing.expectf(t, linalg.length(r - [3]f32{-l.x, l.y, l.z}) < 1e-5, "frame %d: %v vs %v", f, r, l)
	}
	testing.expect(t, abs(m.root_motion[10].x + c.root_motion[10].x) < 1e-6)
	// Twice is the original.
	mm := clip_tuned(m, Tune{overdrive = 50, arm_space = 50, trim = {0, -1}, mirror = true}, context.temp_allocator)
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
	wide := clip_tuned(c, Tune{overdrive = 50, arm_space = 100, trim = {0, -1}}, context.temp_allocator)
	narrow := clip_tuned(c, Tune{overdrive = 50, arm_space = 0, trim = {0, -1}}, context.temp_allocator)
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
	tuned := clip_tuned(c, Tune{overdrive = 75, arm_space = 80, trim = {1, 9}, mirror = true})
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
