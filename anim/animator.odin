package anim

// What a game uses: one Rig per character model, one Animator per character.
//
//   rig, _ := anim.rig_make(soldier.skeleton, clips[:], units_per_metre = 100)
//   at_top := anim.chain_flag_id(chains, "at_top")
//
//   a := anim.Animator{rig = &rig, chains = chains, position = {4, 0, 2}}
//   anim.animator_play_chain(&a, anim.chain_find(chains, "ladder_up"))
//
//   // every frame
//   anim.animator_set_flag(&a, at_top, soldier_reached_top)
//   anim.animator_update(&a, dt)          // moves a.position by the root motion, turns a.yaw
//   if anim.animator_finished(&a) do anim.animator_play_clip(&a, idle)
//   pose  := anim.animator_pose(&a)       // a Transform per bone, for whatever draws him
//   place := anim.animator_place(&a)      // and where he stands
//   skin.add(&skins, &soldier, pose, place)
//
// Everything an Animator reports is in world metres with Y up; `yaw` turns the
// character about Y (0 faces +Z). The model's own units and axes stay inside the Rig.

import "core:math"
import "core:math/linalg"

// Shared by every character drawn with the same model: the clips retargeted onto it
// once. Several soldiers on one model share one Rig.
Rig :: struct {
	skel:     Skeleton,     // not owned
	clips:    []Clip,       // not owned; the slice the rig was made from
	rts:      []Retarget,   // one per clip, same order
	to_world: quaternion128, // model space -> character space (Y up, facing +Z)
	scale:    f32,          // metres per model unit
	ik:       Limb_IK,      // made on first use (animator_hold); the model's limbs for IK
	limp:     Limp_Body,    // made on first use (limp_start)
}

// Retarget every clip onto the model. Load chains (chain_load) before this: its clip
// options change the clips.
rig_make :: proc(skel: Skeleton, clips: []Clip, units_per_metre: f32 = 1, allocator := context.allocator) -> (rig: Rig, ok: bool) {
	if len(clips) == 0 do return {}, false
	rig.skel = skel
	legs := [2][3]int{
		{model_bone(skel, "LeftUpLeg"), model_bone(skel, "LeftLeg"), model_bone(skel, "LeftFoot")},
		{model_bone(skel, "RightUpLeg"), model_bone(skel, "RightLeg"), model_bone(skel, "RightFoot")},
	}
	rig.clips = clips
	rig.scale = 1 / units_per_metre
	rig.rts = make([]Retarget, len(clips), allocator)
	for c, i in clips {
		rt, rt_ok := retarget(skel, c, allocator)
		if !rt_ok {
			rig_destroy(&rig, allocator)
			return {}, false
		}
		rt.skel, rt.legs = skel, legs
		rig.rts[i] = rt
	}
	for c, i in clips do if c.legs > 0 do clip_legs(&rig.rts[i], rig.rts[c.legs - 1], clips[c.legs - 1].loop != .Once, skel, allocator)
	if bones, missing := desc_bones(skel); missing == "" {
		for &rt in rig.rts do rt.facing = clip_facings(rt, bones, allocator)
	}
	rig.to_world = 1 / rig.rts[0].correction
	return rig, true
}

rig_destroy :: proc(rig: ^Rig, allocator := context.allocator) {
	for &rt in rig.rts do retarget_destroy(&rt, allocator)
	delete(rig.rts, allocator)
	limb_ik_destroy(&rig.ik)
	delete(rig.limp.turns)
	rig^ = {}
}

rig_clip :: proc(rig: ^Rig, name: string) -> int {
	for c, i in rig.clips do if c.name == name do return i
	return -1
}

// A model-space position or offset in character space, metres.
rig_to_world :: proc(rig: ^Rig, v: [3]f32) -> [3]f32 {
	return linalg.mul(rig.to_world, v) * rig.scale
}

// One character.
Animator :: struct {
	rig:      ^Rig,
	chains:   ^Chain_Set,
	position: [3]f32, // world metres: where the character stands
	yaw:      f32,    // radians about +Y; 0 faces +Z
	seed:     u64,    // picks from clip pools and random exits; each character needs his own (animator_individual) (0: 1)
	pace:     f32,    // how fast he does everything, 1 as recorded (0: 1); see animator_individual

	in_chain: bool,
	player:   Chain_Player,
	clip:     int,  // when not in a chain
	time:     f32,
	loop:     bool,
	holds:    [Limb]Hold, // hands and feet put on targets by IK when drawn
	// Uneven ground (limbs.odin, limb_ground): when set, the feet stand on it, the
	// body comes down for the lower foot. `position` is still where the character
	// stands; keep its y on the ground under it.
	ground:      Ground,
	ground_user: rawptr,
	ground_state: Ground_State, // eases the ground's changes over time
	last_dt:     f32,
	limp:        Limp, // he no longer plays but hangs and falls (limp.odin); animator_update leaves him be
}

