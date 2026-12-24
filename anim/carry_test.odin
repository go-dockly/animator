package anim

// Picking a man up, carrying him and laying him down (carry.odin, and what scenes have for
// it), on bodies of a few bones. No files but the chains, no window.

import "core:fmt"
import "core:math"
import "core:math/linalg"
import "core:os"
import "core:strings"
import "core:testing"

@(private = "file")
NAMES := [4]string{"Hips", "Head", "LeftHand", "RightHand"}

// Two seconds of someone with a head and hands, each bone where `at` puts it, u 0..1.
@(private = "file")
bones_clip :: proc(name: string, at: proc(u: f32) -> [4][3]f32, root: proc(u: f32) -> [3]f32 = nil, loop := Clip_Loop.Once) -> Clip {
	c := test_clip(name, 2)
	n := c.frame_count
	c.loop = loop
	c.bones = make([]Clip_Bone, 4, context.temp_allocator)
	c.frames = make([]Pose, n * 4, context.temp_allocator)
	for b, i in NAMES do c.bones[i] = {name = b, parent = -1 if i == 0 else 0, rest = {t = {0, 1, 0}, r = 1}}
	for f in 0 ..< n {
		u := f32(f) / f32(n - 1)
		for p, i in at(u) do c.frames[f * 4 + i] = {t = p, r = 1}
		if root != nil do c.root_motion[f] = root(u)
	}
	return c
}

@(private = "file")
bones_rig :: proc(clips: []Clip) -> Rig {
	rig := test_rig(clips)
	rig.skel.bones = make([]Bone, 4, context.temp_allocator)
	for n, i in NAMES do rig.skel.bones[i] = {n, -1 if i == 0 else 0}
	for c, k in clips {
		rt := &rig.rts[k]
		nb := len(c.bones)
		rt._all = make([]Transform, c.frame_count * nb, context.temp_allocator)
		for p, i in c.frames do rt._all[i] = {translation = p.t, rotation = p.r, scale = 1}
		for f in 0 ..< c.frame_count do rt.poses[f] = rt._all[f * nb:(f + 1) * nb]
	}
	return rig
}

// Laying down, as recorded: he stands at the stage's middle and comes down on his knees, his
// hands with him; the other one lies over them, a hand's breadth higher, head to the first
// one's right, and ends on a bed 0.4 m high.
@(private = "file")
lays :: proc(u: f32) -> [4][3]f32 {
	h := 1.1 - 0.6 * u
	return {{0, 1 - 0.4 * u, 0}, {0, 1.6 - 0.5 * u, 0.1}, {0.25, h, 0.5}, {-0.25, h, 0.5}}
}
@(private = "file")
laid :: proc(u: f32) -> [4][3]f32 {
	h := 1.2 - 0.6 * u
	return {{0, h, 0.5}, {-0.6, h, 0.5}, {0.1, h - 0.2, 0.6}, {-0.1, h - 0.2, 0.4}}
}

@(private = "file")
CHAINS :: `{ "scenes": {
		"down": { "attacker": { "clip": "lays", "from": "@stand", "then": "@stand" }, "victim": { "clip": "laid", "from": "@held" },
			"start": 0.5, "carried": "before" },
		"up": { "attacker": { "clip": "lays", "from": "@stand", "then": "@hold" }, "victim": { "clip": "laid", "from": "@dead", "then": "@held", "lies": 1.8 },
			"start": 0.5, "reverse": true, "speed": 2, "carried": "after", "events": { "high": 0.75 } } },
	"chains": {
		"stand": { "start": "s", "states": { "s": { "clip": "still", "loop": true, "next": [ { "to": "done", "on": "stop" } ] } } },
		"hold": { "start": "s", "states": { "s": { "clip": "sways", "loop": true, "next": [ { "to": "done", "on": "stop" } ] } } },
		"held": { "start": "s", "states": { "s": { "clip": "hangs", "loop": false, "next": [ { "to": "done", "on": "stop" } ] } } },
		"dead": { "start": "s", "states": { "s": { "clip": "fell", "loop": false, "next": [ { "to": "done", "on": "end" } ] } } } } }`

