package anim

// Limp bodies (limp.odin) and moving them (haul.odin), on a man made of nothing but the joints
// that takes, standing in a T. No files but the chains, no window.

import "core:fmt"
import "core:math"
import "core:math/linalg"
import "core:os"
import "core:strings"
import "core:testing"

// A joint for each bone, parents first.
@(private = "file")
MAN := [?]struct {
	name:   string,
	parent: int,
	at:     [3]f32,
}{
	{"Hips", -1, {0, 1, 0}}, {"Spine2", 0, {0, 1.35, 0}}, {"Neck", 1, {0, 1.5, 0}}, {"Head", 2, {0, 1.6, 0}},
	{"LeftArm", 1, {0.19, 1.44, 0}}, {"LeftForeArm", 4, {0.46, 1.44, 0}}, {"LeftHand", 5, {0.74, 1.44, 0}},
	{"RightArm", 1, {-0.19, 1.44, 0}}, {"RightForeArm", 7, {-0.46, 1.44, 0}}, {"RightHand", 8, {-0.74, 1.44, 0}},
	{"LeftUpLeg", 0, {0.09, 0.93, 0}}, {"LeftLeg", 10, {0.09, 0.53, 0}}, {"LeftFoot", 11, {0.09, 0.1, 0}}, {"LeftToeBase", 12, {0.09, 0.03, 0.13}},
	{"RightUpLeg", 0, {-0.09, 0.93, 0}}, {"RightLeg", 14, {-0.09, 0.53, 0}}, {"RightFoot", 15, {-0.09, 0.1, 0}}, {"RightToeBase", 16, {-0.09, 0.03, 0.13}},
}

// He stands like that for a second, turned by `turn` about his hips and moved by `by`.
@(private = "file")
man_clip :: proc(name: string, turn: quaternion128 = 1, by: [3]f32 = {}, loop := Clip_Loop.Once) -> Clip {
	c := test_clip(name, 1)
	nb := len(MAN)
	c.loop = loop
	c.bones = make([]Clip_Bone, nb, context.temp_allocator)
	c.frames = make([]Pose, c.frame_count * nb, context.temp_allocator)
	for b, i in MAN {
		c.bones[i] = {name = b.name, parent = b.parent, rest = {t = b.at, r = 1}}
		for f in 0 ..< c.frame_count do c.frames[f * nb + i] = {t = MAN[0].at + linalg.mul(turn, b.at - MAN[0].at) + by, r = turn}
	}
	return c
}

@(private = "file")
man_rig :: proc(clips: []Clip) -> Rig {
	rig := test_rig(clips)
	nb := len(MAN)
	rig.skel.bones = make([]Bone, nb, context.temp_allocator)
	rig.skel.rest = make([]Transform, nb, context.temp_allocator)
	for b, i in MAN do rig.skel.bones[i], rig.skel.rest[i] = {b.name, b.parent}, {translation = b.at, rotation = 1, scale = 1}
	for c, k in clips {
		rt := &rig.rts[k]
		rt._all = make([]Transform, len(c.frames), context.temp_allocator)
		for p, i in c.frames do rt._all[i] = {translation = p.t, rotation = p.r, scale = 1}
		for f in 0 ..< c.frame_count do rt.poses[f] = rt._all[f * nb:(f + 1) * nb]
	}
	return rig
}

@(private = "file")
turned :: proc(degrees: f32, axis: [3]f32) -> quaternion128 {return quaternion128(linalg.quaternion_angle_axis_f32(math.to_radians(degrees), axis))}

@(private = "file")
whole :: proc(t: ^testing.T, a: ^Animator, what: string) {
	b := limp_body(a.rig)
	for link in LIMP_LINKS do if link.lo == 1 {
		got, want := linalg.length(a.limp.p[link.a] - a.limp.p[link.b]), linalg.length(b.rest[link.a] - b.rest[link.b])
		testing.expectf(t, near(got, want, 0.012), "%s: %v to %v is %.3f m, not %.3f", what, link.a, link.b, got, want)
	}
}

