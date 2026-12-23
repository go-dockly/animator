package anim

// One clip's upper body on another's legs (legs.odin), on a four-bone model: hips, two
// thighs, spine.

import "core:strings"
import "core:testing"
import rl "vendor:raylib"

@(private = "file")
four_bones :: proc() -> (m: rl.Model) {
	NAMES := [4]string{"Hips", "LeftUpLeg", "RightUpLeg", "Spine"}
	bones := make([]rl.BoneInfo, 4, context.temp_allocator)
	for n, i in NAMES {
		copy(bones[i].name[:], n)
		bones[i].parent = -1 if i == 0 else 0
	}
	m.skeleton.boneCount = 4
	m.skeleton.bones = raw_data(bones)
	return
}

// Every bone at its height plus `at(f)`; the spine turned by `spine`, the legs by `legs`.
@(private = "file")
four_rt :: proc(frames: int, at: proc(f: int) -> [3]f32, legs, spine, walk: f32) -> Retarget {
	HEIGHTS := [4]f32{1, 0.9, 0.9, 1.1}
	rt := Retarget{fps = FPS, duration = f32(frames - 1) / FPS, correction = 1, scale = 1, hips = 0}
	rt._all = make([]rl.Transform, frames * 4, context.temp_allocator)
	rt._poses = make([][^]rl.Transform, frames, context.temp_allocator)
	rt.root_motion = make([][3]f32, frames, context.temp_allocator)
	for f in 0 ..< frames {
		for b in 0 ..< 4 do rt._all[f * 4 + b] = {translation = {0, HEIGHTS[b], 0} + at(f), rotation = yaw_rotation(spine if b == 3 else legs), scale = 1}
		rt._poses[f] = &rt._all[f * 4]
		rt.root_motion[f] = {0, 0, walk * f32(f)}
	}
	rt.animation.boneCount = 4
	rt.animation.keyframeCount = i32(frames)
	rt.animation.keyframePoses = raw_data(rt._poses)
	return rt
}

@(test)
legs_come_from_the_other_clip :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	model := four_bones()
	// A gesture leaning 20 cm aside; legs that walk 1 cm a frame and bob, and loop after 10.
	gesture := four_rt(31, proc(f: int) -> [3]f32 {return {0.2, 0, 0}}, 0.3, 0.8, 0)
	walk := four_rt(11, proc(f: int) -> [3]f32 {return {0, 0.01 * f32(f % 10), 0}}, -0.4, 0.1, 0.01)
	clip_legs(&gesture, walk, true, model, context.temp_allocator)
	for f in 0 ..< 31 {
		p := gesture._poses[f]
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
