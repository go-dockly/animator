package anim

import "core:fmt"
import "core:math"
import "core:math/linalg"
import "core:strings"
import rl "vendor:raylib"

// A clip retargeted onto one model: a ready-to-play rl.ModelAnimation whose
// keyframe poses follow the model's own bone order, plus the clip's root motion
// converted to that model's space and size.
//
// How it works, per bone matched by name:
//   - Only rotations transfer, as a change from the rest pose measured in world
//     space: target = C * source_now * inverse(source_rest) * inverse(C) * A * target_rest.
//     So differences in bone roll between the two skeletons cancel out.
//   - A lines the target's rest pose up with the source's, bone by bone: it swings
//     each limb and spine bone so it points the way the source's does at rest (the
//     direction to its next bone: arm to forearm, forearm to hand, thigh to shin ...).
//     Without it, a clip whose rest pose is not the model's T-pose (an A-pose, a
//     slightly bent elbow, a leaning spine: Unreal, CMU, UAL) would add that difference
//     to every frame: an elbow bent 15 degrees at rest bends 15 degrees backwards
//     when the arm straightens. Only posture is lined up (upper arms, forearms,
//     thighs, shins, the spine's lean; see aim_bones); every other bone takes its
//     parent's A. Swings under ALIGN_MIN_DEGREES are left out, so two T-poses (Mixamo
//     onto Mixamo) retarget exactly as before.
//   - C turns clip space (Y-up, facing +Z) into the model's space. It is found by
//     comparing the two rest poses (the direction of the legs and of the hips), so a
//     Z-up, centimetre, or rotated export needs no manual fix.
//   - Bone lengths stay the model's own. The hips' movement (bob, crouch, sway) and the
//     root motion are scaled by the ratio of the two characters' hip heights, so a
//     shorter character takes shorter steps and its feet don't slide.
//   - Model bones missing from the clip keep their rest pose relative to their parent.
Retarget :: struct {
	animation:   rl.ModelAnimation, // pass to rl.UpdateModelAnimation
	root_motion: [][3]f32,          // per frame, model space and units
	root_yaw:    []f32,             // per frame, heading turned since frame 0, radians (Clip.root_yaw); nil: the clip doesn't turn
	facing:      []f32,             // per frame, which way the body faces against the heading, radians (rig_make); nil: not measured
	fps:         f32,
	duration:    f32,
	correction:  quaternion128,     // C: clip space -> model space
	scale:       f32,               // model units per clip metre
	missing:     int,               // model bones the clip doesn't drive
	aligned:     int,               // bones whose rest pose was swung to the clip's (see A above)
	max_align:   f32,               // the largest of those swings, degrees
	hips:        int,               // model bone index of Hips, -1 if the model has none

	_poses: [][^]rl.Transform,
	_all:   []rl.Transform,
}

ALIGN_MIN_DEGREES       :: 3
ALIGN_MIN_SPINE_DEGREES :: 8 // Mixamo characters' spines lean up to ~5 degrees apart by build alone

// The bones whose rest direction is posture, by Mixamo name, and the bone that
// direction points to (the first of these both skeletons have). Only limbs and the
// spine's overall lean: shoulder, neck, head and foot directions differ between
// characters because they are built differently (where the neck sits on the chest,
// how long the foot is), so lining those up would reshape the model, not repose it.
@(private)
aim_bones :: proc(name: string) -> [3]string {
	switch name {
	case "Spine":        return {"Neck", "Spine2", ""} // the spine's overall lean, however many bones it has
	case "LeftArm":      return {"LeftForeArm", "", ""}
	case "LeftForeArm":  return {"LeftHand", "", ""}
	case "LeftUpLeg":    return {"LeftLeg", "", ""}
	case "LeftLeg":      return {"LeftFoot", "", ""}
	case "RightArm":     return {"RightForeArm", "", ""}
	case "RightForeArm": return {"RightHand", "", ""}
	case "RightUpLeg":   return {"RightLeg", "", ""}
	case "RightLeg":     return {"RightFoot", "", ""}
	}
	return {}
}

// The shortest rotation turning direction a into direction b (both unit length).
@(private)
swing :: proc(a, b: [3]f32) -> quaternion128 {
	d := linalg.dot(a, b)
	if d > 1 - 1e-7 do return 1
	if d < -1 + 1e-7 {
		axis := linalg.cross(a, [3]f32{1, 0, 0})
		if linalg.dot(axis, axis) < 1e-6 do axis = linalg.cross(a, [3]f32{0, 1, 0})
		axis = normalize3(axis)
		return quaternion(w = 0, x = axis.x, y = axis.y, z = axis.z)
	}
	c := linalg.cross(a, b)
	return linalg.normalize(quaternion(w = 1 + d, x = c.x, y = c.y, z = c.z))
}

