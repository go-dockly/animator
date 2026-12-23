package anim

// Describing a pose for joining clips: where the hands, feet and head are around the
// hips, how fast the hips and feet move, which way the body faces. Comparing the end
// of one clip with the start of another gives a cost in centimetres of mismatch, cheap
// enough to run over every pair in a library (tools/libgraph) and exact enough to
// judge a seam a chain plays (run_segments, tools/chaincheck).
//
// Everything is in character space before any heading: metres, Y up, facing +Z.
// Height is left out of the limbs, as chains' "align" takes care of it; the hips'
// height above the clip's floor only decides the stance. Facing is not normalised: a
// clip that ends facing left doesn't hand over to one that starts facing forward
// unless the turn is carried (turn_root_motion), and the descriptors say so.
//
// The cost of following A with B is how far A's end is from B's start: RMS limb
// position difference plus 10 cm per m/s of hips velocity difference plus 2.5 cm per
// m/s of each foot's. Below DESC_GOOD it is what a 0.15 - 0.3 s crossfade with "align"
// hides. Calibrated on chains.json: ladder start -> climb 18, stand_unarmed_jump_up ->
// air_unarmed_fall 22, run -> run_stop 25 all play cleanly; stand_unarmed_run_fwd_1 ->
// stand_unarmed_run_fwd_2 (7) cuts without a blend. Landings cost 45 - 60 (air pose
// into impact). ladder_unarmed_climb_up -> ladder_unarmed_pull_up_ledge costs 68
// because the ledge clip starts facing away from the ladder.

import "core:math"
import "core:math/linalg"
import rl "vendor:raylib"

DESC_GOOD :: 25 // centimetres: a join a short crossfade with "align" hides

// The bones a descriptor looks at, by Mixamo name.
Desc_Bone :: enum {
	Hips,
	Left_Foot,
	Right_Foot,
	Left_Hand,
	Right_Hand,
	Head,
	Left_Up_Leg,
	Right_Up_Leg,
	Left_Arm,
	Right_Arm,
}
DESC_BONE_NAMES := [Desc_Bone]string {
	.Hips         = "Hips",
	.Left_Foot    = "LeftFoot",
	.Right_Foot   = "RightFoot",
	.Left_Hand    = "LeftHand",
	.Right_Hand   = "RightHand",
	.Head         = "Head",
	.Left_Up_Leg  = "LeftUpLeg",
	.Right_Up_Leg = "RightUpLeg",
	.Left_Arm     = "LeftArm",
	.Right_Arm    = "RightArm",
}
// The ends of the body, compared relative to the hips' ground point.
DESC_LIMBS :: [5]Desc_Bone{.Left_Foot, .Right_Foot, .Left_Hand, .Right_Hand, .Head}

// Model bone indices of the Desc_Bones.
Desc_Bones :: [Desc_Bone]int

// One end of a clip, or any moment of it.
Desc :: struct {
	limbs:  [5][3]f32, // DESC_LIMBS relative to the hips, metres
	hips_h: f32,       // hips above the clip's floor, metres (stance only: chains align height)
	hips_v: [2]f32,    // hips velocity in the ground plane (x, z), m/s, root motion included
	feet_v: [2][2]f32, // foot velocities in the ground plane, m/s
	facing: f32,       // which way the body faces (hips and shoulders together), radians, 0 = +Z, positive towards +X
}

Stance :: enum {
	Stand,  // hips at 75 % of standing height or more
	Crouch, // 50 - 75 %
	Low,    // 30 - 50 %: kneeling, sitting on the ground
	Floor,  // below 30 %: prone, lying, crawling
}

STANCE_NAMES := [Stance]string {
	.Stand  = "stand",
	.Crouch = "crouch",
	.Low    = "low",
	.Floor  = "floor",
}

// The model's descriptor bones; `missing` names the first one it lacks ("" if none).
desc_bones :: proc(model: rl.Model) -> (bones: Desc_Bones, missing: string) {
	for name, b in DESC_BONE_NAMES {
		bones[b] = model_bone(model, name)
		if bones[b] < 0 && missing == "" do missing = name
	}
	return
}

// A bone's position at a fractional keyframe, character space, metres. `units`: model
// units per metre (rig_make's units_per_metre).
@(private = "file")
desc_at :: proc(rt: Retarget, frame: f32, b: int, units: f32) -> [3]f32 {
	return linalg.mul(1 / rt.correction, key_bone(rt, frame, b)) / units
}

// The root motion at a fractional keyframe, character space, metres.
@(private = "file")
desc_root_at :: proc(rt: Retarget, frame: f32, units: f32) -> [3]f32 {
	n := len(rt.root_motion)
	if n == 0 do return {}
	f := clamp(frame, 0, f32(n - 1))
	m: [3]f32
	if k := int(f); f32(k) == f {
		m = rt.root_motion[k] // on a keyframe: exactly its value
	} else {
		i := min(k, max(n - 2, 0))
		j := min(i + 1, n - 1)
		m = rt.root_motion[i] + (rt.root_motion[j] - rt.root_motion[i]) * (f - f32(i))
	}
	return linalg.mul(1 / rt.correction, m) / units
}

