package anim

// The join descriptor and cost (describe.odin) on a synthetic body: one bone per
// Desc_Bone, posed directly in model space, so every number can be worked out by hand.

import "core:math"
import "core:testing"
import rl "vendor:raylib"

// Standing, facing +Z, its left at +X; feet on the floor, hips at 1 m.
@(private = "file")
STAND := [Desc_Bone][3]f32 {
	.Hips         = {0, 1, 0},
	.Left_Foot    = {0.1, 0, 0},
	.Right_Foot   = {-0.1, 0, 0},
	.Left_Hand    = {0.3, 0.8, 0},
	.Right_Hand   = {-0.3, 0.8, 0},
	.Head         = {0, 1.7, 0},
	.Left_Up_Leg  = {0.1, 0.95, 0},
	.Right_Up_Leg = {-0.1, 0.95, 0},
	.Left_Arm     = {0.2, 1.45, 0},
	.Right_Arm    = {-0.2, 1.45, 0},
}

// A one-second retarget of the body turned by `yaw`, travelling `speed` m/s along +Z.
@(private = "file")
body_rt :: proc(yaw: f32, speed: f32) -> (rt: Retarget, bones: Desc_Bones) {
	n := FPS + 1
	nb := len(Desc_Bone)
	rt = Retarget {
		root_motion = make([][3]f32, n, context.temp_allocator),
		fps         = FPS,
		duration    = 1,
		correction  = 1,
		scale       = 1,
		_all        = make([]rl.Transform, n * nb, context.temp_allocator),
		_poses      = make([][^]rl.Transform, n, context.temp_allocator),
	}
	for b in Desc_Bone do bones[b] = int(b)
	for f in 0 ..< n {
		for p, b in STAND do rt._all[f * nb + int(b)] = {translation = yaw_vec(yaw, p), rotation = 1, scale = 1}
		rt._poses[f] = &rt._all[f * nb]
		rt.root_motion[f] = {0, 0, speed * f32(f) / FPS}
	}
	rt.animation.boneCount = u32(nb)
	rt.animation.keyframeCount = i32(n)
	rt.animation.keyframePoses = raw_data(rt._poses)
	return
}

@(test)
descriptor_measures_the_body :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	rt, bones := body_rt(0, 1.5)
	floor := clip_floor(rt, bones, 1)
	testing.expectf(t, near(floor, 0), "floor %f", floor)
	d := describe_at(rt, bones, 1, 15.5, floor) // fractional frames work too
	testing.expectf(t, near(d.hips_h, 1), "hips %f above the floor", d.hips_h)
	testing.expectf(t, near(d.facing, 0), "facing %f", d.facing)
	testing.expectf(t, near3(d.limbs[4], {0, 0.7, 0}), "head %v from the hips", d.limbs[4])
	testing.expectf(t, near(d.hips_v[1], 1.5, 1e-3) && near(d.feet_v[0][1], 1.5, 1e-3), "velocities %v %v", d.hips_v, d.feet_v)
	testing.expect_value(t, stance_of(d.hips_h, 1), Stance.Stand)
	testing.expect_value(t, stance_of(0.4, 1), Stance.Low)
}

@(test)
join_cost_counts_pose_speed_and_facing :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	walk, bones := body_rt(0, 1)
	still, _ := body_rt(0, 0)
	left, _ := body_rt(math.PI / 2, 0)

	a := describe_at(walk, bones, 1, 30, 0)
	testing.expectf(t, near(desc_cost(a, a), 0), "a pose against itself costs %f", desc_cost(a, a))
	// Same pose, 1 m/s apart: 10 cm for the hips, 2.5 cm for each foot.
	b := describe_at(still, bones, 1, 0, 0)
	testing.expectf(t, near(desc_cost(a, b), 15, 1e-3), "walking into standing costs %f, want 15", desc_cost(a, b))
	// Facing a quarter turn apart: the limbs swing round the hips, and the turn says which way.
	c := describe_at(left, bones, 1, 0, 0)
	testing.expectf(t, near(math.to_degrees(desc_turn(b, c)), 90, 1e-3), "turn %f", math.to_degrees(desc_turn(b, c)))
	testing.expectf(t, desc_cost(b, c) > DESC_GOOD, "a quarter turn costs only %f", desc_cost(b, c))
}
