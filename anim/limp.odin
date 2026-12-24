package anim

// A limp body: someone dead or out cold, who no longer plays anything but hangs, trails and
// falls. He goes limp in whatever pose he is in, so no clip has to fit how he died.
//
//   anim.limp_start(&guard)
//   // every frame, instead of animator_update:
//   anim.limp_update(&guard, dt)        // falls, comes to rest, then costs nothing
//
// Nineteen joints with the model's own bone lengths, moved by gravity and kept together by
// distances (position based dynamics, in small fixed steps, so a run replays exactly). Four more
// points, his belly, breastbone and kneecaps, tell his front from his back. Joints have rough
// limits, and those are distances as well: the knee's lies between kneecap and ankle. (Turning a
// joint back by its angle needs something to push against, or he starts to spin.) Only the waist
// has an angle, how far it twists, and there the two halves of him push against each other. The pose he
// went limp in gives every bone its twist; the joints only turn it.
//
// Pins hold joints to places: that is how he is dragged and carried (haul.odin). Ground is
// Animator.ground, or flat at his feet. He runs into nothing else but the capsules he is given.

import "core:math"
import "core:math/linalg"

Limp_Point :: enum u8 {
	Hips,
	Left_Hip,
	Right_Hip,
	Chest,
	Neck,
	Left_Shoulder,
	Right_Shoulder,
	Head,
	Crown,
	Left_Elbow,
	Left_Wrist,
	Right_Elbow,
	Right_Wrist,
	Left_Knee,
	Left_Ankle,
	Left_Toe,
	Right_Knee,
	Right_Ankle,
	Right_Toe,
	// Not joints: stuck to the pelvis, the chest and the thighs.
	Belly,
	Breastbone,
	Left_Kneecap,
	Right_Kneecap,
}

// What the last four are stuck to, and where: from another joint, him standing in a T.
@(private)
LIMP_STUCK := [?]struct {
	point, on, from: Limp_Point,
	at:              [3]f32,
}{
	{.Belly, .Hips, .Hips, {0, 0, 0.12}},
	{.Breastbone, .Chest, .Chest, {0, 0, 0.12}},
	{.Left_Kneecap, .Left_Hip, .Left_Knee, {0, 0, 0.1}},
	{.Right_Kneecap, .Right_Hip, .Right_Knee, {0, 0, 0.1}},
}

@(private)
LIMP_BONES := [Limp_Point]string {
	.Hips = "Hips", .Left_Hip = "LeftUpLeg", .Right_Hip = "RightUpLeg", .Chest = "Spine2", .Neck = "Neck",
	.Left_Shoulder = "LeftArm", .Right_Shoulder = "RightArm", .Head = "Head", .Crown = "HeadTop_End",
	.Left_Elbow = "LeftForeArm", .Left_Wrist = "LeftHand", .Right_Elbow = "RightForeArm", .Right_Wrist = "RightHand",
	.Left_Knee = "LeftLeg", .Left_Ankle = "LeftFoot", .Left_Toe = "LeftToeBase",
	.Right_Knee = "RightLeg", .Right_Ankle = "RightFoot", .Right_Toe = "RightToeBase",
	.Belly = "", .Breastbone = "", .Left_Kneecap = "", .Right_Kneecap = "",
}

// How thick he is there, metres.
LIMP_RADIUS := [Limp_Point]f32 {
	.Hips = 0.1, .Left_Hip = 0.09, .Right_Hip = 0.09, .Chest = 0.11, .Neck = 0.07, .Left_Shoulder = 0.08, .Right_Shoulder = 0.08,
	.Head = 0.09, .Crown = 0.05, .Left_Elbow = 0.045, .Left_Wrist = 0.035, .Right_Elbow = 0.045, .Right_Wrist = 0.035,
	.Left_Knee = 0.06, .Left_Ankle = 0.05, .Left_Toe = 0.03, .Right_Knee = 0.06, .Right_Ankle = 0.05, .Right_Toe = 0.03,
	.Belly = 0, .Breastbone = 0, .Left_Kneecap = 0, .Right_Kneecap = 0, // under the skin: they touch nothing
}