// The standing hips height of the model, metres: hips above the lower foot in its
// bind pose. What stances are measured against.
bind_hips_height :: proc(model: rl.Model, rt: Retarget, bones: Desc_Bones, units: f32) -> f32 {
	at :: proc(model: rl.Model, rt: Retarget, b: int, units: f32) -> [3]f32 {
		return linalg.mul(1 / rt.correction, model.skeleton.bindPose[b].translation) / units
	}
	hips := at(model, rt, bones[.Hips], units)
	lf := at(model, rt, bones[.Left_Foot], units)
	rf := at(model, rt, bones[.Right_Foot], units)
	return hips.y - min(lf.y, rf.y)
}

// The clip's floor, metres: the lowest any foot, hand or the head gets.
clip_floor :: proc(rt: Retarget, bones: Desc_Bones, units: f32) -> f32 {
	floor := max(f32)
	for f in 0 ..< int(rt.animation.keyframeCount) {
		for b in DESC_LIMBS do floor = min(floor, desc_at(rt, f32(f), bones[b], units).y)
	}
	return floor
}

// The descriptor at a (fractional) keyframe. Velocities are central differences over a
// frame either side, one-sided at the clip's ends; root motion included.
describe_at :: proc(rt: Retarget, bones: Desc_Bones, units: f32, frame: f32, floor: f32) -> (d: Desc) {
	n := int(rt.animation.keyframeCount)
	last := f32(max(n - 1, 0))
	f := clamp(frame, 0, last)
	dt := 1 / max(rt.fps, 1)
	hips := desc_at(rt, f, bones[.Hips], units)
	limbs := DESC_LIMBS
	for b, i in limbs do d.limbs[i] = desc_at(rt, f, bones[b], units) - hips
	d.hips_h = hips.y - floor

	a, b := max(f - 1, 0), min(f + 1, last)
	span := (b - a) * dt
	if span > 0 {
		world :: proc(rt: Retarget, f: f32, bone: int, units: f32) -> [3]f32 {
			return desc_at(rt, f, bone, units) + desc_root_at(rt, f, units)
		}
		// Vertical speed is left out: in a game, falling and landing speeds come from physics.
		d.hips_v = ((world(rt, b, bones[.Hips], units) - world(rt, a, bones[.Hips], units)) / span).xz
		d.feet_v[0] = ((world(rt, b, bones[.Left_Foot], units) - world(rt, a, bones[.Left_Foot], units)) / span).xz
		d.feet_v[1] = ((world(rt, b, bones[.Right_Foot], units) - world(rt, a, bones[.Right_Foot], units)) / span).xz
	}
	d.facing, _ = facing_from(
		desc_at(rt, f, bones[.Left_Up_Leg], units), desc_at(rt, f, bones[.Right_Up_Leg], units),
		desc_at(rt, f, bones[.Left_Arm], units), desc_at(rt, f, bones[.Right_Arm], units),
	)
	return
}

// Which way the body faces at every frame, radians; frames without a facing (lying on his
// side) keep the last one's.
clip_facings :: proc(rt: Retarget, bones: Desc_Bones, allocator := context.allocator) -> []f32 {
	out := make([]f32, int(rt.animation.keyframeCount), allocator)
	for &y, f in out {
		got, ok := facing_from(
			desc_at(rt, f32(f), bones[.Left_Up_Leg], 1), desc_at(rt, f32(f), bones[.Right_Up_Leg], 1),
			desc_at(rt, f32(f), bones[.Left_Arm], 1), desc_at(rt, f32(f), bones[.Right_Arm], 1),
		)
		y = got if ok else out[max(f - 1, 0)]
	}
	return out
}

stance_of :: proc(hips_h, stand_h: f32) -> Stance {
	r := hips_h / max(stand_h, 0.01)
	switch {
	case r >= 0.75: return .Stand
	case r >= 0.5:  return .Crouch
	case r >= 0.3:  return .Low
	}
	return .Floor
}

// Centimetres of mismatch between `a` (where one clip leaves off) and `b` (where the
// next starts).
desc_cost :: proc(a, b: Desc) -> f32 {
	sum: f32 = 0
	for i in 0 ..< 5 do sum += linalg.length2(a.limbs[i] - b.limbs[i])
	rms := math.sqrt(sum / 5) * 100
	hv := linalg.length(a.hips_v - b.hips_v) * 10
	fv := (linalg.length(a.feet_v[0] - b.feet_v[0]) + linalg.length(a.feet_v[1] - b.feet_v[1])) * 2.5
	return rms + hv + fv
}

// The same body seen from a heading turned by -yaw.
desc_turned :: proc(d: Desc, yaw: f32) -> (out: Desc) {
	out = d
	if yaw == 0 do return
	flat :: proc(yaw: f32, v: [2]f32) -> [2]f32 {return yaw_vec(yaw, {v.x, 0, v.y}).xz}
	for &l in out.limbs do l = yaw_vec(yaw, l)
	out.hips_v = flat(yaw, d.hips_v)
	for &v in out.feet_v do v = flat(yaw, v)
	out.facing = wrap_angle(d.facing + yaw)
	return
}

// The facing jump from `a` to `b`, radians, -pi .. pi.
desc_turn :: proc(a, b: Desc) -> f32 {
	return wrap_angle(b.facing - a.facing)
}
