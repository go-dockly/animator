package anim

// Going any way without turning: a guard who keeps his rifle on you while he steps
// aside, backs off or closes in.
//
// A state in chains.json with "ways" instead of "clip" has eight clips of one gait, one
// for each direction, recorded in step with each other:
//
//   "walk": { "ways": "stand_rifle_ready_walk_*", "loop": true, "next": [...] }
//
// The * stands for fwd, fwd_left, left, back_left, back, back_right, right and fwd_right.
// They have to be equally long. The game says which way to go, and where he looks
// is the heading, as always:
//
//   anim.animator_go(&guard, {0, 0, 1})         // a direction in the world, every frame
//   anim.animator_look(&guard, commando, dt)    // turn the heading to a point, as fast as he can
//
// The two clips on either side of the direction are blended, at the same moment of the
// step. A new direction is swung round to at WAY_RATE, so the legs pass through what lies
// between. From one gait to another, and to a gait from an idle recorded with them,
// "phase": "keep" on the transition carries on at the same moment of the step too.

import "core:math"
import "core:math/linalg"

WAYS :: 8
WAY_NAMES := [WAYS]string{"fwd", "fwd_left", "left", "back_left", "back", "back_right", "right", "fwd_right"}

WAY_RATE  :: 2 * math.PI // radians a second the direction swings round
LOOK_RATE :: 1.5 * math.PI // radians a second animator_look turns the heading

// What a state plays: one clip, or two of its ways.
Part :: struct {
	a, b: int, // clips; the same but for ways
	mix:  f32, // 0 all a, 1 all b
}

// `way`: radians from the heading, positive to his left like Animator.yaw.
way_part :: proc(st: ^State, way: f32) -> Part {
	x := math.mod(way / (2 * math.PI) + 2, 1) * WAYS
	i := int(x) % WAYS
	return {st.clips[i], st.clips[(i + 1) % WAYS], x - math.floor(x)}
}

part_now :: proc(p: ^Chain_Player) -> Part {
	st := chain_current(p)
	return way_part(st, p.way) if st.ways else {p.clip, p.clip, 0}
}

// The clip that has the larger say, for tools and for measuring seams.
part_main :: proc(q: Part) -> int {return q.a if q.mix < 0.5 else q.b}

part_hips :: proc(q: Part, rts: []Retarget, time: f32, loop: bool) -> [3]f32 {
	if q.mix == 0 || rts[q.a].hips < 0 do return hips_at(rts[q.a], time, loop)
	return part_bone(q, rts, time, loop, rts[q.a].hips)
}

part_facing :: proc(q: Part, rts: []Retarget, time: f32, loop: bool) -> f32 {
	a := rt_facing(rts[q.a], frame_at(rts[q.a], time, loop))
	if q.mix == 0 do return a
	return a + wrap_angle(rt_facing(rts[q.b], frame_at(rts[q.b], time, loop)) - a) * q.mix
}

// Root movement and turn from t0 to t1. Ways don't turn (chain_load sees to it).
part_move :: proc(q: Part, rts: []Retarget, t0, t1: f32, loop: bool) -> (move: [3]f32, turn: f32) {
	a := rts[q.a]
	move = root_motion_at(a, t1, loop) - root_motion_at(a, t0, loop)
	turn = root_yaw_at(a, t1, loop) - root_yaw_at(a, t0, loop)
	if q.mix != 0 do move += (root_motion_at(rts[q.b], t1, loop) - root_motion_at(rts[q.b], t0, loop) - move) * q.mix
	return
}

part_bone :: proc(q: Part, rts: []Retarget, time: f32, loop: bool, bone: int) -> [3]f32 {
	a, b := rts[q.a], rts[q.b]
	fa := frame_at(a, time, loop)
	if q.mix == 0 do return key_bone(a, fa, bone)
	if bone == a.hips do return mix_bone(a, b, fa, frame_at(b, time, loop), q.mix, bone).translation
	pose := make([]Transform, len(a.poses[0]), context.temp_allocator)
	part_sample(q, rts, time, loop, pose)
	return pose[bone].translation
}

