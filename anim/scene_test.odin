package anim

// Scenes (scene.odin): two one-bone bodies recorded together. No files, no window.

import "core:fmt"
import "core:math"
import "core:os"
import "core:strings"
import "core:testing"

// A two-second recording: the attacker starts 3 m from the stage's middle and walks 2 m
// up to the victim, who stands at +1 m and is pushed back 0.5 m in the second second.
// A clip's pose keeps where the body stood; its root motion starts at 0.
@(private = "file")
SCENES :: `{ "scenes": { "push": {
		"attacker": { "clip": "att", "from": "@idle", "then": "@idle" },
		"victim": { "clip": "vic", "from": "@idle" },
		"start": 0.5, "settle": 0.3, "events": { "shove": 1.0 } } },
	"chains": { "idle": { "start": "s", "states": { "s": { "clip": "still", "loop": true, "next": [ { "to": "done", "on": "stop" } ] } } } } }`

@(private = "file")
load :: proc(t: ^testing.T, json: string) -> (set: ^Chain_Set, rig: Rig, ok: bool) {
	clips := make([dynamic]Clip, context.temp_allocator)
	append(&clips,
		test_clip("att", 2, Motion{proc(f, n: int) -> [3]f32 {return {0, 1, -3}}, proc(f, n: int) -> [3]f32 {return {0, 0, 2 * f32(f) / f32(n - 1)}}}),
		test_clip("vic", 2, Motion{proc(f, n: int) -> [3]f32 {return {0, 1, 1}}, proc(f, n: int) -> [3]f32 {return {0, 0, max(f32(f) / f32(n - 1) - 0.5, 0)}}}),
		test_clip("still", 1),
	)
	dir, _ := os.temp_directory(context.temp_allocator)
	path := fmt.tprintf("%s/animator_scene_%p.json", dir, t)
	if os.write_entire_file(path, json) != nil do return
	defer os.remove(path)
	set, ok = chain_load(path, &clips)
	if ok do rig = test_rig(clips[:])
	return
}

// Some files (CMU's) have the rest pose where the actor stood, not at the origin: the two still
// stand apart as recorded.
@(test)
scene_rest_pose_elsewhere :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	context.allocator = context.temp_allocator
	att := test_clip("att", 2, Motion{proc(f, n: int) -> [3]f32 {return {0.2, 1, -3}}, proc(f, n: int) -> [3]f32 {return {}}})
	att.bones[0].rest.t += {0.3, 0, -2.9}
	hips := find_clip_bone(att, "Hips")
	made, spot, _ := scene_clip(att, "role", 0, att.frame_count - 1, false)
	testing.expectf(t, near(spot.x, 0.2, 1e-5) && near(spot.y, -3, 1e-5), "spot %v", spot)
	at, rest := made.frames[hips].t, made.bones[hips].rest.t
	testing.expectf(t, near(at.x, rest.x, 1e-5) && near(at.z, rest.z, 1e-5), "he stands at %v, his rest pose at %v", at, rest)
}

// Wherever the two stand and face in the world, from the settling on they are to each
// other as recorded; the victim never jumps; and afterwards both are on their own.
@(test)
scene_plays_as_recorded :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	context.allocator = context.temp_allocator
	set, rig, ok := load(t, SCENES)
	defer chain_set_destroy(set)
	if !testing.expect(t, ok) do return
	idle := chain_find(set, "idle")
	victim := Animator{rig = &rig, chains = set, position = {5, 0.4, 2}, yaw = 2}
	attacker := Animator{rig = &rig, chains = set}
	animator_play_chain(&victim, idle)
	animator_play_chain(&attacker, idle)
	spot, yaw := scene_spot(set, 0, &attacker, &victim)
	attacker.position, attacker.yaw = spot + {0.3, 0, -0.2}, yaw + 0.5
	d, turn := scene_distance(set, 0, &attacker, &victim)
	testing.expectf(t, near(d, math.sqrt(f32(0.13)), 1e-3) && near(turn, -0.5, 1e-3), "distance %f turn %f", d, turn)

	play: Scene_Play
	scene_start(&play, set, 0, &attacker, &victim)
	shoves, steps := 0, 0
	va, aa := animator_hips(&victim), animator_hips(&attacker)
	for scene_update(&play, 1.0 / 60) {
		steps += 1
		v, a := animator_hips(&victim), animator_hips(&attacker)
		testing.expectf(t, near3(v, va, 0.03) && near3(a, aa, 0.05), "step %d: a jump, victim %v, attacker %v", steps, v - va, a - aa)
		va, aa = v, a
		if scene_event(&play, "shove") do shoves += 1
		if play.waiting || play.time < 0.3 || play.scene == nil do continue
		// Apart along the victim's heading: 1 - -3 m, less what the attacker walked.
		time := play.time + 0.5
		want := 4 - time + max(time / 2 - 0.5, 0)
		got := yaw_vec(-victim.yaw, v - a)
		testing.expectf(t, near3(got, {0, 0, want}, 0.01), "at %.2f s apart %v, recorded %.2f", time, got, want)
	}
	testing.expect_value(t, shoves, 1)
	testing.expectf(t, near(f32(steps) / 60, 1.5, 0.06), "took %.2f s", f32(steps) / 60)
	testing.expect_value(t, attacker.player.chain, idle) // "then"
	testing.expect(t, victim.player.done)
	testing.expectf(t, near(victim.position.y, 0.4), "height %f", victim.position.y)
}

