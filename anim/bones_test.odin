#+feature dynamic-literals
package anim

import "core:strings"
import "core:testing"

// A bone list: name and parent name ("" for a root).
@(private = "file")
Bone_Def :: struct {
	name, parent: string,
}

@(private = "file")
expect_names :: proc(t: ^testing.T, defs: []Bone_Def, want: map[string]string, loc := #caller_location) {
	names := make([]string, len(defs), context.temp_allocator)
	parents := make([]int, len(defs), context.temp_allocator)
	for d, i in defs {
		names[i] = d.name
		parents[i] = -1
		for e, j in defs do if e.name == d.parent do parents[i] = j
	}
	out, _ := mixamo_names(names, parents, context.temp_allocator)
	for d, i in defs {
		if w, ok := want[d.name]; ok {
			testing.expectf(t, out[i] == w, "%s became %q, want %q", d.name, out[i], w, loc = loc)
		}
	}
}

@(test)
mixamo_skeletons_keep_their_names :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	core := MIXAMO_CORE
	names := make([]string, len(core), context.temp_allocator)
	parents := make([]int, len(core), context.temp_allocator)
	for c, i in core {
		names[i] = c if i % 2 == 0 else strings.concatenate({"mixamorig:", c}, context.temp_allocator)
		parents[i] = -1
	}
	out, renamed := mixamo_names(names, parents, context.temp_allocator)
	testing.expect_value(t, renamed, 0)
	for c, i in core do testing.expect_value(t, out[i], c)
}

@(test)
unreal_names_map_to_mixamo :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	defs := []Bone_Def {
		{"root", ""}, {"pelvis", "root"},
		{"spine_01", "pelvis"}, {"spine_02", "spine_01"}, {"spine_03", "spine_02"}, {"spine_04", "spine_03"}, {"spine_05", "spine_04"},
		{"neck_01", "spine_05"}, {"neck_02", "neck_01"}, {"head", "neck_02"},
		{"clavicle_l", "spine_05"}, {"upperarm_l", "clavicle_l"}, {"lowerarm_l", "upperarm_l"}, {"hand_l", "lowerarm_l"},
		{"thigh_r", "pelvis"}, {"calf_r", "thigh_r"}, {"foot_r", "calf_r"}, {"ball_r", "foot_r"},
	}
	want := map[string]string {
		"root" = "root", "pelvis" = "Hips",
		"spine_01" = "Spine", "spine_02" = "spine_02", "spine_03" = "Spine1", "spine_05" = "Spine2",
		"neck_01" = "Neck", "head" = "Head",
		"clavicle_l" = "LeftShoulder", "upperarm_l" = "LeftArm", "lowerarm_l" = "LeftForeArm", "hand_l" = "LeftHand",
		"thigh_r" = "RightUpLeg", "calf_r" = "RightLeg", "foot_r" = "RightFoot", "ball_r" = "RightToeBase",
	}
	defer delete(want)
	expect_names(t, defs, want)
}

@(test)
cmu_spine_shifts_up :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	// CMU's BVH skeleton: Mixamo-like names, but one more spine bone and the names one off.
	defs := []Bone_Def {
		{"Hips", ""}, {"LHipJoint", "Hips"}, {"LeftUpLeg", "LHipJoint"}, {"LeftLeg", "LeftUpLeg"},
		{"LowerBack", "Hips"}, {"Spine", "LowerBack"}, {"Spine1", "Spine"},
		{"Neck", "Spine1"}, {"Neck1", "Neck"}, {"Head", "Neck1"},
		{"LeftShoulder", "Spine1"}, {"LeftArm", "LeftShoulder"},
	}
	want := map[string]string {
		"Hips" = "Hips", "LHipJoint" = "LHipJoint", "LeftUpLeg" = "LeftUpLeg", "LeftLeg" = "LeftLeg",
		"LowerBack" = "Spine", "Spine" = "Spine1", "Spine1" = "Spine2",
		"Neck" = "Neck", "Neck1" = "Neck1", "Head" = "Head",
		"LeftShoulder" = "LeftShoulder", "LeftArm" = "LeftArm",
	}
	defer delete(want)
	expect_names(t, defs, want)
}

