package anim

// Hands and feet on targets, on the model: a pose is sampled from the clips (blended
// as chain_apply blends), each held limb is moved by two-bone IK (ik.odin) so its
// hand or foot lands on its target, and the result goes to the model as a one-frame
// animation. The sandbox uses it to put a ladder chain's hands and feet on the rungs
// (run_pose); a game uses it through animator_hold, with its own ladders, ledges and
// ground.
//
// Targets are in model space here; rig_from_world turns world metres into it.

import "core:math"
import "core:math/linalg"
import rl "vendor:raylib"

// One arm or leg of the model: upper, middle and end bone, and what hangs under each.
Limb_Chain :: struct {
	ok:                   bool,
	upper, middle, end:   int,
	under:                []u8,
}

LIMB_CHAINS := [Limb][3]string {
	.Left_Hand  = {"LeftArm", "LeftForeArm", "LeftHand"},
	.Right_Hand = {"RightArm", "RightForeArm", "RightHand"},
	.Left_Foot  = {"LeftUpLeg", "LeftLeg", "LeftFoot"},
	.Right_Foot = {"RightUpLeg", "RightLeg", "RightFoot"},
}

// Everything posing with IK needs for one model: its limbs and a pose to work in.
Limb_IK :: struct {
	limbs: [Limb]Limb_Chain,
	hips:  int, // -1 if the model has none (ground: how much the body lies)
	head:  int,
	pose:  []rl.Transform,
	work:  []Pose,
	ready: bool,
}

limb_ik_make :: proc(model: rl.Model, allocator := context.allocator) -> (ik: Limb_IK) {
	nb := int(model.skeleton.boneCount)
	if nb == 0 do return
	parents := make([]int, nb, context.temp_allocator)
	for i in 0 ..< nb {
		parents[i] = int(model.skeleton.bones[i].parent)
		if parents[i] >= nb do parents[i] = -1
	}
	for names, limb in LIMB_CHAINS {
		c := &ik.limbs[limb]
		c.upper, c.middle, c.end = model_bone(model, names[0]), model_bone(model, names[1]), model_bone(model, names[2])
		c.ok = c.upper >= 0 && c.middle >= 0 && c.end >= 0
		if c.ok do c.under = ik_limb_map_parents(parents, c.upper, c.middle, c.end, allocator)
	}
	ik.hips, ik.head = model_bone(model, "Hips"), model_bone(model, "Head")
	ik.pose = make([]rl.Transform, nb, allocator)
	ik.work = make([]Pose, nb, allocator)
	ik.ready = true
	return
}

limb_ik_destroy :: proc(ik: ^Limb_IK, allocator := context.allocator) {
	for c in ik.limbs do delete(c.under, allocator)
	delete(ik.pose, allocator)
	delete(ik.work, allocator)
	ik^ = {}
}

// A retarget's pose at a fractional keyframe, into `out`, the way raylib interpolates.
sample_pose :: proc(rt: Retarget, frame: f32, out: []rl.Transform) {
	last := int(rt.animation.keyframeCount) - 1
	i := clamp(int(frame), 0, last)
	j := min(i + 1, last)
	k := frame - f32(i) if i < last else 0
	a, b := rt.animation.keyframePoses[i], rt.animation.keyframePoses[j]
	for n in 0 ..< len(out) {
		out[n] = lerp_transform(a[n], b[n], k)
	}
}

// Turn a whole pose by `yaw` about the model's up through the root.
turn_pose :: proc(rt: Retarget, yaw: f32, pose: []rl.Transform) {
	q := rt.correction * yaw_rotation(yaw) * (1 / rt.correction)
	for &t in pose {
		t.translation = rotate(q, t.translation)
		t.rotation = q * t.rotation
	}
}

@(private)
lerp_transform :: proc(a, b: rl.Transform, k: f32) -> rl.Transform {
	return rl.Transform{
		translation = a.translation + (b.translation - a.translation) * k,
		rotation    = linalg.quaternion_nlerp(a.rotation, b.rotation, k),
		scale       = a.scale + (b.scale - a.scale) * k,
	}
}

