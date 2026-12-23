package anim

// Every guard his own man (animator_individual, animator_scatter).

import "core:math"
import "core:testing"

@(private = "file")
WALK :: `{ "chains": { "walk": { "start": "w", "states": { "w": { "clip": "walk", "loop": true, "next": [ { "to": "done", "on": "stop" } ] } } } } }`

@(private = "file")
walk_clip :: proc() -> (c: Clip) {
	c = test_clip("walk", 1, Motion{proc(f, n: int) -> [3]f32 {return {0, 1, 0}}, proc(f, n: int) -> [3]f32 {return {0, 0, 1.6 * f32(f) / f32(n - 1)}}})
	c.loop = .Loops
	return
}

// Different seeds, different paces, all within PACE_SPREAD; the same seed, the same man. A
// faster man covers more ground, by as much as he steps faster.
@(test)
a_squad_falls_out_of_step :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	context.allocator = context.temp_allocator
	clips := []Clip{walk_clip()}
	set, ok := load_json(t, WALK, clips)
	if !testing.expect(t, ok) do return
	defer chain_set_destroy(set)
	rig := test_rig(clips)
	men: [6]Animator
	for &a, i in men {
		a = Animator{rig = &rig, chains = set}
		animator_individual(&a, u64(i + 1))
		testing.expectf(t, abs(a.pace - 1) <= PACE_SPREAD, "pace %f", a.pace)
		again: Animator
		animator_individual(&again, u64(i + 1))
		testing.expect(t, again.pace == a.pace && again.seed == a.seed)
		animator_play_chain(&a, 0)
		for _ in 0 ..< 600 do animator_update(&a, 1.0 / 60)
		testing.expectf(t, near(a.position.z, 16 * a.pace, 0.02), "walked %f at pace %f", a.position.z, a.pace)
	}
	lo, hi := men[0].pace, men[0].pace
	for a in men do lo, hi = min(lo, a.pace), max(hi, a.pace)
	testing.expectf(t, hi - lo > PACE_SPREAD * 0.5, "paces %f .. %f", lo, hi)

	// Set down together, they are spread over the whole step: 100 men, some in every tenth.
	tenths: [10]int
	for i in 0 ..< 100 {
		a := Animator{rig = &rig, chains = set}
		animator_individual(&a, u64(i))
		animator_play_chain(&a, 0)
		animator_scatter(&a)
		if testing.expectf(t, a.player.time >= 0 && a.player.time < 1, "phase %f", a.player.time) do tenths[int(a.player.time * 10)] += 1
	}
	for n in tenths do testing.expectf(t, n > 0, "phases by tenths: %v", tenths)
}

@(test)
clip_intensity_option :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	context.allocator = context.temp_allocator
	// The hips bob 10 cm up and down around 1 m.
	bob :: proc() -> (c: Clip) {
		c = test_clip("bob", 1, Motion{proc(f, n: int) -> [3]f32 {return {0, 1 + 0.1 * math.sin(2 * math.PI * f32(f) / f32(n - 1)), 0}}, proc(f, n: int) -> [3]f32 {return {}}})
		c.loop = .Loops
		return
	}
	CHAIN :: `"chains": { "c": { "start": "s", "states": { "s": { "clip": "bob", "next": [ { "to": "done", "on": "stop" } ] } } } } }`
	load :: proc(t: ^testing.T, json: string, clips: ^[dynamic]Clip) -> bool {
		set, ok := load_json(t, json, clips[:])
		if ok do chain_set_destroy(set)
		return ok
	}
	clips := make([dynamic]Clip)
	append(&clips, bob())
	testing.expect(t, load(t, `{ "clips": { "bob": { "intensity": 75 } }, ` + CHAIN, &clips))
	top: f32
	for p in clips[0].frames do top = max(top, p.t.y)
	testing.expectf(t, near(top, 1.15, 0.005), "bobs up to %f", top)
	testing.expect_value(t, clips[0].loop, Clip_Loop.Loops)
	testing.expect_value(t, clips[0].name, "bob")
	testing.expect(t, !load(t, `{ "clips": { "bob": { "intensity": 130 } }, ` + CHAIN, &clips))
}