// However he starts he falls, stays whole, bends his knees the right way only, comes to rest on
// the ground and costs nothing from then on. And again exactly the same.
@(test)
falls_and_lies_still :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	context.allocator = context.temp_allocator
	clips := []Clip{man_clip("stands"), man_clip("leans", turned(25, {1, 0, 0})), man_clip("on his head", turned(170, {1, 0, 0})), man_clip("on his side", turned(60, {0, 0, 1}), {0, 0.5, 0})}
	rig := man_rig(clips)
	for c, k in clips {
		ends: [2][Limp_Point][3]f32
		for &end in ends {
			a := Animator{rig = &rig, position = {3, 0.5, -2}, yaw = 0.7}
			animator_play_clip(&a, k, false)
			hips := animator_hips(&a)
			testing.expect(t, limp_start(&a))
			testing.expect(t, near3(animator_hips(&a), hips, 1e-4)) // going limp moves nothing
			for step in 0 ..< 480 {
				limp_update(&a, 1.0 / 60)
				whole(t, &a, c.name)
				for p, i in a.limp.p do testing.expectf(t, LIMP_RADIUS[i] == 0 || p.y > 0.5 - 0.06, "%s: %v is %.3f m under the ground at step %d", c.name, i, 0.5 - p.y, step)
				if limp_asleep(&a) do break
			}
			testing.expectf(t, limp_asleep(&a), "%s: still moving", c.name)
			testing.expectf(t, animator_hips(&a).y < 0.5 + 0.45, "%s: his hips are %.2f m up", c.name, animator_hips(&a).y - 0.5)
			for side in ([2][3]Limp_Point{{.Left_Knee, .Left_Kneecap, .Left_Ankle}, {.Right_Knee, .Right_Kneecap, .Right_Ankle}}) {
				knee, cap, ankle := a.limp.p[side[0]], a.limp.p[side[1]], a.limp.p[side[2]]
				forward := linalg.dot(linalg.normalize(cap - knee), linalg.normalize(ankle - knee))
				testing.expectf(t, forward < 0.12, "%s: the shin points %.2f forward", c.name, forward)
			}
			end = a.limp.p
			animator_update(&a, 0.5) // the animation has no say any more
			limp_update(&a, 0.5)
			testing.expect(t, a.limp.p == end)
		}
		testing.expectf(t, ends[0] == ends[1], "%s: falls differently the second time", c.name)
	}
}

// The model's bones follow the joints, turned with them.
@(test)
limp_bones_follow :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	context.allocator = context.temp_allocator
	clips := []Clip{man_clip("stands")}
	rig := man_rig(clips)
	a := Animator{rig = &rig, position = {1, 0, 1}, yaw = -1}
	animator_play_clip(&a, 0, false)
	limp_start(&a)
	for i in 0 ..= 90 {
		pose := animator_pose(&a)
		for b, k in MAN {
			if b.parent < 0 do continue
			way := linalg.normalize(b.at - MAN[b.parent].at)
			// Only bones whose turn is given by this very child.
			if b.name != "LeftForeArm" && b.name != "RightFoot" && b.name != "LeftToeBase" do continue
			got := linalg.normalize(pose[k].translation - pose[b.parent].translation)
			testing.expectf(t, near3(linalg.mul(pose[b.parent].rotation, way), got, 2e-3), "step %d: %s points %v, its child is at %v", i, MAN[b.parent].name, linalg.mul(pose[b.parent].rotation, way), got)
		}
		limp_update(&a, 1.0 / 60)
	}
}

