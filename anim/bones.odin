package anim

// Bone names from other skeletons, mapped onto the Mixamo names retargeting matches on.
//
// Clips from Mixamo and Meshy (Mixamo template) already use them. Other sources don't:
//
//   Unreal / Quaternius UAL   pelvis, spine_01.., neck_01, clavicle_l, upperarm_l, lowerarm_l,
//                             hand_l, thigh_l, calf_l, foot_l, ball_l
//   CMU (BVH)                 Hips, LowerBack, Spine, Spine1, Neck, Neck1, Head, LeftUpLeg ...
//   CMU (MotionBuilder BVH)   hip, abdomen, chest, neck, head, lCollar, lShldr, lForeArm,
//                             lHand, lThigh, lShin, lFoot
//   3ds Max Biped             Bip01 Pelvis, Bip01 Spine.., Bip01 L Clavicle, Bip01 L UpperArm,
//                             Bip01 L Forearm, Bip01 L Thigh, Bip01 L Calf, Bip01 L Toe0
//   Rokoko                    Hips, Spine..Spine4, LeftShoulder ... LeftToe
//   HumanIK (Maya, MoBu)      Character1_Hips, Character1_LeftUpLeg ... (the shared prefix is dropped)
//
// Limbs are matched by name: the side (left_, _l, .L, " L ", lCamel) and a body part
// word (upperarm, shldr, thigh, calf, ball ...). The spine isn't: skeletons have one to
// five spine bones under many names, so the bones between the hips and the head are
// spread over Spine, Spine1, Spine2 and Neck by position along that chain.
//
// A skeleton that already has every core Mixamo name is left alone.

import "core:strings"

// The bones retargeting needs for a whole body: hips, spine, head, arms, legs.
MIXAMO_CORE :: [?]string {
	"Hips", "Spine", "Spine1", "Spine2", "Neck", "Head",
	"LeftShoulder", "LeftArm", "LeftForeArm", "LeftHand",
	"RightShoulder", "RightArm", "RightForeArm", "RightHand",
	"LeftUpLeg", "LeftLeg", "LeftFoot", "LeftToeBase",
	"RightUpLeg", "RightLeg", "RightFoot", "RightToeBase",
}

// How many of MIXAMO_CORE are among `names`.
mixamo_core_count :: proc(names: []string) -> (n: int) {
	core := MIXAMO_CORE
	for c in core {
		for name in names do if name == c {
			n += 1
			break
		}
	}
	return
}

@(private = "file")
Side :: enum u8 {
	None,
	Left,
	Right,
}

// Limb part word (lower case, letters and digits only) -> Mixamo part.
@(private = "file")
limb_part :: proc(word: string) -> (part: string, ok: bool) {
	switch word {
	case "shoulder", "clavicle", "collar":                 return "Shoulder", true
	case "arm", "upperarm", "shldr":                       return "Arm", true
	case "forearm", "lowerarm":                            return "ForeArm", true
	case "hand", "wrist":                                  return "Hand", true
	case "upleg", "thigh", "upperleg":                     return "UpLeg", true
	case "leg", "calf", "shin", "lowerleg", "knee":        return "Leg", true
	case "foot", "ankle":                                  return "Foot", true
	case "toebase", "toe", "toe0", "toes", "ball":         return "ToeBase", true
	}
	return "", false
}

// Drop a namespace ("mixamorig:", "Armature|") and a Biped prefix ("Bip01 ", "Bip001_").
@(private = "file")
strip_namespace :: proc(name: string) -> string {
	n := name
	if k := strings.last_index_any(n, ":|"); k >= 0 do n = n[k + 1:]
	lower := strings.to_lower(n, context.temp_allocator)
	for p in ([?]string{"bip001", "bip01"}) {
		if strings.has_prefix(lower, p) && len(n) > len(p) && (n[len(p)] == ' ' || n[len(p)] == '_') {
			return n[len(p) + 1:]
		}
	}
	return n
}