// How easily he is moved there: the trunk is heavy.
@(private)
LIMP_LIGHT := [Limp_Point]f32 {
	.Hips = 0.4, .Left_Hip = 0.5, .Right_Hip = 0.5, .Chest = 0.4, .Neck = 0.5, .Left_Shoulder = 0.5, .Right_Shoulder = 0.5,
	.Head = 0.7, .Crown = 0.8, .Left_Elbow = 1, .Left_Wrist = 1.3, .Right_Elbow = 1, .Right_Wrist = 1.3,
	.Left_Knee = 0.8, .Left_Ankle = 1, .Left_Toe = 1.3, .Right_Knee = 0.8, .Right_Ankle = 1, .Right_Toe = 1.3,
	.Belly = 0.6, .Breastbone = 0.6, .Left_Kneecap = 1, .Right_Kneecap = 1,
}

// Two joints stay between lo and hi of the distance they have standing in a T.
@(private)
Limp_Link :: struct {
	a, b:   Limp_Point,
	lo, hi: f32,
}
@(private)
LIMP_LINKS := [?]Limp_Link {
	// The pelvis and the chest are stiff.
	{.Hips, .Left_Hip, 1, 1}, {.Hips, .Right_Hip, 1, 1}, {.Left_Hip, .Right_Hip, 1, 1},
	{.Hips, .Belly, 1, 1}, {.Left_Hip, .Belly, 1, 1}, {.Right_Hip, .Belly, 1, 1},
	{.Chest, .Neck, 1, 1}, {.Chest, .Left_Shoulder, 1, 1}, {.Chest, .Right_Shoulder, 1, 1},
	{.Neck, .Left_Shoulder, 1, 1}, {.Neck, .Right_Shoulder, 1, 1}, {.Left_Shoulder, .Right_Shoulder, 1, 1},
	{.Chest, .Breastbone, 1, 1}, {.Neck, .Breastbone, 1, 1}, {.Left_Shoulder, .Breastbone, 1, 1}, {.Right_Shoulder, .Breastbone, 1, 1},
	// The back between them bends, forward most. How far it twists no distance tells: limp_waist.
	{.Hips, .Chest, 0.9, 1}, {.Hips, .Neck, 0.7, 1.01}, {.Belly, .Breastbone, 0.5, 1.15},
	{.Left_Hip, .Chest, 0.75, 1.08}, {.Right_Hip, .Chest, 0.75, 1.08},
	{.Left_Hip, .Left_Shoulder, 0.7, 1.08}, {.Right_Hip, .Right_Shoulder, 0.7, 1.08},
	{.Left_Hip, .Right_Shoulder, 0.75, 1.08}, {.Right_Hip, .Left_Shoulder, 0.75, 1.08},
	// The head lolls.
	{.Neck, .Head, 1, 1}, {.Head, .Crown, 1, 1}, {.Chest, .Head, 0.88, 1.02}, {.Chest, .Crown, 0.72, 1.02},
	{.Left_Shoulder, .Crown, 0.62, 1.3}, {.Right_Shoulder, .Crown, 0.62, 1.3},
	{.Left_Shoulder, .Left_Elbow, 1, 1}, {.Left_Elbow, .Left_Wrist, 1, 1}, {.Left_Shoulder, .Left_Wrist, 0.4, 1},
	{.Right_Shoulder, .Right_Elbow, 1, 1}, {.Right_Elbow, .Right_Wrist, 1, 1}, {.Right_Shoulder, .Right_Wrist, 0.4, 1},
	// Thighs: 15 degrees back, 130 up, 50 out, 20 across.
	{.Left_Hip, .Left_Knee, 1, 1}, {.Left_Hip, .Left_Kneecap, 1, 1}, {.Left_Knee, .Left_Kneecap, 1, 1},
	{.Belly, .Left_Knee, 0.55, 1.05}, {.Right_Hip, .Left_Knee, 0.86, 1.25}, {.Right_Hip, .Left_Kneecap, 0.8, 1.25},
	{.Right_Hip, .Right_Knee, 1, 1}, {.Right_Hip, .Right_Kneecap, 1, 1}, {.Right_Knee, .Right_Kneecap, 1, 1},
	{.Belly, .Right_Knee, 0.55, 1.05}, {.Left_Hip, .Right_Knee, 0.86, 1.25}, {.Left_Hip, .Right_Kneecap, 0.8, 1.25},
	// Shins: away from the kneecap.
	{.Left_Knee, .Left_Ankle, 1, 1}, {.Left_Kneecap, .Left_Ankle, 0.99, 1.3}, {.Left_Hip, .Left_Ankle, 0.4, 1},
	{.Right_Knee, .Right_Ankle, 1, 1}, {.Right_Kneecap, .Right_Ankle, 0.99, 1.3}, {.Right_Hip, .Right_Ankle, 0.4, 1},
	{.Left_Ankle, .Left_Toe, 1, 1}, {.Left_Knee, .Left_Toe, 0.92, 1.08},
	{.Right_Ankle, .Right_Toe, 1, 1}, {.Right_Knee, .Right_Toe, 0.92, 1.08},
	{.Left_Knee, .Right_Knee, 0.6, 9}, {.Left_Ankle, .Right_Ankle, 0.5, 9},
}

