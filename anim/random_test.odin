package anim

// Random exits (chain.odin, "on": "random"): what the loader accepts, the odds, and
// that a seed replays. Synthetic one-second clips; no files, no window.

import "core:fmt"
import "core:os"
import "core:strings"
import "core:testing"

// An idle that fidgets: a (weight 3) or b (weight 1), then back; "stop" ends it.
@(private = "file")
FIDGET :: `{ "chains": { "main": { "start": "idle", "states": {
	"idle": { "clip": "loop", "loop": true, "chance": 0.25, "next": [
		{ "to": "a", "on": "random", "weight": 3 },
		{ "to": "b", "on": "random" },
		{ "to": "done", "on": "stop", "at": "cycle_end" } ] },
	"a": { "clip": "a", "next": [ { "to": "idle", "on": "end" } ] },
	"b": { "clip": "b", "next": [ { "to": "idle", "on": "end" } ] } } } } }`

@(private = "file")
clips3 :: proc() -> []Clip {
	c := make([]Clip, 3, context.temp_allocator)
	c[0], c[1], c[2] = test_clip("a", 1), test_clip("loop", 1), test_clip("b", 1)
	return c
}

@(private = "file")
rts3 :: proc() -> []Retarget {
	rts := make([]Retarget, 3, context.temp_allocator)
	for c, i in clips3() do rts[i] = test_rt(c)
	return rts
}

// The states a player goes through in `seconds`, one letter per visit.
@(private = "file")
history :: proc(set: ^Chain_Set, rts: []Retarget, seed: u64, dt, seconds: f32) -> string {
	p: Chain_Player
	chain_start(&p, set, 0, seed)
	out := strings.builder_make(context.temp_allocator)
	prev := -1
	for _ in 0 ..< int(seconds / dt) {
		if p.state != prev {
			prev = p.state
			strings.write_string(&out, chain_current(&p).name[:1])
		}
		chain_update(&p, rts, dt)
	}
	return strings.to_string(out)
}

@(test)
random_exits_load :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	set, ok := load_json(t, FIDGET, clips3())
	defer chain_set_destroy(set)
	if !testing.expect(t, ok) do return
	idle := &set.chains[0].states[set.chains[0].start]
	testing.expect_value(t, idle.chance, 0.25)
	testing.expect_value(t, idle.next[0].trigger, Trigger.Random)
	testing.expect_value(t, idle.next[1].weight, 1)
	testing.expect_value(t, exit_share(idle, 0), 0.75) // two exits keep their weights
	testing.expect_value(t, len(set.flags), 1) // "random" is not a flag
}

@(test)
rejects_bad_random_exits :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	Case :: struct {
		what, from, to: string,
	}
	cases := []Case {
		{"loop without a chance", `"chance": 0.25, `, ``},
		{"chance 0", `"chance": 0.25`, `"chance": 0`},
		{"chance above 1", `"chance": 0.25`, `"chance": 25`},
		{"weight 0", `"weight": 3`, `"weight": 0`},
		{"weight on a flag", `"on": "stop"`, `"on": "stop", "weight": 2`},
		{"repeat on a flag", `"on": "stop"`, `"on": "stop", "repeat": true`},
		{"at now", `"on": "random", "weight": 3`, `"on": "random", "at": "now"`},
		{"random and end", `{ "to": "b", "on": "random" }`, `{ "to": "b", "on": "end" }`},
		{"chance on a one-shot", `"clip": "a", "next": [ { "to": "idle", "on": "end" }`, `"clip": "a", "chance": 0.5, "next": [ { "to": "idle", "on": "random" }`},
		{"chance without random", `"clip": "a", `, `"clip": "a", "chance": 0.5, `},
		{"random interrupt", `"start": "idle", `, `"start": "idle", "interrupts": [ { "to": "b", "on": "random" } ], `},
	}
	for c in cases {
		json, _ := strings.replace(FIDGET, c.from, c.to, 1, context.temp_allocator)
		if !testing.expectf(t, json != FIDGET, "%s: %q not in FIDGET", c.what, c.from) do continue
		set, ok := load_json(t, json, clips3())
		testing.expectf(t, !ok, "%s: file loaded", c.what)
		chain_set_destroy(set)
	}
}