@(private)
bone_name :: proc(model: rl.Model, i: int) -> string {
	b := &model.skeleton.bones[i]
	name := strings.truncate_to_byte(string(b.name[:]), 0)
	if k := strings.last_index_byte(name, ':'); k >= 0 {
		name = name[k + 1:]
	}
	return name
}

@(private)
find_clip_bone :: proc(clip: Clip, name: string) -> int {
	for b, i in clip.bones {
		if b.name == name do return i
	}
	return -1
}

@(private)
rotate :: proc(q: quaternion128, v: [3]f32) -> [3]f32 {
	return linalg.mul(q, v)
}

@(private)
normalize3 :: proc(v: [3]f32) -> [3]f32 {
	l := math.sqrt(linalg.dot(v, v))
	return v / l if l > 1e-8 else v
}

// Rotation matrix given as its three columns -> quaternion.
@(private)
quat_from_basis :: proc(c0, c1, c2: [3]f32) -> quaternion128 {
	m00, m10, m20 := c0.x, c0.y, c0.z
	m01, m11, m21 := c1.x, c1.y, c1.z
	m02, m12, m22 := c2.x, c2.y, c2.z
	x, y, z, w: f32
	if tr := m00 + m11 + m22; tr > 0 {
		s := math.sqrt(tr + 1) * 2
		x, y, z, w = (m21 - m12) / s, (m02 - m20) / s, (m10 - m01) / s, 0.25 * s
	} else if m00 > m11 && m00 > m22 {
		s := math.sqrt(1 + m00 - m11 - m22) * 2
		x, y, z, w = 0.25 * s, (m01 + m10) / s, (m02 + m20) / s, (m21 - m12) / s
	} else if m11 > m22 {
		s := math.sqrt(1 + m11 - m00 - m22) * 2
		x, y, z, w = (m01 + m10) / s, 0.25 * s, (m12 + m21) / s, (m02 - m20) / s
	} else {
		s := math.sqrt(1 + m22 - m00 - m11) * 2
		x, y, z, w = (m02 + m20) / s, (m12 + m21) / s, 0.25 * s, (m10 - m01) / s
	}
	return linalg.normalize(quaternion(w = w, x = x, y = y, z = z))
}

// The body's left / up / forward axes in a rest pose: up from the legs (straight in
// a T- or A-pose), left from hip to hip.
@(private)
Body_Frame :: struct {
	left, up, fwd: [3]f32,
	ok:            bool,
}

@(private)
body_frame :: proc(pos: proc(name: string, user: rawptr) -> ([3]f32, bool), user: rawptr) -> (f: Body_Frame) {
	lu, ok1 := pos("LeftUpLeg", user)
	ru, ok2 := pos("RightUpLeg", user)
	lf, ok3 := pos("LeftFoot", user)
	rf, ok4 := pos("RightFoot", user)
	if !(ok1 && ok2 && ok3 && ok4) do return
	f.up = normalize3(-(normalize3(lf - lu) + normalize3(rf - ru)))
	left := lu - ru
	f.left = normalize3(left - f.up * linalg.dot(left, f.up))
	f.fwd = linalg.cross(f.left, f.up)
	f.ok = true
	return
}

@(private)
Lookup :: struct {
	model: rl.Model,
	clip:  Clip,
	bind:  []rl.Transform,
}

@(private)
model_pos :: proc(name: string, user: rawptr) -> ([3]f32, bool) {
	l := (^Lookup)(user)
	for i in 0 ..< len(l.bind) {
		if bone_name(l.model, i) == name do return l.bind[i].translation, true
	}
	return {}, false
}

@(private)
clip_pos :: proc(name: string, user: rawptr) -> ([3]f32, bool) {
	l := (^Lookup)(user)
	if i := find_clip_bone(l.clip, name); i >= 0 do return l.clip.bones[i].rest.t, true
	return {}, false
}

// The clip's frame with its up set to +Y. Clip space is Y-up by definition, but the up
// measured from the rest pose's legs is off by as much as they lean: 0.8 degrees in
// Meshy's skeleton, which tilted the whole clip and let a walk sink 2.5 cm every 1.8 m. A
// rest pose that is not standing at all (UPRIGHT_MAX) keeps what was measured.
UPRIGHT_MAX :: 10 // degrees
upright :: proc(f: Body_Frame) -> Body_Frame {
	if !f.ok || f.up.y < math.cos(math.to_radians(f32(UPRIGHT_MAX))) do return f
	r := f
	r.up = {0, 1, 0}
	r.left = normalize3({f.left.x, 0, f.left.z})
	r.fwd = linalg.cross(r.left, r.up)
	return r
}

