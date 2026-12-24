package anim

// Travel worked out from the feet (travel.odin), on a walker made of two toes and two hands
// whose true speed is known: every step half a cycle on the ground, half in the air.

import "core:math"
import "core:testing"

@(private = "file")
Walker :: struct {
	speed:   [2]f32, // of the body at x of the cycle: speed.x + speed.y * cos(2 turns)
	way:     [2]f32,
	limbs:   [2]string,
	high:    f32, // the height it stands, or holds on, at
	swing:   f32, // how high over that a limb swings
	seconds: f32,
	cycles:  int,
}

// The clip in place, and the way it truly went.
@(private = "file")
walker :: proc(w: Walker, loop: Clip_Loop) -> (c: Clip, went: f32) {
	c = test_clip("walker", w.seconds)
	n := c.frame_count
	c.loop = loop
	c.bones = make([]Clip_Bone, 3, context.temp_allocator)
	c.frames = make([]Pose, n * 3, context.temp_allocator)
	c.bones[0] = {name = "Hips", parent = -1, rest = {t = {0, 1, 0}, r = 1}}
	for l, i in w.limbs do c.bones[i + 1] = {name = l, parent = 0, rest = {t = {0, w.high, 0}, r = 1}}

	far :: proc(w: Walker, x: f32) -> f32 { // how far the body is at x cycles
		a := 4 * math.PI * x
		return (w.speed[0] * x + w.speed[1] * math.sin(a) / (4 * math.PI)) * w.seconds / f32(w.cycles)
	}
	for f in 0 ..< n {
		x := f32(f) / f32(n - 1) * f32(w.cycles)
		c.frames[f * 3] = {t = {0, 1, 0}, r = 1}
		for i in 0 ..< 2 {
			own := x + f32(i) * 0.5
			step := math.floor(own)
			part := own - step
			down := step - f32(i) * 0.5 // the cycle it came down at
			foot := far(w, down + 0.25) // under the body halfway through its stand
			h: f32
			if part > 0.5 {
				u := (part - 0.5) * 2
				foot = math.lerp(foot, far(w, down + 1.25), u * u * (3 - 2 * u))
				h = w.swing * math.sin(math.PI * u)
			}
			z := foot - far(w, x)
			c.frames[f * 3 + i + 1] = {t = {w.way.x * z, w.high + h, w.way.y * z}, r = 1}
		}
	}
	return c, far(w, f32(w.cycles))
}

@(test)
the_feet_tell_how_far :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	TOES := [2]string{"LeftToeBase", "RightToeBase"}
	HANDS := [2]string{"LeftHand", "RightHand"}
	Case :: struct {
		what: string,
		w:    Walker,
		loop: Clip_Loop,
		by:   Travel_By,
	}
	for k in ([]Case{
		{"a walk forward", {{1.4, 0}, {0, 1}, TOES, 0.03, 0.12, 1, 1}, .Loops, .Feet},
		{"a sidestep", {{0.8, 0}, {1, 0}, TOES, 0.03, 0.1, 1.2, 1}, .Loops, .Feet},
		{"backwards", {{1.1, 0}, {0, -1}, TOES, 0.03, 0.1, 1, 1}, .Loops, .Feet},
		{"feet hardly lifted", {{1.0, 0}, {0, 1}, TOES, 0.03, 0.03, 1, 1}, .Loops, .Feet},
		{"in fits and starts", {{0.5, 0.45}, {0, 1}, TOES, 0.03, 0.12, 2, 1}, .Loops, .Feet},
		{"feet hardly lifted, in fits and starts", {{0.5, 0.45}, {0, 1}, TOES, 0.03, 0.03, 2, 1}, .Loops, .Feet},
		{"once", {{1.2, 0.3}, {0, 1}, TOES, 0.03, 0.12, 2, 2}, .Once, .Feet},
		{"hand over hand, over the ledge", {{0.3, 0}, {-1, 0}, HANDS, 2.2, 0.15, 1.4, 1}, .Loops, .Hands},
		{"hand over hand, under it", {{0.3, 0}, {1, 0}, HANDS, 2.2, -0.15, 1.4, 1}, .Loops, .Hands},
	}) {
		c, went := walker(k.w, k.loop)
		speed, down, ok := clip_travel(&c, k.by)
		end := c.root_motion[c.frame_count - 1]
		testing.expectf(t, ok && down > 0.9, "%s: %v, on the ground %.2f of the time", k.what, ok, down)
		testing.expectf(t, near3(end, {k.w.way.x * went, 0, k.w.way.y * went}, went * 0.06), "%s: went %v, should be %.2f m", k.what, end, went)
		testing.expectf(t, near(speed, went / k.w.seconds, 0.1), "%s: %.2f m/s", k.what, speed)
	}
}

@(test)
no_travel_without_feet :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	c := test_clip("hips", 1)
	_, _, ok := clip_travel(&c)
	testing.expect(t, !ok && c.root_motion[c.frame_count - 1] == {})
}

@(test)
travel_as_a_clip_option :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	context.allocator = context.temp_allocator
	CHAIN :: `"chains": { "c": { "start": "s", "states": { "s": { "clip": "walker", "next": [ { "to": "done", "on": "stop" } ] } } } } }`
	in_place, went := walker({{1.4, 0}, {0, 1}, {"LeftToeBase", "RightToeBase"}, 0.03, 0.12, 1, 1}, .Loops)
	clips := []Clip{in_place, test_clip("goes", 1, {still_hips, forward_root}), test_clip("hips", 1)}

	// Turned after it was worked out.
	set, ok := load_json(t, `{ "clips": { "walker": { "travel": "feet", "turn": 90 } }, ` + CHAIN, clips)
	testing.expect(t, ok)
	end := clips[0].root_motion[clips[0].frame_count - 1]
	testing.expectf(t, near3(end, {went, 0, 0}, 0.06), "went %v", end)
	chain_set_destroy(set)

	for bad in ([]string{
		`{ "clips": { "hips": { "travel": "wheels" } }, `, // no such thing
		`{ "clips": { "goes": { "travel": "feet" } }, `,   // it goes somewhere already
		`{ "clips": { "hips": { "travel": "feet" } }, `,   // it has no feet
	}) {
		text := make([dynamic]u8, context.temp_allocator)
		append(&text, bad)
		append(&text, CHAIN)
		_, loaded := load_json(t, string(text[:]), clips)
		testing.expectf(t, !loaded, "loaded: %s", bad)
	}
}
