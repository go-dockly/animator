package anim

// Synthetic clips and retargets for the tests: one bone, the hips, moving exactly as
// a test says, so timings and positions can be checked to the millimetre. No files,
// no window, no GPU. Everything lives in the temp allocator; each test frees it.

import "core:fmt"
import "core:os"
import "core:testing"
import rl "vendor:raylib"

FPS :: 30

// Hips position (pose, root motion removed) and root motion at frame f of n.
Motion :: struct {
	hips: proc(f, n: int) -> [3]f32,
	root: proc(f, n: int) -> [3]f32,
}

still_hips :: proc(f, n: int) -> [3]f32 {return {0, 1, 0}}
high_hips :: proc(f, n: int) -> [3]f32 {return {0, 1.5, 0}}
no_root :: proc(f, n: int) -> [3]f32 {return {}}
// One metre forward per clip, evenly.
forward_root :: proc(f, n: int) -> [3]f32 {return {0, 0, f32(f) / f32(n - 1)}}

// A one-bone clip named `name`, `seconds` long.
test_clip :: proc(name: string, seconds: f32, m := Motion{still_hips, no_root}) -> Clip {
	n := int(seconds * FPS) + 1
	c := Clip {
		name        = name,
		fps         = FPS,
		frame_count = n,
		bones       = make([]Clip_Bone, 1, context.temp_allocator),
		root_motion = make([][3]f32, n, context.temp_allocator),
		frames      = make([]Pose, n, context.temp_allocator),
	}
	c.bones[0] = {name = "Hips", parent = -1, rest = {t = {0, 1, 0}, r = 1}}
	for f in 0 ..< n {
		c.frames[f] = {t = m.hips(f, n), r = 1}
		c.root_motion[f] = m.root(f, n)
	}
	return c
}

// The retarget of a one-bone clip onto a one-bone model whose axes and size match the
// clip's: the pose and root motion carry over unchanged.
test_rt :: proc(c: Clip) -> Retarget {
	n := c.frame_count
	rt := Retarget {
		root_motion = make([][3]f32, n, context.temp_allocator),
		fps         = c.fps,
		duration    = clip_duration(c),
		correction  = 1,
		scale       = 1,
		hips        = 0,
		_all        = make([]rl.Transform, n, context.temp_allocator),
		_poses      = make([][^]rl.Transform, n, context.temp_allocator),
	}
	for f in 0 ..< n {
		rt._all[f] = {translation = c.frames[f].t, rotation = 1, scale = 1}
		rt._poses[f] = &rt._all[f]
		rt.root_motion[f] = c.root_motion[f]
	}
	rt.animation.boneCount = 1
	rt.animation.keyframeCount = i32(n)
	rt.animation.keyframePoses = raw_data(rt._poses)
	return rt
}

test_rig :: proc(clips: []Clip) -> Rig {
	rig := Rig{clips = clips, to_world = 1, scale = 1, rts = make([]Retarget, len(clips), context.temp_allocator)}
	for c, i in clips do rig.rts[i] = test_rt(c)
	return rig
}

// Write `json` to a file of its own and load it against `clips`.
load_json :: proc(t: ^testing.T, json: string, clips: []Clip, known_flags: []string = nil) -> (^Chain_Set, bool) {
	dir, _ := os.temp_directory(context.temp_allocator)
	path := fmt.tprintf("%s/animator_test_%p.json", dir, t)
	if err := os.write_entire_file(path, json); err != nil {
		testing.expectf(t, false, "cannot write %s: %v", path, err)
		return nil, false
	}
	defer os.remove(path)
	return chain_load(path, clips, known_flags)
}

// Advance a player in 1/60 s steps until `cond` holds or `limit` seconds pass;
// returns the time it took and the summed root movement.
run_until :: proc(p: ^Chain_Player, rts: []Retarget, limit: f32, cond: proc(p: ^Chain_Player) -> bool) -> (t: f32, moved: [3]f32) {
	for t < limit && !cond(p) {
		moved += chain_update(p, rts, 1.0 / 60)
		t += 1.0 / 60
	}
	return
}

near :: proc(a, b: f32, eps: f32 = 1e-4) -> bool {
	return abs(a - b) <= eps
}

near3 :: proc(a, b: [3]f32, eps: f32 = 1e-4) -> bool {
	return near(a.x, b.x, eps) && near(a.y, b.y, eps) && near(a.z, b.z, eps)
}
