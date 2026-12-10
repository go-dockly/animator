package anim

// Two-bone inverse kinematics on world-space poses: an upper bone (thigh, upper arm),
// a middle bone (shin, forearm) and an end (foot, hand). Given where the end should
// be, it finds where the middle joint goes and turns the two bones to get there.
//
// The middle joint stays in the limb's own bend plane (the plane the knee or elbow
// was bent in before), so a knee keeps bending forward and an elbow keeps its side.
// Bone lengths never change: a target out of reach leaves the limb straight and
// pointing at it.

import "core:math"
import "core:math/linalg"

// Move the end of the chain (upper -> middle -> end, indices into `frame`) to
// `target`, turning upper and middle and carrying everything under them along.
// `under` lists, for every bone, which of upper (1), middle (2) or end (3) it hangs
// under (0: none); bones under the end move with it rigidly.
ik_two_bone :: proc(frame: []Pose, upper, middle, end: int, under: []u8, target: [3]f32) {
	a, b, c := frame[upper].t, frame[middle].t, frame[end].t
	l1 := linalg.length(b - a)
	l2 := linalg.length(c - b)
	if l1 < 1e-6 || l2 < 1e-6 do return

	to_t := target - a
	d := linalg.length(to_t)
	if d < 1e-6 do return
	dir := to_t / d
	d = clamp(d, abs(l1 - l2) + 1e-4, l1 + l2 - 1e-4)

	// The bend: where the middle joint sits off the upper-to-end line now. A straight
	// limb has none; then keep whatever side the middle bone's rotation points to.
	ac := c - a
	bend := (b - a) - ac * (linalg.dot(b - a, ac) / max(linalg.dot(ac, ac), 1e-12))
	if linalg.dot(bend, bend) < 1e-10 do bend = linalg.mul(frame[middle].r, [3]f32{0, 0, 1})
	perp := bend - dir * linalg.dot(bend, dir)
	if linalg.dot(perp, perp) < 1e-10 {
		perp = linalg.cross(dir, [3]f32{1, 0, 0})
		if linalg.dot(perp, perp) < 1e-10 do perp = linalg.cross(dir, [3]f32{0, 1, 0})
	}
	perp = linalg.normalize(perp)

	cos_a := clamp((l1 * l1 + d * d - l2 * l2) / (2 * l1 * d), -1, 1)
	sin_a := math.sqrt(max(1 - cos_a * cos_a, 0))
	b_new := a + (dir * cos_a + perp * sin_a) * l1
	c_new := a + dir * d

	// Turn the upper bone onto its new direction, carrying the rest of the limb...
	q1 := ik_swing(linalg.normalize(b - a), linalg.normalize(b_new - a))
	// ...then the middle bone (as carried) onto the end's new position.
	c_carried := a + linalg.mul(q1, c - a)
	q2 := ik_swing(linalg.normalize(c_carried - b_new), linalg.normalize(c_new - b_new))
	end_r := frame[end].r

	for &p, i in frame {
		switch under[i] {
		case 1: // the upper bone and what hangs off it beside the middle (twist bones)
			p.t = a + linalg.mul(q1, p.t - a)
			p.r = linalg.normalize(q1 * p.r)
		case 2: // the middle bone and what hangs off it beside the end
			p.t = b_new + linalg.mul(q2, a + linalg.mul(q1, p.t - a) - b_new)
			p.r = linalg.normalize(q2 * q1 * p.r)
		}
	}
	// The end keeps its world rotation (a foot stays flat), at its new place, and the
	// bones under it move with it.
	shift := c_new - c
	for &p, i in frame do if under[i] == 3 do p.t += shift
	frame[end].r = end_r
}

// For ik_two_bone: which of upper (1), middle (2), end (3) each bone of a clip hangs
// under.
ik_limb_map :: proc(clip: Clip, upper, middle, end: int, allocator := context.temp_allocator) -> []u8 {
	parents := make([]int, len(clip.bones), context.temp_allocator)
	for b, i in clip.bones do parents[i] = b.parent
	return ik_limb_map_parents(parents, upper, middle, end, allocator)
}

// The same for any skeleton, given each bone's parent (-1 for none).
ik_limb_map_parents :: proc(parents: []int, upper, middle, end: int, allocator := context.temp_allocator) -> []u8 {
	nb := len(parents)
	under := make([]u8, nb, allocator)
	for i in 0 ..< nb {
		for a := i; a >= 0 && a < nb; a = parents[a] {
			if a == end {
				under[i] = 3
				break
			}
			if a == middle {
				under[i] = 2
				break
			}
			if a == upper {
				under[i] = 1
				break
			}
		}
	}
	return under
}

// The shortest rotation turning unit direction a into unit direction b.
@(private)
ik_swing :: proc(a, b: [3]f32) -> quaternion128 {
	d := linalg.dot(a, b)
	if d > 1 - 1e-7 do return 1
	if d < -1 + 1e-7 {
		axis := linalg.cross(a, [3]f32{1, 0, 0})
		if linalg.dot(axis, axis) < 1e-6 do axis = linalg.cross(a, [3]f32{0, 1, 0})
		axis = linalg.normalize(axis)
		return quaternion(w = 0, x = axis.x, y = axis.y, z = axis.z)
	}
	c := linalg.cross(a, b)
	return linalg.normalize(quaternion(w = 1 + d, x = c.x, y = c.y, z = c.z))
}