// A hand or foot held on a point in the world (a rung, a ledge, a step): weight 0 lets
// the animation move it, 1 puts it on the point, between blends; ease it in and out.
Hold :: struct {
	target: [3]f32, // world metres
	weight: f32,
}

// Hold a hand or foot on a world point by `weight` (0 releases it). The arm or leg
// bends to reach it by two-bone IK; beyond reach it stretches towards it.
animator_hold :: proc(a: ^Animator, limb: Limb, target: [3]f32, weight: f32 = 1) {
	a.holds[limb] = Hold{target, clamp(weight, 0, 1)}
}

animator_play_clip :: proc(a: ^Animator, clip: int, loop := true) {
	a.in_chain, a.clip, a.time, a.loop = false, clip, 0, loop
}

// Make him one of a kind: his own picks and random exits, and a pace of his own, up to
// PACE_SPREAD faster or slower than recorded. A squad given different seeds drifts out of
// step within a few paces and stays out of it. Steps scale with the pace, so feet don't
// slide. The same seed always makes the same man. Call it before playing anything.
PACE_SPREAD :: 0.06
animator_individual :: proc(a: ^Animator, seed: u64) {
	p := Chain_Player{rng = seed}
	a.pace = 1 + (2 * chain_rand(&p) - 1) * PACE_SPREAD
	a.seed = p.rng
}

// Put him somewhere in the middle of the loop he has just begun (animator_play_chain,
// animator_play_clip), so guards who start standing about together don't all shift their
// weight at once. Nothing happens in a clip that plays once.
animator_scatter :: proc(a: ^Animator) {
	p := &a.player
	if a.in_chain && chain_current(p).loop && p.from_clip < 0 do p.time = chain_rand(p) * a.rig.rts[p.clip].duration
	if !a.in_chain && a.loop {
		q := Chain_Player{rng = a.seed}
		a.time = chain_rand(&q) * a.rig.rts[a.clip].duration
	}
}

animator_play_chain :: proc(a: ^Animator, chain: int) {
	a.in_chain = true
	// Each chain played carries on the picks of the last, so replaying one varies too.
	seed := a.player.rng if a.player.set != nil else (a.seed if a.seed != 0 else 1)
	chain_start(&a.player, a.chains, chain, seed)
}

animator_set_flag :: proc(a: ^Animator, flag_id: int, on := true) {
	if a.in_chain do chain_set_flag_id(&a.player, flag_id, on)
}

// A chain reached "done", or a clip played once reached its end.
animator_finished :: proc(a: ^Animator) -> bool {
	if a.in_chain do return a.player.done && a.player.from_clip < 0
	return !a.loop && a.time >= a.rig.rts[a.clip].duration
}

// Advance by dt seconds, move the character by its root motion and turn `yaw` by the
// clips' turns (turn_root_motion). Returns the move, world metres.
animator_update :: proc(a: ^Animator, dt: f32) -> (moved: [3]f32) {
	moved = animator_step(a, dt * (a.pace if a.pace > 0 else 1))
	a.last_dt = dt
	return
}

// animator_update at the recorded pace, for two who have to keep time (scene.odin).
@(private)
animator_step :: proc(a: ^Animator, dt: f32) -> (moved: [3]f32) {
	a.last_dt = dt
	if a.limp.on do return
	local: [3]f32
	turn: f32
	if a.in_chain {
		local, turn = chain_step(&a.player, a.rig.rts, dt)
	} else {
		rt := a.rig.rts[a.clip]
		t1 := a.time + dt
		if !a.loop do t1 = min(t1, rt.duration)
		turn = root_yaw_at(rt, t1, a.loop) - root_yaw_at(rt, a.time, a.loop)
		// Walked under the heading halfway through this step's turn.
		local = turn_model(rt, turn * 0.5, root_motion_at(rt, t1, a.loop) - root_motion_at(rt, a.time, a.loop))
		a.time = t1
	}
	moved = linalg.mul(yaw_rotation(a.yaw), rig_to_world(a.rig, local))
	a.position += moved
	a.yaw = wrap_angle(a.yaw + turn)
	return
}

