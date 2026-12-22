package anim

import "core:math"
import "core:math/linalg"
import "core:testing"

// A rest pose whose legs lean a little doesn't tilt the clip; one lying down is left alone.
@(test)
leaning_rest_legs_do_not_tilt_the_clip :: proc(t: ^testing.T) {
	leaning :: proc(degrees: f32) -> Body_Frame {
		a := math.to_radians(degrees)
		f := Body_Frame{up = {0, math.cos(a), math.sin(a)}, left = {1, 0, 0}, ok = true}
		f.fwd = linalg.cross(f.left, f.up)
		return f
	}
	f := upright(leaning(0.78))
	testing.expectf(t, near3(f.up, {0, 1, 0}, 1e-6) && near3(f.left, {1, 0, 0}, 1e-6) && near3(f.fwd, {0, 0, 1}, 1e-6), "%v", f)
	lying := leaning(80)
	testing.expect_value(t, upright(lying).up, lying.up)
	testing.expect(t, !upright(Body_Frame{}).ok)
}