LIMP_SUBSTEPS :: 10
LIMP_ROUNDS   :: 3    // of the links in each
LIMP_FRICTION :: 0.45 // cloth on the ground
LIMP_DRAG     :: 1.2  // of his speed lost a second, in the air as well
LIMP_STIFF    :: 9    // how fast joints stop swinging against each other, a second
LIMP_FASTEST  :: 8    // metres a second
LIMP_SHRUG    :: 0.2  // how much of a link's length comes back a second where it was off
LIMP_PUSH     :: 0.8  // metres a second at which he is pushed out of what he is in already
LIMP_TWIST    :: 0.7  // radians the chest turns against the pelvis
LIMP_UNWIND   :: 1.5  // radians a second at most that it is turned back, each round
LIMP_REST     :: 0.06 // metres a second under which he counts as still
LIMP_ASLEEP   :: 0.5  // seconds of that until he isn't moved any more

// Part of an Animator, so that copying one copies how he lies.
Limp :: struct {
	on:    bool,
	p, v:  [Limp_Point][3]f32, // world
	still: f32, // seconds
	floor: f32, // his feet's height as he went limp, for flat ground
	twist: f32, // radians his waist may twist, more where he went limp past it
	lies:  [len(LIMP_LINKS)][2]f32, // the links' limits, wider where he went limp past them
}

// What limp bodies of a model share. In the rig, made on first use.
Limp_Body :: struct {
	ready, ok: bool,
	bones:     [Limp_Point]int, // -1 for a crown the model doesn't have
	rest:      [Limp_Point][3]f32, // standing in a T, facing +Z, metres
	turns:     []Limp_Turn, // for each bone of the model
}

// What turns a bone.
@(private)
Limp_Turn :: struct {
	kind:     enum u8 {Parent, Pelvis, Back, Chest, Swing},
	back:     f32, // of the way from the pelvis' turn to the chest's
	from, to: Limp_Point, // Swing: the bone goes along these
	point:    Limp_Point, // the joint it sits on
	has:      bool,
}

Limp_Pin :: struct {
	point:  Limp_Point,
	target: [3]f32, // world, at the end of the step
}

Capsule :: struct {
	a, b: [3]f32,
	r:    f32,
}