// Builds the model's version of a clip. Free with retarget_destroy.
retarget :: proc(model: rl.Model, clip: Clip, allocator := context.allocator) -> (rt: Retarget, ok: bool) {
	context.allocator = allocator
	nb := int(model.skeleton.boneCount)
	if nb == 0 || model.skeleton.bones == nil || model.skeleton.bindPose == nil {
		fmt.eprintln("anim: model has no skeleton")
		return {}, false
	}
	bind := model.skeleton.bindPose[:nb]

	// Match bones by name.
	src := make([]int, nb, context.temp_allocator)
	parent := make([]int, nb, context.temp_allocator)
	rt.hips = -1
	for i in 0 ..< nb {
		if bone_name(model, i) == "Hips" do rt.hips = i
		src[i] = find_clip_bone(clip, bone_name(model, i))
		parent[i] = int(model.skeleton.bones[i].parent)
		if parent[i] >= nb do parent[i] = -1
		if src[i] < 0 do rt.missing += 1
	}

	// Rest-pose positions by name, for the body frames and heights.
	look := Lookup{model, clip, bind}

	// C: clip space -> model space.
	ft := body_frame(model_pos, &look)
	fs := upright(body_frame(clip_pos, &look))
	C: quaternion128 = 1
	if ft.ok && fs.ok {
		// C = Ft * transpose(Fs); column c of C is sum_k Ft_k * Fs_k[c].
		cols: [3][3]f32
		for c in 0 ..< 3 {
			cols[c] = ft.left * fs.left[c] + ft.up * fs.up[c] + ft.fwd * fs.fwd[c]
		}
		C = quat_from_basis(cols[0], cols[1], cols[2])
	} else {
		fmt.eprintfln("anim: %s: legs (LeftUpLeg, RightUpLeg, LeftFoot, RightFoot) not found in both skeletons; assuming the model is Y-up", clip.name)
	}
	Ci := 1 / C
	up_t := rotate(C, {0, 1, 0})

	// Size ratio: hip height above the lowest joint, in each skeleton's rest pose.
	k: f32 = 1
	{
		hips_t, okt := model_pos("Hips", &look)
		hips_s, oks := clip_pos("Hips", &look)
		if okt && oks {
			low_t, low_s := max(f32), max(f32)
			for b in bind do low_t = min(low_t, linalg.dot(b.translation, up_t))
			for b in clip.bones do low_s = min(low_s, b.rest.t.y)
			h_t := linalg.dot(hips_t, up_t) - low_t
			h_s := hips_s.y - low_s
			if h_t > 0 && h_s > 0 do k = h_t / h_s
		} else {
			fmt.eprintfln("anim: %s: no Hips bone; root motion is not scaled", clip.name)
		}
	}

	// Parents before children.
	order := make([dynamic]int, 0, nb, context.temp_allocator)
	done := make([]bool, nb, context.temp_allocator)
	for len(order) < nb {
		progressed := false
		for i in 0 ..< nb {
			if done[i] do continue
			if p := parent[i]; p < 0 || done[p] {
				append(&order, i)
				done[i] = true
				progressed = true
			}
		}
		if !progressed {
			fmt.eprintln("anim: model skeleton has a parent cycle")
			return {}, false
		}
	}

	// A: the target's rest pose swung onto the source's, parents first so bones
	// without a direction of their own can take their parent's.
	align := make([]quaternion128, nb, context.temp_allocator)
	for i in order {
		align[i] = 1
		if p := parent[i]; p >= 0 do align[i] = align[p]
		j := src[i]
		if j < 0 do continue
		name := bone_name(model, i)
		if name == "Hips" do continue // the body's orientation is C's job
		for next in aim_bones(name) {
			if next == "" do break
			jn := find_clip_bone(clip, next)
			if jn < 0 do continue
			in_model := -1
			for m in 0 ..< nb do if bone_name(model, m) == next {
				in_model = m
				break
			}
			if in_model < 0 do continue
			dt := normalize3(bind[in_model].translation - bind[i].translation)
			ds := normalize3(rotate(C, clip.bones[jn].rest.t - clip.bones[j].rest.t))
			a := swing(dt, ds)
			deg := math.to_degrees(2 * math.acos(min(abs(a.w), 1)))
			min_deg: f32 = ALIGN_MIN_SPINE_DEGREES if name == "Spine" else ALIGN_MIN_DEGREES
			align[i] = a if deg >= min_deg else 1
			if deg >= min_deg {
				rt.aligned += 1
				rt.max_align = max(rt.max_align, deg)
			}
			break
		}
	}

	// Per-bone constants: C * inverse(source rest) and inverse(C) * A * target rest.
	pre := make([]quaternion128, nb, context.temp_allocator)
	post := make([]quaternion128, nb, context.temp_allocator)
	offset := make([][3]f32, nb, context.temp_allocator) // rest offset from parent, in parent's frame
	for i in 0 ..< nb {
		if j := src[i]; j >= 0 do pre[i] = 1 / clip.bones[j].rest.r
		post[i] = Ci * align[i] * bind[i].rotation
		if p := parent[i]; p >= 0 {
			offset[i] = rotate(1 / bind[p].rotation, bind[i].translation - bind[p].translation)
		}
	}

	nf := clip.frame_count
	rt._all = make([]rl.Transform, nf * nb)
	rt._poses = make([][^]rl.Transform, nf)
	rt.root_motion = make([][3]f32, nf)
	cb := len(clip.bones)

	for f in 0 ..< nf {
		out := rt._all[f * nb:(f + 1) * nb]
		rt._poses[f] = raw_data(out)
		frame := clip.frames[f * cb:(f + 1) * cb]
		for i in order {
			j, p := src[i], parent[i]
			q: quaternion128
			if j >= 0 {
				q = C * frame[j].r * pre[i] * post[i]
			} else if p >= 0 {
				q = out[p].rotation * (1 / bind[p].rotation) * bind[i].rotation
			} else {
				q = bind[i].rotation
			}
			q = linalg.normalize(q)

			pos: [3]f32
			if p < 0 {
				pos = bind[i].translation
				if j >= 0 {
					pos += rotate(C, frame[j].t - clip.bones[j].rest.t) * k
				}
			} else {
				pos = out[p].translation + rotate(out[p].rotation, offset[i])
			}
			out[i] = rl.Transform{translation = pos, rotation = q, scale = bind[i].scale}
		}
		rt.root_motion[f] = rotate(C, clip.root_motion[f]) * k
	}

	if clip.root_yaw != nil {
		rt.root_yaw = make([]f32, nf)
		copy(rt.root_yaw, clip.root_yaw)
	}

	rt.animation.boneCount = u32(nb)
	rt.animation.keyframeCount = i32(nf)
	rt.animation.keyframePoses = raw_data(rt._poses)
	copy(rt.animation.name[:31], clip.name)
	rt.fps = clip.fps
	rt.duration = clip_duration(clip)
	rt.correction = C
	rt.scale = k
	return rt, true
}