// Letters and digits only, lower case: "Upper_Arm" -> "upperarm".
@(private = "file")
squash :: proc(s: string) -> string {
	b := strings.builder_make(context.temp_allocator)
	for r in s {
		switch r {
		case 'a' ..= 'z', '0' ..= '9': strings.write_rune(&b, r)
		case 'A' ..= 'Z':              strings.write_rune(&b, r + ('a' - 'A'))
		}
	}
	return strings.to_string(b)
}

@(private = "file")
is_sep :: proc(c: u8) -> bool {return c == '_' || c == '.' || c == ' ' || c == '-'}

// The side a name is on and the name without it.
@(private = "file")
split_side :: proc(name: string) -> (side: Side, rest: string) {
	lower := strings.to_lower(name, context.temp_allocator)
	for w, s in ([?]string{"left", "right"}) {
		side = .Left if s == 0 else .Right
		if strings.has_prefix(lower, w) do return side, name[len(w):]
		if strings.has_suffix(lower, w) do return side, name[:len(name) - len(w)]
	}
	n := len(name)
	if n >= 3 {
		// thigh_l, upperarm.R, "L Thigh", l_hand
		if is_sep(name[n - 2]) {
			switch name[n - 1] {
			case 'l', 'L': return .Left, name[:n - 2]
			case 'r', 'R': return .Right, name[:n - 2]
			}
		}
		if is_sep(name[1]) {
			switch name[0] {
			case 'l', 'L': return .Left, name[2:]
			case 'r', 'R': return .Right, name[2:]
			}
		}
		// lShldr, rThigh, LThumb (BVH): a side letter before a capital.
		if name[1] >= 'A' && name[1] <= 'Z' {
			switch name[0] {
			case 'l', 'L': return .Left, name[1:]
			case 'r', 'R': return .Right, name[1:]
			}
		}
	}
	return .None, name
}

// The Mixamo name for each bone, or the bone's own name (namespace dropped) where
// there is none. parents[i] is the index of bone i's parent, -1 for a root. Returns how
// many bones got a different name.
mixamo_names :: proc(names: []string, parents: []int, allocator := context.allocator) -> (out: []string, renamed: int) {
	n := len(names)
	own := make([]string, n, context.temp_allocator)
	for name, i in names do own[i] = strip_namespace(name)
	// A character prefix every bone shares, as HumanIK writes it: "Character1_Hips".
	if n > 1 {
		k := strings.last_index_byte(own[0], '_') + 1
		for name in own[1:] {
			for k > 0 && !(len(name) > k && name[:k] == own[0][:k]) {
				k = strings.last_index_byte(own[0][:k - 1], '_') + 1
			}
		}
		if k > 0 do for &name in own do name = name[k:]
	}
	out = make([]string, n, allocator)
	if mixamo_core_count(own) == len(MIXAMO_CORE) {
		for name, i in own do out[i] = strings.clone(name, allocator)
		return
	}

	// Proposals first, checked against each other; a bone's current name only blocks a
	// proposal if that bone keeps it (CMU's Spine becomes Spine1, freeing "Spine").
	proposal := make([]string, n, context.temp_allocator)
	used := make(map[string]bool, context.temp_allocator)
	propose :: proc(proposal: []string, used: ^map[string]bool, i: int, name: string) {
		if proposal[i] != "" || used[name] do return
		proposal[i] = name
		used[name] = true
	}

	// Limbs, hips and head by name.
	hips, head := -1, -1
	for name, i in own {
		if name == "Hips" && hips < 0 do hips = i
		if name == "Head" && head < 0 do head = i
	}
	for name, i in own {
		side, rest := split_side(name)
		word := squash(rest)
		if side == .None {
			switch word {
			case "hips", "hip", "pelvis":
				if hips < 0 do hips = i
			case "head":
				if head < 0 do head = i
			}
			continue
		}
		if part, ok := limb_part(word); ok {
			propose(proposal, &used, i, strings.concatenate({"Left" if side == .Left else "Right", part}, context.temp_allocator))
		}
	}
	if hips >= 0 do propose(proposal, &used, hips, "Hips")
	if head >= 0 do propose(proposal, &used, head, "Head")

	// Spine and neck: the bones between the hips and the head, bottom up.
	if hips >= 0 && head >= 0 {
		chain := make([dynamic]int, context.temp_allocator)
		found := false
		for a := parents[head]; a >= 0 && a < n; a = parents[a] {
			if a == hips {
				found = true
				break
			}
			inject_at(&chain, 0, a)
		}
		if found && len(chain) > 0 {
			// The neck is the first bone named like one, else the top of a chain of two
			// or more; a single bone between hips and head is spine.
			neck := -1
			for b, k in chain do if strings.has_prefix(squash(own[b]), "neck") {
				neck = k
				break
			}
			if neck < 0 && len(chain) >= 2 do neck = len(chain) - 1
			spine := chain[:]
			if neck >= 0 {
				propose(proposal, &used, chain[neck], "Neck")
				spine = chain[:neck]
			}
			switch len(spine) {
			case 0:
			case 1:
				propose(proposal, &used, spine[0], "Spine")
			case 2:
				propose(proposal, &used, spine[0], "Spine")
				propose(proposal, &used, spine[1], "Spine2")
			case:
				propose(proposal, &used, spine[0], "Spine")
				propose(proposal, &used, spine[len(spine) / 2], "Spine1")
				propose(proposal, &used, spine[len(spine) - 1], "Spine2")
			}
		}
	}

	kept := make(map[string]bool, context.temp_allocator)
	for p, i in proposal do if p == "" do kept[own[i]] = true
	for name, i in own {
		p := proposal[i]
		if p != "" && p != name && !kept[p] {
			out[i] = strings.clone(p, allocator)
			renamed += 1
		} else {
			out[i] = strings.clone(name, allocator)
		}
	}
	return
}

