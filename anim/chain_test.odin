package anim

import "core:fmt"
import "core:testing"

// Three clips most tests share: "a" one second, "loop" one second, "b" half a second.
@(private = "file")
three_clips :: proc() -> []Clip {
	clips := make([]Clip, 3, context.temp_allocator)
	clips[0] = test_clip("a", 1)
	clips[1] = test_clip("loop", 1, {still_hips, forward_root})
	clips[2] = test_clip("b", 0.5, {high_hips, no_root})
	return clips
}

GOOD :: `{
  // a -> loop (until "go", at the end of a cycle) -> b -> done
  "chains": {
    "main": {
      "start": "s1",
      "interrupts": [ { "on": "hit", "to": "@other.o2" } ],
      "states": {
        "s1": { "clip": "a", "next": [ { "to": "s2", "on": "end" } ] },
        "s2": { "clip": "loop", "loop": true, "interruptible": true,
                "next": [ { "to": "s3", "on": "go", "at": "cycle_end", "align": "full" } ] },
        "s3": { "clip": "b", "next": [ { "to": "done", "on": "end" } ] },
      },
    },
    "other": {
      "start": "o1",
      "states": {
        "o1": { "clip": "a", "next": [ { "to": "o2", "on": "end" } ] },
        "o2": { "clip": "b", "next": [ { "to": "done", "on": "end" } ] },
      },
    },
  },
}`

@(test)
loads_a_good_file :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	set, ok := load_json(t, GOOD, three_clips())
	defer chain_set_destroy(set)
	testing.expect(t, ok)
	if !ok do return
	testing.expect_value(t, len(set.chains), 2)
	main := &set.chains[chain_find(set, "main")]
	testing.expect_value(t, len(main.states), 3)
	testing.expect_value(t, main.states[main.start].name, "s1")
	testing.expect(t, chain_flag_id(set, "go") >= 0)
	testing.expect(t, chain_flag_id(set, "hit") >= 0)
	testing.expect_value(t, chain_flag_id(set, "nope"), -1)
	testing.expect_value(t, main.ladder.state, -1)
}

// Each of these is GOOD with one mistake; every one must fail the whole file.
@(test)
rejects_mistakes :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	Case :: struct {
		what, from, to: string,
	}
	cases := []Case {
		{"unknown clip", `"clip": "loop"`, `"clip": "lop"`},
		{"unknown state", `"to": "s3"`, `"to": "s4"`},
		{"unknown chain", `"@other.o2"`, `"@othr.o2"`},
		{"unknown state in another chain", `"@other.o2"`, `"@other.o3"`},
		{"bad at", `"at": "cycle_end"`, `"at": "cycle-end"`},
		{"bad align", `"align": "full"`, `"align": "all"`},
		{"missing start", `"start": "s1"`, `"start": "s0"`},
		{"missing on", `"on": "go", `, ``},
		{"negative blend", `"align": "full" }`, `"align": "full", "blend": -1 }`},
		{"not json", `"chains": {`, `"chains": {{`},
	}
	for c in cases {
		json, replaced := replace_once(GOOD, c.from, c.to)
		if !testing.expectf(t, replaced, "%s: %q not in GOOD", c.what, c.from) do continue
		set, ok := load_json(t, json, three_clips())
		testing.expectf(t, !ok, "%s: file loaded", c.what)
		chain_set_destroy(set)
	}
}

@(private = "file")
replace_once :: proc(s, from, to: string) -> (string, bool) {
	for i in 0 ..= len(s) - len(from) {
		if s[i:i + len(from)] == from {
			return fmt.tprintf("%s%s%s", s[:i], to, s[i + len(from):]), true
		}
	}
	return s, false
}

// A loop with no flag to leave by, in a chain without interrupts, would never end.
@(test)
rejects_endless_loops :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	json := `{ "chains": { "c": { "start": "l", "states": {
		"l": { "clip": "loop", "loop": true, "next": [ { "to": "done", "on": "end" } ] } } } } }`
	set, ok := load_json(t, json, three_clips())
	testing.expect(t, !ok)
	chain_set_destroy(set)
}