// What the tools show before a scene: the attacker ends up near his spot, and nobody is
// moved but by his own steps. (He used to be kept on the spot, and slid along behind a
// victim who was walking.)
@(test)
scene_lead_is_walked :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	context.allocator = context.temp_allocator
	json, _ := strings.replace(SCENES, `"clip": "vic", "from": "@idle"`, `"clip": "vic", "from": "@walk"`, 1)
	json, _ = strings.replace(json, `"chains": {`, `"chains": { "walk": { "start": "s", "states": { "s": { "clip": "att", "loop": true, "next": [ { "to": "done", "on": "stop" } ] } } },`, 1)
	set, rig, ok := load(t, json)
	defer chain_set_destroy(set)
	if !testing.expect(t, ok) do return
	r: Scene_Run
	scene_record(&r, set, 0, &rig)
	testing.expect(t, r.first > SCENE_LEAD)
	for i in 1 ..= SCENE_LEAD do for role in Role {
		own := r.steps[i - 1][role]
		animator_update(&own, RUN_DT)
		got := r.steps[i][role]
		testing.expectf(t, near3(own.position, got.position, 1e-4) && near(own.yaw, got.yaw, 1e-4), "step %d: %v moved by %v", i, role, got.position - own.position)
	}
	both := r.steps[SCENE_LEAD]
	d, _ := scene_distance(set, 0, &both[.Attacker], &both[.Victim])
	testing.expectf(t, near(d, math.sqrt(f32(0.25 * 0.25 + 0.35 * 0.35)), 1e-3), "%f m from his spot", d)
}

// Someone who breaks off leaves the other in the scene, and is no longer moved by it.
@(test)
scene_can_be_broken_off :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	context.allocator = context.temp_allocator
	set, rig, ok := load(t, SCENES)
	defer chain_set_destroy(set)
	if !testing.expect(t, ok) do return
	idle := chain_find(set, "idle")
	both := [2]Animator{{rig = &rig, chains = set}, {rig = &rig, chains = set}}
	for &a in both do animator_play_chain(&a, idle)
	play: Scene_Play
	scene_start(&play, set, 0, &both[0], &both[1])
	for _ in 0 ..< 40 do scene_update(&play, 1.0 / 60)
	animator_play_chain(&both[0], idle)
	at := both[0].position
	testing.expect(t, scene_update(&play, 1.0 / 60)) // the victim is still in it
	testing.expect(t, !play.on[.Attacker] && play.on[.Victim])
	testing.expect(t, near3(both[0].position, at, 1e-3))
}

@(test)
rejects_bad_scenes :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	context.allocator = context.temp_allocator
	for bad in ([][3]string{
		{"unknown clip", `"clip": "vic"`, `"clip": "vik"`},
		{"not one recording", `"clip": "vic"`, `"clip": "still"`},
		{"outside the clip", `"start": 0.5`, `"start": 5`},
		{"unknown then", `"then": "@idle"`, `"then": "@idel"`},
		{"unknown from", `"clip": "vic", "from": "@idle"`, `"clip": "vic", "from": "@idel"`},
		{"event outside", `"shove": 1.0`, `"shove": 9`},
		{"a chain of that name", `"idle": { "start"`, `"push": { "start"`},
		{"contact on oneself", `"settle": 0.3`, `"settle": 0.3, "contacts": [ { "hold": "attacker.left_hand", "on": "attacker.Head", "from": 1, "to": 1.2 } ]`},
		{"contact with no limb", `"settle": 0.3`, `"settle": 0.3, "contacts": [ { "hold": "attacker.nose", "on": "victim.Head", "from": 1, "to": 1.2 } ]`},
	}) {
		json, _ := strings.replace(SCENES, bad[1], bad[2], 1)
		if !testing.expectf(t, json != SCENES, "%s: not in SCENES", bad[0]) do continue
		set, _, ok := load(t, json)
		testing.expectf(t, !ok, "%s: loaded", bad[0])
		if ok do chain_set_destroy(set)
	}
}
