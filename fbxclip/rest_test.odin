package fbxclip

import "core:testing"

// Hips, then the left and right leg: hip, knee and ankle.
@(private = "file")
LEGS := []string{"Hips", "LeftUpLeg", "LeftLeg", "LeftFoot", "RightUpLeg", "RightLeg", "RightFoot"}

@(private = "file")
legs :: proc(knee: f64) -> []Xform { // metres the right knee is out in front
	at := [7]V{{0, 1, 0}, {0.1, 0.95, 0}, {0.1, 0.5, 0.02}, {0.1, 0.1, 0}, {-0.1, 0.95, 0}, {-0.1, 0.5, knee}, {-0.1, 0.1, 0}}
	out := make([]Xform, 7, context.temp_allocator)
	for t, i in at do out[i] = {t = t, r = {0, 0, 0, 1}, s = 1}
	return out
}

// A rest pose is only used if he stands in it: MoCap Online's files rest in mid-stride.
@(test)
tells_standing_from_crouching :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	testing.expect(t, stands(legs(0.02), LEGS))
	testing.expect(t, stands(legs(0.1), LEGS)) // legs a little bent, as in many a T-pose
	testing.expect(t, !stands(legs(0.35), LEGS))
	testing.expect(t, stands(legs(0.35), []string{"a", "b", "c", "d", "e", "f", "g"})) // nothing to tell by
}
