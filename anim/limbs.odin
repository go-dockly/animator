package anim

// Hands and feet on targets, on the model: a pose is sampled from the clips (blended
// as chain_apply blends), each held limb is moved by two-bone IK (ik.odin) so its
// hand or foot lands on its target, and the result goes to the model as a one-frame
// animation. The sandbox uses it to put a ladder chain's hands and feet on the rungs
// (run_pose); a game uses it through animator_hold, with its own ladders, ledges and
// ground.
//
// Targets are in model space here; rig_from_world turns world metres into it.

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