// Falling, his lower half flung round: the waist lets it go only so far against the chest, and
// that neither shoves him aside nor makes him spin faster.
@(test)
waist_twists_only_so_far :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	context.allocator = context.temp_allocator
	clips := []Clip{man_clip("stands")}
	rig := man_rig(clips)
	a := Animator{rig = &rig, position = {0, 100, 0}}
	animator_play_clip(&a, 0, false)
	limp_start(&a)
	a.limp.floor = -1000
	middle :: proc(p: [Limp_Point][3]f32) -> (m: [3]f32) {
		heavy: f32
		for v, i in p {
			m += v / LIMP_LIGHT[i]
			heavy += 1 / LIMP_LIGHT[i]
		}
		return m / heavy
	}
	for point in ([?]Limp_Point{.Left_Hip, .Right_Hip, .Belly, .Left_Knee, .Right_Knee, .Left_Kneecap, .Right_Kneecap, .Left_Ankle, .Right_Ankle, .Left_Toe, .Right_Toe}) {
		a.limp.v[point] = linalg.cross([3]f32{0, 14, 0}, a.limp.p[point] - a.limp.p[.Hips])
	}
	drift := middle(a.limp.v)
	for &v in a.limp.v do v -= drift
	from := middle(a.limp.p)
	most: f32
	for i in 1 ..= 60 {
		limp_update(&a, 1.0 / 60)
		p := a.limp.p
		back := linalg.normalize0(p[.Chest] - p[.Hips])
		low, high := p[.Left_Hip] - p[.Right_Hip], p[.Left_Shoulder] - p[.Right_Shoulder]
		low, high = linalg.normalize0(low - back * linalg.dot(low, back)), linalg.normalize0(high - back * linalg.dot(high, back))
		most = max(most, math.acos(clamp(linalg.dot(low, high), -1, 1)))
		off := middle(p) - from
		testing.expectf(t, math.sqrt(off.x * off.x + off.z * off.z) < 0.01, "shoved to %v after %d steps", off, i)
	}
	testing.expectf(t, most > 0.4 && most < LIMP_TWIST + 0.2, "twisted by %.2f", most)
	whole(t, &a, "after twisting")
}

@(test)
hangs_by_his_wrists :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	context.allocator = context.temp_allocator
	clips := []Clip{man_clip("stands")}
	rig := man_rig(clips)
	a := Animator{rig = &rig}
	animator_play_clip(&a, 0, false)
	limp_start(&a)
	from := a.limp.p
	for i in 0 ..< 400 {
		up := min(f32(i) / 90, 1)
		l := from[.Left_Wrist] + ([3]f32{0.1, 2.6, 0} - from[.Left_Wrist]) * up
		r := from[.Right_Wrist] + ([3]f32{-0.1, 2.6, 0} - from[.Right_Wrist]) * up
		limp_update(&a, 1.0 / 60, {{.Left_Wrist, l}, {.Right_Wrist, r}})
		testing.expect(t, near3(a.limp.p[.Left_Wrist], l, 1e-5) && near3(a.limp.p[.Right_Wrist], r, 1e-5))
	}
	p := a.limp.p
	testing.expect(t, !limp_asleep(&a))
	testing.expectf(t, p[.Neck].y < 2.3 && p[.Hips].y < p[.Neck].y - 0.35 && p[.Left_Ankle].y < p[.Hips].y - 0.6, "he hangs with his neck at %.2f, hips at %.2f, a foot at %.2f", p[.Neck].y, p[.Hips].y, p[.Left_Ankle].y)
	whole(t, &a, "hanging")
}

@(private = "file")
CHAINS :: `{ "hauls": { "drag": { "chain": "drag", "by": "wrists", "touch": 0.3, "let_go": 0.2, "from": "@stand" } },
	"chains": {
		"stand": { "start": "s", "states": { "s": { "clip": "stands", "loop": true, "next": [ { "to": "done", "on": "stop" } ] } } },
		"dead": { "start": "s", "states": { "s": { "clip": "lies", "loop": false, "next": [ { "to": "done", "on": "end" } ] } } },
		"drag": { "start": "take", "interrupts": [ { "to": "@dead", "on": "shot" } ], "states": {
			"take": { "clip": "reaches", "loop": false, "interruptible": true, "next": [ { "to": "walk", "on": "end" } ] },
			"walk": { "clip": "backs off", "loop": true, "interruptible": true, "next": [ { "to": "let_go", "on": "drop" } ] },
			"let_go": { "clip": "reaches", "loop": false, "next": [ { "to": "@stand", "on": "end" } ] } } } } }`

