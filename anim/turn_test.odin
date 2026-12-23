package anim

// Turns carried into the heading (turn.odin), on synthetic five-bone bodies: hips, both
// hip joints and both shoulders, so facing can be measured. No files, no window.

import "core:math"
import "core:strings"
import "core:testing"
import rl "vendor:raylib"

// The body at rest, facing +Z (its left is +X): hips, LeftUpLeg, RightUpLeg, LeftArm, RightArm.
@(private = "file")
BODY := [5][3]f32{{0, 1, 0}, {0.1, 0.9, 0}, {-0.1, 0.9, 0}, {0.2, 1.4, 0}, {-0.2, 1.4, 0}}
@(private = "file")
BODY_NAMES := [5]string{"Hips", "LeftUpLeg", "RightUpLeg", "LeftArm", "RightArm"}
@(private = "file")
BODY_BONES :: [4]int{1, 2, 3, 4} // LeftUpLeg, RightUpLeg, LeftArm, RightArm in test_body_rt

@(private = "file")
smooth :: proc(x: f32) -> f32 {return x * x * (3 - 2 * x)}

// A body clip `seconds` long that turns by yaw(f, n) radians and travels root(f, n).
@(private = "file")
test_body :: proc(name: string, seconds: f32, yaw: proc(f, n: int) -> f32, root: proc(f, n: int) -> [3]f32, loop := Clip_Loop.Unknown) -> Clip {
	n := int(seconds * FPS) + 1
	c := Clip {
		name        = name,
		fps         = FPS,
		frame_count = n,
		loop        = loop,
		bones       = make([]Clip_Bone, 5, context.temp_allocator),
		root_motion = make([][3]f32, n, context.temp_allocator),
		frames      = make([]Pose, n * 5, context.temp_allocator),
	}
	for b, i in BODY do c.bones[i] = {name = BODY_NAMES[i], parent = -1, rest = {t = b, r = 1}}
	for f in 0 ..< n {
		y := yaw(f, n)
		for b, i in BODY do c.frames[f * 5 + i] = {t = yaw_vec(y, b), r = yaw_rotation(y)}
		c.root_motion[f] = root(f, n)
	}
	return c
}

// test_rt for a body clip: every bone's pose carried over unchanged.
@(private = "file")
test_body_rt :: proc(c: Clip) -> Retarget {
	n, nb := c.frame_count, len(c.bones)
	rt := test_rt(c)
	rt._all = make([]rl.Transform, n * nb, context.temp_allocator)
	for f in 0 ..< n {
		for i in 0 ..< nb do rt._all[f * nb + i] = {translation = c.frames[f * nb + i].t, rotation = c.frames[f * nb + i].r, scale = 1}
		rt._poses[f] = &rt._all[f * nb]
	}
	rt.animation.boneCount = u32(nb)
	if c.root_yaw != nil {
		rt.root_yaw = make([]f32, n, context.temp_allocator)
		copy(rt.root_yaw, c.root_yaw)
	}
	rt.facing = make([]f32, n, context.temp_allocator)
	for f in 0 ..< n do rt.facing[f], _ = clip_facing(c, f)
	return rt
}

@(private = "file")
test_body_rig :: proc(clips: []Clip) -> Rig {
	rig := Rig{clips = clips, to_world = 1, scale = 1, rts = make([]Retarget, len(clips), context.temp_allocator)}
	for c, i in clips do rig.rts[i] = test_body_rt(c)
	return rig
}

@(private = "file")
left_90 :: proc(f, n: int) -> f32 {return math.PI / 2 * smooth(f32(f) / f32(n - 1))}
@(private = "file")
no_turn :: proc(f, n: int) -> f32 {return 0}
@(private = "file")
quarter_per_cycle :: proc(f, n: int) -> f32 {return math.PI / 2 * f32(f) / f32(n - 1)}

// World position of every body bone at frame f, as recorded.
@(private = "file")
recorded :: proc(c: Clip, f: int) -> (out: [5][3]f32) {
	for i in 0 ..< 5 do out[i] = c.root_motion[f] + c.frames[f * 5 + i].t
	return
}