// A chain player's pose, blended as chain_apply blends, into `out`.
chain_sample :: proc(p: ^Chain_Player, rts: []Retarget, out: []rl.Transform) {
	a, fa, b, fb, w := chain_pose(p, rts)
	sample_pose(rts[b], fb, out)
	if w >= 1 do return
	from := make([]rl.Transform, len(out), context.temp_allocator)
	sample_pose(rts[a], fa, from)
	if p.from_yaw != 0 do turn_pose(rts[a], p.from_yaw, from)
	for &t, n in out do t = lerp_transform(from[n], t, w)
}

// Move one limb of `ik.pose` so its end (hand or foot) is at `target`, model space,
// by `weight` (0 leaves it, 1 puts it there). Returns how far the end stays from the
// target (model units): 0 when reached, more when the target is out of reach.
limb_reach :: proc(ik: ^Limb_IK, limb: Limb, target: [3]f32, weight: f32 = 1) -> f32 {
	c := &ik.limbs[limb]
	if !c.ok || weight <= 0 do return 0
	from := ik.pose[c.end].translation
	goal := from + (target - from) * min(weight, 1)
	for t, i in ik.pose do ik.work[i] = Pose{t = t.translation, r = t.rotation}
	ik_two_bone(ik.work, c.upper, c.middle, c.end, c.under, goal)
	for &t, i in ik.pose {
		if c.under[i] == 0 do continue
		t.translation, t.rotation = ik.work[i].t, ik.work[i].r
	}
	return linalg.length(ik.pose[c.end].translation - goal)
}

// Pose the model with ik.pose.
limb_ik_upload :: proc(ik: ^Limb_IK, model: rl.Model) {
	frames := [1][^]rl.Transform{raw_data(ik.pose)}
	one := rl.ModelAnimation{boneCount = u32(len(ik.pose)), keyframeCount = 1, keyframePoses = raw_data(frames[:])}
	rl.UpdateModelAnimation(model, one, 0)
}

// World metres (relative to the character) -> the model's own space and units.
rig_from_world :: proc(rig: ^Rig, v: [3]f32) -> [3]f32 {
	return linalg.mul(1 / rig.to_world, v) / rig.scale
}

// ---- Uneven ground ----
//
// Clips are recorded on a flat floor. limb_ground fits a pose to real ground, by
// how much the body is lying (from how high its hips are over the floor):
//
//   standing  each foot raised or lowered by how far the ground under it is from the
//   (and      flat floor at the character's position, the body brought down by the
//   crouching) lower foot's difference so that foot reaches; the body stays upright.
//   lying     the whole body tilted onto a plane fitted to the ground under it (hips,
//   (sitting) head, hands, feet and around), so it lies along the slope; then each
//             hand and foot on the floor raised or lowered by how far the ground under
//             it is from that plane (a step edge under a lying body).
//
// Between the two, both by degree. Feet on the floor tilt to the slope. Arms and
// legs follow by two-bone IK. With a Ground_State the per-limb moves and the body's
// drop ease over time, so a foot crossing a step edge in mid-stride doesn't pop.

// The ground's height at a world x, z; hit false where there is none (the limb then
// stays as animated).
Ground :: #type proc(x, z: f32, user: rawptr) -> (y: f32, hit: bool)

// What limb_ground carries from one frame to the next, to ease changes.
Ground_State :: struct {
	ready: bool,
	drop:  f32,
	dy:    [Limb]f32,
	tilt:  quaternion128,
	lift:  f32,
}

GROUND_MAX_DROP   :: 0.5  // metres the body may come down (or go up) for the feet
GROUND_ANKLE      :: 0.12 // metres: the ankle's height over the floor when standing
GROUND_TILT_FADE  :: 0.2  // metres above that: a foot this high is no longer tilted
GROUND_PROBE      :: 0.1  // metres apart, the points a foot's slope is measured from
GROUND_HAND_FLOOR :: 0.08 // metres: a hand this low is on the floor...
GROUND_HAND_FADE  :: 0.15 // ...and this much higher, off it
GROUND_STAND_HIPS :: 0.5  // metres: hips this high (or higher) stand...
GROUND_LIE_HIPS   :: 0.25 // ...this low (or lower) lie
GROUND_MAX_TILT   :: 40   // degrees a lying body tilts at most