@(private)
limp_body :: proc(rig: ^Rig) -> ^Limp_Body {
	b := &rig.limp
	if b.ready do return b
	b.ready, b.ok = true, true
	for name, point in LIMP_BONES {
		i := model_bone(rig.skel, name) if name != "" else -1
		b.bones[point] = i
		if name == "" do continue
		if i >= 0 && i < len(rig.skel.rest) do b.rest[point] = rig_to_world(rig, rig.skel.rest[i].translation)
		else if point != .Crown do b.ok = false
	}
	if !b.ok do return b
	if b.bones[.Crown] < 0 do b.rest[.Crown] = b.rest[.Head] + {0, 0.18, 0}
	for t in LIMP_STUCK do b.rest[t.point] = b.rest[t.from] + t.at

	b.turns = make([]Limp_Turn, len(rig.skel.bones))
	set :: proc(b: ^Limp_Body, rig: ^Rig, name: string, t: Limp_Turn) {
		if i := model_bone(rig.skel, name); i >= 0 {
			has, point := b.turns[i].has, b.turns[i].point
			b.turns[i] = t
			b.turns[i].has, b.turns[i].point = has, point
		}
	}
	for i, point in b.bones do if i >= 0 do b.turns[i].has, b.turns[i].point = true, point
	set(b, rig, "Hips", {kind = .Pelvis})
	set(b, rig, "Spine", {kind = .Back, back = 0.35})
	set(b, rig, "Spine1", {kind = .Back, back = 0.7})
	set(b, rig, "Spine2", {kind = .Chest})
	set(b, rig, "Neck", {kind = .Swing, from = .Neck, to = .Head})
	set(b, rig, "Head", {kind = .Swing, from = .Head, to = .Crown})
	set(b, rig, "LeftArm", {kind = .Swing, from = .Left_Shoulder, to = .Left_Elbow})
	set(b, rig, "LeftForeArm", {kind = .Swing, from = .Left_Elbow, to = .Left_Wrist})
	set(b, rig, "RightArm", {kind = .Swing, from = .Right_Shoulder, to = .Right_Elbow})
	set(b, rig, "RightForeArm", {kind = .Swing, from = .Right_Elbow, to = .Right_Wrist})
	set(b, rig, "LeftUpLeg", {kind = .Swing, from = .Left_Hip, to = .Left_Knee})
	set(b, rig, "LeftLeg", {kind = .Swing, from = .Left_Knee, to = .Left_Ankle})
	set(b, rig, "LeftFoot", {kind = .Swing, from = .Left_Ankle, to = .Left_Toe})
	set(b, rig, "RightUpLeg", {kind = .Swing, from = .Right_Hip, to = .Right_Knee})
	set(b, rig, "RightLeg", {kind = .Swing, from = .Right_Knee, to = .Right_Ankle})
	set(b, rig, "RightFoot", {kind = .Swing, from = .Right_Ankle, to = .Right_Toe})
	return b
}

// He goes limp as he is now. False if the model lacks the bones for it.
limp_start :: proc(a: ^Animator) -> bool {
	if a.limp.on do return true
	b := limp_body(a.rig)
	if !b.ok do return false
	l := Limp{on = true, floor = a.position.y}
	pose := animator_pose(a)
	l.p = limp_points(a, pose)
	limp_lies(&l, b, 0)
	twist, _ := limp_twist(l.p)
	l.twist = max(LIMP_TWIST, abs(twist))
	a.limp = l
	return true
}

// Animation bends joints past their limits now and then, and shrugs the shoulders. Pushed back he
// would sit up by himself, so he keeps what he went limp with. A bend goes only as something else
// takes it out, a shrug little by little.
@(private = "file")
limp_lies :: proc(l: ^Limp, b: ^Limp_Body, dt: f32) {
	for link, i in LIMP_LINKS {
		if dt > 0 && l.lies[i] == {link.lo, link.hi} do continue
		is := linalg.length(l.p[link.b] - l.p[link.a]) / linalg.length(b.rest[link.a] - b.rest[link.b])
		if link.lo == 1 && link.hi == 1 {
			l.lies[i] = is if dt == 0 else l.lies[i][0] + clamp(1 - l.lies[i][0], -LIMP_SHRUG * dt, LIMP_SHRUG * dt)
		} else {
			lo, hi := min(is, link.lo), max(is, link.hi)
			l.lies[i] = {lo, hi} if dt == 0 else {max(lo, l.lies[i][0]), min(hi, l.lies[i][1])}
		}
	}
}

// How far his chest is turned against his pelvis about the back, radians, and the back's direction.
@(private = "file")
limp_twist :: proc(p: [Limp_Point][3]f32) -> (angle: f32, back: [3]f32) {
	back = linalg.normalize0(p[.Chest] - p[.Hips])
	flat :: proc(v, n: [3]f32) -> [3]f32 {return linalg.normalize0(v - n * linalg.dot(v, n))}
	low, high := flat(p[.Left_Hip] - p[.Right_Hip], back), flat(p[.Left_Shoulder] - p[.Right_Shoulder], back)
	return math.atan2(linalg.dot(linalg.cross(low, high), back), linalg.dot(low, high)), back
}