@(test)
facing_and_turn_are_measured :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	c := test_body("turn", 1, left_90, no_root)
	y0, ok0 := clip_facing(c, 0)
	y1, ok1 := clip_facing(c, c.frame_count - 1)
	testing.expect(t, ok0 && ok1)
	testing.expectf(t, near(y0, 0) && near(y1, math.PI / 2), "facing %f -> %f", y0, y1)
	testing.expectf(t, near(clip_turn(c), math.PI / 2), "turn %f", clip_turn(c))

	// Past 180 the unwrapped turn keeps counting the way it went.
	full := test_body("spin", 1, proc(f, n: int) -> f32 {return 1.5 * math.PI * f32(f) / f32(n - 1)}, no_root)
	testing.expectf(t, near(clip_turn(full), 1.5 * math.PI, 1e-3), "spin %f", clip_turn(full))
}

// Extracting moves the turn into the track: the last pose faces +Z again, the track ends
// on the turn, and pose + root path + heading put every bone where it was recorded.
@(test)
extract_turn_keeps_the_motion :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	// A step forward while turning left: an arc.
	src := test_body("arc", 1, left_90, forward_root)
	c := test_body("arc", 1, left_90, forward_root)
	net := clip_extract_turn(&c, context.temp_allocator)
	testing.expectf(t, near(net, math.PI / 2, 1e-3), "net %f", net)
	end, _ := clip_facing(c, c.frame_count - 1)
	testing.expectf(t, near(end, 0, 1e-3), "last pose faces %f", end)
	testing.expectf(t, near(c.root_yaw[0], 0) && near(c.root_yaw[c.frame_count - 1], net), "track %f .. %f", c.root_yaw[0], c.root_yaw[c.frame_count - 1])

	rt := test_body_rt(c)
	worst: f32 = 0
	for f in 0 ..< c.frame_count {
		pos, yaw := root_path_at(rt, f32(f) / FPS, false)
		want := recorded(src, f)
		for i in 0 ..< 5 {
			got := pos + yaw_vec(yaw, c.frames[f * 5 + i].t)
			d := got - want[i]
			worst = max(worst, math.sqrt(d.x * d.x + d.y * d.y + d.z * d.z))
		}
	}
	testing.expectf(t, worst < 0.005, "bones up to %.1f mm from where they were recorded", worst * 1000)
}

// The heading settles so the next clip starts facing as this body ends, and no bone moves
// for it.
@(test)
lead_into_turns_the_heading_not_the_body :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	src := test_body("arc", 2, left_90, forward_root)
	c := test_body("arc", 2, left_90, forward_root)
	bladed := test_body("ready", 1, proc(f, n: int) -> f32 {return -0.5}, no_root)
	clip_extract_turn(&c, context.temp_allocator)
	by := clip_lead_into(&c, bladed, context.temp_allocator)
	testing.expectf(t, near(by, 0.5, 1e-3), "turned %f", by)
	end, _ := clip_facing(c, c.frame_count - 1)
	testing.expectf(t, near(end, -0.5, 1e-3), "last pose faces %f", end)

	rt := test_body_rt(c)
	worst: f32 = 0
	for f in 0 ..< c.frame_count {
		pos, yaw := root_path_at(rt, f32(f) / FPS, false)
		want := recorded(src, f)
		for i in 0 ..< 5 {
			d := pos + yaw_vec(yaw, c.frames[f * 5 + i].t) - want[i]
			worst = max(worst, math.sqrt(d.x * d.x + d.y * d.y + d.z * d.z))
		}
	}
	testing.expectf(t, worst < 0.005, "bones up to %.1f mm from where they were recorded", worst * 1000)
}