@(test)
rejects_unknown_flags_when_told :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	set, ok := load_json(t, GOOD, three_clips(), known_flags = {"go"}) // the game doesn't know "hit"
	testing.expect(t, !ok)
	chain_set_destroy(set)
	set, ok = load_json(t, GOOD, three_clips(), known_flags = {"go", "hit"})
	testing.expect(t, ok)
	chain_set_destroy(set)
}

@(test)
rejects_bad_ladder_hints :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	good, _ := replace_once(GOOD, `"start": "s1",`, `"start": "s1", "ladder": { "state": "s2", "rungs_per_cycle": 2 },`)
	set, ok := load_json(t, good, three_clips())
	testing.expect(t, ok)
	if ok {
		main := set.chains[chain_find(set, "main")]
		testing.expect_value(t, main.states[main.ladder.state].name, "s2")
		testing.expect_value(t, main.ladder.rungs_per_cycle, 2)
	}
	chain_set_destroy(set)
	for bad in ([]string{`"state": "s9"`, `"state": "s1"`}) { // missing; doesn't loop
		json, _ := replace_once(good, `"state": "s2"`, bad)
		set, ok = load_json(t, json, three_clips())
		testing.expectf(t, !ok, "ladder %s loaded", bad)
		chain_set_destroy(set)
	}
}

// --- the player -------------------------------------------------------------------

@(private = "file")
start_main :: proc(t: ^testing.T, json := GOOD) -> (p: Chain_Player, set: ^Chain_Set, rts: []Retarget, ok: bool) {
	clips := three_clips()
	set, ok = load_json(t, json, clips)
	if !ok do return
	rts = make([]Retarget, len(clips), context.temp_allocator)
	for c, i in clips do rts[i] = test_rt(c)
	chain_start(&p, set, chain_find(set, "main"))
	return
}

@(private = "file")
state_is :: proc(p: ^Chain_Player, name: string) -> bool {
	return chain_current(p).name == name
}

@(test)
clip_end_switches_on_time :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	p, set, rts, ok := start_main(t)
	defer chain_set_destroy(set)
	if !ok do return
	took, _ := run_until(&p, rts, 3, proc(p: ^Chain_Player) -> bool {return state_is(p, "s2")})
	// "a" is one second: the switch lands in the step that crosses 1.0 s, and the rest of
	// that step already plays in the loop.
	testing.expectf(t, near(took, 1, 1.0 / 60 + 1e-4), "switched after %.3f s", took)
	testing.expectf(t, p.time < 1.0 / 60 + 1e-4, "loop time %.4f after the switch", p.time)
}

@(test)
cycle_end_waits_and_latches :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	p, set, rts, ok := start_main(t)
	defer chain_set_destroy(set)
	if !ok do return
	run_until(&p, rts, 3, proc(p: ^Chain_Player) -> bool {return state_is(p, "s2")})

	// Raise "go" 0.3 s into the cycle and drop it again 0.1 s later: the switch still
	// comes, at the end of the cycle (1 s into the loop), not before.
	for _ in 0 ..< 18 do chain_update(&p, rts, 1.0 / 60)
	chain_set_flag(&p, "go")
	for _ in 0 ..< 6 do chain_update(&p, rts, 1.0 / 60)
	chain_set_flag(&p, "go", false)
	testing.expect(t, state_is(&p, "s2"))
	testing.expect(t, p.latched >= 0)
	took, _ := run_until(&p, rts, 3, proc(p: ^Chain_Player) -> bool {return state_is(p, "s3")})
	testing.expectf(t, near(took, 0.6, 1.0 / 60 + 1e-4), "switched %.3f s after the flag dropped, want 0.6", took)
}

@(test)
interrupts_only_where_allowed :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	p, set, rts, ok := start_main(t)
	defer chain_set_destroy(set)
	if !ok do return

	// s1 isn't interruptible: "hit" waits.
	chain_set_flag(&p, "hit")
	chain_update(&p, rts, 1.0 / 60)
	testing.expect(t, state_is(&p, "s1"))

	// In s2 it cuts in at once, into the other chain's o2.
	run_until(&p, rts, 3, proc(p: ^Chain_Player) -> bool {return p.set.chains[p.chain].name != "main"})
	testing.expect_value(t, p.set.chains[p.chain].name, "other")
	testing.expect(t, state_is(&p, "o2"))
}