// The same seed gives the same run, whatever the frame rate; another seed another one.
@(test)
random_exits_replay :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	set, ok := load_json(t, FIDGET, clips3())
	defer chain_set_destroy(set)
	if !testing.expect(t, ok) do return
	rts := rts3()
	one := history(set, rts, 7, 1.0 / 60, 60.5)
	testing.expectf(t, len(one) > 8, "hardly fidgets: %s", one)
	testing.expect_value(t, history(set, rts, 7, 1.0 / 60, 60.5), one)
	testing.expect_value(t, history(set, rts, 7, 1.0 / 144, 60.5), one)
	// 1/8 s divides the clips evenly: steps end right on the cycle ends.
	testing.expect_value(t, history(set, rts, 7, 1.0 / 8, 60.5), one)
	testing.expect(t, history(set, rts, 8, 1.0 / 60, 60.5) != one)
}

// Over many cycles the idle leaves a quarter of the time, three in four of those to a:
// with only two exits they may repeat, or they would alternate whatever they weigh.
@(test)
random_exits_keep_their_odds :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	set, ok := load_json(t, FIDGET, clips3())
	defer chain_set_destroy(set)
	if !testing.expect(t, ok) do return
	rts := rts3()
	p: Chain_Player
	chain_start(&p, set, 0, 3)
	a, b: f32
	prev := p.state
	SECONDS :: 20000
	for _ in 0 ..< SECONDS * 8 {
		chain_update(&p, rts, 1.0 / 8)
		if p.state != prev {
			switch chain_current(&p).name {
			case "a": a += 1
			case "b": b += 1
			}
			prev = p.state
		}
	}
	idle := SECONDS - a - b // every clip is a second long
	testing.expectf(t, near((a + b) / idle, 0.25, 0.015), "left on %.3f of the cycles, want 0.25", (a + b) / idle)
	testing.expectf(t, near(a / (a + b), 0.75, 0.025), "a took %.3f of the exits, want 0.75", a / (a + b))
}

// A flag beats a random exit at the same cycle end, though the random ones are listed
// first and always taken.
@(test)
flags_win_over_random_exits :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	json, _ := strings.replace(FIDGET, `"chance": 0.25`, `"chance": 1`, 1, context.temp_allocator)
	set, ok := load_json(t, json, clips3())
	defer chain_set_destroy(set)
	if !testing.expect(t, ok) do return
	rts := rts3()
	for seed in u64(1) ..= 20 {
		p: Chain_Player
		chain_start(&p, set, 0, seed)
		chain_set_flag(&p, "stop")
		run_until(&p, rts, 2, proc(p: ^Chain_Player) -> bool {return p.done || chain_current(p).name != "idle"})
		testing.expectf(t, p.done, "seed %d: went to %s instead of stopping", seed, chain_current(&p).name)
	}
}

// A clip that plays once always takes one of its random exits, when it ends.
@(test)
one_shots_always_take_a_random_exit :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	json := `{ "chains": { "main": { "start": "a", "states": {
		"a": { "clip": "a", "next": [ { "to": "b", "on": "random" }, { "to": "done", "on": "random" } ] },
		"b": { "clip": "b", "next": [ { "to": "done", "on": "end" } ] } } } } }`
	set, ok := load_json(t, json, clips3())
	defer chain_set_destroy(set)
	if !testing.expect(t, ok) do return
	rts := rts3()
	to_b, to_done := 0, 0
	for seed in u64(1) ..= 40 {
		p: Chain_Player
		chain_start(&p, set, 0, seed)
		took, _ := run_until(&p, rts, 3, proc(p: ^Chain_Player) -> bool {return p.done || chain_current(p).name == "b"})
		testing.expectf(t, near(took, 1, 1.0 / 60 + 1e-3), "seed %d: left after %.3f s, want 1", seed, took)
		if p.done {
			to_done += 1
			testing.expect_value(t, p.last_exit, 1)
		} else {
			to_b += 1
			testing.expect_value(t, p.last_exit, 0)
		}
	}
	testing.expect(t, to_b > 8 && to_done > 8, fmt.tprintf("%d to b, %d done", to_b, to_done))
}

