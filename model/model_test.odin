package model

import "core:math/linalg"
import "core:testing"

import "../anim"

@(test)
the_player_loads :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	m, err := load("assets/glb/player.glb")
	if !testing.expect_value(t, err, "") do return
	defer destroy(&m)
	bones := m.skeleton.bones
	testing.expect_value(t, len(bones), 65)
	testing.expect_value(t, len(m.parts), 2)
	hips := anim.model_bone(m.skeleton, "Hips")
	knee, foot := anim.model_bone(m.skeleton, "LeftLeg"), anim.model_bone(m.skeleton, "LeftFoot")
	testing.expect(t, hips >= 0 && bones[hips].parent == -1)
	testing.expect(t, foot >= 0 && bones[foot].parent == knee)

	// In its rest pose the mesh stays as it was bound.
	out := make([]Mat4, len(bones), context.temp_allocator)
	skin_matrices(&m, m.skeleton.rest, out)
	for p in m.parts do for v in p.vertices {
		at: [3]f32
		sum: f32
		for w, k in v.weights {
			at += w * (out[v.joints[k]] * [4]f32{v.pos.x, v.pos.y, v.pos.z, 1}).xyz
			sum += w
		}
		if !testing.expectf(t, abs(sum - 1) < 1e-4 && linalg.length(at - v.pos) < 1e-2, "%v went to %v, weights %f", v.pos, at, sum) do return
	}
}

@(test)
what_is_no_character_says_so :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	for path in ([]string{"assets/glb/none.glb", "assets/chains.json"}) {
		_, err := load(path)
		testing.expectf(t, err != "", "%s loaded", path)
	}
}
