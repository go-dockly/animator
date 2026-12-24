package anim

// Moving a dead man: the strong one takes him over his shoulder, the others drag him by the
// wrists. The body is limp (limp.odin), so it doesn't matter how he fell, and there is no clip
// for him: he hangs, trails and drops by himself. The other one plays a chain.
//
//   "hauls": {
//     "drag_body":     { "chain": "drag",     "by": "wrists",   "touch": 0.6, "let_go": 0, "from": "@commando_crouch.idle" },
//     "shoulder_body": { "chain": "shoulder", "by": "shoulder", "touch": 1.0, "let_go": 1.5, "from": "@commando_crouch.idle" }
//   }
//
// chain    his chain. Its start state gets hold of the body, the state "let_go" lets go of it,
//          and for the shoulder the state "heave" swings it up there. What he does in between
//          (stand, walk, turn) is the chain's own business.
// by       "wrists" or "shoulder".
// touch    seconds into the start state at which his hands are on the body.
// let_go   seconds into "let_go" at which they leave it.
// from     what he does before, for the sandbox and chaincheck only.
//
// He begins at haul_spot: behind the head to drag, beside the hips to lift. A man on his face is
// rolled over before he is dragged; one on his back spares him that part of the start state.
//
//   h: anim.Haul
//   at, yaw := anim.haul_spot(chains, i, &commando, &guard)     // where to walk to
//   anim.haul_start(&h, chains, i, &commando, &guard)
//   // every frame, instead of animator_update for these two:
//   if !anim.haul_update(&h, dt) { /* the body lies still again, both are on their own */ }
//   anim.chain_fire(&commando.player, "walk")                   // "halt", "drop"
//
// If he is shot or anything else takes him out of the chain, the body falls.

import "core:math"
import "core:math/linalg"

Haul_By :: enum u8 {
	Wrists,
	Shoulder,
}
HAUL_BY_NAMES := [Haul_By]string{.Wrists = "wrists", .Shoulder = "shoulder"}

Haul_Way :: struct {
	name:          string,
	chain:         int,
	by:            Haul_By,
	touch, let_go: f32,
	heave, leave:  int, // states of the chain, -1 for none
	before:        [2]int, // chain and state he comes from, for the tools
}

HAUL_SETTLE :: 0.4  // seconds he takes to slip onto his spot
HAUL_TAKE   :: 0.7  // seconds the body takes from where it lay into his hands
HAUL_REACH  :: 0.3  // seconds his hands go for the body before they touch it
HAUL_HEAVE  :: 1.0  // seconds up onto the shoulder
HAUL_SHRUG  :: 0.8  // metres a second the body gets as a push when he lets go of it
HAUL_ROLL   :: 0.9  // seconds a man on his face takes to be rolled on to his back
HAUL_GRIP   :: [3]f32{0.15, -0.18, 0.44} // from his hips to the wrists he drags by: to the side, up, before him
HAUL_BESIDE :: 0.4  // metres from its hips he stands to lift it
HAUL_BEHIND :: 0.55 // metres behind the head he stands to drag

Haul :: struct {
	set:           ^Chain_Set,
	way:           ^Haul_Way,
	carrier, body: ^Animator,
	time:          f32, // seconds since the start
	off:           [3]f32, // how far he was from his spot, and turned
	off_yaw:       f32,
	held:          bool,
	left:          bool, // he has let go
	since:         f32, // seconds since he touched it, or since the heave began
	heaved:        bool,
	leaving:       bool,
	skipped:       f32, // of the first clip
	rolling:       bool, // he is being rolled on to his back
	both:          f32, // how far his left hand is on it as well
	from:          [Limp_Point][3]f32, // where the body was then
	from_turn:     quaternion128,
	swap:          bool, // his left hand has the body's right side
}

haul_find :: proc(set: ^Chain_Set, name: string) -> int {
	for h, i in set.hauls do if h.name == name do return i
	return -1
}