@(private = "file")
load :: proc(t: ^testing.T, json: string) -> (set: ^Chain_Set, rig: Rig, ok: bool) {
	clips := make([dynamic]Clip, context.temp_allocator)
	append(&clips,
		bones_clip("lays", lays),
		bones_clip("laid", laid),
		bones_clip("still", proc(u: f32) -> [4][3]f32 {return lays(0)}, loop = .Loops),
		// Walks on, his arms swinging up and down and round.
		bones_clip("sways", proc(u: f32) -> [4][3]f32 {
			s := math.sin(2 * math.PI * u)
			return {{0, 1, 0}, {0, 1.6, 0.1}, {0.25, 1.1 + 0.05 * s, 0.5 + 0.1 * s}, {-0.25, 1.1 + 0.05 * s, 0.5 - 0.1 * s}}
		}, proc(u: f32) -> [3]f32 {return {0, 0, 2 * u}}, .Loops),
		bones_clip("hangs", proc(u: f32) -> [4][3]f32 {return laid(0.25)}),
		// Dead, his head the other way: along +X.
		bones_clip("fell", proc(u: f32) -> [4][3]f32 {return {{0, 0.6, 0}, {0.6, 0.6, 0}, {0, 0.6, 0.6}, {0, 0.6, -0.6}}}),
	)
	dir, _ := os.temp_directory(context.temp_allocator)
	path := fmt.tprintf("%s/animator_carry_%p.json", dir, t)
	if os.write_entire_file(path, json) != nil do return
	defer os.remove(path)
	set, ok = chain_load(path, &clips)
	if ok do rig = bones_rig(clips[:])
	return
}

@(private = "file")
hands :: proc(a: ^Animator) -> (mid, across: [3]f32) {
	l, r := animator_bone(a, 2), animator_bone(a, 3)
	return (l + r) * 0.5, linalg.normalize(l - r)
}

// Picked up from where he fell, whichever way his head lay and whichever way he faced, he ends
// in the arms as recorded, stays there wherever the hands go, and is laid down again.
@(test)
picked_up_carried_and_laid_down :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	context.allocator = context.temp_allocator
	set, rig, ok := load(t, CHAINS)
	defer chain_set_destroy(set)
	if !testing.expect(t, ok) do return
	up, down := scene_find(set, "up"), scene_find(set, "down")
	testing.expectf(t, near(set.scenes[up].duration, 0.75, 1e-3), "played twice as fast it takes %f s", set.scenes[up].duration)

	man := Animator{rig = &rig, chains = set}
	dead := Animator{rig = &rig, chains = set, position = {4, 0.3, -2}, yaw = 1.1}
	animator_play_chain(&man, chain_find(set, "stand"))
	animator_play_chain(&dead, chain_find(set, "dead"))
	lay := animator_hips(&dead)
	head := linalg.normalize(animator_bone(&dead, 1) - lay)
	spot, yaw := scene_spot(set, up, &man, &dead)
	man.position, man.yaw = {spot.x, 0.3, spot.z}, yaw

	play: Scene_Play
	scene_start(&play, set, up, &man, &dead)
	was := lay
	high := false
	for scene_update(&play, 1.0 / 60) {
		now := animator_hips(&dead)
		if play.lying do testing.expectf(t, near3(now, lay, 1e-4), "at %.2f s he moved by %v before he was touched", play.time, now - lay)
		testing.expectf(t, near3(now, was, 0.05), "at %.2f s he jumps by %v", play.time, now - was)
		was = now
		if scene_event(&play, "high") {
			high = true
			testing.expectf(t, near(play.time, (2 - 0.75) / 2, 0.02), "high at %.2f s", play.time)
		}
	}
	testing.expect(t, high)

	carry: Carry
	carry_start(&carry, &man, &dead)
	check :: proc(t: ^testing.T, man, dead: ^Animator, when_: string) {
		mid, across := hands(man)
		hips := animator_hips(dead)
		testing.expectf(t, near3(hips - mid, {0, 0.1, 0}, 0.01), "%s: %v off the hands", when_, hips - mid)
		along := linalg.normalize(animator_bone(dead, 1) - hips)
		testing.expectf(t, near(linalg.dot(along, across), -1, 0.01), "%s: he lies %f along them, not head to the right", when_, linalg.dot(along, across))
	}
	check(t, &man, &dead, "lifted")
	testing.expectf(t, linalg.dot(linalg.normalize(animator_bone(&dead, 1) - animator_hips(&dead)), head) > 0.99, "his head changed ends")
	from := man.position
	for i in 0 ..< 200 {
		if i > 100 do man.yaw += 0.03
		carry_update(&carry, 1.0 / 60)
		check(t, &man, &dead, "carried")
	}
	testing.expectf(t, linalg.length(man.position - from) > 1.5, "he went %v", man.position - from)

	scene_start(&play, set, down, &man, &dead)
	was = animator_hips(&dead)
	stood := man.position
	for scene_update(&play, 1.0 / 60) {
		now := animator_hips(&dead)
		testing.expectf(t, near3(now, was, 0.06), "at %.2f s down he jumps by %v", play.time, now - was)
		was = now
	}
	testing.expectf(t, near3(man.position, stood, 0.2), "laying him down moved him by %v", man.position - stood)
	testing.expectf(t, near(dead.position.y, 0.3, 1e-3) && near(animator_hips(&dead).y, 0.9, 0.01), "he ends at %v", animator_hips(&dead))
}

