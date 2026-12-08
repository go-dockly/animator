package anim

import "core:testing"

@(test)
extract_vertical_moves_the_rise_into_root_motion :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	// Hips climb 0.5 m over the clip with a bump in the middle (a hand-over-hand pull).
	climb :: proc(f, n: int) -> [3]f32 {
		k := f32(f) / f32(n - 1)
		bump: f32 = 0.1 if f == n / 2 else 0
		return {0, 1 + 0.5 * k + bump, 0}
	}
	c := test_clip("climb", 1, {climb, no_root})
	n := c.frame_count
	clip_extract_vertical(&c)
	testing.expectf(t, near(c.root_motion[n - 1].y, 0.5), "root rose %f", c.root_motion[n - 1].y)
	testing.expectf(t, near(c.frames[0].t.y, c.frames[n - 1].t.y), "pose ends at %f, starts at %f", c.frames[n - 1].t.y, c.frames[0].t.y)
	// Pose + root motion is the original motion, bump included.
	for f in 0 ..< n {
		testing.expect(t, near(c.frames[f].t.y + c.root_motion[f].y, climb(f, n).y))
	}
}

@(test)
frame_and_root_motion_wrap_for_loops :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	rt := test_rt(test_clip("loop", 1, {still_hips, forward_root})) // 31 frames, 1 m per cycle
	testing.expect(t, near(frame_at(rt, 0.5, true), 15))
	testing.expect(t, near(frame_at(rt, 1.5, true), 15))
	testing.expect(t, frame_at(rt, 5, false) < 30) // holds the last frame
	testing.expect(t, near3(root_motion_at(rt, 2.25, true), {0, 0, 2.25}))
	testing.expect(t, near3(root_motion_at(rt, 2.25, false), {0, 0, 1})) // once: stops at the end
	testing.expect(t, near3(hips_at(rt, 0.5, true), {0, 1, 0}))
}