// Where he has to stand for it, and facing which way.
haul_spot :: proc(set: ^Chain_Set, haul: int, carrier, body: ^Animator) -> (position: [3]f32, yaw: f32) {
	w := &set.hauls[haul]
	hips := animator_hips(body)
	head := animator_bone(body, model_bone(body.rig.skel, "Head"))
	d := head - hips
	d.y = 0
	d = linalg.normalize0(d)
	if w.by == .Shoulder {
		// Beside him, the head to the right: it goes over that shoulder.
		f := linalg.cross([3]f32{0, 1, 0}, d)
		return {hips.x - f.x * HAUL_BESIDE, carrier.position.y, hips.z - f.z * HAUL_BESIDE}, math.atan2(f.x, f.z)
	}
	return {head.x + d.x * HAUL_BEHIND, carrier.position.y, head.z + d.z * HAUL_BEHIND}, math.atan2(-d.x, -d.z)
}

// He bends down for the body. False if the model can't go limp.
haul_start :: proc(h: ^Haul, set: ^Chain_Set, haul: int, carrier, body: ^Animator) -> bool {
	if !limp_start(body) do return false
	h^ = {set = set, way = &set.hauls[haul], carrier = carrier, body = body}
	at, yaw := haul_spot(set, haul, carrier, body)
	h.off = {carrier.position.x - at.x, 0, carrier.position.z - at.z}
	h.off_yaw = wrap_angle(carrier.yaw - yaw)
	start := set.chains[h.way.chain].start
	if carrier.in_chain {
		carrier.player.done = false
		delta, _ := chain_take(&carrier.player, carrier.rig.rts, Transition{to_chain = h.way.chain, to_state = start, align = .Horizontal, blend = 0.3})
		carrier.position += linalg.mul(yaw_rotation(carrier.yaw), rig_to_world(carrier.rig, delta))
	} else {
		animator_play_chain(carrier, h.way.chain)
	}
	if h.way.by == .Wrists {
		h.rolling = linalg.mul(limp_pelvis(body), [3]f32{0, 0, 1}).y < 0.3
		// Already on his back: no rolling him over, so he is down there that much shorter.
		p := &carrier.player
		if !h.rolling && carrier.rig.rts[p.clip].duration > p.time + h.way.touch + HAUL_ROLL {
			h.skipped = HAUL_ROLL
			p.time += h.skipped
		}
	}
	return true
}

// Advance both. False once he has let go and the body lies still.
haul_update :: proc(h: ^Haul, dt: f32) -> bool {
	if h.way == nil do return false
	c, b, w := h.carrier, h.body, h.way
	animator_update(c, dt)
	// Onto his spot.
	was, is := blend_weight(h.time, HAUL_SETTLE), blend_weight(h.time + dt, HAUL_SETTLE)
	c.position -= h.off * (is - was)
	c.yaw = wrap_angle(c.yaw - h.off_yaw * (is - was))
	h.time += dt

	p := &c.player
	in_chain := c.in_chain && p.chain == w.chain && !p.done
	start := in_chain && p.state == h.set.chains[w.chain].start
	if !h.held && !h.left && start && p.time >= haul_touches(h) do haul_touch(h)
	if h.held && in_chain && !h.heaved && w.heave >= 0 && p.state == w.heave {
		h.heaved, h.since = true, 0
		h.from, h.from_turn = b.limp.p, limp_pelvis(b)
	}
	if h.held && h.heaved && !h.leaving && in_chain && p.state == w.leave {
		h.leaving = true
		h.from, h.from_turn = b.limp.p, limp_pelvis(b)
	}
	if !in_chain || p.state == w.leave && p.time >= w.let_go {
		if h.held && w.by == .Shoulder {
			face := yaw_rotation(c.yaw)
			if in_chain {
				// Laid down: an arm that points up falls over his head.
				for point in ([?]Limp_Point{.Left_Wrist, .Right_Wrist}) do b.limp.v[point] += linalg.mul(face, [3]f32{1.5, 0, 0.5}) * HAUL_SHRUG
			} else {
				// Dropped: away from him, so that he falls on his back and not down on his own knees.
				for point in ([?]Limp_Point{.Chest, .Neck, .Left_Shoulder, .Right_Shoulder, .Head, .Crown, .Breastbone}) do b.limp.v[point] += linalg.mul(face, [3]f32{-0.3, 0, 1}) * HAUL_SHRUG
			}
		}
		h.held, h.left = false, true
	}
	h.since += dt

	pins: [12]Limp_Pin
	n := 0
	switch {
	case h.held:  n = haul_hold(h, dt, &pins)
	case h.left:  haul_hands_off(h, dt)
	case start:
		// His hands go to where they will take hold.
		reach := blend_weight(p.time - (haul_touches(h) - HAUL_REACH), HAUL_REACH) if p.time > haul_touches(h) - HAUL_REACH else 0
		if w.by == .Wrists do haul_wrists(h, reach)
	}
	round: [6]Capsule
	if h.held && h.heaved && (h.since < HAUL_HEAVE || h.leaving) {
		// Swung, not thrown: the arms don't fly up.
		for &v in b.limp.v do v *= 1 - (9 if h.leaving else 5) * dt
	}
	limp_update(b, dt, pins[:n], haul_capsules(h, &round))
	if h.left && limp_asleep(b) {
		haul_hands_off(h, 1)
		h.way = nil
		return false
	}
	return true
}

