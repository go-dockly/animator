package anim

// Turning: a clip's change of heading, carried into whatever plays next.
//
// Root motion carries a clip's travel into the character's position; a clip that turns
// the body (stand_unarmed_turn_left_90) needs the same for its heading, or the next clip
// starts facing the old way and the character snaps back. clip_extract_turn moves the
// turn out of the bones into a per-frame yaw track (Clip.root_yaw) the way the converter
// moves travel into Clip.root_motion: the bones keep only what's left (sway, a glance),
// and the Animator adds the track to its `yaw`, so at the end of the clip the pose is
// back to facing +Z and the heading has turned instead.
//
// Facing is measured as libgraph does: perpendicular to the hip and shoulder lines
// together, in the ground plane (hips alone mislead: idles and rifle stances stand
// bladed, climbs twist the pelvis). Angles are radians about +Y, 0 faces +Z, positive
// turns towards +X: the convention of Animator.yaw.

import "core:math"

// Seconds of facing averaged into each frame of the yaw track, so the heading follows the
// body's turn but not the hips' sway in every step.
TURN_SMOOTH :: 0.3

// Which way the body faces at a frame, radians. ok is false when the clip lacks the hip
// or shoulder bones, or the body has no horizontal facing (lying on its side).
clip_facing :: proc(clip: Clip, frame: int) -> (yaw: f32, ok: bool) {
	nb := len(clip.bones)
	lu, ru := find_clip_bone(clip, "LeftUpLeg"), find_clip_bone(clip, "RightUpLeg")
	la, ra := find_clip_bone(clip, "LeftArm"), find_clip_bone(clip, "RightArm")
	if lu < 0 || ru < 0 || la < 0 || ra < 0 || nb == 0 do return 0, false
	f := clamp(frame, 0, clip.frame_count - 1)
	row := clip.frames[f * nb:(f + 1) * nb]
	return facing_from(row[lu].t, row[ru].t, row[la].t, row[ra].t)
}

// The heading at every frame relative to frame 0, unwrapped (a 180 turn reads +-pi in
// the direction it turned, a turn past 180 keeps counting), radians. nil if the clip
// has no facing (see clip_facing); frames without one keep the last.
clip_facing_track :: proc(clip: Clip, allocator := context.temp_allocator) -> []f32 {
	nf := clip.frame_count
	if nf < 1 do return nil
	first, ok := clip_facing(clip, 0)
	if !ok do return nil
	track := make([]f32, nf, allocator)
	prev := first
	for f in 1 ..< nf {
		y, fok := clip_facing(clip, f)
		if !fok {
			track[f] = track[f - 1]
			continue
		}
		track[f] = track[f - 1] + wrap_angle(y - prev)
		prev = y
	}
	return track
}

// The clip's net turn, first frame to last, radians (0 if it has no facing).
clip_turn :: proc(clip: Clip) -> f32 {
	track := clip_facing_track(clip)
	if track == nil do return 0
	return track[len(track) - 1]
}

// An angle brought into -pi .. pi.
wrap_angle :: proc(a: f32) -> f32 {
	x := math.mod(a + math.PI, 2 * math.PI)
	if x < 0 do x += 2 * math.PI
	return x - math.PI
}

// Rotate a clip-space vector by `yaw` about +Y.
@(private)
yaw_vec :: proc(yaw: f32, v: [3]f32) -> [3]f32 {
	s, c := math.sin(yaw), math.cos(yaw)
	return {c * v.x + s * v.z, v.y, -s * v.x + c * v.z}
}

