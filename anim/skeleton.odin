package anim

// A character's skeleton and its poses. Plain data: where it was loaded from (model/)
// and what draws it (skin/, or a game's own renderer) is no concern of this package.

import "core:math/linalg"
import "core:strings"

// Where a bone is, in the model's own space and units.
Transform :: struct {
	translation: [3]f32,
	rotation:    quaternion128,
	scale:       [3]f32,
}

Bone :: struct {
	name:   string,
	parent: int, // -1: none
}

// rest: the pose the mesh was bound in, one Transform per bone.
Skeleton :: struct {
	bones: []Bone,
	rest:  []Transform,
}

transform_matrix :: proc(t: Transform) -> matrix[4, 4]f32 {
	return linalg.matrix4_from_trs(t.translation, t.rotation, t.scale)
}

// A bone by name, ignoring "mixamorig:"-style prefixes; -1 if missing.
model_bone :: proc(skel: Skeleton, name: string) -> int {
	for i in 0 ..< len(skel.bones) do if bone_name(skel, i) == name do return i
	return -1
}

@(private)
bone_name :: proc(skel: Skeleton, i: int) -> string {
	name := skel.bones[i].name
	if k := strings.last_index_byte(name, ':'); k >= 0 do name = name[k + 1:]
	return name
}