@(private = "file")
haul_bone :: proc(a: ^Animator, name: string) -> [3]f32 {return animator_bone(a, model_bone(a.rig.skel, name))}

haul_touches :: proc(h: ^Haul) -> f32 {return h.way.touch + h.skipped}

@(private = "file")
haul_touch :: proc(h: ^Haul) {
	h.held, h.since = true, 0
	h.from, h.from_turn = h.body.limp.p, limp_pelvis(h.body)
	if h.way.by == .Shoulder {
		// The hand nearer the head goes under the chest, the other one under the knees.
		l, r := haul_bone(h.carrier, "LeftHand"), haul_bone(h.carrier, "RightHand")
		h.swap = linalg.length(l - h.from[.Chest]) < linalg.length(r - h.from[.Chest])
	}
}

// Which of the body's wrists is his left hand's: they don't cross.
@(private = "file")
haul_pair :: proc(h: ^Haul, p: ^[Limp_Point][3]f32) -> (left, right: Limp_Point) {
	side := linalg.mul(yaw_rotation(h.carrier.yaw), [3]f32{1, 0, 0}) // to his left
	if linalg.dot(p[.Left_Shoulder] - p[.Right_Shoulder], side) > 0 do return .Left_Wrist, .Right_Wrist
	return .Right_Wrist, .Left_Wrist
}

// Reaching for the wrists: his hands go there as far as they can.
@(private = "file")
haul_wrists :: proc(h: ^Haul, weight: f32) {
	left, right := haul_pair(h, &h.body.limp.p)
	animator_hold(h.carrier, .Left_Hand, h.body.limp.p[left], weight)
	animator_hold(h.carrier, .Right_Hand, h.body.limp.p[right], weight)
}

// The far end of a bone that points along `dir`; tipped up and towards the level `aside`, as
// far as it takes, if it would be in the ground.
@(private = "file")
haul_over :: proc(from, dir, aside: [3]f32, long, ground: f32) -> [3]f32 {
	if from.y + dir.y * long >= ground do return from + dir * long
	tip := aside + {0, 0.5, 0}
	least, most: f32 = 0, 8
	for _ in 0 ..< 12 {
		s := (least + most) * 0.5
		if from.y + linalg.normalize0(dir + tip * s).y * long < ground do least = s
		else do most = s
	}
	return from + linalg.normalize0(dir + tip * most) * long
}