// Turn pelvis and chest back towards each other where they are twisted too far: each about the
// middle of its weight, and the lighter to turn the more, so neither moves nor spins him.
@(private = "file")
limp_waist :: proc(l: ^Limp, light: ^[Limp_Point]f32, most: f32) {
	twist, back := limp_twist(l.p)
	off := clamp(twist - clamp(twist, -l.twist, l.twist), -most, most)
	if off == 0 do return
	halves := [2][5]Limp_Point{{.Hips, .Left_Hip, .Right_Hip, .Belly, .Belly}, {.Chest, .Neck, .Left_Shoulder, .Right_Shoulder, .Breastbone}}
	middle: [2][3]f32
	eases: [2]f32 // how easily it turns; 0 where it is held
	for half, k in halves {
		half := half
		points := half[:4 if k == 0 else 5]
		heavy, hard: f32
		held := false
		for q in points {
			if light[q] == 0 {
				held = true
				break
			}
			heavy += 1 / light[q]
			middle[k] += l.p[q] / light[q]
		}
		if held do continue
		middle[k] /= heavy
		for q in points {
			d := l.p[q] - middle[k]
			d -= back * linalg.dot(d, back)
			hard += linalg.dot(d, d) / light[q]
		}
		if hard > 1e-9 do eases[k] = 1 / hard
	}
	if eases[0] + eases[1] == 0 do return
	for half, k in halves {
		if eases[k] == 0 do continue
		half := half
		by := off * eases[k] / (eases[0] + eases[1]) * (1 if k == 0 else -1)
		turn := linalg.quaternion_angle_axis_f32(by, back)
		for q in half[:4 if k == 0 else 5] do l.p[q] = middle[k] + linalg.mul(turn, l.p[q] - middle[k])
	}
}

// Where his points are in a pose of the animation.
@(private = "file")
limp_points :: proc(a: ^Animator, pose: []Transform) -> (p: [Limp_Point][3]f32) {
	b := limp_body(a.rig)
	for i, point in b.bones do if i >= 0 do p[point] = limp_world(a, pose[i].translation)
	// How a bone is turned from the T.
	turned :: proc(a: ^Animator, pose: []Transform, bone: int) -> quaternion128 {
		w := a.rig.to_world
		return yaw_rotation(a.yaw) * w * pose[bone].rotation * (1 / a.rig.skel.rest[bone].rotation) * (1 / w)
	}
	if b.bones[.Crown] < 0 do p[.Crown] = p[.Head] + linalg.mul(turned(a, pose, b.bones[.Head]), b.rest[.Crown] - b.rest[.Head])
	for t in LIMP_STUCK do p[t.point] = p[t.from] + linalg.mul(turned(a, pose, b.bones[t.on]), t.at)
	return
}

limp_asleep :: proc(a: ^Animator) -> bool {return a.limp.on && a.limp.still >= LIMP_ASLEEP}