// A hostage keeps his place before the one who has him, wherever that one walks and turns, on his
// own feet; he is free as soon as either leaves off.
@(test)
held_and_let_go :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	context.allocator = context.temp_allocator
	set, rig, ok := load(t, CHAINS)
	defer chain_set_destroy(set)
	if !testing.expect(t, ok) do return
	for who in 0 ..< 3 {
		man, guard := Animator{rig = &rig, chains = set, position = {1, 0.2, 2}, yaw = 2.5}, Animator{rig = &rig, chains = set, yaw = 2.5}
		guard.position = man.position + linalg.mul(yaw_rotation(man.yaw), [3]f32{0, 0, 0.4})
		animator_play_chain(&man, chain_find(set, "hold"))
		animator_play_chain(&guard, chain_find(set, "held"))
		off := linalg.mul(yaw_rotation(-man.yaw), animator_hips(&guard) - animator_hips(&man))
		carry: Carry
		carry_start(&carry, &man, &guard, held = true)
		from := man.position
		for i in 0 ..< 200 {
			if i > 100 do man.yaw += 0.03
			testing.expect(t, carry_update(&carry, 1.0 / 60))
			is := linalg.mul(yaw_rotation(-man.yaw), animator_hips(&guard) - animator_hips(&man))
			testing.expectf(t, near(is.x, off.x, 1e-3) && near(is.z, off.z, 1e-3), "after %d steps he is at %v, not %v", i, is, off)
			testing.expectf(t, near(guard.position.y, 0.2, 1e-4), "off the ground: %v", guard.position)
		}
		testing.expectf(t, linalg.length(man.position - from) > 1.5, "he went %v", man.position - from)
		switch who {
		case 0: carry_fire(&carry, "stop")
		case 1: chain_fire(&man.player, "stop")
		case 2: chain_fire(&guard.player, "stop")
		}
		testing.expect(t, !carry_update(&carry, 1.0 / 60) && carry.carrier == nil)
	}
}

// A game that begins with him in the arms: as the scene that lays him down has them.
@(test)
carried_from_the_start :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	context.allocator = context.temp_allocator
	set, rig, ok := load(t, CHAINS)
	defer chain_set_destroy(set)
	if !testing.expect(t, ok) do return
	man, dead := Animator{rig = &rig, chains = set, position = {1, 0, 2}, yaw = 2.5}, Animator{rig = &rig, chains = set}
	animator_play_chain(&man, chain_find(set, "stand"))
	animator_play_chain(&dead, chain_find(set, "held"))
	carry: Carry
	carry_start_as_in(&carry, set, scene_find(set, "down"), &man, &dead)
	mid, across := hands(&man)
	hips := animator_hips(&dead)
	testing.expectf(t, near3(hips - mid, {0, 0.1, 0}, 0.01), "%v off the hands", hips - mid)
	testing.expect(t, linalg.dot(linalg.normalize(animator_bone(&dead, 1) - hips), across) < -0.99)
}

// The bed goes: held as before, on the ground at the end, all the way in between.
@(test)
from_a_bed_to_the_ground :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	context.allocator = context.temp_allocator
	c := bones_clip("laid", laid)
	sink := clip_to_ground(&c)
	last := c.frame_count - 1
	testing.expect(t, near(sink[0], 0, 1e-5) && near(c.frames[0].t.y, 1.2, 1e-4))
	testing.expectf(t, near(c.frames[last * 4 + 2].t.y, LIES_ABOVE, 1e-4), "his hand is at %f", c.frames[last * 4 + 2].t.y)
	for f in 1 ..= last do testing.expect(t, sink[f] >= sink[f - 1] - 1e-6)
	flat := bones_clip("flat", proc(u: f32) -> [4][3]f32 {return lays(0)})
	testing.expect(t, clip_to_ground(&flat) == nil)
}