// Where the body is held this frame.
@(private = "file")
haul_hold :: proc(h: ^Haul, dt: f32, pins: ^[12]Limp_Pin) -> (n: int) {
	c := h.carrier
	add :: proc(pins: ^[12]Limp_Pin, n: ^int, point: Limp_Point, target: [3]f32) {
		pins[n^] = {point, target}
		n^ += 1
	}
	rest := limp_body(h.body.rig).rest
	if h.way.by == .Wrists && h.rolling {
		// Nobody is dragged on his face: by the shoulders, round on to his back.
		in_ := blend_weight(h.since, HAUL_ROLL)
		was := linalg.quaternion_inverse(h.from_turn)
		to := linalg.mul(h.from_turn, [3]f32{0, 1, 0})
		to.y = 0
		turn := haul_round(h.from_turn, linalg.normalize0(to), 1, in_)
		hips := h.from[.Hips] + {0, 0.17 * math.sin(in_ * math.PI), 0}
		for point in ([8]Limp_Point{.Hips, .Left_Hip, .Right_Hip, .Belly, .Chest, .Breastbone, .Left_Shoulder, .Right_Shoulder}) {
			off := linalg.mul(was, h.from[point] - h.from[.Hips])
			off += (rest[point] - rest[.Hips] - off) * in_
			target := hips + linalg.mul(turn, off)
			add(pins, &n, point, target)
			#partial switch point {
			case .Left_Shoulder:  animator_hold(c, .Right_Hand, target + {0, 0.06, 0}, 1 - in_ * 0.3)
			case .Right_Shoulder: animator_hold(c, .Left_Hand, target + {0, 0.06, 0}, 1 - in_ * 0.3)
			}
		}
		// His arms fold on his chest on the way, or he would lie on one.
		for k in 0 ..< 2 {
			side := f32(1) if k == 0 else -1
			arm := [3]Limp_Point{.Left_Shoulder, .Left_Elbow, .Left_Wrist} if k == 0 else [3]Limp_Point{.Right_Shoulder, .Right_Elbow, .Right_Wrist}
			joint := pins[6 + k].target
			for fold, i in ([2][3]f32{{side * 0.25, -1, 0.35}, {-side, 0.45, 0.6}}) {
				dir := linalg.mul(was, linalg.normalize0(h.from[arm[i + 1]] - h.from[arm[i]]))
				dir = linalg.mul(turn, linalg.normalize0(dir + (linalg.normalize0(fold) - dir) * in_))
				joint = haul_over(joint, dir, linalg.normalize0([3]f32{dir.x, 0, dir.z}), linalg.length(rest[arm[i + 1]] - rest[arm[i]]), c.position.y + LIMP_RADIUS[arm[i + 1]])
				add(pins, &n, arm[i + 1], joint)
			}
		}
		if h.since >= HAUL_ROLL do h.rolling, h.since, h.from = false, 0, h.body.limp.p
		return
	}
	if h.way.by == .Wrists {
		// From the ground into his hands, his hands coming along.
		in_ := blend_weight(h.since, HAUL_TAKE)
		left, right := haul_pair(h, &h.from)
		for arm, k in ([2]string{"LeftForeArm", "RightForeArm"}) {
			wrist := left if k == 0 else right
			// Low before him, his arms stretched by the weight.
			grip := animator_hips(c) + linalg.mul(yaw_rotation(c.yaw), HAUL_GRIP * [3]f32{1 if k == 0 else -1, 1, 1})
			shoulder, elbow, palm := haul_bone(c, "LeftArm" if k == 0 else "RightArm"), haul_bone(c, arm), haul_bone(c, "LeftHand" if k == 0 else "RightHand")
			reach := 0.96 * (linalg.length(elbow - shoulder) + linalg.length(palm - elbow))
			if far := linalg.length(grip - shoulder); far > reach do grip = shoulder + (grip - shoulder) * (reach / far)
			target := h.from[wrist] + (grip - h.from[wrist]) * in_
			add(pins, &n, wrist, target)
			animator_hold(c, .Left_Hand if k == 0 else .Right_Hand, target - linalg.normalize0(target - shoulder) * 0.06 * (1 - in_), 1)
		}
		return
	}
	if !h.heaved {
		// On his forearms, rolled on to his back on the way: his seat between them, one hand under
		// his shoulders, the other under his knees. On his belly he couldn't fold like that.
		in_ := blend_weight(h.since, HAUL_TAKE)
		l, r := haul_bone(c, "LeftHand"), haul_bone(c, "RightHand")
		chest, knees := (l if h.swap else r) + {0, 0.13, 0}, (r if h.swap else l) + {0, 0.2, 0}
		along := chest - knees
		along.y = 0
		along = linalg.normalize0(along)
		seat := (l + r) * 0.5 + {0, -0.05, 0}
		chest = seat + linalg.normalize0(chest + along * 0.06 - seat) * linalg.length(rest[.Chest] - rest[.Hips]) * 0.97
		turn := haul_round(h.from_turn, linalg.normalize0(chest - seat), 1, in_)
		hips := h.from[.Hips] + (seat - h.from[.Hips]) * in_
		hips.y += (seat.y - h.from[.Hips].y) * in_ * (1 - in_) // up first, then in
		for point in ([4]Limp_Point{.Hips, .Left_Hip, .Right_Hip, .Belly}) {
			add(pins, &n, point, hips + linalg.mul(turn, rest[point] - rest[.Hips]))
		}
		add(pins, &n, .Chest, h.from[.Chest] + (chest - h.from[.Chest]) * in_)
		for k in 0 ..< 2 {
			hip := Limp_Point.Left_Hip if k == 0 else .Right_Hip
			knee := Limp_Point.Left_Knee if k == 0 else .Right_Knee
			joint := pins[1 + k].target
			// As the thigh lay, taken round with the pelvis.
			was := linalg.mul(turn * (1 / h.from_turn), linalg.normalize0(h.from[knee] - h.from[hip]))
			to := linalg.normalize0(knees - along * 0.1 - seat)
			add(pins, &n, knee, haul_over(joint, linalg.normalize0(was + (to - was) * in_), -along, linalg.length(rest[knee] - rest[hip]), min(c.position.y + LIMP_RADIUS[knee], h.from[knee].y)))
		}
		return
	}
	// Over the right shoulder on his belly: legs before him, chest and arms down his back.
	in_ := blend_weight(h.since, HAUL_HEAVE)
	r, neck := haul_bone(c, "RightArm"), haul_bone(c, "Neck")
	// Which way he faces his hips say: his shoulders swing round when he bends.
	aside := haul_bone(c, "LeftUpLeg") - haul_bone(c, "RightUpLeg")
	aside.y = 0
	aside = linalg.normalize0(aside)
	front := linalg.cross(aside, [3]f32{0, 1, 0})
	seat := neck + (r - neck) * 0.62 + {0, 0.17, 0} + front * 0.03
	if h.leaving {
		// Down his front, feet first: the chest comes up off his back and over the shoulder. Then
		// on to the ground before him, seat first, head to his left, a hand behind the back: set
		// on his feet he would fold up over his own knees.
		t := c.player.time / h.way.let_go
		down, lay := blend_weight(t, 0.6), blend_weight(t - 0.4, 0.6) if t > 0.4 else 0
		up, back := [3]f32{0, 1, 0}, linalg.normalize0(aside + front * 0.1) // he falls back that way
		here := haul_bone(c, "Hips")
		before := [3]f32{here.x, c.position.y + 0.55, here.z} + front * 0.5 - aside * 0.12
		there := [3]f32{here.x, c.position.y + 0.14, here.z} + front * 0.62 - aside * 0.1
		at := h.from[.Hips] + (before - h.from[.Hips]) * down + front * math.sin(down * math.PI) * 0.12
		at += (there - at) * lay
		turn := quaternion128(linalg.quaternion_slerp(h.from_turn, limp_turn(linalg.cross(up, -back), -back), down))
		tilt := lay * 1.45
		turn = quaternion128(linalg.quaternion_angle_axis_f32(tilt, linalg.cross(up, back))) * turn
		for point in ([4]Limp_Point{.Hips, .Left_Hip, .Right_Hip, .Belly}) {
			add(pins, &n, point, at + linalg.mul(turn, rest[point] - rest[.Hips]))
		}
		// Chest and thighs, from how they hung on the pelvis to upright, and from there down.
		up_ := blend_weight(t, 0.55)
		was := linalg.quaternion_inverse(h.from_turn)
		hung := linalg.mul(was, h.from[.Chest] - h.from[.Hips])
		sits := rest[.Chest] - rest[.Hips]
		chest := at + linalg.mul(turn, linalg.normalize0(hung + (sits - hung) * up_) * math.lerp(linalg.length(hung), linalg.length(sits) * 0.98, up_))
		add(pins, &n, .Chest, chest)
		add(pins, &n, .Breastbone, chest + linalg.mul(turn, linalg.mul(was, h.from[.Breastbone] - h.from[.Chest]) * (1 - up_) + (rest[.Breastbone] - rest[.Chest]) * up_))
		// He sits in the air and stays sitting on the way down, or his feet would get stuck under him.
		bent, out := 1.25 + lay * 0.4, 0.8 + lay * 0.8 + 0.4 * math.sin(lay * math.PI)
		thigh := -up * math.cos(bent) - back * math.sin(bent)
		shin := -up * math.cos(out) - back * math.sin(out)
		legs := [2][3]Limp_Point{{.Left_Hip, .Left_Knee, .Left_Ankle}, {.Right_Hip, .Right_Knee, .Right_Ankle}}
		for leg, k in legs {
			joint := pins[1 + k].target
			for part, to in ([2][3]f32{thigh, shin}) {
				a, b := leg[to], leg[to + 1]
				is := linalg.mul(turn * was, linalg.normalize0(h.from[b] - h.from[a]))
				joint += linalg.normalize0(is + (part - is) * up_) * linalg.length(rest[b] - rest[a])
				add(pins, &n, b, joint)
			}
		}
		animator_hold(c, .Left_Hand, chest - linalg.mul(turn, [3]f32{0, 0, 0.1}), lay)
		animator_hold(c, .Right_Hand, at + front * 0.12 * (1 - lay) + {0, -0.1 * (1 - lay), 0}, 1)
		return
	}
	turn := haul_round(h.from_turn, linalg.normalize0(-front + [3]f32{0, -0.45, 0}), -1, in_)
	at := h.from[.Hips] + (seat - h.from[.Hips]) * in_
	at.y += math.sin(in_ * math.PI) * 0.06
	for point in ([4]Limp_Point{.Hips, .Left_Hip, .Right_Hip, .Belly}) {
		add(pins, &n, point, at + linalg.mul(turn, rest[point] - rest[.Hips]))
	}
	// His right arm round the legs.
	legs := h.body.limp.p
	thigh := (legs[.Left_Hip] * 0.35 + legs[.Left_Knee] * 0.65 + legs[.Right_Hip] * 0.35 + legs[.Right_Knee] * 0.65) * 0.5
	animator_hold(c, .Right_Hand, thigh + front * 0.09, in_)
	// The left one steadies it too, but for when he stands or walks with it.
	h.both = clamp(h.both + dt * (-2.5 if c.player.set.chains[c.player.chain].states[c.player.state].loop else 2.5), 0, 1)
	animator_hold(c, .Left_Hand, thigh + front * 0.11 + {0, 0.16, 0} + aside * 0.08, in_ * h.both)
	return
}