// Advance him. `pins` hold joints where they say, `round` keeps him out of what he hangs on.
limp_update :: proc(a: ^Animator, dt: f32, pins: []Limp_Pin = nil, round: []Capsule = nil) {
	if !a.limp.on || dt <= 0 do return
	l, b := &a.limp, limp_body(a.rig)
	if len(pins) > 0 do l.still = 0
	if l.still >= LIMP_ASLEEP do return
	h := dt / LIMP_SUBSTEPS
	light := LIMP_LIGHT
	from: [Limp_Point][3]f32
	for pin in pins do light[pin.point], from[pin.point] = 0, l.p[pin.point]

	for sub in 1 ..= LIMP_SUBSTEPS {
		was := l.p
		down: bit_set[Limp_Point] // on the ground
		for &v, i in l.v {
			if light[i] == 0 do continue
			v.y -= 9.81 * h
			v *= 1 - LIMP_DRAG * h
			if s := linalg.length(v); s > LIMP_FASTEST do v *= LIMP_FASTEST / s
			l.p[i] += v * h
		}
		for pin in pins do l.p[pin.point] = from[pin.point] + (pin.target - from[pin.point]) * f32(sub) / LIMP_SUBSTEPS
		for _ in 0 ..< LIMP_ROUNDS {
			for link, k in LIMP_LINKS {
				rest := linalg.length(b.rest[link.a] - b.rest[link.b])
				d := l.p[link.b] - l.p[link.a]
				far := linalg.length(d)
				w := light[link.a] + light[link.b]
				if far < 1e-6 || w == 0 do continue
				off := far - clamp(far, rest * l.lies[k][0], rest * l.lies[k][1])
				if off == 0 do continue
				d *= off / far / w
				l.p[link.a] += d * light[link.a]
				l.p[link.b] -= d * light[link.b]
			}
			limp_waist(l, &light, LIMP_UNWIND * h)
			for c in round do limp_keep_out(l, &light, c, LIMP_PUSH * h)
			for &p, i in l.p {
				if light[i] == 0 || LIMP_RADIUS[i] == 0 do continue
				y, hit := l.floor, true
				if a.ground != nil do y, hit = a.ground(p.x, p.z, a.ground_user)
				deep := y + LIMP_RADIUS[i] - p.y
				if !hit || deep <= 0 do continue
				down += {i}
				deep = min(deep, max(was[i].y - p.y, 0) + LIMP_PUSH * h)
				p.y += deep
				slid := p - was[i]
				slid.y = 0
				if s := linalg.length(slid); s > 1e-7 do p -= slid * min(LIMP_FRICTION * deep / s, 1)
			}
		}
		for &v, i in l.v {
			v = (l.p[i] - was[i]) / h
			if i in down && light[i] > 0 do v.y = min(v.y, 0) // the ground doesn't throw him up
		}
		// Flesh, not rope: what joints do against each other dies down.
		for link in LIMP_LINKS {
			if link.lo != 1 do continue
			w := light[link.a] + light[link.b]
			if w == 0 do continue
			d := (l.v[link.b] - l.v[link.a]) * min(LIMP_STIFF * h, 0.5) / w
			l.v[link.a] += d * light[link.a]
			l.v[link.b] -= d * light[link.b]
		}
	}
	limp_lies(l, b, dt)
	twist, _ := limp_twist(l.p)
	l.twist = clamp(abs(twist), LIMP_TWIST, l.twist)
	fastest: f32
	for v in l.v do fastest = max(fastest, linalg.length(v))
	l.still = l.still + dt if fastest < LIMP_REST && len(pins) == 0 else 0
}

@(private = "file")
limp_keep_out :: proc(l: ^Limp, light: ^[Limp_Point]f32, c: Capsule, most: f32) {
	out :: proc(c: Capsule, p: [3]f32, r, most: f32) -> [3]f32 {
		ab := c.b - c.a
		t := clamp(linalg.dot(p - c.a, ab) / max(linalg.dot(ab, ab), 1e-9), 0, 1)
		d := p - (c.a + ab * t)
		far := linalg.length(d)
		if far >= c.r + r || far < 1e-6 do return {}
		return d / far * min(c.r + r - far, most)
	}
	for &p, i in l.p do if light[i] > 0 && LIMP_RADIUS[i] > 0 do p += out(c, p, LIMP_RADIUS[i], most)
	// And halfway along what is long.
	for s in ([?][2]Limp_Point{
		{.Left_Hip, .Left_Knee}, {.Right_Hip, .Right_Knee}, {.Left_Knee, .Left_Ankle}, {.Right_Knee, .Right_Ankle}, {.Hips, .Chest},
		{.Left_Shoulder, .Left_Elbow}, {.Right_Shoulder, .Right_Elbow}, {.Left_Elbow, .Left_Wrist}, {.Right_Elbow, .Right_Wrist},
	}) {
		push := out(c, (l.p[s[0]] + l.p[s[1]]) * 0.5, (LIMP_RADIUS[s[0]] + LIMP_RADIUS[s[1]]) * 0.5, most)
		if light[s[0]] > 0 do l.p[s[0]] += push
		if light[s[1]] > 0 do l.p[s[1]] += push
	}
}

