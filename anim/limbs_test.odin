package anim

import "core:math/linalg"
import "core:testing"

// A Limb_IK for a bare leg (hip, knee, ankle, toe), without a model.
@(private = "file")
leg_ik :: proc() -> Limb_IK {
	ik: Limb_IK
	parents := []int{-1, 0, 1, 2}
	pts := [][3]f32{{0, 0.9, 0}, {0, 0.5, 0.05}, {0, 0.1, 0}, {0, 0.05, 0.12}}
	ik.pose = make([]Transform, 4, context.temp_allocator)
	ik.work = make([]Pose, 4, context.temp_allocator)
	for p, i in pts do ik.pose[i] = {translation = p, rotation = 1, scale = 1}
	ik.limbs[.Left_Foot] = {ok = true, upper = 0, middle = 1, end = 2, under = ik_limb_map_parents(parents, 0, 1, 2)}
	ik.ready = true
	return ik
}

@(test)
limb_reach_moves_the_foot_by_its_weight :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	ik := leg_ik()
	start := ik.pose[2].translation
	target := start + {0, 0.1, 0.05}
	half := leg_ik()
	testing.expect(t, limb_reach(&half, .Left_Foot, target, 0.5) < 1e-4)
	testing.expect(t, linalg.length(half.pose[2].translation - (start + {0, 0.05, 0.025})) < 1e-4)
	testing.expect(t, limb_reach(&ik, .Left_Foot, target) < 1e-4)
	testing.expect(t, linalg.length(ik.pose[2].translation - target) < 1e-4)
	// The toe came along, the hip stayed.
	testing.expect(t, linalg.length(ik.pose[3].translation - ([3]f32{0, 0.05, 0.12} + {0, 0.1, 0.05})) < 1e-4)
	testing.expect(t, ik.pose[0].translation == [3]f32{0, 0.9, 0})
	// Out of reach: the leg straightens towards it and says by how much it missed.
	far := leg_ik()
	miss := limb_reach(&far, .Left_Foot, {0, -1, 0})
	testing.expect(t, abs(miss - (1.9 - linalg.length([3]f32{0, -0.4, 0.05}) - 0.4)) < 0.01)
	// Weight 0 and missing limbs do nothing.
	testing.expect_value(t, limb_reach(&far, .Right_Hand, {0, 0, 0}), 0)
}

@(test)
holds_ease_onto_the_rungs :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	r: Run
	defer run_destroy(&r)
	resize(&r.steps, 100)
	resize(&r.hips, 100)
	r.ladder.ok = true
	append(&r.contacts,
		Run_Contact{limb = .Left_Foot, first = 40, last = 50, rung_dy = 0.06, plane_dz = -0.02},
		Run_Contact{limb = .Left_Hand, first = 0, last = 8, rung_dy = 0.05},            // starting stance
		Run_Contact{limb = .Right_Foot, first = 60, last = 70, rung_dy = 0.03, plane_dz = 0.9}, // off the ladder (the top)
		Run_Contact{limb = .Right_Hand, first = 20, last = 25, rung_dy = 0.04, ground = true},
	)
	run_holds(&r, snap = true, lock = false)
	full := [3]f32{0, -0.06, 0.02}
	for i in 40 ..= 50 do testing.expect(t, r.holds[i][.Left_Foot] == full)
	// Eases in before, out after, nothing far away.
	testing.expect(t, r.holds[29][.Left_Foot] == {})
	prev: f32 = 0
	for i in 30 ..= 40 {
		w := -r.holds[i][.Left_Foot].y / 0.06
		testing.expectf(t, w >= prev && w <= 1 + 1e-6, "step %d weight %v after %v", i, w, prev)
		prev = w
	}
	testing.expect(t, r.holds[61][.Left_Foot] == {})
	testing.expect(t, linalg.length(r.holds[55][.Left_Foot]) > 0 && linalg.length(r.holds[55][.Left_Foot]) < linalg.length(full))
	// Not rung holds: the stance at the start, a foot on the platform, anything on the floor.
	for h in r.holds {
		testing.expect(t, h[.Left_Hand] == {})
		testing.expect(t, h[.Right_Foot] == {})
		testing.expect(t, h[.Right_Hand] == {})
	}
}

@(test)
locked_feet_stay_on_one_spot :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	r: Run
	defer run_destroy(&r)
	n := 60
	resize(&r.steps, n)
	resize(&r.hips, n)
	resize(&r.limbs, n)
	// A foot drifting 1 cm per step forward while "planted" from step 20 to 35, on the
	// floor; average position at step 27.5.
	for i in 0 ..< n do r.limbs[i][.Left_Foot] = {0.1, 0.02, f32(i) * 0.01}
	append(&r.contacts, Run_Contact{limb = .Left_Foot, first = 20, last = 35, pos = {0.1, 0.02, 0.275}, ground = true})
	run_holds(&r, snap = false, lock = true)
	for i in 20 ..= 35 {
		at := r.limbs[i][.Left_Foot] + r.holds[i][.Left_Foot]
		testing.expectf(t, linalg.length(at - [3]f32{0.1, 0.02, 0.275}) < 1e-5, "step %d at %v", i, at)
	}
	// Eases out from the last step's move, to nothing.
	testing.expect(t, r.holds[36][.Left_Foot].z < 0 && r.holds[36][.Left_Foot].z > r.holds[35][.Left_Foot].z)
	testing.expect(t, r.holds[46][.Left_Foot] == {})
	testing.expect(t, r.holds[9][.Left_Foot] == {})
	// Hands aren't locked; nothing without lock.
	run_holds(&r, snap = false, lock = false)
	for h in r.holds do testing.expect(t, h[.Left_Foot] == {})
}