// The body's turn on its way from `from` to lying with its head end towards `to` and its belly
// up (+1) or down (-1). The shortest turn may swing him upright and over; this one goes round
// level, the way it is nearer, and rolls him meanwhile.
@(private = "file")
haul_round :: proc(from: quaternion128, to: [3]f32, belly_up, t: f32) -> quaternion128 {
	up0 := linalg.mul(from, [3]f32{0, 1, 0}) // hips to chest
	yaw0, yaw1 := math.atan2(up0.x, up0.z), math.atan2(to.x, to.z)
	yaw := yaw0 + wrap_angle(yaw1 - yaw0) * t
	tilt := math.lerp(math.asin(clamp(up0.y, -1, 1)), math.asin(clamp(to.y, -1, 1)), t)
	up := [3]f32{math.sin(yaw) * math.cos(tilt), math.sin(tilt), math.cos(yaw) * math.cos(tilt)}
	between :: proc(a, b: [3]f32) -> quaternion128 {return quaternion128(linalg.quaternion_between_two_vector3_f32(a, b))}
	// How far he is to be rolled is settled at the far end, and half a turn always goes the same
	// way round: decided afresh every frame, it could change its mind.
	belly := linalg.mul(between(up0, to) * from, [3]f32{0, 0, 1})
	sky := [3]f32{0, belly_up, 0}
	want := linalg.normalize0(sky - to * linalg.dot(sky, to))
	roll := math.atan2(linalg.dot(linalg.cross(belly, want), to), linalg.dot(belly, want))
	if roll < -2.6 do roll += 2 * math.PI
	return quaternion128(linalg.quaternion_angle_axis_f32(roll * t, up)) * between(up0, up) * from
}

