package anim

// Clip pools (variation), rerolls, and "loop" taken from what the converter measured.

import "core:fmt"
import "core:os"
import "core:testing"

// Four looping takes ("w1".."w4", one second, a metre forward each), a one-shot "stop"
// and a one-shot take "w_once" that doesn't belong in a looping pool.
@(private = "file")
takes :: proc() -> []Clip {
	clips := make([]Clip, 6, context.temp_allocator)
	names := []string{"w1", "w2", "w3", "w4"}
	for n, i in names {
		clips[i] = test_clip(n, 1, {still_hips, forward_root})
		clips[i].loop = .Loops
	}
	clips[4] = test_clip("stop", 0.5)
	clips[4].loop = .Once
	clips[5] = test_clip("w_once", 1, {still_hips, forward_root})
	clips[5].loop = .Once
	return clips
}

@(private = "file")
POOL :: `{ "chains": { "walk": { "start": "walk", "states": {
	"walk": { "clip": ["w1", "w2", { "name": "w3", "weight": 2 }], "reroll": true,
	          "next": [ { "to": "stop", "on": "halt", "at": "cycle_end" } ] },
	"stop": { "clip": "stop", "next": [ { "to": "done", "on": "end" } ] },
} } } }`

@(private = "file")
pool_set :: proc(t: ^testing.T, json := POOL) -> (set: ^Chain_Set, rts: []Retarget, ok: bool) {
	clips := takes()
	set, ok = load_json(t, json, clips)
	if !ok do return
	rts = make([]Retarget, len(clips), context.temp_allocator)
	for c, i in clips do rts[i] = test_rt(c)
	return
}

@(test)
loads_pools_and_weights :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	set, _, ok := pool_set(t)
	defer chain_set_destroy(set)
	if !testing.expect(t, ok) do return
	c := set.chains[0]
	walk := c.states[0] if c.states[0].name == "walk" else c.states[1]
	stop := c.states[1] if c.states[0].name == "walk" else c.states[0]
	testing.expect_value(t, len(walk.clips), 3)
	testing.expect_value(t, walk.weights[2], 2)
	testing.expect(t, walk.rerolls)
	testing.expect_value(t, walk.reroll.align, Align.Horizontal)
	testing.expect(t, near(walk.reroll.blend, 0.2))
	// "loop" left out: taken from the clips the converter measured.
	testing.expect(t, walk.loop)
	testing.expect(t, !stop.loop)
}

@(test)
rejects_bad_pools :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	Case :: struct {
		what, from, to: string,
	}
	cases := []Case {
		{"unknown clip in pool", `"w2",`, `"w9",`},
		{"clip twice", `"w2",`, `"w1",`},
		{"zero weight", `"weight": 2`, `"weight": 0`},
		{"weight not a number", `"weight": 2`, `"weight": "2"`},
		{"object without name", `"name": "w3", `, ``},
		{"empty pool", `["w1", "w2", { "name": "w3", "weight": 2 }]`, `[]`},
		{"clip not a name", `"clip": "stop"`, `"clip": 3`},
		{"loops mixed with one-shots", `"w2",`, `"w_once",`},
		{"reroll on a one-shot", `"clip": "stop",`, `"clip": "stop", "reroll": true,`},
		{"reroll on a single clip", `["w1", "w2", { "name": "w3", "weight": 2 }]`, `"w1"`},
		{"negative reroll blend", `"reroll": true,`, `"reroll": true, "reroll_blend": -1,`},
		{"bad reroll align", `"reroll": true,`, `"reroll": true, "reroll_align": "all",`},
	}
	for c in cases {
		json, replaced := replace_first(POOL, c.from, c.to)
		if !testing.expectf(t, replaced, "%s: %q not in POOL", c.what, c.from) do continue
		set, _, ok := pool_set(t, json)
		testing.expectf(t, !ok, "%s: file loaded", c.what)
		chain_set_destroy(set)
	}
}

// "loop" written out wins over the measurement; with nothing measured it defaults to false.
@(test)
loop_written_or_unknown :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	json := `{ "chains": { "c": { "start": "s", "states": {
		"s": { "clip": ["w1", "w_once"], "loop": false, "next": [ { "to": "done", "on": "end" } ] } } } } }`
	set, _, ok := pool_set(t, json)
	testing.expect(t, ok) // mixed pool, but "loop" settles it
	if ok do testing.expect(t, !set.chains[0].states[0].loop)
	chain_set_destroy(set)

	clips := takes()
	clips[0].loop = .Unknown
	json = `{ "chains": { "c": { "start": "s", "states": {
		"s": { "clip": "w1", "next": [ { "to": "done", "on": "end" } ] } } } } }`
	set, ok = load_json(t, json, clips)
	testing.expect(t, ok)
	if ok do testing.expect(t, !set.chains[0].states[0].loop) // old files: one-shot, as before
	chain_set_destroy(set)
}