// The turn of a stiff part from standing in a T: by the way to its left and to its front.
@(private)
limp_turn :: proc(left, front: [3]f32) -> quaternion128 {
	x := linalg.normalize0(left)
	y := linalg.normalize0(linalg.cross(front, x))
	z := linalg.cross(x, y)
	return quaternion128(linalg.quaternion_from_matrix3_f32(matrix[3, 3]f32{
		x.x, y.x, z.x,
		x.y, y.y, z.y,
		x.z, y.z, z.z,
	}))
}

@(private = "file")
limp_pelvis_of :: proc(p: [Limp_Point][3]f32) -> quaternion128 {return limp_turn(p[.Left_Hip] - p[.Right_Hip], p[.Belly] - p[.Hips])}
@(private = "file")
limp_chest_of :: proc(p: [Limp_Point][3]f32) -> quaternion128 {return limp_turn(p[.Left_Shoulder] - p[.Right_Shoulder], p[.Breastbone] - p[.Chest])}

// The pelvis' turn from standing upright, facing +Z.
limp_pelvis :: proc(a: ^Animator) -> quaternion128 {return limp_pelvis_of(a.limp.p)}

// Model space -> the world, for him as he was animated.
@(private = "file")
limp_world :: proc(a: ^Animator, p: [3]f32) -> [3]f32 {
	return a.position + linalg.mul(yaw_rotation(a.yaw), rig_to_world(a.rig, p))
}

// The pose he went limp in -> the one he is in now. In place, model space.
@(private)
limp_pose :: proc(a: ^Animator, pose: []Transform) {
	l, b := &a.limp, limp_body(a.rig)
	if !b.ok do return
	was := limp_points(a, pose)
	pelvis := limp_pelvis_of(l.p) * (1 / limp_pelvis_of(was))
	chest := limp_chest_of(l.p) * (1 / limp_chest_of(was))
	turned := make([]quaternion128, len(pose), context.temp_allocator)
	old := make([][3]f32, len(pose), context.temp_allocator)
	place := yaw_rotation(a.yaw) * a.rig.to_world
	back := 1 / place
	for &t, i in pose {
		old[i] = limp_world(a, t.translation)
		parent := a.rig.skel.bones[i].parent
		q: quaternion128 = turned[parent] if parent >= 0 else pelvis
		turn := b.turns[i]
		switch turn.kind {
		case .Parent:
		case .Pelvis: q = pelvis
		case .Back:   q = quaternion128(linalg.quaternion_slerp(quaternion128(pelvis), quaternion128(chest), turn.back))
		case .Chest:  q = chest
		case .Swing:
			d0, d1 := linalg.mul(q, linalg.normalize0(was[turn.to] - was[turn.from])), linalg.normalize0(l.p[turn.to] - l.p[turn.from])
			q = quaternion128(linalg.quaternion_between_two_vector3_f32(d0, d1)) * q
			if turn.from == .Left_Hip || turn.from == .Right_Hip {
				// The kneecap says how far the thigh is twisted.
				cap := Limp_Point.Left_Kneecap if turn.from == .Left_Hip else .Right_Kneecap
				side :: proc(v, along: [3]f32) -> [3]f32 {return linalg.normalize0(v - along * linalg.dot(v, along))}
				c0, c1 := side(linalg.mul(q, was[cap] - was[turn.to]), d1), side(l.p[cap] - l.p[turn.to], d1)
				q = quaternion128(linalg.quaternion_between_two_vector3_f32(c0, c1)) * q
			}
		}
		turned[i] = q
		at := l.p[turn.point] if turn.has else l.p[.Hips] if parent < 0 else limp_world(a, pose[parent].translation) + linalg.mul(q if turn.kind == .Parent && parent < 0 else turned[parent], old[i] - old[parent])
		t.translation = rig_from_world(a.rig, linalg.mul(1 / yaw_rotation(a.yaw), at - a.position))
		t.rotation = linalg.normalize(back * q * place * t.rotation)
	}
}

// A bone in the world while he is limp.
@(private)
limp_bone :: proc(a: ^Animator, bone: int) -> [3]f32 {
	b := limp_body(a.rig)
	for i, point in b.bones do if i == bone do return a.limp.p[point]
	return limp_world(a, animator_pose(a)[bone].translation)
}