// His arms go back to what the chain has them do.
@(private = "file")
haul_hands_off :: proc(h: ^Haul, dt: f32) {
	for &hold in h.carrier.holds do hold.weight = max(hold.weight - dt * 4, 0)
}

// What the body hangs against.
@(private = "file")
haul_capsules :: proc(h: ^Haul, out: ^[6]Capsule) -> []Capsule {
	c := h.carrier
	if h.way.by != .Shoulder || !h.heaved && !h.left do return nil
	// Taken off him his arms would catch behind the neck and whip round.
	if h.leaving && !h.left do return nil
	hips, neck := animator_hips(c), haul_bone(c, "Neck")
	out[0] = {hips, neck, 0.14}
	out[1] = {neck, haul_bone(c, "Head") + {0, 0.08, 0}, 0.1}
	out[2] = {haul_bone(c, "LeftUpLeg"), haul_bone(c, "LeftLeg"), 0.09}
	out[3] = {haul_bone(c, "RightUpLeg"), haul_bone(c, "RightLeg"), 0.09}
	out[4] = {haul_bone(c, "LeftLeg"), haul_bone(c, "LeftFoot"), 0.07}
	out[5] = {haul_bone(c, "RightLeg"), haul_bone(c, "RightFoot"), 0.07}
	return out[:]
}