@(private = "file")
walk_picks :: proc(set: ^Chain_Set, rts: []Retarget, seed: u64, cycles: int) -> (picks: [dynamic]int, moved: [3]f32) {
	picks = make([dynamic]int, context.temp_allocator)
	p: Chain_Player
	chain_start(&p, set, 0, seed)
	append(&picks, p.clip)
	for _ in 0 ..< cycles * 60 {
		moved += chain_update(&p, rts, 1.0 / 60)
		if p.clip != picks[len(picks) - 1] do append(&picks, p.clip)
	}
	return
}

// A rerolling pool picks a new take at every cycle end, never the same one twice in a
// row, and the same seed picks the same takes.
@(test)
rerolls_each_cycle :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	set, rts, ok := pool_set(t)
	defer chain_set_destroy(set)
	if !testing.expect(t, ok) do return

	a, moved := walk_picks(set, rts, 7, 10)
	testing.expectf(t, len(a) >= 10, "%d picks in 10 cycles", len(a))
	for i in 1 ..< len(a) do testing.expect(t, a[i] != a[i - 1])
	for c in a do testing.expect(t, c <= 2) // only the pool's clips
	// The takes are seamless here, so the walk goes on a metre a cycle as with one clip.
	testing.expectf(t, near(moved.z, 10, 0.05), "moved %v", moved)

	b, _ := walk_picks(set, rts, 7, 10)
	testing.expect_value(t, len(b), len(a))
	for i in 0 ..< min(len(a), len(b)) do testing.expect_value(t, b[i], a[i])

	// Other seeds pick other takes.
	differs := false
	for seed in u64(8) ..< 16 {
		c, _ := walk_picks(set, rts, seed, 10)
		for i in 0 ..< min(len(a), len(c)) do if c[i] != a[i] do differs = true
	}
	testing.expect(t, differs)
}

// Weights: w3 (weight 2) is picked about twice as often as w1 or w2 on entry.
@(test)
picks_by_weight :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	set, _, ok := pool_set(t)
	defer chain_set_destroy(set)
	if !testing.expect(t, ok) do return
	count: [3]int
	for seed in u64(1) ..= 4000 {
		p: Chain_Player
		chain_start(&p, set, 0, seed)
		count[p.clip] += 1
	}
	testing.expectf(t, count[2] > count[0] * 3 / 2 && count[2] > count[1] * 3 / 2, "picks %v", count)
	testing.expectf(t, count[0] > 700 && count[1] > 700, "picks %v", count)
}

// Rerolls don't restart the count of cycles: a run leaves after the cycles it asked for.
@(test)
reroll_keeps_cycle_count :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	set, _, ok := pool_set(t)
	defer chain_set_destroy(set)
	if !testing.expect(t, ok) do return
	rig := test_rig(takes())
	opts: Run_Options
	defer run_options_destroy(&opts)
	run_options_reset(&opts, set, 0)
	walk := 0 if set.chains[0].states[0].name == "walk" else 1
	opts.cycles[walk] = 4
	r: Run
	defer run_destroy(&r)
	run_record(&r, set, 0, &opts, &rig)
	testing.expect(t, !r.cut)
	walks := 0
	for seg in r.segments do if seg.state == walk do walks += 1
	testing.expect_value(t, walks, 4) // one segment per pick, a pick per cycle
}

// The loop bit survives a save and a load; files without it read as unknown.
@(test)
loop_bit_round_trips :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	dir, _ := os.temp_directory(context.temp_allocator)
	path := fmt.tprintf("%s/animator_loop_bit_test.anim", dir)
	defer os.remove(path)
	for want in Clip_Loop {
		c := test_clip("x", 1)
		c.loop = want
		testing.expect(t, clip_save(c, path))
		got, ok := clip_load(path, context.temp_allocator)
		testing.expect(t, ok)
		testing.expect_value(t, got.loop, want)
	}
}

@(private = "file")
replace_first :: proc(s, from, to: string) -> (string, bool) {
	for i in 0 ..= len(s) - len(from) {
		if s[i:i + len(from)] == from {
			return fmt.tprintf("%s%s%s", s[:i], to, s[i + len(from):]), true
		}
	}
	return s, false
}