// Move the clip's turn out of the bones into Clip.root_yaw, the way root motion holds
// its travel; returns the net turn, radians. The track follows the body's facing,
// smoothed over TURN_SMOOTH seconds and pinned to 0 at the first frame and the net turn
// at the last, so the last pose faces the way the first did. Every frame's bones and the
// root motion are turned back by the track, so pose + root motion + heading reproduce the
// clip exactly. Call once, before retarget.
clip_extract_turn :: proc(clip: ^Clip, allocator := context.allocator) -> f32 {
	nb, nf := len(clip.bones), clip.frame_count
	if nb == 0 || nf < 2 do return 0
	raw := clip_facing_track(clip^)
	if raw == nil do return 0
	net := raw[nf - 1]

	// Smooth, then pin the ends.
	half := max(int(TURN_SMOOTH * clip.fps * 0.5), 0)
	track := make([]f32, nf, context.temp_allocator)
	for f in 0 ..< nf {
		sum: f32 = 0
		for k in f - half ..= f + half do sum += raw[clamp(k, 0, nf - 1)]
		track[f] = sum / f32(2 * half + 1)
	}
	s0, s1 := track[0], track[nf - 1] - net
	for f in 0 ..< nf {
		k := f32(f) / f32(nf - 1)
		track[f] -= s0 + (s1 - s0) * k
	}

	clip_turn_heading(clip, track, allocator)
	return net
}

// Turn the character's heading by `track` (radians, one per frame, on top of the turning
// the clip does already) without moving the body: the bones are turned back by it, and
// the root motion's steps with them, each walked under the heading reached by then.
@(private)
clip_turn_heading :: proc(clip: ^Clip, track: []f32, allocator := context.allocator) {
	nb, nf := len(clip.bones), clip.frame_count
	moved := make([][3]f32, nf, context.temp_allocator)
	copy(moved, clip.root_motion)
	for f in 0 ..< nf {
		for i in 0 ..< nb {
			p := &clip.frames[f * nb + i]
			p.t = yaw_vec(-track[f], p.t)
			p.r = yaw_rotation(-track[f]) * p.r
		}
		if f > 0 {
			step := moved[f] - moved[f - 1]
			clip.root_motion[f] = clip.root_motion[f - 1] + yaw_vec(-(track[f - 1] + track[f]) * 0.5, step)
		}
	}

	old := clip.root_yaw
	clip.root_yaw = make([]f32, nf, allocator)
	for f in 0 ..< nf do clip.root_yaw[f] = track[f] + (old[f] if old != nil else 0)
	if old != nil do delete(old, allocator)
}

// Let the heading settle over the clip's last second so that `next`, played after it, starts
// out facing the way this one's body ends up. Where a body faces and where the character is
// headed are not the same: a fighting stance stands 30 degrees bladed to it, and going into
// one from a heading taken off the body would twist the body by that much. Radians turned.
clip_lead_into :: proc(clip: ^Clip, next: Clip, allocator := context.allocator) -> f32 {
	nf := clip.frame_count
	ends, ok := clip_facing(clip^, nf - 1)
	starts, next_ok := clip_facing(next, 0)
	if !ok || !next_ok || nf < 2 do return 0
	by := wrap_angle(ends - starts)
	first := max(nf - 1 - int(clip.fps), 0)
	track := make([]f32, nf, context.temp_allocator)
	for f in first ..< nf do track[f] = by * math.smoothstep(f32(0), 1, f32(f - first) / f32(nf - 1 - first))
	clip_turn_heading(clip, track, allocator)
	return by
}

// The heading a clip has turned by `time`, radians: its yaw track, and for a loop the
// whole turn of every cycle before. 0 for clips that don't turn.
root_yaw_at :: proc(rt: Retarget, time: f32, loop: bool) -> f32 {
	if rt.root_yaw == nil do return 0
	last := rt.animation.keyframeCount - 1
	f := time * rt.fps
	cycles: f32 = 0
	if loop {
		cycles = math.floor(f / f32(last))
		f -= cycles * f32(last)
	} else {
		f = clamp(f, 0, f32(last))
	}
	i := min(int(f), int(last) - 1)
	t := f - f32(i)
	y := rt.root_yaw[i] + (rt.root_yaw[i + 1] - rt.root_yaw[i]) * t
	return y + rt.root_yaw[last] * cycles
}

// Which way the body faces against the heading at a fractional keyframe, radians.
rt_facing :: proc(rt: Retarget, frame: f32) -> f32 {
	if len(rt.facing) == 0 do return 0
	i := clamp(int(frame), 0, len(rt.facing) - 1)
	j := min(i + 1, len(rt.facing) - 1)
	return rt.facing[i] + wrap_angle(rt.facing[j] - rt.facing[i]) * clamp(frame - f32(i), 0, 1)
}