// ---------------------------------------------------------------------------------
// Playing one through for the tools, into a Scene_Run: the carrier as its attacker.

HAUL_STEER :: 0.35 // radians a second, for the cues "left" and "right"

// `cues`: flags for the carrier, and "left", "right", "straight" to steer him. `victim_from`:
// chain and state the body falls in.
haul_record :: proc(r: ^Scene_Run, set: ^Chain_Set, haul: int, rig: ^Rig, cues: []Scene_Cue, victim_from: [2]int, seed: u64 = 1) {
	scene_run_destroy(r)
	w := &set.hauls[haul]
	both: [Role]Animator
	for &a, role in both {
		a = Animator{rig = rig, chains = set, seed = seed + u64(role)}
		from := victim_from if role == .Victim else w.before
		animator_play_chain(&a, from[0])
		if from[1] >= 0 {
			a.player.state = from[1]
			a.player.clip = chain_pick(&a.player, chain_current(&a.player), -1)
		}
	}
	man, body := &both[.Attacker], &both[.Victim]
	record :: proc(r: ^Scene_Run, both: [Role]Animator, time: f32) {
		append(&r.steps, both)
		append(&r.times, time)
	}
	// He waits until the other one lies still.
	fallen := body^
	lead := 0
	for lead < 10 * SCENE_LEAD && !animator_finished(&fallen) {
		animator_update(&fallen, RUN_DT)
		lead += 1
	}
	lead += SCENE_LEAD / 5
	spot, yaw := haul_spot(set, haul, man, &fallen)
	turn := yaw + 0.25
	man.yaw = turn
	man.position = {spot.x + 0.2, body.position.y, spot.z - 0.15}
	for _ in 0 ..< lead {
		record(r, both, -1)
		for &a in both do animator_update(&a, RUN_DT)
	}
	r.first = len(r.steps)
	h: Haul
	if !haul_start(&h, set, haul, man, body) do return
	next, steer := 0, f32(0)
	rest := SCENE_TAIL / 2
	on := true
	for rest > 0 && len(r.steps) < RUN_MAX_STEPS {
		record(r, both, f32(len(r.steps) - r.first) * RUN_DT if on else -1)
		now := f32(len(r.steps) - r.first) * RUN_DT
		for next < len(cues) && cues[next].time <= now {
			switch cues[next].what {
			case "left":     steer = HAUL_STEER
			case "right":    steer = -HAUL_STEER
			case "straight": steer = 0
			case:            chain_fire(&man.player, cues[next].what)
			}
			next += 1
		}
		man.yaw += steer * RUN_DT
		if on do on = haul_update(&h, RUN_DT)
		else {
			for &a in both do animator_update(&a, RUN_DT)
			rest -= 1
		}
	}
}