// Arms that are straight already reach the ground because the back bends, and only then.
@(test)
reaches_down_with_arms_and_back :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	context.allocator = context.temp_allocator
	BODY := [?]struct {
		name:   string,
		parent: int,
		t:      [3]f32,
	}{
		{"Hips", -1, {0, 0.6, 0}}, {"LeftUpLeg", 0, {0.1, 0.55, 0}}, {"RightUpLeg", 0, {-0.1, 0.55, 0}},
		{"Spine", 0, {0, 0.7, 0.05}}, {"Spine1", 3, {0, 0.8, 0.12}}, {"Spine2", 4, {0, 0.9, 0.2}},
		{"LeftArm", 5, {0.2, 1, 0.3}}, {"LeftForeArm", 6, {0.22, 0.75, 0.15}}, {"LeftHand", 7, {0.2, 0.5, 0.4}},
		{"RightArm", 5, {-0.2, 1, 0.3}}, {"RightForeArm", 9, {-0.22, 0.75, 0.15}}, {"RightHand", 10, {-0.2, 0.5, 0.4}},
	}
	nb := len(BODY)
	c := test_clip("kneels", 0.1)
	c.bones = make([]Clip_Bone, nb)
	c.frames = make([]Pose, c.frame_count * nb)
	for b, i in BODY {
		c.bones[i] = {name = b.name, parent = b.parent, rest = {t = b.t, r = 1}}
		for f in 0 ..< c.frame_count do c.frames[f * nb + i] = {t = b.t, r = 1}
	}
	clip_reach_down(&c, {0, 0.01, 0.2, 0})
	at :: proc(c: Clip, f, b: int) -> [3]f32 {return c.frames[f * len(c.bones) + b].t}
	for down, f in ([3]f32{0, 0.01, 0.2}) {
		for hand in ([2]int{8, 11}) {
			want := BODY[hand].t - {0, down, 0}
			testing.expectf(t, near3(at(c, f, hand), want, 2e-3), "%s should come down %.2f m: at %v, not %v", BODY[hand].name, down, at(c, f, hand), want)
			testing.expect(t, near(abs(c.frames[f * nb + hand].r.w), 1, 1e-3)) // turned as it was
		}
		for i in 1 ..< nb {
			p := BODY[i].parent
			was, is := linalg.length(BODY[i].t - BODY[p].t), linalg.length(at(c, f, i) - at(c, f, p))
			testing.expectf(t, near(was, is, 1e-3), "%s is %f long, not %f", BODY[i].name, is, was)
		}
	}
	testing.expect(t, near3(at(c, 1, 6), BODY[6].t, 1e-5)) // the arms managed that alone
	testing.expect(t, at(c, 2, 6).y < BODY[6].t.y - 0.05)  // here the back helped
	testing.expect(t, near3(at(c, 2, 1), BODY[1].t, 1e-6)) // the legs didn't
}

@(test)
rejects_bad_carrying :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	context.allocator = context.temp_allocator
	A, B :: `{ "scenes": { "s": { "attacker": { "clip": "lays"`, ` }, "victim": { "clip": "laid"`
	END :: ` } }, "chains": { "stand": { "start": "s", "states": { "s": { "clip": "still", "loop": true, "next": [ { "to": "done", "on": "stop" } ] } } } } }`
	Case :: struct {
		attacker, victim, scene: string,
		fine:                    bool,
	}
	for k in ([]Case{
		{"", `, "to_ground": true, "lies": 1`, `, "carried": "after", "contacts": [ { "hold": "attacker.left_hand", "on": "victim", "from": 0, "to": 1 } ]`, true},
		{"", "", `, "carried": "always"`, false},
		{"", "", `, "speed": -1`, false},
		{`, "lies": 1`, "", "", false},
		{`, "to_ground": true`, "", "", false},
		{"", `, "lies": 1`, `, "start": 1.5`, false},
		{"", `, "lies": 1`, `, "carried": "before"`, false},
		{"", "", `, "contacts": [ { "hold": "attacker.left_hand", "on": "victim", "from": 0, "to": 1 } ]`, false}, // of no use without to_ground
	}) {
		set, _, ok := load(t, strings.concatenate({A, k.attacker, B, k.victim, ` }`, k.scene, END}))
		testing.expectf(t, ok == k.fine, "%v: loaded %v", k, ok)
		if ok do chain_set_destroy(set)
	}
}