// The same random exit never comes twice in a row, unless it may; how often each comes
// is what exit_share says.
@(test)
random_exits_do_not_repeat :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	THREE :: `{ "chains": { "main": { "start": "idle", "states": {
		"idle": { "clip": "loop", "loop": true, "chance": 0.5, "next": [
			{ "to": "a", "on": "random", "weight": 4 },
			{ "to": "b", "on": "random", "weight": 2 },
			{ "to": "c", "on": "random" },
			{ "to": "done", "on": "stop" } ] },
		"a": { "clip": "a", "next": [ { "to": "idle", "on": "end" } ] },
		"b": { "clip": "b", "next": [ { "to": "idle", "on": "end" } ] },
		"c": { "clip": "b", "next": [ { "to": "idle", "on": "end" } ] } } } } }`
	a_may, _ := strings.replace(THREE, `"weight": 4`, `"weight": 4, "repeat": true`, 1, context.temp_allocator)
	for json, i in ([]string{THREE, a_may}) {
		set, ok := load_json(t, json, clips3())
		defer chain_set_destroy(set)
		if !testing.expect(t, ok) do return
		run := history(set, rts3(), 5, 1.0 / 8, 20000)
		fidgets, _ := strings.replace_all(run, "i", "", context.temp_allocator)
		again := [3]int{}
		count := [3]int{}
		for k in 0 ..< len(fidgets) {
			count[fidgets[k] - 'a'] += 1
			if k > 0 && fidgets[k] == fidgets[k - 1] do again[fidgets[k] - 'a'] += 1
		}
		testing.expectf(t, (again[0] > 0) == (i == 1), "a came twice in a row %d times", again[0])
		testing.expectf(t, again[1] == 0 && again[2] == 0, "b, c came twice in a row %d, %d times", again[1], again[2])
		idle := &set.chains[0].states[set.chains[0].start]
		for c, k in count {
			got, want := f32(c) / f32(len(fidgets)), exit_share(idle, k)
			testing.expectf(t, near(got, want, 0.02), "exit %d came up %.3f of the time, exit_share says %.3f", k, got, want)
		}
	}
}

// With one random exit there is nothing else to take, so it does repeat; but the state it
// goes to doesn't play the same clip as last time.
@(test)
pools_remember_their_last_clip :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	json := `{ "chains": { "main": { "start": "idle", "states": {
		"idle": { "clip": "loop", "loop": true, "chance": 1, "next": [
			{ "to": "fidget", "on": "random" }, { "to": "done", "on": "stop" } ] },
		"fidget": { "clip": [{ "name": "a", "weight": 9 }, "b", "loop"], "loop": false, "next": [ { "to": "idle", "on": "end" } ] } } } } }`
	set, ok := load_json(t, json, clips3())
	defer chain_set_destroy(set)
	if !testing.expect(t, ok) do return
	rts := rts3()
	p: Chain_Player
	chain_start(&p, set, 0, 1)
	visits, last, prev := 0, -1, p.state
	for _ in 0 ..< 100 * 8 {
		chain_update(&p, rts, 1.0 / 8)
		if p.state != prev && chain_current(&p).name == "fidget" {
			testing.expectf(t, p.clip != last, "visit %d played clip %d again", visits, p.clip)
			last = p.clip
			visits += 1
		}
		prev = p.state
	}
	testing.expectf(t, visits > 40, "only %d visits", visits)
}

