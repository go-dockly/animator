package anim

// Eight ways of one gait (ways.odin).

import "core:math"
import "core:math/linalg"
import "core:strings"
import "core:testing"

// Clips of a gait a second long that travel `speed` m/s, each its own way; the hips bob as
// far through the cycle as they are, so a phase can be read off their height.
@(private = "file")
gait :: proc(clips: ^[dynamic]Clip, prefix: string, seconds, speed: f32) {
	for name, i in WAY_NAMES {
		c := test_clip(strings.concatenate({prefix, name}), seconds)
		n := c.frame_count
		way := f32(i) * 2 * math.PI / WAYS
		for f in 0 ..< n {
			u := f32(f) / f32(n - 1)
			c.root_motion[f] = yaw_vec(way, {0, 0, speed * seconds * u})
			c.frames[f * len(c.bones)].t = {0, 1 + 0.1 * u, 0}
		}
		c.loop = .Loops
		append(clips, c)
	}
}

@(private = "file")
GAITS :: `{ "chains": { "c": { "start": "stand", "states": {
	"stand": { "clip": "idle", "loop": true, "next": [ { "to": "walk", "on": "walk", "blend": 0.2 }, { "to": "done", "on": "stop" } ] },
	"walk": { "ways": "walk_*", "loop": true, "next": [ { "to": "run", "on": "run", "blend": 0.2, "phase": "keep" }, { "to": "stand", "on": "halt", "blend": 0.2 } ] },
	"run": { "ways": "run_*", "loop": true, "next": [ { "to": "stand", "on": "halt", "blend": 0.2 } ] } } } } }`

@(private = "file")
man :: proc(t: ^testing.T, rig: ^Rig, clips: ^[dynamic]Clip) -> (a: Animator, set: ^Chain_Set, ok: bool) {
	append(clips, test_clip("idle", 1))
	gait(clips, "walk_", 1, 2)
	gait(clips, "run_", 0.5, 5)
	set = load_json(t, GAITS, clips[:]) or_return
	rig^ = test_rig(clips[:])
	a = Animator{rig = rig, chains = set}
	animator_play_chain(&a, 0)
	return a, set, true
}

// He goes where he is sent, whichever way he faces, and between two clips' ways too.
@(test)
goes_any_way :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	context.allocator = context.temp_allocator
	rig: Rig
	clips := make([dynamic]Clip)
	first, set, ok := man(t, &rig, &clips)
	if !testing.expect(t, ok) do return
	defer chain_set_destroy(set)
	for deg := f32(0); deg < 360; deg += 15 {
		a := first
		a.yaw = 1.2
		to := math.to_radians(deg)
		animator_go(&a, {math.sin(to) * 7, 0, math.cos(to) * 7}) // any length
		chain_fire(&a.player, "walk")
		for _ in 0 ..< 30 do animator_update(&a, 1.0 / 60)
		from := a.position
		for _ in 0 ..< 60 do animator_update(&a, 1.0 / 60)
		d := a.position - from
		off := wrap_angle(math.atan2(d.x, d.z) - to)
		// Half way between two clips he goes cos(22.5 degrees) as fast.
		testing.expectf(t, abs(off) < 0.05 && linalg.length(d) > 1.84 && linalg.length(d) < 2.01, "sent to %v he went %v", deg, d)
		testing.expect(t, a.yaw == 1.2)
	}
}

// A new direction is swung round to, the short way, and nothing jumps for it.
@(test)
swings_to_a_new_way :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	context.allocator = context.temp_allocator
	rig: Rig
	clips := make([dynamic]Clip)
	a, set, ok := man(t, &rig, &clips)
	if !testing.expect(t, ok) do return
	defer chain_set_destroy(set)
	chain_go(&a.player, 3)
	testing.expect(t, near(a.player.way, 3, 1e-4)) // standing there is nothing to swing from
	chain_fire(&a.player, "walk")
	for _ in 0 ..< 60 do animator_update(&a, 1.0 / 60)
	chain_go(&a.player, -3) // 0.28 radians on, through straight back
	was := a.player.way
	for _ in 0 ..< 10 {
		animator_update(&a, 1.0 / 60)
		step := wrap_angle(a.player.way - was)
		testing.expectf(t, step >= -1e-5 && step <= WAY_RATE / 60 + 1e-4, "swung %f", step)
		was = a.player.way
	}
	testing.expectf(t, near(a.player.way, -3, 1e-4), "at %f", a.player.way)
}

// "phase": "keep": three quarters through a walking cycle the run starts there too.
@(test)
keeps_the_phase :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	context.allocator = context.temp_allocator
	rig: Rig
	clips := make([dynamic]Clip)
	a, set, ok := man(t, &rig, &clips)
	if !testing.expect(t, ok) do return
	defer chain_set_destroy(set)
	p := &a.player
	chain_fire(p, "walk")
	for math.mod(p.time, 1) < 0.75 || chain_current(p).name != "walk" do animator_update(&a, 1.0 / 60)
	was := math.mod(p.time, 1)
	chain_fire(p, "run")
	animator_update(&a, 1.0 / 60)
	testing.expect_value(t, chain_current(p).name, "run")
	testing.expectf(t, near(p.time / 0.5, was + 1.0 / 30, 0.01), "walk at %f, run at %f", was, p.time / 0.5)
	testing.expectf(t, near(p.from_time - math.floor(p.from_time), was + 1.0 / 60, 0.01), "the walk went to %f", p.from_time)
	hips := animator_hips(&a)
	testing.expectf(t, near(hips.y, 1.1, 0.03), "hips at %f", hips.y) // both near the end of the cycle
}

@(test)
rejects_bad_ways :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	context.allocator = context.temp_allocator
	clips := make([dynamic]Clip)
	append(&clips, test_clip("idle", 1))
	gait(&clips, "walk_", 1, 2)
	gait(&clips, "run_", 0.5, 5)
	gait(&clips, "odd_", 1, 2)
	clips[len(clips) - 3] = test_clip("odd_back_right", 2)
	for bad in ([][2]string{
		{`"walk_*"`, `"walk"`},                              // no *
		{`"walk_*"`, `"hop_*"`},                             // no such clips
		{`"walk_*"`, `"odd_*"`},                             // one is longer
		{`"ways": "walk_*"`, `"ways": "walk_*", "clip": "idle"`},
		{`"ways": "walk_*", "loop": true`, `"ways": "walk_*", "loop": false`},
		{`"phase": "keep"`, `"phase": "half"`},
	}) {
		json, _ := strings.replace(GAITS, bad[0], bad[1], 1)
		testing.expect(t, json != GAITS)
		_, ok := load_json(t, json, clips[:])
		testing.expectf(t, !ok, "%s: loaded", bad[1])
	}
}