// The bone on the other side: LeftArm <-> RightArm, thigh_l <-> thigh_r,
// lShldr <-> rShldr, "Bip01 L Calf" <-> "Bip01 R Calf". ok is false for bones on the
// middle line (Hips, Spine, Head), which mirror onto themselves. Temp allocator.
mirror_bone_name :: proc(name: string) -> (other: string, ok: bool) {
	n := len(name)
	swap := proc(c: u8) -> u8 {
		switch c {
		case 'l': return 'r'
		case 'r': return 'l'
		case 'L': return 'R'
		case 'R': return 'L'
		}
		return c
	}
	if strings.has_prefix(name, "Left") do return strings.concatenate({"Right", name[4:]}, context.temp_allocator), true
	if strings.has_prefix(name, "Right") do return strings.concatenate({"Left", name[5:]}, context.temp_allocator), true
	if strings.has_prefix(name, "left") do return strings.concatenate({"right", name[4:]}, context.temp_allocator), true
	if strings.has_prefix(name, "right") do return strings.concatenate({"left", name[5:]}, context.temp_allocator), true
	if n >= 3 && is_sep(name[n - 2]) && swap(name[n - 1]) != name[n - 1] {
		b := transmute([]u8)strings.clone(name, context.temp_allocator)
		b[n - 1] = swap(b[n - 1])
		return string(b), true
	}
	// "Bip01 L Calf", "L_Hand"
	for i in 0 ..< n {
		if swap(name[i]) == name[i] do continue
		before_ok := i == 0 || is_sep(name[i - 1])
		after_ok := i + 1 < n && is_sep(name[i + 1])
		camel := i == 0 && i + 1 < n && name[i + 1] >= 'A' && name[i + 1] <= 'Z' && (name[i] == 'l' || name[i] == 'r')
		if (before_ok && after_ok) || camel {
			b := transmute([]u8)strings.clone(name, context.temp_allocator)
			b[i] = swap(b[i])
			return string(b), true
		}
	}
	return name, false
}