// chain_fire is for events: the flag is gone once a transition on it was taken, while a
// flag set with chain_set_flag stays. Fired while the state can't react, it waits.
@(test)
fired_flags_are_used_once :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	json := `{ "chains": { "main": { "start": "a",
		"interrupts": [ { "to": "b", "on": "hit" } ],
		"states": {
			"a": { "clip": "a", "next": [ { "to": "idle", "on": "end" } ] },
			"idle": { "clip": "loop", "loop": true, "interruptible": true, "next": [ { "to": "done", "on": "stop" } ] },
			"b": { "clip": "b", "next": [ { "to": "idle", "on": "end" } ] } } } } }`
	set, ok := load_json(t, json, clips3())
	defer chain_set_destroy(set)
	if !testing.expect(t, ok) do return
	rts := rts3()
	hits :: proc(p: ^Chain_Player, rts: []Retarget, seconds: f32) -> (n: int) {
		// Hit again on the way back, "b" can follow "b" within a step: watch the clip's time.
		prev, time := p.state, p.time
		for _ in 0 ..< int(seconds * 60) {
			chain_update(p, rts, 1.0 / 60)
			if chain_current(p).name == "b" && (p.state != prev || p.time < time) do n += 1
			prev, time = p.state, p.time
		}
		return
	}
	p: Chain_Player
	chain_start(&p, set, 0)
	chain_fire(&p, "hit") // during "a", which can't be interrupted
	run_until(&p, rts, 3, proc(p: ^Chain_Player) -> bool {return chain_current(p).name == "b"})
	testing.expect_value(t, chain_current(&p).name, "b")
	testing.expect_value(t, p.last_interrupt, 0)
	testing.expect_value(t, hits(&p, rts, 6), 0) // used up
	chain_fire(&p, "hit")
	testing.expect_value(t, hits(&p, rts, 6), 1)
	chain_set_flag(&p, "hit") // kept by the game: again after every return
	testing.expect(t, hits(&p, rts, 6) > 2)
	chain_fire(&p, "hit")
	chain_set_flag(&p, "hit", false) // taken back
	run_until(&p, rts, 3, proc(p: ^Chain_Player) -> bool {return chain_current(p).name == "idle"})
	testing.expect_value(t, hits(&p, rts, 3), 0)
}

// An event nothing reacted to doesn't follow the player into another chain; a condition
// the game keeps does.
@(test)
fired_flags_do_not_outlive_their_chain :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	json := `{ "chains": {
		"alert": { "start": "s", "states": {
			"s": { "clip": "a", "next": [ { "to": "@patrol", "on": "end" } ] } } },
		"patrol": { "start": "p", "interrupts": [ { "to": "@alert", "on": "noise" } ], "states": {
			"p": { "clip": "loop", "loop": true, "interruptible": true, "next": [ { "to": "done", "on": "stop" } ] } } } } }`
	set, ok := load_json(t, json, clips3())
	defer chain_set_destroy(set)
	if !testing.expect(t, ok) do return
	rts := rts3()
	for kept in ([]bool{false, true}) {
		p: Chain_Player
		chain_start(&p, set, chain_find(set, "alert"))
		if kept do chain_set_flag(&p, "noise")
		else do chain_fire(&p, "noise")
		for _ in 0 ..< 90 do chain_update(&p, rts, 1.0 / 60)
		on_patrol := set.chains[p.chain].name == "patrol"
		testing.expectf(t, on_patrol != kept, "kept %v: in %s after 1.5 s", kept, set.chains[p.chain].name)
	}
}