@(private = "file")
haul_set :: proc(t: ^testing.T, json: string) -> (set: ^Chain_Set, rig: Rig, ok: bool) {
	// Someone whose hands are before him: his arms point forward.
	reaches := man_clip("reaches")
	for f in 0 ..< reaches.frame_count {
		row := reaches.frames[f * len(MAN):][:len(MAN)]
		row[5].t, row[6].t, row[8].t, row[9].t = {0.19, 1.2, 0.12}, {0.15, 0.95, 0.25}, {-0.19, 1.2, 0.12}, {-0.15, 0.95, 0.25}
	}
	backs := reaches
	backs.name, backs.loop = "backs off", .Loops
	backs.root_motion = make([][3]f32, backs.frame_count, context.temp_allocator)
	for &m, f in backs.root_motion do m = {0, 0, -f32(f) / f32(backs.frame_count - 1)}
	clips := make([dynamic]Clip, context.temp_allocator)
	append(&clips, man_clip("stands", loop = .Loops), man_clip("lies", turned(-90, {1, 0, 0}), {0, -0.88, 0}), reaches, backs)
	dir, _ := os.temp_directory(context.temp_allocator)
	path := fmt.tprintf("%s/animator_haul_%p.json", dir, t)
	if os.write_entire_file(path, json) != nil do return
	defer os.remove(path)
	set, ok = chain_load(path, &clips)
	if ok do rig = man_rig(clips[:])
	return
}

// Taken by the wrists, pulled along, let go: or dropped because the one who pulls is shot.
@(test)
dragged_and_dropped :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	context.allocator = context.temp_allocator
	set, rig, ok := haul_set(t, CHAINS)
	defer chain_set_destroy(set)
	if !testing.expect(t, ok) do return
	for shot in ([2]bool{false, true}) {
		man, dead := Animator{rig = &rig, chains = set}, Animator{rig = &rig, chains = set, position = {2, 0, 1}, yaw = 0.5}
		animator_play_chain(&man, chain_find(set, "stand"))
		animator_play_chain(&dead, chain_find(set, "dead"))
		lay := animator_hips(&dead)
		at, yaw := haul_spot(set, 0, &man, &dead)
		head := animator_bone(&dead, model_bone(rig.skel, "Head"))
		testing.expectf(t, linalg.length(at - [3]f32{lay.x, 0, lay.z}) > linalg.length([3]f32{head.x - lay.x, 0, head.z - lay.z}) + 0.3, "his spot %v is not behind the head", at)
		man.position, man.yaw = at + {0.1, 0, 0.1}, yaw + 0.2
		h: Haul
		testing.expect(t, haul_start(&h, set, 0, &man, &dead))
		held, steps := 0, 0
		for haul_update(&h, 1.0 / 60) {
			steps += 1
			if steps > 2000 do break
			if h.held && h.since > HAUL_TAKE + 0.05 {
				held += 1
				for hand in ([2]string{"LeftHand", "RightHand"}) {
					p := animator_bone(&man, model_bone(rig.skel, hand))
					off := min(linalg.length(p - dead.limp.p[.Left_Wrist]), linalg.length(p - dead.limp.p[.Right_Wrist]))
					testing.expectf(t, off < 0.12, "a wrist is %.2f m from his hand", off)
				}
			}
			if steps == 240 do chain_fire(&man.player, "shot" if shot else "drop")
		}
		testing.expectf(t, steps < 2000 && held > 100, "held for %d steps of %d", held, steps)
		testing.expect(t, limp_asleep(&dead))
		moved := animator_hips(&dead) - lay
		testing.expectf(t, linalg.length([3]f32{moved.x, 0, moved.z}) > 1.2 && animator_hips(&dead).y < 0.3, "he went %v", moved)
		for hold in man.holds do testing.expect(t, hold.weight == 0)
	}
}

@(test)
rejects_bad_hauls :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	context.allocator = context.temp_allocator
	for bad in ([][2]string{
		{`"by": "wrists"`, `"by": "ankles"`},
		{`"by": "wrists"`, `"by": "shoulder"`}, // the chain has no "heave"
		{`"chain": "drag"`, `"chain": "drug"`},
		{`"chain": "drag"`, `"chain": "stand"`}, // which never lets go
		{`"from": "@stand"`, `"from": "@sit"`},
		{`"by": "wrists"`, `"by": "ankles"`},
	}) {
		json, _ := strings.replace(CHAINS, bad[0], bad[1], 1)
		_, _, ok := haul_set(t, json)
		testing.expectf(t, !ok, "loaded: %s", bad[1])
	}
}