@(test)
done_stops_the_player :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	p, set, rts, ok := start_main(t)
	defer chain_set_destroy(set)
	if !ok do return
	chain_set_flag(&p, "go")
	took, _ := run_until(&p, rts, 10, proc(p: ^Chain_Player) -> bool {return p.done})
	// a (1 s) + one loop cycle (1 s) + b (0.5 s)
	testing.expectf(t, near(took, 2.5, 2.0 / 60), "done after %.3f s", took)
	testing.expect_value(t, chain_update(&p, rts, 1), [3]f32{})
}

@(test)
root_motion_adds_up :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	p, set, rts, ok := start_main(t)
	defer chain_set_destroy(set)
	if !ok do return
	run_until(&p, rts, 3, proc(p: ^Chain_Player) -> bool {return state_is(p, "s2")})
	// The loop travels one metre per one-second cycle: 2.5 s of it is 2.5 m, across
	// cycle ends, in uneven steps.
	moved: [3]f32
	steps := []f32{0.013, 0.2, 0.031, 0.5, 0.25, 0.006, 0.7, 0.3, 0.5}
	total: f32 = 0
	for dt in steps {
		moved += chain_update(&p, rts, dt)
		total += dt
	}
	testing.expectf(t, near(total, 2.5), "steps add to %f", total)
	testing.expectf(t, near3(moved, {0, 0, 2.5}, 1e-3), "moved %v", moved)
}

// "s2" -> "s3" aligns fully: b's hips are 0.5 m higher than the loop's, so the root
// must drop 0.5 m at the switch and the hips mustn't move.
@(test)
full_alignment_keeps_the_hips_still :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	p, set, rts, ok := start_main(t)
	defer chain_set_destroy(set)
	if !ok do return
	run_until(&p, rts, 3, proc(p: ^Chain_Player) -> bool {return state_is(p, "s2")})
	chain_set_flag(&p, "go")
	root: [3]f32
	before := root + pose_bone(&p, rts, 0)
	for !state_is(&p, "s3") {
		before = root + pose_bone(&p, rts, 0)
		root += chain_update(&p, rts, 1.0 / 60)
	}
	after := root + pose_bone(&p, rts, 0)
	// The hips only move by the loop's travel in that step (1 m/s).
	testing.expectf(t, near(after.y, before.y, 1e-4), "hips went from %v to %v", before, after)
	testing.expectf(t, near3(p.last_jump, {0, -0.5, 0}, 1e-4), "jump %v", p.last_jump)
	testing.expectf(t, near3(p.last_align, {0, -0.5, 0}, 1e-4), "align %v", p.last_align)
}

// With a crossfade the alignment is spread over it: the drawn hips (blended pose on
// the root) never jump, at any step of the blend.
@(test)
blended_alignment_is_smooth :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	json, _ := replace_once(GOOD, `"align": "full" }`, `"align": "full", "blend": 0.25 }`)
	p, set, rts, ok := start_main(t, json)
	defer chain_set_destroy(set)
	if !ok do return
	run_until(&p, rts, 3, proc(p: ^Chain_Player) -> bool {return state_is(p, "s2")})
	chain_set_flag(&p, "go")
	root: [3]f32
	prev := pose_bone(&p, rts, 0)
	worst: f32 = 0
	for _ in 0 ..< 120 {
		root += chain_update(&p, rts, 1.0 / 60)
		h := root + pose_bone(&p, rts, 0)
		worst = max(worst, abs(h.y - prev.y))
		prev = h
	}
	testing.expectf(t, worst < 0.005, "hips moved up to %.4f m in one step", worst)
}

@(test)
blend_weight_eases :: proc(t: ^testing.T) {
	testing.expect_value(t, blend_weight(0, 1), 0)
	testing.expect_value(t, blend_weight(1, 1), 1)
	testing.expect_value(t, blend_weight(0.5, 1), 0.5)
	testing.expect_value(t, blend_weight(2, 1), 1)
	testing.expect_value(t, blend_weight(0.3, 0), 1) // no blend: all new clip
	// Flat at both ends: no kink in speed when a blend starts or stops.
	testing.expect(t, blend_weight(0.01, 1) < 0.001)
	testing.expect(t, 1 - blend_weight(0.99, 1) < 0.001)
	prev: f32 = 0
	for i in 1 ..= 100 {
		w := blend_weight(f32(i) / 100, 1)
		testing.expect(t, w >= prev)
		prev = w
	}
}