retarget_destroy :: proc(rt: ^Retarget, allocator := context.allocator) {
	context.allocator = allocator
	delete(rt._all)
	delete(rt._poses)
	delete(rt.root_motion)
	delete(rt.root_yaw)
	delete(rt.facing)
	rt^ = {}
}

// Keyframe for a time in seconds, for rl.UpdateModelAnimation. Looping wraps;
// otherwise the last frame holds.
frame_at :: proc(rt: Retarget, time: f32, loop: bool) -> f32 {
	last := f32(rt.animation.keyframeCount - 1)
	f := time * rt.fps
	if loop {
		return f - last * math.floor(f / last)
	}
	return clamp(f, 0, last - 0.001)
}

// Root-motion travel since time 0, in model space and units. Looping clips keep
// adding one cycle's travel per loop.
root_motion_at :: proc(rt: Retarget, time: f32, loop: bool) -> [3]f32 {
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
	m := rt.root_motion[i] + (rt.root_motion[i + 1] - rt.root_motion[i]) * t
	return m + rt.root_motion[last] * cycles
}

// Hips position in model space at a time, without root motion: where the pose puts
// the hips relative to the character's root. Chains use it to line up two clips at a seam.
hips_at :: proc(rt: Retarget, time: f32, loop: bool) -> [3]f32 {
	if rt.hips < 0 do return {}
	f := frame_at(rt, time, loop)
	last := int(rt.animation.keyframeCount) - 1
	i := clamp(int(f), 0, last)
	j := min(i + 1, last)
	a := rt._poses[i][rt.hips].translation
	b := rt._poses[j][rt.hips].translation
	return a + (b - a) * (f - f32(i))
}
