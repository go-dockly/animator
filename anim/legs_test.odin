package anim

// One clip's upper body on another's legs (legs.odin), on a four-bone model: hips, two
// thighs, spine.

import "core:math"
import "core:math/linalg"
import "core:strings"
import "core:testing"

@(private = "file")
four_bones :: proc() -> (skel: Skeleton) {
	NAMES := [4]string{"Hips", "LeftUpLeg", "RightUpLeg", "Spine"}
	bones := make([]Bone, 4, context.temp_allocator)
	for n, i in NAMES {
		bones[i] = {n, -1 if i == 0 else 0}
	}
	skel.bones = bones
	return
}

// Every bone at its height plus `at(f)`; the spine turned by `spine`, the legs by `legs`.
@(private = "file")
four_rt :: proc(frames: int, at: proc(f: int) -> [3]f32, legs, spine, walk: f32) -> Retarget {
	HEIGHTS := [4]f32{1, 0.9, 0.9, 1.1}
	rt := Retarget{fps = FPS, duration = f32(frames - 1) / FPS, correction = 1, scale = 1, hips = 0}
	rt._all = make([]Transform, frames * 4, context.temp_allocator)
	rt.poses = make([][]Transform, frames, context.temp_allocator)
	rt.root_motion = make([][3]f32, frames, context.temp_allocator)
	for f in 0 ..< frames {
		for b in 0 ..< 4 do rt._all[f * 4 + b] = {translation = {0, HEIGHTS[b], 0} + at(f), rotation = yaw_rotation(spine if b == 3 else legs), scale = 1}
		rt.poses[f] = rt._all[f * 4:(f + 1) * 4]
		rt.root_motion[f] = {0, 0, walk * f32(f)}
	}
	return rt
}

@(test)
legs_come_from_the_other_clip :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	skel := four_bones()
	// A gesture leaning 20 cm aside; legs that walk 1 cm a frame and bob, and loop after 10.
	gesture := four_rt(31, proc(f: int) -> [3]f32 {return {0.2, 0, 0}}, 0.3, 0.8, 0)
	walk := four_rt(11, proc(f: int) -> [3]f32 {return {0, 0.01 * f32(f % 10), 0}}, -0.4, 0.1, 0.01)
	clip_legs(&gesture, walk, true, skel, context.temp_allocator)
	for f in 0 ..< 31 {
		p := gesture.poses[f]
		bob := 0.01 * f32(f % 10)
		testing.expectf(t, near3(p[0].translation, {0, 1 + bob, 0}, 1e-3) && near3(p[1].translation, {0, 0.9 + bob, 0}, 1e-3), "frame %d: hips %v, thigh %v", f, p[0].translation, p[1].translation)
		testing.expectf(t, near3(p[3].translation, {0, 1.1 + bob, 0}, 1e-3), "frame %d: the spine is at %v, off the hips", f, p[3].translation)
		// Turned as its own clip had it, whatever the hips do.
		testing.expect(t, abs(p[3].rotation.y - yaw_rotation(0.8).y) < 1e-4 && abs(p[1].rotation.y - yaw_rotation(-0.4).y) < 1e-4)
		testing.expectf(t, near(gesture.root_motion[f].z, 0.01 * f32(f), 1e-4), "frame %d: walked %f", f, gesture.root_motion[f].z)
	}
}

@(test)
rejects_bad_legs :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	context.allocator = context.temp_allocator
	CHAIN :: `"chains": { "c": { "start": "s", "states": { "s": { "clip": "a", "next": [ { "to": "done", "on": "stop" } ] } } } } }`
	clips := []Clip{test_clip("a", 1), test_clip("b", 1), test_clip("c", 1)}
	set, ok := load_json(t, `{ "clips": { "a": { "legs": "b" } }, ` + CHAIN, clips)
	if testing.expect(t, ok) do chain_set_destroy(set)
	testing.expect_value(t, clips[0].legs, 2)
	for bad in ([]string{`"a": { "legs": "x" }`, `"a": { "legs": "a" }`, `"a": { "legs": "b" }, "b": { "legs": "c" }`}) {
		_, loaded := load_json(t, strings.concatenate({`{ "clips": { `, bad, ` }, ` + CHAIN}), clips)
		testing.expectf(t, !loaded, "%s: loaded", bad)
	}
}

// Bent forward from the hips: the legs stay, the hands come forward and down with the chest,
// nothing is stretched, and the head looks on as it did.
@(test)
leans_forward :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	context.allocator = context.temp_allocator
	BODY := [?]struct {
		name:   string,
		parent: int,
		t:      [3]f32,
	}{
		{"Hips", -1, {0, 1, 0}}, {"LeftUpLeg", 0, {0.1, 0.95, 0}}, {"RightUpLeg", 0, {-0.1, 0.95, 0}},
		{"Spine", 0, {0, 1.1, 0}}, {"Spine1", 3, {0, 1.2, 0}}, {"Spine2", 4, {0, 1.3, 0}},
		{"Neck", 5, {0, 1.5, 0}}, {"Head", 6, {0, 1.6, 0}}, {"LeftHand", 5, {0.2, 1.4, 0.4}},
	}
	nb := len(BODY)
	c := test_clip("stands", 0.1)
	c.bones = make([]Clip_Bone, nb)
	c.frames = make([]Pose, c.frame_count * nb)
	for b, i in BODY {
		c.bones[i] = {name = b.name, parent = b.parent, rest = {t = b.t, r = 1}}
		for f in 0 ..< c.frame_count do c.frames[f * nb + i] = {t = b.t, r = 1}
	}
	clip_lean(&c, 30)
	last := c.frames[(c.frame_count - 1) * nb:]
	for i in 0 ..< 3 do testing.expect(t, last[i].t == BODY[i].t)
	testing.expectf(t, last[7].t.z > 0.15 && last[7].t.y < 1.57, "head at %v", last[7].t)
	testing.expectf(t, last[8].t.y < 1.2, "hand at %v", last[8].t)
	testing.expect(t, abs(last[7].r.w) > 0.9999)
	testing.expect(t, abs(last[5].r.x - math.sin(f32(math.PI) / 12)) < 1e-4)
	for i in 1 ..< nb {
		p := BODY[i].parent
		testing.expect(t, abs(linalg.length(last[i].t - last[p].t) - linalg.length(BODY[i].t - BODY[p].t)) < 1e-4)
	}
}