// The acceptance test of hand-over 1, step 1: a left turn and then a walk walks off to
// the left, and the body's facing doesn't jump at the seam. Without the turn carried it
// walks straight on and the facing snaps back by 90 degrees.
@(test)
turn_then_walk_walks_off_the_new_way :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	context.allocator = context.temp_allocator

	play :: proc(t: ^testing.T, carry: bool) -> (heading, worst_step: f32, ok: bool) {
		clips := []Clip{test_body("turn", 1, left_90, no_root), test_body("walk", 1, no_turn, forward_root, .Loops)}
		opt := `"turn": { "turn_root_motion": true }` if carry else ``
		json := strings.concatenate({`{ "clips": { `, opt, ` }, "chains": { "c": { "start": "t", "states": {
			"t": { "clip": "turn", "next": [ { "to": "w", "on": "end", "align": "horizontal", "blend": 0.2 } ] },
			"w": { "clip": "walk", "next": [ { "to": "done", "on": "stop" } ] } } } } }`})
		set, loaded := load_json(t, json, clips)
		if !testing.expect(t, loaded) do return
		defer chain_set_destroy(set)
		rig := test_body_rig(clips)
		a := Animator{rig = &rig, chains = set}
		animator_play_chain(&a, 0)

		facing :: proc(a: ^Animator) -> f32 {
			p := [4][3]f32{}
			for b, i in BODY_BONES do p[i] = pose_bone(&a.player, a.rig.rts, b)
			y, _ := facing_from(p[0], p[1], p[2], p[3])
			return y + a.yaw
		}
		prev := facing(&a)
		start: [3]f32
		for step in 0 ..< 180 {
			animator_update(&a, 1.0 / 60)
			now := facing(&a)
			worst_step = max(worst_step, abs(wrap_angle(now - prev)))
			prev = now
			if step == 89 do start = a.position // walking, the blend long over
		}
		d := a.position - start
		return math.atan2(d.x, d.z), worst_step, true
	}

	heading, worst, ok := play(t, true)
	if !ok do return
	testing.expectf(t, near(math.to_degrees(heading), 90, 1), "walks off at %.1f deg, want 90 (left)", math.to_degrees(heading))
	// The turn itself peaks at 2.25 deg a step (90 deg, smoothstep, 60 steps).
	testing.expectf(t, math.to_degrees(worst) < 3, "facing changes up to %.1f deg in a step", math.to_degrees(worst))

	heading, worst, ok = play(t, false)
	if !ok do return
	testing.expectf(t, near(math.to_degrees(heading), 0, 1), "without the carry: walks off at %.1f deg", math.to_degrees(heading))
	testing.expectf(t, math.to_degrees(worst) > 8, "without the carry the seam snaps back: only %.1f deg a step", math.to_degrees(worst))
}

// A looping clip that turns walks a curve, cycle after cycle: a quarter turn per cycle
// comes back round after four. The Animator's steps and root_path_at agree.
@(test)
turning_loop_comes_round :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	c := test_body("circle", 1, quarter_per_cycle, forward_root, .Loops)
	clip_extract_turn(&c, context.temp_allocator)
	clips := []Clip{c}
	rig := test_body_rig(clips)
	rt := rig.rts[0]

	pos, yaw := root_path_at(rt, 4, true)
	testing.expectf(t, near(math.to_degrees(yaw), 360, 0.5), "turned %.1f deg in four cycles", math.to_degrees(yaw))
	testing.expectf(t, near3(pos, {}, 0.02), "back at %v after four cycles", pos)
	half, _ := root_path_at(rt, 2, true)
	testing.expectf(t, half.z > 0.5 && near(half.x, half.z, 0.02), "half way at %v", half)

	a := Animator{rig = &rig}
	animator_play_clip(&a, 0)
	for _ in 0 ..< 150 do animator_update(&a, 1.0 / 60)
	want, want_yaw := root_path_at(rt, 2.5, true)
	testing.expectf(t, near3(a.position, want, 0.01), "animator at %v, path at %v", a.position, want)
	testing.expectf(t, near(wrap_angle(a.yaw - want_yaw), 0, 1e-3), "animator yaw %f, path %f", a.yaw, want_yaw)
}

// Tuning keeps the track: trimmed it starts again from 0, mirrored it turns the other way.
@(test)
tuned_clips_keep_their_turn :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	c := test_body("turn", 1, left_90, no_root)
	net := clip_extract_turn(&c, context.temp_allocator)
	tu := TUNE_DEFAULT
	tu.mirror = true
	tu.trim = {6, -1}
	m := clip_tuned(c, tu, nil, context.temp_allocator)
	testing.expect(t, m.root_yaw != nil)
	testing.expectf(t, near(m.root_yaw[0], 0), "trimmed track starts at %f", m.root_yaw[0])
	want := -(c.root_yaw[c.frame_count - 1] - c.root_yaw[6])
	testing.expectf(t, near(m.root_yaw[m.frame_count - 1], want), "mirrored track ends at %f, want %f", m.root_yaw[m.frame_count - 1], want)
	testing.expect(t, net > 0 && want < 0)
}