part_sample :: proc(q: Part, rts: []Retarget, time: f32, loop: bool, out: []Transform) {
	a, b := rts[q.a], rts[q.b]
	sample_pose(a, frame_at(a, time, loop), out)
	if q.mix == 0 do return
	bones := a.skel.bones
	other := make([]Transform, len(out), context.temp_allocator)
	first := make([]Transform, len(out), context.temp_allocator)
	placed := make([]bool, len(out), context.temp_allocator)
	copy(first, out)
	sample_pose(b, frame_at(b, time, loop), other)
	place :: proc(bones: []Bone, a, b, out: []Transform, placed: []bool, mix: f32, n: int) {
		if placed[n] do return
		placed[n] = true
		up := bones[n].parent if len(bones) > 0 else -1
		if up < 0 {
			out[n] = lerp_transform(a[n], b[n], mix)
			return
		}
		place(bones, a, b, out, placed, mix, up)
		out[n] = mix_under(out[up], a[up], a[n], b[up], b[n], mix)
	}
	for n in 0 ..< len(out) do place(bones, first, other, out, placed, q.mix, n)
	if len(bones) == 0 do return

	// Every bone has its length, but a foot at the end of two of them is off the path
	// between the two feet, and slides. Put it there; the knee gives.
	for leg in a.legs {
		if leg[0] < 0 || leg[1] < 0 || leg[2] < 0 do continue
		foot := lerp_transform(first[leg[2]], other[leg[2]], q.mix)
		knee := leg_knee(out[leg[0]].translation, out[leg[1]].translation, out[leg[2]].translation, foot.translation)
		thigh := ik_swing(linalg.normalize(out[leg[1]].translation - out[leg[0]].translation), linalg.normalize(knee.at - out[leg[0]].translation))
		shin := ik_swing(linalg.normalize(out[leg[2]].translation - out[leg[1]].translation), linalg.normalize(knee.foot - knee.at))
		was := out[leg[2]]
		out[leg[0]].rotation = thigh * out[leg[0]].rotation
		out[leg[1]] = {knee.at, shin * out[leg[1]].rotation, out[leg[1]].scale}
		turned := foot.rotation * (1 / was.rotation)
		for &t, n in out {
			for p := n; p >= 0; p = bones[p].parent do if p == leg[2] {
				t.translation = knee.foot + rotate(turned, t.translation - was.translation)
				t.rotation = turned * t.rotation
				break
			}
		}
	}
}

// Where the knee goes for the foot to get to `goal`, bent the way it is; and the foot,
// short of the goal if the leg is.
@(private = "file")
leg_knee :: proc(hip, knee, foot, goal: [3]f32) -> (r: struct {at, foot: [3]f32}) {
	l1, l2 := linalg.length(knee - hip), linalg.length(foot - knee)
	d := goal - hip
	reach := clamp(linalg.length(d), abs(l1 - l2) + 1e-4, (l1 + l2) * 0.9999)
	along := linalg.normalize(d)
	bend := knee - hip
	bend -= along * linalg.dot(bend, along)
	if linalg.length(bend) < 1e-5 do return {knee, foot}
	x := (l1 * l1 + reach * reach - l2 * l2) / (2 * reach)
	return {hip + along * x + linalg.normalize(bend) * math.sqrt(max(l1 * l1 - x * x, 0)), hip + along * reach}
}

// Two poses' bone between them, hung on its parent `up`. Between a leg turned out and
// one pointing ahead the joints' positions would average to a leg too short, down to 59%
// from fwd_left to left at a sprint; their turns against the parent keep every bone its length.
@(private = "file")
mix_under :: proc(up, a_up, a, b_up, b: Transform, mix: f32) -> Transform {
	under :: proc(up, t: Transform) -> Transform {
		u := 1 / up.rotation
		return {rotate(u, t.translation - up.translation), u * t.rotation, t.scale}
	}
	t := lerp_transform(under(a_up, a), under(b_up, b), mix)
	return {up.translation + rotate(up.rotation, t.translation), up.rotation * t.rotation, t.scale}
}

// One bone of part_sample's pose.
@(private = "file")
mix_bone :: proc(a, b: Retarget, fa, fb, mix: f32, bone: int) -> Transform {
	key :: proc(rt: Retarget, f: f32, n: int) -> Transform {
		last := len(rt.poses) - 1
		i := clamp(int(f), 0, last)
		return lerp_transform(rt.poses[i][n], rt.poses[min(i + 1, last)][n], f - f32(i) if i < last else 0)
	}
	up := a.skel.bones[bone].parent if len(a.skel.bones) > 0 else -1
	ta, tb := key(a, fa, bone), key(b, fb, bone)
	if up < 0 do return lerp_transform(ta, tb, mix)
	return mix_under(mix_bone(a, b, fa, fb, mix, up), key(a, fa, up), ta, key(b, fb, up), tb, mix)
}

// Swing p.way towards p.way_want, the shorter way round.
@(private)
way_ease :: proc(p: ^Chain_Player, dt: f32) {
	d := wrap_angle(p.way_want - p.way)
	p.way = wrap_angle(p.way + clamp(d, -WAY_RATE * dt, WAY_RATE * dt))
}

// Which way to go, radians from the heading, positive to his left. For states with "ways".
chain_go :: proc(p: ^Chain_Player, way: f32) {
	p.way_want = wrap_angle(way)
	if !chain_current(p).ways do p.way = p.way_want // nothing to swing from
}

// Go towards `direction` (world, any length but 0) whichever way he faces, in the states
// that have "ways". Call it every frame while he goes, as his heading may turn.
animator_go :: proc(a: ^Animator, direction: [3]f32) {
	if direction.x == 0 && direction.z == 0 do return
	if a.in_chain do chain_go(&a.player, math.atan2(direction.x, direction.z) - a.yaw)
}

// Turn the heading towards a point in the world, at most `rate` radians a second.
// Returns how far off he still is, radians.
animator_look :: proc(a: ^Animator, at: [3]f32, dt: f32, rate: f32 = LOOK_RATE) -> f32 {
	d := at - a.position
	if linalg.length([2]f32{d.x, d.z}) < 1e-3 do return 0
	off := wrap_angle(math.atan2(d.x, d.z) - a.yaw)
	step := clamp(off, -rate * dt, rate * dt)
	a.yaw = wrap_angle(a.yaw + step)
	return off - step
}
