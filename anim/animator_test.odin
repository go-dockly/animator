package anim

import "core:math"
import "core:math/linalg"
import "core:testing"

@(test)
rig_converts_units_and_axes :: proc(t: ^testing.T) {
	// A Z-up model in centimetres: model +Z is world up, 100 units a metre.
	rig := Rig{to_world = quaternion128(linalg.quaternion_angle_axis_f32(-math.PI / 2, {1, 0, 0})), scale = 0.01}
	testing.expectf(t, near3(rig_to_world(&rig, {0, 0, 100}), {0, 1, 0}), "%v", rig_to_world(&rig, {0, 0, 100}))
}

@(test)
animator_moves_in_world_metres_along_its_facing :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	clips := []Clip{test_clip("walk", 1, {still_hips, forward_root})} // 1 m/s forward
	rig := test_rig(clips)
	a := Animator{rig = &rig, position = {2, 0, 3}, yaw = math.PI / 2} // facing +X
	animator_play_clip(&a, 0)
	moved: [3]f32
	for _ in 0 ..< 90 do moved += animator_update(&a, 1.0 / 60)
	testing.expectf(t, near3(moved, {1.5, 0, 0}, 1e-3), "moved %v", moved)
	testing.expectf(t, near3(a.position, {3.5, 0, 3}, 1e-3), "at %v", a.position)
	// The hips: a metre above the feet, wherever the character is.
	testing.expectf(t, near3(animator_hips(&a), {3.5, 1, 3}, 1e-3), "hips %v", animator_hips(&a))
	testing.expect(t, !animator_finished(&a)) // loops never finish
}

@(test)
animator_once_clip_finishes_and_stops :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	clips := []Clip{test_clip("step", 1, {still_hips, forward_root})}
	rig := test_rig(clips)
	a := Animator{rig = &rig}
	animator_play_clip(&a, 0, loop = false)
	for _ in 0 ..< 120 do animator_update(&a, 1.0 / 60)
	testing.expect(t, animator_finished(&a))
	testing.expectf(t, near3(a.position, {0, 0, 1}, 1e-3), "a one-metre step ended at %v", a.position)
}

@(test)
animator_runs_chains_by_flag_id :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	clips := []Clip{test_clip("a", 0.5), test_clip("loop", 1, {still_hips, forward_root})}
	json := `{ "chains": { "c": { "start": "s1", "states": {
		"s1": { "clip": "a", "next": [ { "to": "s2", "on": "end" } ] },
		"s2": { "clip": "loop", "loop": true, "next": [ { "to": "done", "on": "stop" } ] } } } } }`
	set, ok := load_json(t, json, clips)
	defer chain_set_destroy(set)
	if !testing.expect(t, ok) do return
	rig := test_rig(clips)
	a := Animator{rig = &rig, chains = set}
	animator_play_chain(&a, 0)
	stop := chain_flag_id(set, "stop")
	for _ in 0 ..< 60 do animator_update(&a, 1.0 / 60)
	testing.expect(t, !animator_finished(&a))
	animator_set_flag(&a, stop)
	animator_update(&a, 1.0 / 60)
	testing.expect(t, animator_finished(&a))
	// 0.5 s in "a" (no travel), then 0.5 s of the loop at 1 m/s.
	testing.expectf(t, near(a.position.z, 0.5, 0.02), "travelled %v", a.position)
}

// --- inspecting chains ------------------------------------------------------------

@(test)
run_record_plays_a_chain_through :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	clips := []Clip{test_clip("a", 1), test_clip("loop", 1, {still_hips, forward_root}), test_clip("b", 0.5, {high_hips, no_root})}
	json := `{ "chains": { "c": { "start": "s1", "states": {
		"s1": { "clip": "a", "next": [ { "to": "s2", "on": "end", "blend": 0.2 } ] },
		"s2": { "clip": "loop", "loop": true, "next": [ { "to": "s3", "on": "go", "at": "cycle_end", "align": "full" } ] },
		"s3": { "clip": "b", "next": [ { "to": "done", "on": "end" } ] } } } } }`
	set, ok := load_json(t, json, clips)
	defer chain_set_destroy(set)
	if !testing.expect(t, ok) do return
	rig := test_rig(clips)

	opts: Run_Options
	defer run_options_destroy(&opts)
	run_options_reset(&opts, set, 0)
	r: Run
	defer run_destroy(&r)
	run_record(&r, set, 0, &opts, &rig)

	// a (1 s), three cycles of the loop (the default), b (0.5 s).
	testing.expect(t, !r.cut)
	testing.expectf(t, near(run_duration(&r), 4.5, 2 * RUN_DT), "ran %.3f s", run_duration(&r))
	if !testing.expect_value(t, len(r.segments), 3) do return
	names := [3]string{"s1", "s2", "s3"}
	for seg, i in r.segments do testing.expect_value(t, set.chains[0].states[seg.state].name, names[i])
	testing.expectf(t, r.segments[1].blend >= 11 && r.segments[1].blend <= 13, "blend %d steps, want 12", r.segments[1].blend)
	testing.expectf(t, near3(r.segments[2].align, {0, -0.5, 0}), "aligned %v", r.segments[2].align)
	for seg in r.segments[1:] do testing.expectf(t, seg.pop < POP_OK, "seam into %d pops %.3f", seg.state, seg.pop)
	// Three metres of loop, less what the 0.2 s crossfade from the still "a" holds back
	// (root motion is blended with the pose: half the blend at 1 m/s, 0.1 m).
	testing.expectf(t, near(r.hips[len(r.hips) - 1].z, 2.9, 0.03), "ended %v", r.hips[len(r.hips) - 1])

	// One cycle instead of three: a second shorter.
	opts.cycles[1] = 1
	run_record(&r, set, 0, &opts, &rig)
	testing.expectf(t, near(run_duration(&r), 2.5, 2 * RUN_DT), "ran %.3f s", run_duration(&r))
	testing.expect_value(t, run_segment_at(&r, run_step_at(&r, 1.5)).state, 1)
}