// Hips and two legs (hip, knee, ankle, toe each), knees bent forward a little, in a
// model whose space is the world's (rig: no turn, metres).
@(private = "file")
legs_ik :: proc() -> (ik: Limb_IK, rig: Rig) {
	parents := []int{-1, 0, 1, 2, 3, 0, 5, 6, 7}
	pts := [][3]f32{
		{0, 0.95, 0},
		{0.1, 0.9, 0}, {0.1, 0.5, 0.05}, {0.1, 0.1, 0}, {0.1, 0.02, 0.12},
		{-0.1, 0.9, 0}, {-0.1, 0.5, 0.05}, {-0.1, 0.1, 0}, {-0.1, 0.02, 0.12},
	}
	ik.pose = make([]Transform, len(pts), context.temp_allocator)
	ik.work = make([]Pose, len(pts), context.temp_allocator)
	for p, i in pts do ik.pose[i] = {translation = p, rotation = 1, scale = 1}
	ik.limbs[.Left_Foot] = {ok = true, upper = 1, middle = 2, end = 3, under = ik_limb_map_parents(parents, 1, 2, 3)}
	ik.limbs[.Right_Foot] = {ok = true, upper = 5, middle = 6, end = 7, under = ik_limb_map_parents(parents, 5, 6, 7)}
	ik.hips, ik.head = 0, -1
	ik.ready = true
	rig = Rig{to_world = 1, scale = 1}
	return
}

// The same legs lying on their back along +Z: hips 15 cm up, feet 70 / 80 cm ahead.
@(private = "file")
lying_ik :: proc() -> (ik: Limb_IK, rig: Rig) {
	parents := []int{-1, 0, 1, 2, 3, 0, 5, 6, 7}
	pts := [][3]f32{
		{0, 0.15, 0},
		{0.1, 0.12, 0.05}, {0.1, 0.2, 0.45}, {0.1, 0.1, 0.85}, {0.1, 0.2, 0.9},
		{-0.1, 0.12, 0.05}, {-0.1, 0.2, 0.45}, {-0.1, 0.1, 0.85}, {-0.1, 0.2, 0.9},
	}
	ik.pose = make([]Transform, len(pts), context.temp_allocator)
	ik.work = make([]Pose, len(pts), context.temp_allocator)
	for p, i in pts do ik.pose[i] = {translation = p, rotation = 1, scale = 1}
	ik.limbs[.Left_Foot] = {ok = true, upper = 1, middle = 2, end = 3, under = ik_limb_map_parents(parents, 1, 2, 3)}
	ik.limbs[.Right_Foot] = {ok = true, upper = 5, middle = 6, end = 7, under = ik_limb_map_parents(parents, 5, 6, 7)}
	ik.hips, ik.head = 0, -1
	ik.ready = true
	rig = Rig{to_world = 1, scale = 1}
	return
}

@(test)
a_lying_body_lies_along_the_slope :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	// Rising 20 cm per metre along the body (+Z).
	slope :: proc(x, z: f32, user: rawptr) -> (f32, bool) {return 0.2 * z, true}
	ik, rig := lying_ik()
	before := make([]Transform, len(ik.pose), context.temp_allocator)
	copy(before, ik.pose)
	limb_ground(&ik, &rig, slope, nil, {0, 0, 0})
	// Every bone about as high over the slope as it was over the flat floor (the
	// tilt turns the body, so heights move by less than a centimetre), and the
	// feet, 0.85 m up the slope, risen with it instead of lifting the legs.
	for p, i in ik.pose {
		over := p.translation.y - 0.2 * p.translation.z
		testing.expectf(t, abs(over - before[i].translation.y) < 0.02, "bone %d %.3f over the slope, was %.3f", i, over, before[i].translation.y)
	}
	testing.expect(t, ik.pose[3].translation.y > 0.25)
	// Bone lengths kept: the tilt turns the body rigidly.
	testing.expect(t, abs(linalg.length(ik.pose[2].translation - ik.pose[1].translation) - linalg.length(before[2].translation - before[1].translation)) < 1e-4)

	// Standing on the same slope, the body stays upright: hips straight above.
	ik2, rig2 := legs_ik()
	limb_ground(&ik2, &rig2, slope, nil, {0, 0, 0})
	testing.expect(t, abs(ik2.pose[0].translation.z) < 1e-5)
}

