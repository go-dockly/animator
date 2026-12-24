package fbxclip

import "core:math"
import "core:math/linalg"
import "core:testing"

import "../anim"

// A man of five bones who bobs once a second, drifts slowly, and faces +X.
@(private = "file")
take :: proc(fps: f32, seconds: int, speed: f32) -> (c: anim.Clip) {
	context.allocator = context.temp_allocator
	n := int(fps) * seconds + 1
	c = {name = "take", fps = fps, frame_count = n}
	names := [?]string{"Hips", "LeftUpLeg", "RightUpLeg", "LeftArm", "RightArm"}
	rest := [?][3]f32{{0, 1, 0}, {0, 0.95, -0.1}, {0, 0.95, 0.1}, {0, 1.4, -0.2}, {0, 1.4, 0.2}} // his left is -Z
	c.bones = make([]anim.Clip_Bone, len(names))
	for name, i in names do c.bones[i] = {name = name, parent = -1 if i == 0 else 0, rest = {t = rest[i], r = 1}}
	c.root_motion = make([][3]f32, n)
	c.frames = make([]anim.Pose, n * len(names))
	for f in 0 ..< n {
		t := f32(f) / fps
		c.root_motion[f] = {speed * t, 0, 0}
		for i in 0 ..< len(names) do c.frames[f * len(names) + i] = {t = rest[i] + {5, 0.1 * math.sin(t * math.TAU), 3}, r = linalg.quaternion_angle_axis_f32(0.3 * math.sin(t * math.TAU), {0, 0, 1})}
	}
	return
}

@(private = "file")
hips :: proc(c: anim.Clip, f: int) -> [3]f32 {return c.frames[f * len(c.bones)].t + c.root_motion[f]}

@(test)
cuts_a_loop :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	context.allocator = context.temp_allocator
	for fps in ([?]f32{30, 100}) {
		c, info, err := cut(take(fps, 9, 0.02), "bob", 2.1, 5.4, true)
		if !testing.expect_value(t, err, "") do continue
		testing.expect_value(t, c.fps, 30)
		testing.expect(t, c.loop == .Loops && info.gap < 0.02)
		long := anim.clip_duration(c)
		testing.expectf(t, abs(long - math.round(long)) < 0.02, "whole bobs: %v s", long)
		last := c.frame_count - 1
		testing.expectf(t, linalg.length(hips(c, last) - hips(c, 0)) < 0.002, "ends where it starts: %v, %v", hips(c, 0), hips(c, last))
		testing.expectf(t, abs(hips(c, 0).x) < 1e-4 && abs(hips(c, 0).z) < 1e-4, "over the origin: %v", hips(c, 0))
		yaw, ok := anim.clip_facing(c, 0)
		testing.expectf(t, ok && abs(yaw) < 0.01, "faces +Z: %v", yaw)
	}
	// Someone who goes somewhere keeps going, forward now.
	c, _, _ := cut(take(30, 9, 1.2), "walk", 2.1, 5.4, true)
	far := c.root_motion[c.frame_count - 1]
	testing.expectf(t, abs(far.z / anim.clip_duration(c) - 1.2) < 0.01 && abs(far.x) < 0.01, "travels %v", far)
}

@(test)
cuts_once :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	context.allocator = context.temp_allocator
	src := take(30, 9, 0)
	c, info, err := cut(src, "piece", 2, 5, false)
	testing.expect(t, err == "" && c.loop == .Once && c.frame_count == 91 && info.from == 2 && info.to == 5)
	testing.expect(t, abs(hips(c, 0).y - hips(src, 60).y) < 1e-5)
	_, _, err = cut(src, "piece", 2, 12, false)
	testing.expect(t, err != "")
}

@(test)
reads_the_table :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	cuts, err := cuts_parse("name\ttake\tfrom\tto\tplays\tnote\na\tlong\t1.5\t3\tloop\t-\n\n# no\nb\tlong\t4\t0\tonce\t-\n", context.temp_allocator)
	testing.expect_value(t, err, "")
	if testing.expect_value(t, len(cuts), 2) do testing.expect(t, cuts[0] == {"a", "long", 1.5, 3, true} && cuts[1] == {"b", "long", 4, 0, false})
	for bad in ([?]string{"h\na\tlong\t1", "h\na\tlong\tx\t3\tloop", "h\na\tlong\t1\t3\tsometimes"}) {
		_, err = cuts_parse(bad, context.temp_allocator)
		testing.expectf(t, err != "", "%q", bad)
	}
}