// A flag seen during a crossfade waits for it, and the crossfade hurries: two switches in
// quick succession never cut a blend short (the pose would jump). A flag set for a single
// step isn't lost, and an interrupt overtakes a waiting exit.
@(test)
switches_wait_for_the_running_crossfade :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	json := `{ "chains": { "main": { "start": "a",
		"interrupts": [ { "to": "b", "on": "hit", "blend": 0.3 } ],
		"states": {
			"a": { "clip": "loop", "loop": true, "interruptible": true, "next": [ { "to": "c", "on": "go", "blend": 0.3 } ] },
			"c": { "clip": "loop", "loop": true, "interruptible": true, "next": [ { "to": "a", "on": "halt", "blend": 0.3 } ] },
			"b": { "clip": "b", "next": [ { "to": "done", "on": "end" } ] } } } } }`
	set, ok := load_json(t, json, clips3())
	defer chain_set_destroy(set)
	if !testing.expect(t, ok) do return
	rts := rts3()
	DT :: 1.0 / 60
	for hit in ([]bool{false, true}) {
		p: Chain_Player
		chain_start(&p, set, 0)
		chain_fire(&p, "go")
		for _ in 0 ..< 4 do chain_update(&p, rts, DT)
		testing.expect_value(t, chain_current(&p).name, "c")
		chain_set_flag(&p, "halt") // for one step only
		chain_update(&p, rts, DT)
		chain_set_flag(&p, "halt", false)
		if hit do chain_fire(&p, "hit")
		steps := 0
		for chain_current(&p).name == "c" && steps < 60 {
			before := p.blend_time
			chain_update(&p, rts, DT)
			steps += 1
			testing.expect(t, chain_current(&p).name != "c" || p.from_clip < 0 || p.blend_time > before)
			// The switch comes only once the crossfade was through.
			if chain_current(&p).name != "c" do testing.expect(t, p.blend_time < DT * 1.5)
		}
		testing.expect_value(t, chain_current(&p).name, "b" if hit else "a")
		// 0.25 s of the blend were left: a third of that, not all of it.
		testing.expectf(t, steps >= 3 && steps <= 7, "switched after %d steps", steps)
	}
}

// Derived clips: made from the clip as it is on disk, added to the caller's array.
@(test)
derived_clips :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	context.allocator = context.temp_allocator
	path :: proc(t: ^testing.T, json: string, clips: ^[dynamic]Clip) -> (^Chain_Set, bool) {
		dir, _ := os.temp_directory(context.temp_allocator)
		file := fmt.tprintf("%s/animator_derived_%p.json", dir, t)
		if os.write_entire_file(file, json) != nil do return nil, false
		defer os.remove(file)
		return chain_load(file, clips)
	}
	JSON :: `{ "clips": {
		"walk": { "turn": 180 },
		"walk_back": { "from": "walk", "reverse": true },
		"late": { "from": "walk", "trim": [0.5, 0] } },
		"chains": { "main": { "start": "a", "states": { "a": { "clip": "walk_back", "next": [ { "to": "done", "on": "end" } ] } } } } }`
	clips: [dynamic]Clip
	append(&clips, test_clip("walk", 1, Motion{proc(f, n: int) -> [3]f32 {return {0, 1 + f32(f) / f32(n - 1), 0}}, forward_root}))
	set, ok := path(t, JSON, &clips)
	defer chain_set_destroy(set)
	if !testing.expect(t, ok) do return
	testing.expect_value(t, len(clips), 3)
	late, back := clips[1], clips[2] // in name order
	testing.expect_value(t, back.name, "walk_back")
	last := back.frame_count - 1
	testing.expectf(t, near3(back.root_motion[0], {}) && near3(back.root_motion[last], {0, 0, -1}), "travels %v", back.root_motion[last])
	testing.expectf(t, near(back.frames[0].t.y, 2) && near(back.frames[last].t.y, 1), "hips %f -> %f", back.frames[0].t.y, back.frames[last].t.y)
	testing.expectf(t, near(clip_duration(late), 0.5) && near(late.frames[0].t.y, 1.5) && near3(late.root_motion[0], {}), "late: %f s from %f", clip_duration(late), late.frames[0].t.y)
	// The source's own option came after.
	testing.expectf(t, near3(clips[0].root_motion[last], {0, 0, -1}), "walk turned: %v", clips[0].root_motion[last])

	for bad in ([][2]string{{`"from": "walk", "reverse"`, `"from": "wlak", "reverse"`}, {`"walk_back": { "from": "walk", `, `"walk_back": { `}, {`[0.5, 0]`, `[0.5, 3]`}, {`"late": {`, `"walk": {`}}) {
		json, _ := strings.replace(JSON, bad[0], bad[1], 1)
		c: [dynamic]Clip
		append(&c, test_clip("walk", 1))
		set2, ok2 := path(t, json, &c)
		testing.expectf(t, !ok2, "loaded with %s", bad[1])
		chain_set_destroy(set2)
	}
	// A slice can't take new clips.
	set3, ok3 := load_json(t, JSON, clips[:1])
	testing.expect(t, !ok3)
	chain_set_destroy(set3)
}