@(test)
feet_stand_on_uneven_ground :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	// A 20 cm step up under the left foot (x > 0).
	step_up :: proc(x, z: f32, user: rawptr) -> (f32, bool) {return 0.2 if x > 0 else 0, true}
	ik, rig := legs_ik()
	limb_ground(&ik, &rig, step_up, nil, {0, 0, 0})
	testing.expect(t, linalg.length(ik.pose[3].translation - [3]f32{0.1, 0.3, 0}) < 1e-3) // left foot up on the step
	testing.expect(t, linalg.length(ik.pose[7].translation - [3]f32{-0.1, 0.1, 0}) < 1e-3) // right foot where it was
	testing.expect(t, abs(ik.pose[0].translation.y - 0.95) < 1e-5)                         // body stays: the lower foot needs nothing

	// A 20 cm step down under the right foot: the body comes down 20 cm, the left
	// knee bends to keep its foot on the floor.
	step_down :: proc(x, z: f32, user: rawptr) -> (f32, bool) {return -0.2 if x < 0 else 0, true}
	ik2, rig2 := legs_ik()
	limb_ground(&ik2, &rig2, step_down, nil, {0, 0, 0})
	testing.expect(t, abs(ik2.pose[0].translation.y - 0.75) < 1e-5)
	testing.expect(t, linalg.length(ik2.pose[7].translation - [3]f32{-0.1, -0.1, 0}) < 1e-3)
	testing.expect(t, linalg.length(ik2.pose[3].translation - [3]f32{0.1, 0.1, 0}) < 1e-3)
	testing.expect(t, ik2.pose[2].translation.z > 0.05 + 0.05) // the left knee further forward

	// A slope rising 10 cm per 10 cm forward: the planted feet tip toes up.
	slope :: proc(x, z: f32, user: rawptr) -> (f32, bool) {return z, true}
	ik3, rig3 := legs_ik()
	limb_ground(&ik3, &rig3, slope, nil, {0, 0, 0})
	// The toe (8 cm down, 12 cm forward of the ankle) turned 45 degrees up the slope.
	toe := ik3.pose[4].translation - ik3.pose[3].translation
	c45 := f32(0.70710678)
	want := [3]f32{0, -0.08 * c45 + 0.12 * c45, 0.08 * c45 + 0.12 * c45}
	testing.expectf(t, linalg.length(toe - want) < 1e-3, "toe %v, want %v", toe, want)

	// No ground: nothing moves. Smoothing: the drop gets there over time.
	none :: proc(x, z: f32, user: rawptr) -> (f32, bool) {return 0, false}
	ik4, rig4 := legs_ik()
	limb_ground(&ik4, &rig4, none, nil, {0, 0, 0})
	testing.expect(t, ik4.pose[0].translation == [3]f32{0, 0.95, 0})
	flat :: proc(x, z: f32, user: rawptr) -> (f32, bool) {return 0, true}
	st: Ground_State
	ik5, rig5 := legs_ik()
	limb_ground(&ik5, &rig5, flat, nil, {0, 0, 0}, state = &st, dt = 0.05)
	ik6, rig6 := legs_ik()
	limb_ground(&ik6, &rig6, step_down, nil, {0, 0, 0}, state = &st, dt = 0.05, rate = 10)
	testing.expect(t, abs(st.drop + 0.1) < 1e-5) // half way after one 50 ms step at rate 10
	testing.expect(t, abs(ik6.pose[0].translation.y - 0.85) < 1e-5)
}

// Past the rungs means the far side from the climber, between the rails, below the top.
@(test)
body_through_the_ladder_is_measured :: proc(t: ^testing.T) {
	l := Run_Ladder{ok = true, x = 1, foot_z = 0.5, pitch = 0.25, top = 3, side = 1}
	testing.expectf(t, near(ladder_through(l, {1, 1, 0.8}), 0.3), "through by %f", ladder_through(l, {1, 1, 0.8}))
	testing.expect_value(t, ladder_through(l, {1, 1, 0.2}), 0)   // the climber's side
	testing.expect_value(t, ladder_through(l, {1.4, 1, 0.8}), 0) // beside the rails
	testing.expect_value(t, ladder_through(l, {1, 3.1, 0.8}), 0) // over the top
	l.side = -1
	testing.expectf(t, near(ladder_through(l, {1, 1, 0.2}), 0.3), "climbed from the other side: %f", ladder_through(l, {1, 1, 0.2}))
}

// q and -q are one rotation: two clips may hold a bone the same way with opposite signs.
@(test)
poses_blend_the_shorter_way_round :: proc(t: ^testing.T) {
	a, b := yaw_rotation(0.2), yaw_rotation(0.6)
	for to in ([2]quaternion128{b, -b}) {
		mid := lerp_transform({rotation = a, scale = 1}, {rotation = to, scale = 1}, 0.5)
		testing.expectf(t, abs(linalg.dot(mid.rotation, yaw_rotation(0.4))) > 1 - 1e-5, "halfway from 0.2 to 0.6 rad: %v", mid.rotation)
	}
}