// Fit ik.pose to the ground. `base` is the world point the character stands on (its
// floor), `turn` its rotation (yaw) in the world. `state` (or nil) eases the changes
// over `dt` at `rate` per second.
limb_ground :: proc(
	ik: ^Limb_IK, rig: ^Rig, ground: Ground, user: rawptr, base: [3]f32,
	turn: quaternion128 = 1, state: ^Ground_State = nil, dt: f32 = 0, rate: f32 = 10,
) {
	if ground == nil || !ik.ready do return
	unturn := 1 / turn
	world :: proc(ik: ^Limb_IK, rig: ^Rig, turn: quaternion128, base: [3]f32, bone: int) -> [3]f32 {
		return base + linalg.mul(turn, rig_to_world(rig, ik.pose[bone].translation))
	}
	ease :: proc(state: ^Ground_State, dt, rate: f32, now: ^f32, want: f32) -> f32 {
		if state == nil do return want
		if !state.ready || dt <= 0 do now^ = want
		else do now^ += (want - now^) * min(dt * rate, 1)
		return now^
	}

	// How much the body lies: from its hips' height over the flat floor.
	lie: f32 = 0
	if ik.hips >= 0 {
		h := world(ik, rig, turn, base, ik.hips).y - base.y
		lie = clamp((GROUND_STAND_HIPS - h) / (GROUND_STAND_HIPS - GROUND_LIE_HIPS), 0, 1)
		lie = lie * lie * (3 - 2 * lie)
	}

	// Lying: a plane through the ground under the body, and the body tilted onto it.
	plane := [3]f32{0, 0, base.y} // y = a x + b z + c
	if lie > 0 {
		pts := make([dynamic][3]f32, 0, 16, context.temp_allocator)
		add :: proc(pts: ^[dynamic][3]f32, ground: Ground, user: rawptr, x, z: f32) {
			if y, ok := ground(x, z, user); ok do append(pts, [3]f32{x, y, z})
		}
		R :: 0.3
		for d in ([][2]f32{{0, 0}, {R, 0}, {-R, 0}, {0, R}, {0, -R}}) do add(&pts, ground, user, base.x + d.x, base.z + d.y)
		for b in ([]int{ik.hips, ik.head}) do if b >= 0 {
			w := world(ik, rig, turn, base, b)
			add(&pts, ground, user, w.x, w.z)
		}
		for c in ik.limbs do if c.ok {
			w := world(ik, rig, turn, base, c.end)
			add(&pts, ground, user, w.x, w.z)
		}
		if p, ok := fit_plane(pts[:]); ok do plane = p
		n := linalg.normalize([3]f32{-plane.x, 1, -plane.y})
		if math.to_degrees(math.acos(clamp(n.y, -1, 1))) > GROUND_MAX_TILT {
			// Too steep to lie on: keep the plane's height, limit its slope.
			hz := linalg.normalize([3]f32{n.x, 0, n.z})
			r := math.to_radians(f32(GROUND_MAX_TILT))
			n = [3]f32{hz.x * math.sin(r), math.cos(r), hz.z * math.sin(r)}
		}
		tilt := linalg.quaternion_nlerp(quaternion128(1), ik_swing({0, 1, 0}, n), lie)
		lift := (plane.x * base.x + plane.y * base.z + plane.z - base.y) * lie
		if state != nil {
			if !state.ready || dt <= 0 do state.tilt = tilt
			else do state.tilt = linalg.quaternion_nlerp(state.tilt, tilt, min(dt * rate, 1))
			tilt = state.tilt
		}
		lift = ease(state, dt, rate, &state.lift if state != nil else nil, lift)
		// World rotation about the base -> the model's frame: T^-1 q T, T = turn * to_world.
		T := turn * rig.to_world
		q := (1 / T) * tilt * T
		shift := rig_from_world(rig, linalg.mul(unturn, [3]f32{0, lift, 0}))
		for &t in ik.pose {
			t.translation = linalg.mul(q, t.translation) + shift
			t.rotation = linalg.normalize(q * t.rotation)
		}
	}
	// Where the floor now is under a point: flat at the base standing, the plane lying.
	floor_at :: proc(base: [3]f32, plane: [3]f32, lie: f32, x, z: f32) -> f32 {
		return base.y + (plane.x * x + plane.y * z + plane.z - base.y) * lie
	}

	// Each limb on the floor: how far the ground under it is from that floor.
	Reach :: struct {
		limb:   Limb,
		at:     [3]f32,
		dy:     f32,
		weight: f32,
		normal: [3]f32,
		near:   f32, // how close to the floor (feet: for tilting)
	}
	reaches := make([dynamic]Reach, 0, 4, context.temp_allocator)
	for c, limb in ik.limbs {
		if !c.ok do continue
		at := world(ik, rig, turn, base, c.end)
		above := at.y - floor_at(base, plane, lie, at.x, at.z)
		weight: f32 = 1
		if !is_foot(limb) {
			// Hands only where they are on the floor (crawling, lying, pushing up).
			weight = clamp(1 - (above - GROUND_HAND_FLOOR) / GROUND_HAND_FADE, 0, 1)
			if weight <= 0 do continue
		}
		y, ok := ground(at.x, at.z, user)
		if !ok do continue
		yx, okx := ground(at.x + GROUND_PROBE, at.z, user)
		yz, okz := ground(at.x, at.z + GROUND_PROBE, user)
		if !okx do yx = y
		if !okz do yz = y
		append(&reaches, Reach{
			limb   = limb,
			at     = at,
			dy     = y - floor_at(base, plane, lie, at.x, at.z),
			weight = weight,
			normal = linalg.normalize([3]f32{-(yx - y) / GROUND_PROBE, 1, -(yz - y) / GROUND_PROBE}),
			near   = clamp(1 - (above - GROUND_ANKLE) / GROUND_TILT_FADE, 0, 1),
		})
	}
	for &r in reaches do r.dy = ease(state, dt, rate, &state.dy[r.limb] if state != nil else nil, r.dy)

	// Standing: the body down (or up) for the lower foot.
	want: f32 = 0
	have := false
	for r in reaches do if is_foot(r.limb) {
		want = r.dy if !have else min(want, r.dy)
		have = true
	}
	want = clamp(want, -GROUND_MAX_DROP, GROUND_MAX_DROP) * (1 - lie)
	body := want // from the eased per-foot moves: already smooth
	if state != nil do state.drop = body
	if body != 0 {
		shift := rig_from_world(rig, linalg.mul(unturn, [3]f32{0, body, 0}))
		for &t in ik.pose do t.translation += shift
	}

	for r in reaches {
		c := ik.limbs[r.limb]
		target := r.at + {0, r.dy, 0}
		limb_reach(ik, r.limb, rig_from_world(rig, linalg.mul(unturn, target - base)), r.weight)
		if !is_foot(r.limb) do continue

		// Tilt the foot (and toes) to the slope: relative to the floor it was on, fully
		// on the floor, fading out as it lifts.
		if r.near <= 0 do continue
		floor_n := linalg.normalize([3]f32{-plane.x * lie, 1, -plane.y * lie})
		n_model := linalg.normalize(rig_from_world(rig, linalg.mul(unturn, r.normal)))
		f_model := linalg.normalize(rig_from_world(rig, linalg.mul(unturn, floor_n)))
		q := linalg.quaternion_nlerp(quaternion128(1), ik_swing(f_model, n_model), r.near)
		pivot := ik.pose[c.end].translation
		for &t, i in ik.pose {
			if c.under[i] != 3 do continue
			t.translation = pivot + linalg.mul(q, t.translation - pivot)
			t.rotation = linalg.normalize(q * t.rotation)
		}
	}
	if state != nil do state.ready = true
}

// The plane y = a x + b z + c closest to the points (least squares): (a, b, c).
fit_plane :: proc(pts: [][3]f32) -> (plane: [3]f32, ok: bool) {
	if len(pts) < 3 do return
	// Normal equations around the centroid, for a stable solve.
	cx, cy, cz: f32
	for p in pts {
		cx += p.x
		cy += p.y
		cz += p.z
	}
	n := f32(len(pts))
	cx /= n
	cy /= n
	cz /= n
	sxx, sxz, szz, sxy, szy: f32
	for p in pts {
		x, y, z := p.x - cx, p.y - cy, p.z - cz
		sxx += x * x
		sxz += x * z
		szz += z * z
		sxy += x * y
		szy += z * y
	}
	det := sxx * szz - sxz * sxz
	if abs(det) < 1e-9 do return
	a := (sxy * szz - szy * sxz) / det
	b := (szy * sxx - sxy * sxz) / det
	return {a, b, cy - a * cx - b * cz}, true
}
