package anim

import "core:math/linalg"
import "core:testing"
import rl "vendor:raylib"

// A Limb_IK for a bare leg (hip, knee, ankle, toe), without a model.
@(private = "file")
leg_ik :: proc() -> Limb_IK {
	ik: Limb_IK
	parents := []int{-1, 0, 1, 2}
	pts := [][3]f32{{0, 0.9, 0}, {0, 0.5, 0.05}, {0, 0.1, 0}, {0, 0.05, 0.12}}
	ik.pose = make([]rl.Transform, 4, context.temp_allocator)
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
	run_holds(&r)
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
