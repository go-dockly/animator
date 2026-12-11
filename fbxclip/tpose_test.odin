package fbxclip

import "core:testing"

// Bones: 0 hips, 1-3 left arm / forearm / hand, 4-6 right.
@(private = "file")
NAMES := []string{"Hips", "LeftArm", "LeftForeArm", "LeftHand", "RightArm", "RightForeArm", "RightHand"}

// One frame. spread: 1 = T-pose (arms straight out), 0 = arms hanging down; bend bends the elbows.
@(private = "file")
pose :: proc(frames: ^[dynamic]Pose64, spread, bend: f64) {
	append(frames, Pose64{t = {0, 1, 0}, r = {0, 0, 0, 1}})
	for side in ([]f64{1, -1}) {
		shoulder := V{0.2 * side, 1.4, 0}
		dir := V{side * spread, -(1 - spread), 0}
		elbow := shoulder + dir * 0.28 + V{0, 0, bend}
		hand := elbow + dir * 0.25
		append(frames, Pose64{t = shoulder, r = {0, 0, 0, 1}})
		append(frames, Pose64{t = elbow, r = {0, 0, 0, 1}})
		append(frames, Pose64{t = hand, r = {0, 0, 0, 1}})
	}
}

@(test)
cuts_the_calibration_frame :: proc(t: ^testing.T) {
	frames := make([dynamic]Pose64, context.temp_allocator)
	defer free_all(context.temp_allocator)
	pose(&frames, 1, 0) // CMU / Rokoko: one T-pose frame ...
	for _ in 0 ..< 10 do pose(&frames, 0, 0.05) // ... then the motion
	testing.expect_value(t, tpose_lead(frames[:], len(frames) / 7, 7, NAMES), 1)
}

@(test)
keeps_clips_without_one :: proc(t: ^testing.T) {
	frames := make([dynamic]Pose64, context.temp_allocator)
	defer free_all(context.temp_allocator)
	for _ in 0 ..< 10 do pose(&frames, 0, 0.05) // arms down
	testing.expect_value(t, tpose_lead(frames[:], 10, 7, NAMES), 0)
	clear(&frames)
	for _ in 0 ..< 10 do pose(&frames, 1, 0.15) // arms out but bent: balancing, not calibration
	testing.expect_value(t, tpose_lead(frames[:], 10, 7, NAMES), 0)
	clear(&frames)
	for _ in 0 ..< 10 do pose(&frames, 0.7, 0) // straight but 45 degrees down
	testing.expect_value(t, tpose_lead(frames[:], 10, 7, NAMES), 0)
}

@(test)
keeps_a_clip_that_is_a_t_pose :: proc(t: ^testing.T) {
	frames := make([dynamic]Pose64, context.temp_allocator)
	defer free_all(context.temp_allocator)
	for _ in 0 ..< 10 do pose(&frames, 1, 0)
	testing.expect_value(t, tpose_lead(frames[:], 10, 7, NAMES), 0)
	pose(&frames, 0, 0) // leaves it on the very last frame only
	testing.expect_value(t, tpose_lead(frames[:], 11, 7, NAMES), 0)
}

@(test)
needs_the_arm_bones :: proc(t: ^testing.T) {
	frames := make([dynamic]Pose64, context.temp_allocator)
	defer free_all(context.temp_allocator)
	pose(&frames, 1, 0)
	for _ in 0 ..< 5 do pose(&frames, 0, 0)
	names := []string{"Hips", "LeftArm", "LeftForeArm", "LeftHand", "RightArm", "RightForeArm", "Hand_R"}
	testing.expect_value(t, tpose_lead(frames[:], 6, 7, names), 0)
}