// Rotate a model-space vector by `yaw` about the model's up: what turning the character
// by `yaw` does to it. rt only gives the model's axes (any clip of the rig will do).
turn_model :: proc(rt: Retarget, yaw: f32, v: [3]f32) -> [3]f32 {
	if yaw == 0 do return v
	return rotate(rt.correction * yaw_rotation(yaw) * (1 / rt.correction), v)
}

// Where a clip played from time 0 has taken the root by `time`, and how far it has
// turned: root motion walked under the turning heading, model space. For a clip
// shown on its own (the sandbox); a player adds root_motion_at differences under its
// heading instead, which comes to the same.
root_path_at :: proc(rt: Retarget, time: f32, loop: bool) -> (pos: [3]f32, yaw: f32) {
	if rt.root_yaw == nil do return root_motion_at(rt, time, loop), 0
	last := int(rt.animation.keyframeCount) - 1
	if last < 1 do return
	dur := f32(last) / rt.fps
	// One cycle's travel and turn, then whole cycles, then the part of the last.
	cycle :: proc(rt: Retarget, upto: f32) -> (pos: [3]f32) {
		last := int(rt.animation.keyframeCount) - 1
		f := clamp(upto * rt.fps, 0, f32(last))
		for i in 0 ..< last {
			if f32(i) >= f do break
			k := min(f - f32(i), 1)
			a, b := rt.root_motion[i], rt.root_motion[i] + (rt.root_motion[i + 1] - rt.root_motion[i]) * k
			ya := rt.root_yaw[i]
			yb := ya + (rt.root_yaw[i + 1] - ya) * k
			pos += turn_model(rt, (ya + yb) * 0.5, b - a)
		}
		return
	}
	t := time
	if loop {
		n := int(math.floor(time / dur))
		if n > 0 {
			whole := cycle(rt, dur)
			turn := rt.root_yaw[last]
			for c in 0 ..< n do pos += turn_model(rt, turn * f32(c), whole)
			yaw = turn * f32(n)
			t -= f32(n) * dur
		}
	}
	pos += turn_model(rt, yaw, cycle(rt, t))
	yaw += root_yaw_at(rt, t, false)
	return
}

// Facing from the hip and shoulder joints, Y up: perpendicular to the hip line and
// the shoulder line together, in the ground plane. Radians, 0 = +Z, positive towards +X.
facing_from :: proc(left_hip, right_hip, left_shoulder, right_shoulder: [3]f32) -> (yaw: f32, ok: bool) {
	flat :: proc(v: [3]f32) -> [3]f32 {
		l := math.sqrt(v.x * v.x + v.z * v.z)
		return {v.x / l, 0, v.z / l} if l > 1e-6 else {}
	}
	r := flat(right_hip - left_hip) + flat(right_shoulder - left_shoulder)
	if r.x * r.x + r.z * r.z < 1e-4 do return 0, false
	// forward = up x right
	return math.atan2(r.z, -r.x), true
}

// Turn a whole clip by `yaw` radians about +Y (chains.json's "turn" clip option): every
// pose and the root motion, about the point under the hips at the first frame, so the
// clip starts where it did and only faces another way. The rest pose stays: retargeting
// measures the turn against it. For clip sets recorded facing different ways (one faces
// the ladder at -Z, the next at +Z). Call before retarget.
clip_turn_by :: proc(clip: ^Clip, yaw: f32) {
	nb := len(clip.bones)
	if nb == 0 || clip.frame_count < 1 || yaw == 0 do return
	hips := find_clip_bone(clip^, "Hips")
	pivot: [3]f32
	if hips >= 0 do pivot = {clip.frames[hips].t.x, 0, clip.frames[hips].t.z}
	q := yaw_rotation(yaw)
	for &p in clip.frames {
		p.t = pivot + yaw_vec(yaw, p.t - pivot)
		p.r = q * p.r
	}
	for &m in clip.root_motion do m = yaw_vec(yaw, m)
}