// The character's pose now, a Transform per bone in the model's space. It is the rig's
// own memory, good until the next pose of a character with the same rig.
animator_pose :: proc(a: ^Animator) -> []Transform {
	ik := &a.rig.ik
	if !ik.ready do ik^ = limb_ik_make(a.rig.skel)
	if a.in_chain {
		chain_sample(&a.player, a.rig.rts, ik.pose)
	} else {
		rt := a.rig.rts[a.clip]
		sample_pose(rt, frame_at(rt, a.time, a.loop), ik.pose)
	}
	if a.limp.on {
		limp_pose(a, ik.pose)
		return ik.pose
	}
	// Ground first, so held hands and feet still go where they're held.
	if a.ground != nil {
		limb_ground(ik, a.rig, a.ground, a.ground_user, a.position, yaw_rotation(a.yaw), &a.ground_state, a.last_dt)
	}
	// World target -> relative to the character, unturned, in model space.
	unturn := 1 / yaw_rotation(a.yaw)
	for h, limb in a.holds {
		if h.weight <= 0 do continue
		local := linalg.mul(unturn, h.target - a.position)
		limb_reach(ik, limb, rig_from_world(a.rig, local), h.weight)
	}
	return ik.pose
}

// The model's space -> the world, for a character standing at `position` with `turn`.
rig_place :: proc(rig: ^Rig, position: [3]f32, turn: quaternion128) -> matrix[4, 4]f32 {
	return linalg.matrix4_from_trs(position, turn * rig.to_world, [3]f32{rig.scale, rig.scale, rig.scale})
}

animator_place :: proc(a: ^Animator) -> matrix[4, 4]f32 {
	return rig_place(a.rig, a.position, yaw_rotation(a.yaw))
}

// The hips in world metres (for cameras, picking, line of sight).
animator_hips :: proc(a: ^Animator) -> [3]f32 {
	if a.limp.on do return a.limp.p[.Hips]
	local: [3]f32
	if a.in_chain {
		local = pose_bone(&a.player, a.rig.rts, a.rig.rts[0].hips)
	} else {
		local = hips_at(a.rig.rts[a.clip], a.time, a.loop)
	}
	return a.position + linalg.mul(yaw_rotation(a.yaw), rig_to_world(a.rig, local))
}

// Which way the body faces in the world, radians like Animator.yaw. Not the same as the
// heading: a guard running with a look over his shoulder is headed one way and turned the other.
animator_facing :: proc(a: ^Animator) -> f32 {
	rts := a.rig.rts
	if !a.in_chain do return wrap_angle(a.yaw + rt_facing(rts[a.clip], frame_at(rts[a.clip], a.time, a.loop)))
	p := &a.player
	to := part_facing(part_now(p), rts, p.time, chain_current(p).loop)
	w := chain_weight(p)
	if w >= 1 do return wrap_angle(a.yaw + to)
	from := p.from_yaw + part_facing(p.from_part, rts, p.from_time, p.from_loop)
	return wrap_angle(a.yaw + from + wrap_angle(to - from) * w)
}

Body_Side :: enum u8 {
	Front,
	Back,
	Left,
	Right,
}

// Which side of the body something comes from: where the shot was fired, where the noise
// was. For picking the flag to fire (hit_front, kill_back, ...). With `by_heading` which
// side of where he is headed: for a soldier behind his rifle, whose body stands bladed 50
// degrees to it and whose clips are named by where the rifle points.
animator_side :: proc(a: ^Animator, from: [3]f32, by_heading := false) -> Body_Side {
	d := from - animator_hips(a)
	turn := math.to_degrees(wrap_angle(math.atan2(d.x, d.z) - (a.yaw if by_heading else animator_facing(a))))
	switch {
	case abs(turn) <= 45:  return .Front
	case abs(turn) >= 135: return .Back
	case turn > 0:         return .Left // towards +X (turn.odin)
	}
	return .Right
}

yaw_rotation :: proc(yaw: f32) -> quaternion128 {
	return quaternion128(linalg.quaternion_angle_axis_f32(yaw, {0, 1, 0}))
}

// A bone's model-space position in a chain player's pose, blended the way chain_sample
// blends.
pose_bone :: proc(p: ^Chain_Player, rts: []Retarget, bone: int) -> [3]f32 {
	if bone < 0 do return {}
	to := part_bone(part_now(p), rts, p.time, chain_current(p).loop, bone)
	w := chain_weight(p)
	if w >= 1 do return to
	from := turn_model(rts[p.from_clip], p.from_yaw, part_bone(p.from_part, rts, p.from_time, p.from_loop, bone))
	return from + (to - from) * w
}

// A bone's model-space position at a fractional keyframe.
key_bone :: proc(rt: Retarget, frame: f32, bone: int) -> [3]f32 {
	last := len(rt.poses) - 1
	i := clamp(int(frame), 0, last)
	j := min(i + 1, last)
	a := rt.poses[i][bone].translation
	b := rt.poses[j][bone].translation
	return a + (b - a) * (frame - math.floor(frame) if i < last else 0)
}