@(test)
bvh_and_biped_names_map_to_mixamo :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	mb := []Bone_Def {
		{"hip", ""}, {"abdomen", "hip"}, {"chest", "abdomen"}, {"neck", "chest"}, {"head", "neck"},
		{"lCollar", "chest"}, {"lShldr", "lCollar"}, {"lForeArm", "lShldr"}, {"lHand", "lForeArm"},
		{"rThigh", "hip"}, {"rShin", "rThigh"}, {"rFoot", "rShin"},
	}
	want_mb := map[string]string {
		"hip" = "Hips", "abdomen" = "Spine", "chest" = "Spine2", "neck" = "Neck", "head" = "Head",
		"lCollar" = "LeftShoulder", "lShldr" = "LeftArm", "lForeArm" = "LeftForeArm", "lHand" = "LeftHand",
		"rThigh" = "RightUpLeg", "rShin" = "RightLeg", "rFoot" = "RightFoot",
	}
	defer delete(want_mb)
	expect_names(t, mb, want_mb)

	biped := []Bone_Def {
		{"Bip01", ""}, {"Bip01 Pelvis", "Bip01"}, {"Bip01 Spine", "Bip01 Pelvis"}, {"Bip01 Spine1", "Bip01 Spine"},
		{"Bip01 Neck", "Bip01 Spine1"}, {"Bip01 Head", "Bip01 Neck"},
		{"Bip01 L Clavicle", "Bip01 Neck"}, {"Bip01 L UpperArm", "Bip01 L Clavicle"},
		{"Bip01 R Thigh", "Bip01 Pelvis"}, {"Bip01 R Calf", "Bip01 R Thigh"}, {"Bip01 R Toe0", "Bip01 R Calf"},
	}
	want_biped := map[string]string {
		"Bip01" = "Bip01", "Bip01 Pelvis" = "Hips", "Bip01 Spine" = "Spine", "Bip01 Spine1" = "Spine2",
		"Bip01 Neck" = "Neck", "Bip01 Head" = "Head",
		"Bip01 L Clavicle" = "LeftShoulder", "Bip01 L UpperArm" = "LeftArm",
		"Bip01 R Thigh" = "RightUpLeg", "Bip01 R Calf" = "RightLeg", "Bip01 R Toe0" = "RightToeBase",
	}
	defer delete(want_biped)
	expect_names(t, biped, want_biped)
}

@(test)
names_that_are_not_limbs_stay :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	defs := []Bone_Def {
		{"pelvis", ""}, {"spine_01", "pelvis"}, {"head", "spine_01"},
		{"LeftHandIndex1", "spine_01"}, {"LowerBack_twist", "pelvis"}, {"Lid", "head"}, {"weapon_r", "spine_01"},
	}
	want := map[string]string {
		"LeftHandIndex1" = "LeftHandIndex1", "LowerBack_twist" = "LowerBack_twist", "Lid" = "Lid", "weapon_r" = "weapon_r",
		"spine_01" = "Spine", // the only bone between hips and head
	}
	defer delete(want)
	expect_names(t, defs, want)
}

@(test)
a_shared_character_prefix_is_dropped :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	defs := []Bone_Def {
		{"Character1_Reference", ""}, {"Character1_Hips", "Character1_Reference"},
		{"Character1_Spine", "Character1_Hips"}, {"Character1_Spine1", "Character1_Spine"}, {"Character1_Spine2", "Character1_Spine1"},
		{"Character1_Neck", "Character1_Spine2"}, {"Character1_Head", "Character1_Neck"},
		{"Character1_LeftUpLeg", "Character1_Hips"}, {"Character1_LeftToeBase", "Character1_LeftUpLeg"},
	}
	want := map[string]string {
		"Character1_Reference" = "Reference", "Character1_Hips" = "Hips", "Character1_Spine" = "Spine",
		"Character1_Spine1" = "Spine1", "Character1_Spine2" = "Spine2", "Character1_Neck" = "Neck", "Character1_Head" = "Head",
		"Character1_LeftUpLeg" = "LeftUpLeg", "Character1_LeftToeBase" = "LeftToeBase",
	}
	defer delete(want)
	expect_names(t, defs, want)

	// No prefix shared by all: names stay ("spine_01" and "spine_02" share "spine_", "pelvis" doesn't).
	ue := []Bone_Def{{"pelvis", ""}, {"spine_01", "pelvis"}, {"spine_02", "spine_01"}, {"head", "spine_02"}}
	want_ue := map[string]string{"spine_01" = "Spine", "spine_02" = "Neck"} // no bone named neck: the top of the chain is
	defer delete(want_ue)
	expect_names(t, ue, want_ue)
}