// The "turn" clip option faces a clip round about the hips' start: the first pose stays
// where it was, facing and travel turn with it.
@(test)
turn_by_faces_a_clip_round :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	c := test_body("step", 1, no_turn, forward_root)
	for f in 0 ..< c.frame_count do for i in 0 ..< 5 do c.frames[f * 5 + i].t.x += 0.3 // hips off the origin
	clip_turn_by(&c, math.PI)
	y, _ := clip_facing(c, 0)
	testing.expectf(t, near(abs(y), math.PI, 1e-4), "faces %f", y)
	testing.expectf(t, near3(c.frames[0].t, {0.3, 1, 0}), "hips start at %v", c.frames[0].t)
	testing.expectf(t, near3(c.root_motion[c.frame_count - 1], {0, 0, -1}), "travels %v", c.root_motion[c.frame_count - 1])
}

// "heading": "body": hit while he looks back over his shoulder at a run, he takes the hit the
// way he is turned. The heading changes at once, but nothing on screen jumps for it: every
// bone goes on from where it was, and he keeps going the way he ran.
@(test)
heading_follows_the_body :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	context.allocator = context.temp_allocator
	look_back :: proc(f, n: int) -> f32 {return 3 * math.sin(math.PI * f32(f) / f32(n - 1))}
	clips := []Clip{
		test_body("run", 2, look_back, proc(f, n: int) -> [3]f32 {return {0, 0, 4 * f32(f) / f32(n - 1)}}, .Loops),
		test_body("hit", 2, no_turn, no_root),
	}
	for option in ([]string{`, "heading": "body"`, ``}) {
		json := strings.concatenate({`{ "chains": { "c": { "start": "r",
			"interrupts": [ { "to": "h", "on": "hit", "align": "horizontal", "blend": 0.2`, option, ` } ],
			"states": {
				"r": { "clip": "run", "interruptible": true, "next": [ { "to": "done", "on": "stop" } ] },
				"h": { "clip": "hit", "next": [ { "to": "done", "on": "end" } ] } } } } }`})
		set, ok := load_json(t, json, clips)
		if !testing.expect(t, ok) do return
		defer chain_set_destroy(set)
		rig := test_body_rig(clips)
		a := Animator{rig = &rig, chains = set, yaw = 0.7}
		animator_play_chain(&a, 0)
		for _ in 0 ..< 60 do animator_update(&a, 1.0 / 60) // half way: turned by 3 radians
		shooter := animator_hips(&a) - yaw_vec(0.7, {0, 0, 10}) // behind him, as he runs
		body := option != ""
		if body {
			testing.expectf(t, near(wrap_angle(animator_facing(&a) - 3.7), 0, 0.01), "faces %f", animator_facing(&a))
			testing.expect_value(t, animator_side(&a, shooter), Body_Side.Front)
			testing.expect_value(t, animator_side(&a, animator_hips(&a) + yaw_vec(3.7, {3, 0, 0})), Body_Side.Left)
		}
		bones :: proc(a: ^Animator) -> (p: [5][3]f32) {
			for &v, i in p do v = animator_bone(a, i)
			return
		}
		was := bones(&a)
		chain_fire(&a.player, "hit")
		worst: f32
		ran: [3]f32
		for k in 0 ..< 30 {
			animator_update(&a, 1.0 / 60)
			now := bones(&a)
			for p, i in now {
				d := p - was[i]
				worst = max(worst, math.sqrt(d.x * d.x + d.z * d.z))
			}
			if k < 3 do ran += now[0] - was[0]
			was = now
		}
		if !body {
			testing.expectf(t, worst > 0.05, "without it he is spun round: %.3f m a step", worst)
			continue
		}
		// 2 m/s is 0.033 a step.
		testing.expectf(t, worst < 0.04, "a bone jumps %.3f m in a step", worst)
		on := yaw_vec(-0.7, ran)
		testing.expectf(t, on.z > 0.08 && abs(on.x) < 0.01, "goes on by %v", on)
		testing.expectf(t, near(wrap_angle(a.yaw - 3.7), 0, 0.01), "headed %f", a.yaw)
	}
}
