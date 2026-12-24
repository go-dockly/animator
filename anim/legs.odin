package anim

// The upper body of one clip on the legs of another (chains.json's "legs" clip option).
//
// Done on the retargeted keyframes, where both clips are on the same skeleton whatever
// they were captured on. Hips, legs and feet are the other clip's, and so are root motion
// and turn, as it is the legs that travel. Everything above the hips keeps the way it is turned in the
// world, so a level head stays level, and moves along with where the hips carry the spine.

import "core:math"
import "core:math/linalg"

// Give `rt` the lower body of `from`, played from its start and round again if it loops.
clip_legs :: proc(rt: ^Retarget, from: Retarget, loop: bool, skel: Skeleton, allocator := context.allocator) {
	nb := len(rt.poses[0])
	if rt.hips < 0 || from.hips != rt.hips do return
	parent :: proc(skel: Skeleton, b: int) -> int {return skel.bones[b].parent}

	// Lower: the hips, what is above them, and the two legs. The spine is the hips' other child.
	lower := make([]bool, nb, context.temp_allocator)
	for b := rt.hips; b >= 0; b = parent(skel, b) do lower[b] = true
	legs := [2]int{model_bone(skel, "LeftUpLeg"), model_bone(skel, "RightUpLeg")}
	spine := -1
	for b in 0 ..< nb {
		for p := b; p >= 0; p = parent(skel, p) do if p == legs[0] || p == legs[1] do lower[b] = true
	}
	for b in 0 ..< nb do if spine < 0 && !lower[b] && parent(skel, b) == rt.hips do spine = b
	if legs[0] < 0 || legs[1] < 0 || spine < 0 do return

	nf := len(rt.poses)
	row := make([]Transform, nb, context.temp_allocator)
	if rt.root_yaw != nil do delete(rt.root_yaw, allocator)
	rt.root_yaw = make([]f32, nf, allocator) if from.root_yaw != nil else nil
	for f in 0 ..< nf {
		time := f32(f) / rt.fps
		sample_pose(from, frame_at(from, time, loop), row)
		pose := rt.poses[f]
		carried := row[spine].translation - pose[spine].translation
		for b in 0 ..< nb {
			if lower[b] do pose[b] = row[b]
			else do pose[b].translation += carried
		}
		rt.root_motion[f] = root_motion_at(from, time, loop)
		if rt.root_yaw != nil do rt.root_yaw[f] = root_yaw_at(from, time, loop)
	}
}

// Bend a clip's back forward by so many degrees, a third at each joint of the spine, and
// the neck back by as much, so he goes on looking where he looked: a standing man's upper body
// comes down to where a crouching one has his. Negative straightens it.
LEAN_BONES := [?]struct {
	name:  string,
	share: f32,
}{{"Spine", 1.0 / 3}, {"Spine1", 1.0 / 3}, {"Spine2", 1.0 / 3}, {"Neck", -0.5}, {"Head", -0.5}}
clip_lean :: proc(c: ^Clip, degrees: f32) {
	nb := len(c.bones)
	hip_l, hip_r := find_clip_bone(c^, "LeftUpLeg"), find_clip_bone(c^, "RightUpLeg")
	if min(hip_l, hip_r) < 0 do return
	joints: [len(LEAN_BONES)]int
	for l, i in LEAN_BONES {
		joints[i] = find_clip_bone(c^, l.name)
		if joints[i] < 0 do return
	}
	for f in 0 ..< c.frame_count {
		pose := c.frames[f * nb:(f + 1) * nb]
		axis := pose[hip_l].t - pose[hip_r].t // from his right to his left: turning about it bends him forward
		axis.y = 0
		if linalg.length(axis) < 1e-4 do continue
		axis = linalg.normalize(axis)
		for l, i in LEAN_BONES {
			q := quaternion128(linalg.quaternion_angle_axis_f32(math.to_radians(degrees * l.share), axis))
			pivot := pose[joints[i]].t
			for &p, b in pose {
				hangs := false
				for a := b; a >= 0; a = c.bones[a].parent do if a == joints[i] do hangs = true
				if !hangs do continue
				p.t = pivot + linalg.mul(q, p.t - pivot)
				p.r = q * p.r
			}
		}
	}
}

// Whether a clip whose legs come from a loop is one too: as long as the loop or a number
// of times that, and ending in the pose it begins with.
LEGS_LOOP_GAP :: 0.03 // metres the bones may be apart
clip_loops_on :: proc(c, legs: Clip) -> bool {
	if legs.loop != .Loops do return false
	times := clip_duration(c) / clip_duration(legs)
	if times < 0.99 || abs(times - math.round(times)) > 0.01 do return false
	n := len(c.bones)
	for b in 0 ..< n do if linalg.length(c.frames[b].t - c.frames[(c.frame_count - 1) * n + b].t) > LEGS_LOOP_GAP do return false
	return true
}

// Joints of the arms and legs that a capture lost: they sit in the rest pose all through
// a clip in which the rest of him moves. The model's bone names.
DEAD_JOINT_DEGREES :: 1.5
clip_dead_joints :: proc(rt: Retarget, skel: Skeleton, allocator := context.temp_allocator) -> []string {
	JOINTS := [?]string{
		"LeftLeg", "RightLeg", "LeftFoot", "RightFoot", "LeftArm", "RightArm", "LeftForeArm", "RightForeArm",
	}
	turned :: proc(a, b: quaternion128) -> f32 {
		return math.to_degrees(2 * math.acos(min(abs(linalg.dot(linalg.normalize(a), linalg.normalize(b))), 1)))
	}
	out := make([dynamic]string, allocator)
	moves := false
	bind := skel.rest
	for name in JOINTS {
		b := model_bone(skel, name)
		if b < 0 do continue
		p := skel.bones[b].parent
		if p < 0 do continue
		rest := (1 / bind[p].rotation) * bind[b].rotation
		first := (1 / rt.poses[0][p].rotation) * rt.poses[0][b].rotation
		dead := true
		for f in 0 ..< len(rt.poses) {
			now := (1 / rt.poses[f][p].rotation) * rt.poses[f][b].rotation
			if turned(now, rest) > DEAD_JOINT_DEGREES do dead = false
			if turned(now, first) > DEAD_JOINT_DEGREES do moves = true
		}
		if dead do append(&out, name)
	}
	return out[:] if moves else nil
}
