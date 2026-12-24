package anim

// Scenes: two characters in clips recorded together (a takedown, a throw, tying someone
// up), started by one call, on one clock, standing to each other as the actors did.
//
//   "scenes": {
//     "shoulder_throw": {
//       "attacker": { "clip": "stand_unarmed_shoulder_throw_attacker", "then": "@commando_crouch",
//                     "from": "@commando_crouch.idle" },
//       "victim":   { "clip": "stand_unarmed_shoulder_throw_victim", "from": "@guard_idle" },
//       "start": 1.4,
//       "contacts": [ { "hold": "attacker.left_hand", "on": "victim.RightHand", "from": 1.75, "to": 3.7 } ],
//       "events": { "slam": 3.4 }
//     }
//   }
//
// attacker, victim   clip  the role's clip. Both must be equally long.
//                    at    [x, z], metres, and "facing", degrees: move and turn this
//                          role's whole clip on the stage. Not needed for clips captured
//                          together and exported in one shared space, which keep where
//                          the actors stood; for pairs that were centred one by one.
//                    then  what follows, like a transition's "to" (default "done", which
//                          holds the last pose). His heading settles in the last second so
//                          that chain's first pose faces the way his body does (clip_lead_into).
//                    from  what he does before, for the sandbox and chaincheck only: what
//                          the actor was doing as the clip starts (chaincheck prints both
//                          speeds). A running start wants a run before it.
//                    lies  (victim) seconds of the recording he goes on lying the way he fell,
//                          until he is touched: his clip takes over there. The stage is laid
//                          along his body, from the hips to the head, on his back or not.
//                          Start the scene once he lies still.
//                    to_ground  (victim) recorded on a bed: the further down he comes the
//                          more he is lowered, so that he ends, or starts, on the ground.
//                          Contacts on "victim" without a bone say when the hands are on
//                          him: the attacker reaches that much deeper (clip_reach_down).
// carried            "after": he is in the attacker's arms when it ends (anim/carry.odin).
//                    "before": he is as it starts, and the stage is laid round the attacker.
// held               true: "after", he isn't in his arms but on his feet before him, a hostage.
// speed              how fast to play the recording (default 1).
// reverse            play it backwards: laying a man down becomes picking him up. All the
//                    seconds stay those of the recording, so both scenes share them.
// start, end         seconds of the recording to use (default all of it).
// blend              crossfade into the clips (default 0.25 s).
// settle             seconds the attacker takes to slip onto his spot (default 0.35).
// contacts           a hand or foot ("left_hand", "right_hand", "left_foot", "right_foot")
//                    held on a bone of the other one by IK, "from" - "to" in seconds of
//                    the recording, "gap" metres off the bone (default 0.08). On "victim"
//                    with no bone, see "to_ground".
// events             named moments, seconds of the recording, for sounds and damage
//                    (scene_event).
//
// The loader makes a chain of the scene's name with the states "attacker" and "victim",
// and copies of the clips for them, so everything a chain can do works on them.
//
// The victim stays where he is and the stage is laid around him: he doesn't know yet. The
// attacker is moved and turned onto his spot while the clip starts, so he has to be near
// it: scene_distance says how near.
//
//   play: anim.Scene_Play
//   if d, turn := anim.scene_distance(chains, i, &commando, &guard); d < 0.6 && abs(turn) < 0.8 {
//       anim.scene_start(&play, chains, i, &commando, &guard)
//   }
//   // every frame, instead of animator_update for these two while it is on:
//   if !anim.scene_update(&play, dt) { /* both are on their own again */ }

import "core:math"
import "core:math/linalg"
import "core:strings"

Role :: enum {
	Attacker,
	Victim,
}
ROLE_NAMES := [Role]string{.Attacker = "attacker", .Victim = "victim"}
LIMB_NAMES := [Limb]string{.Left_Hand = "left_hand", .Right_Hand = "right_hand", .Left_Foot = "left_foot", .Right_Foot = "right_foot"}

Scene :: struct {
	name:     string,
	chain:    int, // the chain made for it, states below
	roles:    [Role]Scene_Role,
	blend:    f32,
	settle:   f32,
	duration: f32,
	carried:  Scene_Carried,
	held:     bool, // carried after, on his own feet: a hostage
	lies:     f32,   // the victim's clip takes over here, 0 at once
	contacts: []Scene_Contact, // times from the scene's start
	events:   []Scene_Event,
}

Scene_Carried :: enum u8 {
	No,
	Before, // the victim is in the attacker's arms as it starts
	After,  // and when it ends
}

Scene_Role :: struct {
	state:  int,
	clip:   int,
	spot:   [2]f32, // where the body starts on the stage, metres of the recording (x, z)
	facing: f32,    // the character's heading on the stage at the start, radians
	before: [2]int, // chain, state he usually comes from; -1 for none
}

Scene_Contact :: struct {
	role:     Role, // whose limb
	limb:     Limb,
	on:       string, // the other one's bone; "" for all of him, see "to_ground"
	from, to: f32,
	gap:      f32,
}

Scene_Event :: struct {
	name: string,
	time: f32,
}

// Seconds a contact's hold eases in before it and out after it.
CONTACT_RAMP :: 0.12
// And one that only follows how far he was lowered: the hand is on its way already.
SINK_RAMP :: 0.6

LIES_ABOVE :: 0.03 // metres the lowest bone of someone lying is over the ground

// Lower the clip as its hips come down, so that where they are lowest the body lies on the
// ground and not on a bed. Returns by how much at each frame, metres.
clip_to_ground :: proc(c: ^Clip, allocator := context.allocator) -> (sink: []f32) {
	hips := find_clip_bone(c^, "Hips")
	if hips < 0 do return
	nb := len(c.bones)
	low, high, at := max(f32), min(f32), 0
	for f in 0 ..< c.frame_count {
		h := c.frames[f * nb + hips].t.y
		if h < low do low, at = h, f
		high = max(high, h)
	}
	if high - low < 0.1 do return
	lowest := max(f32)
	for b in 0 ..< nb do lowest = min(lowest, c.frames[at * nb + b].t.y)
	bed := max(lowest - LIES_ABOVE, 0)
	sink = make([]f32, c.frame_count, allocator)
	for f in 0 ..< c.frame_count {
		sink[f] = bed * (high - c.frames[f * nb + hips].t.y) / (high - low)
		for b in 0 ..< nb do c.frames[f * nb + b].t.y -= sink[f]
	}
	return
}

// A role's copy of its clip: the part from frame `first` to `last`, moved so the body
// starts over the root and, if it starts facing away, turned to face forward; a clip that
// ends facing another way turns the character (clip_extract_turn). Returns where that
// puts the character on the stage the clip was recorded on.
@(private)
scene_clip :: proc(src: Clip, name: string, first, last: int, reverse: bool, allocator := context.allocator) -> (c: Clip, spot: [2]f32, facing: f32) {
	t := TUNE_DEFAULT
	t.trim = {first, last}
	c = clip_tuned(src, t, nil, allocator)
	delete(c.name, allocator)
	c.name = clone_string(name, allocator)
	c.loop = .Once
	if reverse do clip_reverse(&c)
	from := src.root_motion[last if reverse else first]
	hips := find_clip_bone(c, "Hips")
	if hips < 0 do return
	at := c.frames[hips].t
	for &p in c.frames do p.t -= {at.x, 0, at.z}
	// And the rest pose: CMU's has it where the actor stood, and retargeting takes that off again.
	rest := c.bones[hips].rest.t
	for &b in c.bones do b.rest.t -= {rest.x, 0, rest.z}
	spot = {from.x + at.x, from.z + at.z}
	if f, ok := clip_facing(c, 0); ok && abs(f) > math.PI / 2 {
		clip_turn_by(&c, -f)
		facing = f
	}
	if abs(clip_turn(c)) > math.PI / 3 do clip_extract_turn(&c, allocator)
	return
}

// Where a role's body and heading are on the stage at `time`: character-space metres.
scene_role_at :: proc(s: ^Scene, rig: ^Rig, role: Role, time: f32) -> (hips: [3]f32, yaw: f32) {
	r := &s.roles[role]
	rt := rig.rts[r.clip]
	t := clamp(time, 0, rt.duration)
	path, turned := root_path_at(rt, t, false)
	body := rig_to_world(rig, path) + linalg.mul(yaw_rotation(turned), rig_to_world(rig, hips_at(rt, t, false)))
	k := rt.scale * rig.scale // metres of the recording -> metres of this character
	hips = [3]f32{r.spot.x, 0, r.spot.y} * k + linalg.mul(yaw_rotation(r.facing), body)
	return hips, r.facing + turned
}

// Where a bone of his is then. bone < 0: the ground under him.
scene_role_bone :: proc(s: ^Scene, rig: ^Rig, role: Role, time: f32, bone: int) -> [3]f32 {
	r := &s.roles[role]
	rt := rig.rts[r.clip]
	t := clamp(time, 0, rt.duration)
	hips, yaw := scene_role_at(s, rig, role, t)
	if bone < 0 do return {hips.x, 0, hips.z}
	return hips + linalg.mul(yaw_rotation(yaw), rig_to_world(rig, key_bone(rt, frame_at(rt, t, false), bone) - hips_at(rt, t, false)))
}

REACH_FULL :: 0.98 // of his arms' length he stretches them to
LEAN_MAX   :: 40   // degrees he bends his back deeper than he did

// Bring a clip's hands down by lower[f] metres at frame f, straight down: the arms stretch
// for it, and when they can't, the back bends, just as far as the arms need.
clip_reach_down :: proc(c: ^Clip, lower: []f32) {
	Arm :: struct {
		shoulder, elbow, hand: int,
		upper, fore:           []bool, // what moves with each part
	}
	nb := len(c.bones)
	hanging_on :: proc(c: ^Clip, joint: int) -> []bool {
		out := make([]bool, len(c.bones), context.temp_allocator)
		for &o, b in out do for p := b; p >= 0; p = c.bones[p].parent do if p == joint do o = true
		return out
	}
	turn :: proc(pose: []Pose, joint: int, moves: []bool, q: quaternion128) {
		pivot := pose[joint].t
		for &p, b in pose do if moves[b] {
			p.t = pivot + linalg.mul(q, p.t - pivot)
			p.r = q * p.r
		}
	}
	arms: [2]Arm
	for side, k in ([2]string{"Left", "Right"}) {
		a := &arms[k]
		a.shoulder = find_clip_bone(c^, concat(side, "Arm"))
		a.elbow = find_clip_bone(c^, concat(side, "ForeArm"))
		a.hand = find_clip_bone(c^, concat(side, "Hand"))
		if min(a.shoulder, a.elbow, a.hand) < 0 do return
		a.upper, a.fore = hanging_on(c, a.shoulder), hanging_on(c, a.elbow)
	}
	hip_l, hip_r := find_clip_bone(c^, "LeftUpLeg"), find_clip_bone(c^, "RightUpLeg")
	spine: [3]int
	back: [3][]bool
	for name, k in ([3]string{"Spine", "Spine1", "Spine2"}) {
		spine[k] = find_clip_bone(c^, name)
		if spine[k] < 0 do return
		back[k] = hanging_on(c, spine[k])
	}
	if min(hip_l, hip_r) < 0 do return

	bent := make([]Pose, nb, context.temp_allocator)
	for want, f in lower {
		if want < 1e-3 || f >= c.frame_count do continue
		pose := c.frames[f * nb:(f + 1) * nb]
		axis := pose[hip_l].t - pose[hip_r].t // from his right to his left: turning about it bends him forward
		axis.y = 0
		if linalg.length(axis) < 1e-4 do continue
		axis = linalg.normalize(axis)
		target := [2][3]f32{pose[arms[0].hand].t - {0, want, 0}, pose[arms[1].hand].t - {0, want, 0}}
		// The least bend that lets both arms reach.
		for step in 0 ..= LEAN_MAX {
			copy(bent, pose)
			q := quaternion128(linalg.quaternion_angle_axis_f32(math.to_radians(f32(step)) / 3, axis))
			for joint, k in spine do turn(bent, joint, back[k], q)
			short := false
			for a, k in arms {
				arm := linalg.length(bent[a.elbow].t - bent[a.shoulder].t) + linalg.length(bent[a.hand].t - bent[a.elbow].t)
				if linalg.length(target[k] - bent[a.shoulder].t) > arm * REACH_FULL do short = true
			}
			if !short do break
		}
		// The arms to where the hands belong, the elbows on the side they were on. The hands
		// keep the way they were turned.
		for a, k in arms {
			s, e, h := bent[a.shoulder].t, bent[a.elbow].t, bent[a.hand].t
			l1, l2 := linalg.length(e - s), linalg.length(h - e)
			d := target[k] - s
			far := clamp(linalg.length(d), abs(l1 - l2) + 1e-3, (l1 + l2) * 0.999)
			dir := linalg.normalize(d)
			side := e - s
			side -= dir * linalg.dot(side, dir)
			if linalg.length(side) < 1e-4 do continue
			side = linalg.normalize(side)
			along := (l1 * l1 - l2 * l2 + far * far) / (2 * far)
			elbow := s + dir * along + side * math.sqrt(max(l1 * l1 - along * along, 0))
			hand := pose[a.hand].r
			turn(bent, a.shoulder, a.upper, between(e - s, elbow - s))
			turn(bent, a.elbow, a.fore, between(bent[a.hand].t - bent[a.elbow].t, s + dir * far - elbow))
			turn(bent, a.hand, hanging_on(c, a.hand), hand * (1 / bent[a.hand].r))
		}
		copy(pose, bent)
	}
}

@(private = "file")
concat :: proc(a, b: string) -> string {
	out := make([]u8, len(a) + len(b), context.temp_allocator)
	copy(out, a)
	copy(out[len(a):], b)
	return string(out)
}

// The turn that takes the direction a to b.
@(private = "file")
between :: proc(a, b: [3]f32) -> quaternion128 {
	return quaternion128(linalg.quaternion_between_two_vector3_f32(linalg.normalize(a), linalg.normalize(b)))
}

Scene_Play :: struct {
	scene:     ^Scene,
	actors:    [Role]^Animator,
	on:        [Role]bool, // still in the scene
	waiting:   bool,       // for crossfades that were still running at scene_start
	lying:     bool,       // the victim still lies as he fell (Scene.lies)
	time:      f32,
	prev:      f32,
	stage:     [3]f32,     // the stage's origin in the world
	stage_yaw: f32,
	was:       [Role][3]f32, // each one's body at the start, world, and how it was moving (metres a second)
	moving:    [Role][3]f32,
	off_yaw:   [Role]f32,    // how far he was turned from the scene's heading
	held:      [Role]bit_set[Limb],
}

scene_find :: proc(set: ^Chain_Set, name: string) -> int {
	for s, i in set.scenes do if s.name == name do return i
	return -1
}

// The stage laid around the victim: his body where it is, his heading as it is. If he lies
// there, along his body. If he is carried, around the one who carries him.
@(private)
scene_stage :: proc(s: ^Scene, attacker, victim: ^Animator) -> (stage: [3]f32, yaw: f32) {
	a, role := victim, Role.Victim
	if s.carried == .Before do a, role = attacker, .Attacker
	hips, heading := scene_role_at(s, a.rig, role, 0)
	yaw = a.yaw - heading
	if s.lies > 0 {
		head := model_bone(a.rig.skel, "Head")
		now := animator_bone(a, head) - animator_hips(a)
		then := scene_role_bone(s, a.rig, role, 0, head) - hips
		yaw = math.atan2(now.x, now.z) - math.atan2(then.x, then.z)
	}
	stage = animator_hips(a) - linalg.mul(yaw_rotation(yaw), hips)
	stage.y = a.position.y
	return
}

// How far the attacker is from the spot the scene starts him on, metres, and how far he
// would have to turn, radians. For deciding whether to offer the scene.
scene_distance :: proc(set: ^Chain_Set, scene: int, attacker, victim: ^Animator) -> (distance, turn: f32) {
	s := &set.scenes[scene]
	stage, yaw := scene_stage(s, attacker, victim)
	hips, heading := scene_role_at(s, attacker.rig, .Attacker, 0)
	d := stage + linalg.mul(yaw_rotation(yaw), hips) - animator_hips(attacker)
	return math.sqrt(d.x * d.x + d.z * d.z), wrap_angle(yaw + heading - attacker.yaw)
}

// Where to walk to for it: the attacker's spot and heading in the world.
scene_spot :: proc(set: ^Chain_Set, scene: int, attacker, victim: ^Animator) -> (position: [3]f32, yaw: f32) {
	s := &set.scenes[scene]
	stage, stage_yaw := scene_stage(s, attacker, victim)
	hips, heading := scene_role_at(s, attacker.rig, .Attacker, 0)
	position = stage + linalg.mul(yaw_rotation(stage_yaw), [3]f32{hips.x, 0, hips.z})
	return position, wrap_angle(stage_yaw + heading)
}

// Start a scene on two characters. A crossfade either is in finishes first, quickly.
// From here on call scene_update for both instead of animator_update.
scene_start :: proc(play: ^Scene_Play, set: ^Chain_Set, scene: int, attacker, victim: ^Animator) {
	play^ = Scene_Play{scene = &set.scenes[scene], actors = {.Attacker = attacker, .Victim = victim}, waiting = true}
}

@(private)
scene_begin :: proc(play: ^Scene_Play) {
	s := play.scene
	play.waiting = false
	play.time, play.prev = 0, -1
	play.stage, play.stage_yaw = scene_stage(s, play.actors[.Attacker], play.actors[.Victim])
	play.lying = s.lies > 0
	for a, role in play.actors {
		r := &s.roles[role]
		_, heading := scene_role_at(s, a.rig, role, 0)
		play.was[role] = animator_hips(a)
		play.off_yaw[role] = wrap_angle(a.yaw - play.stage_yaw - heading)
		play.on[role] = true
		if role == .Attacker || !play.lying do scene_enter(s, a, r)
	}
	scene_place(play)
}

// Crossfade into his part.
@(private)
scene_enter :: proc(s: ^Scene, a: ^Animator, r: ^Scene_Role) {
	if a.in_chain {
		a.player.done = false
		delta, _ := chain_take(&a.player, a.rig.rts, Transition{to_chain = s.chain, to_state = r.state, align = .Horizontal, blend = s.blend})
		a.position += linalg.mul(yaw_rotation(a.yaw), rig_to_world(a.rig, delta))
		a.player.last_exit, a.player.last_interrupt = -1, -1
	} else {
		animator_play_chain(a, s.chain)
		a.player.state = r.state
		a.player.clip = r.clip
	}
}

// He has been lying there; now he is touched. His heading becomes the recording's, whichever
// way he fell, and the pose he lay in is turned back by as much, so that nothing jumps.
@(private)
scene_touch :: proc(play: ^Scene_Play) {
	s := play.scene
	a := play.actors[.Victim]
	play.lying = false
	scene_enter(s, a, &s.roles[.Victim])
	_, heading := scene_role_at(s, a.rig, .Victim, play.time)
	yaw := wrap_angle(play.stage_yaw + heading)
	a.player.from_yaw = wrap_angle(a.yaw - yaw)
	a.player.time = play.time
	a.yaw = yaw
	play.off_yaw[.Victim] = 0
}

// Put both where the scene has them, holding hands and all.
@(private)
scene_place :: proc(play: ^Scene_Play) {
	s := play.scene
	// From where he was and how he moved into the recording's path: he may stand while the
	// actor was already running.
	in_ := blend_weight(play.time, s.settle)
	for a, role in play.actors {
		if !play.on[role] || role == .Victim && play.lying do continue
		hips, heading := scene_role_at(s, a.rig, role, play.time)
		a.yaw = wrap_angle(play.stage_yaw + heading + play.off_yaw[role] * (1 - in_))
		want := play.stage + linalg.mul(yaw_rotation(play.stage_yaw), hips)
		if in_ < 1 {
			own := play.was[role] + play.moving[role] * play.time
			want = own + (want - own) * in_
		}
		body := animator_hips(a) - a.position
		a.position.x = want.x - body.x
		a.position.z = want.z - body.z
		// Out of his arms: down from wherever they held him.
		if s.carried == .Before && role == .Victim do a.position.y = play.stage.y + (play.was[role].y - body.y - play.stage.y) * (1 - in_)
	}
	for a, role in play.actors {
		now: bit_set[Limb]
		if play.on[role] do for c in s.contacts {
			if c.role != role || c.on == "" do continue
			w := contact_weight(c, play.time)
			if w <= 0 do continue
			target, ok := scene_target(play, c)
			if !ok do continue
			animator_hold(a, c.limb, target, w)
			now += {c.limb}
		}
		for limb in play.held[role] - now do animator_hold(a, limb, {}, 0)
		play.held[role] = now
	}
}

contact_weight :: proc(c: Scene_Contact, time: f32) -> f32 {
	ramp: f32 = CONTACT_RAMP if c.on != "" else SINK_RAMP
	if time < c.from do return blend_weight(time - (c.from - ramp), ramp) if time > c.from - ramp else 0
	if time > c.to do return 1 - blend_weight(time - c.to, ramp)
	return 1
}

// Where a contact's hand or foot goes: `gap` off the other one's bone, on the side it
// comes from. World metres.
scene_target :: proc(play: ^Scene_Play, c: Scene_Contact) -> (target: [3]f32, ok: bool) {
	mine, other := play.actors[c.role], play.actors[.Victim if c.role == .Attacker else .Attacker]
	on := model_bone(other.rig.skel, c.on)
	if on < 0 do return {}, false
	bone := animator_bone(other, on)
	d := animator_bone(mine, model_bone(mine.rig.skel, LIMB_END_BONES[c.limb])) - bone
	l := linalg.length(d)
	if l < 1e-4 do return bone, true
	return bone + d * (min(l, c.gap) / l), true
}

// The bones IK moves for a limb (limbs.odin): the wrist, the ankle.
LIMB_END_BONES := [Limb]string{.Left_Hand = "LeftHand", .Right_Hand = "RightHand", .Left_Foot = "LeftFoot", .Right_Foot = "RightFoot"}

// A bone in world metres, as animated (without holds and ground).
animator_bone :: proc(a: ^Animator, bone: int) -> [3]f32 {
	if bone < 0 do return a.position
	if a.limp.on do return limp_bone(a, bone)
	local: [3]f32
	if a.in_chain {
		local = pose_bone(&a.player, a.rig.rts, bone)
	} else {
		rt := a.rig.rts[a.clip]
		local = key_bone(rt, frame_at(rt, a.time, a.loop), bone)
	}
	return a.position + linalg.mul(yaw_rotation(a.yaw), rig_to_world(a.rig, local))
}

// Advance both characters. They leave the scene one by one, when they go on to what
// follows, die or are interrupted; false once neither is in it any more. Keep calling
// animator_update on them yourself from then on.
scene_update :: proc(play: ^Scene_Play, dt: f32) -> bool {
	if play.scene == nil do return false
	if play.waiting {
		busy := false
		for a, role in play.actors {
			from := animator_hips(a)
			animator_step(a, dt)
			play.moving[role] = (animator_hips(a) - from) / max(dt, 1e-4)
			if a.in_chain && a.player.from_clip >= 0 {
				a.player.blend_time = min(a.player.blend_time + dt * (HURRY - 1), a.player.blend_len)
				busy = true
			}
		}
		if !busy do scene_begin(play)
		return true
	}
	play.prev = play.time
	play.time += dt
	any := play.lying
	for a, role in play.actors {
		animator_step(a, dt)
		if !play.on[role] || role == .Victim && play.lying do continue
		p := &a.player
		play.on[role] = a.in_chain && p.chain == play.scene.chain && p.state == play.scene.roles[role].state
		if play.on[role] do p.time = min(play.time, a.rig.rts[p.clip].duration) // one clock
		if play.on[role] && !p.done do any = true
	}
	if play.lying && play.time >= play.scene.lies do scene_touch(play)
	scene_place(play)
	if !any do play.scene = nil
	return any
}

// Whether the named event happened in the last scene_update.
scene_event :: proc(play: ^Scene_Play, name: string) -> bool {
	if play.scene == nil || play.waiting do return false
	for e in play.scene.events do if e.name == name do return e.time > play.prev && e.time <= play.time
	return false
}

// ---------------------------------------------------------------------------------
// Playing one through for the tools.

// Two characters over time: what they do before (SCENE_LEAD, "from"), the scene,
// and a while after. When it starts the attacker is `off` metres (his right, forward) and
// `off_yaw` radians from his spot, as in a game, and he got there on his own feet.
Scene_Run :: struct {
	steps:    [dynamic][Role]Animator, // RUN_DT apart
	times:    [dynamic]f32,            // the scene's time at each, -1 before and after
	first:    int,                     // the scene's first step
}

SCENE_LEAD :: 150 // steps before the scene, 2.5 s
SCENE_TAIL :: 120 // and after it

scene_run_destroy :: proc(r: ^Scene_Run) {
	delete(r.steps)
	delete(r.times)
	r^ = {}
}

// What happens after a scene, for the tools: a flag for the attacker (and for the hostage he
// has), "victim.<flag>" for the victim, or the name of a scene that begins with him carrying him.
Scene_Cue :: struct {
	time: f32, // from the start of the run, seconds
	what: string,
}

// `victim_from`: chain and state he comes from instead of the file's "from".
scene_record :: proc(r: ^Scene_Run, set: ^Chain_Set, scene: int, rig: ^Rig, off: [2]f32 = {0.25, -0.35}, off_yaw: f32 = 0.35, seed: u64 = 1, cues: []Scene_Cue = nil, victim_from := [2]int{-1, -1}) {
	scene_run_destroy(r)
	s := &set.scenes[scene]
	both: [Role]Animator
	for &a, role in both {
		a = Animator{rig = rig, chains = set, seed = seed + u64(role)}
		before := s.roles[role].before
		if role == .Victim && victim_from[0] >= 0 do before = victim_from
		if before[0] >= 0 {
			animator_play_chain(&a, before[0])
			a.player.state = before[1]
			a.player.clip = chain_pick(&a.player, chain_current(&a.player), -1)
		} else {
			animator_play_clip(&a, s.roles[role].clip, loop = false)
		}
	}
	attacker, victim := &both[.Attacker], &both[.Victim]
	record :: proc(r: ^Scene_Run, both: [Role]Animator, time: f32) {
		append(&r.steps, both)
		append(&r.times, time)
	}
	carry: Carry
	// The lead: what each did before. Played once to see where that takes them, so the
	// attacker can start out from where it takes him to his spot, give or take; from there
	// nobody is moved but by his own steps.
	lead := SCENE_LEAD if s.roles[.Attacker].before[0] >= 0 && s.roles[.Victim].before[0] >= 0 else 0
	// Someone to be picked up has to be lying still first.
	if s.lies > 0 && lead > 0 {
		falls := victim^
		for n in 0 ..< 10 * SCENE_LEAD {
			if animator_finished(&falls) || falls.in_chain && chain_current(&falls.player).loop do break
			animator_update(&falls, RUN_DT)
			lead = max(lead, n + SCENE_LEAD / 5)
		}
	}
	if s.carried == .Before {
		carry_start_as_in(&carry, set, scene, attacker, victim)
	} else {
		after := both
		for _ in 0 ..< lead do for &a in after do animator_update(&a, RUN_DT)
		spot, yaw := scene_spot(set, scene, &after[.Attacker], &after[.Victim])
		want := spot + linalg.mul(yaw_rotation(yaw), [3]f32{-off.x, 0, off.y})
		turn := wrap_angle(yaw + off_yaw - after[.Attacker].yaw)
		walked := linalg.mul(yaw_rotation(turn), animator_hips(&after[.Attacker]) - attacker.position)
		attacker.position = {want.x - walked.x, victim.position.y, want.z - walked.z}
		attacker.yaw = wrap_angle(attacker.yaw + turn)
	}
	advance :: proc(both: ^[Role]Animator, carry: ^Carry) {
		if carry.carrier != nil do carry_update(carry, RUN_DT)
		else do for &a in both do animator_update(&a, RUN_DT)
	}
	record(r, both, -1)
	for _ in 0 ..< lead {
		advance(&both, &carry)
		record(r, both, -1)
	}
	carry = {}
	play: Scene_Play
	scene_start(&play, set, scene, attacker, victim)
	for scene_update(&play, RUN_DT) {
		if !play.waiting && r.first == 0 do r.first = len(r.steps)
		record(r, both, play.time if !play.waiting else -1)
		if len(r.steps) > RUN_MAX_STEPS do break
	}
	if s.carried == .After do carry_start(&carry, attacker, victim, s.held)

	next := 0
	rest, patience := SCENE_TAIL, 8 * SCENE_TAIL
	for rest > 0 && len(r.steps) < RUN_MAX_STEPS {
		record(r, both, -1)
		now := f32(len(r.steps)) * RUN_DT
		for next < len(cues) && cues[next].time <= now {
			cue := cues[next].what
			next += 1
			if i := scene_find(set, cue); i < 0 {
				if strings.has_prefix(cue, "victim.") do chain_fire(&victim.player, cue[len("victim."):])
				else if carry.carrier != nil do carry_fire(&carry, cue)
				else do chain_fire(&attacker.player, cue)
			} else if set.scenes[i].carried == .Before && carry.carrier != nil {
				carry = {}
				scene_start(&play, set, i, attacker, victim)
			}
		}
		if play.scene != nil do scene_update(&play, RUN_DT)
		else do advance(&both, &carry)
		if play.scene != nil || next < len(cues) do continue
		// And on until whoever falls, gets up or lets go has done so.
		busy := false
		if carry.carrier == nil do for &a in both do busy |= a.in_chain && !a.player.done && !chain_current(&a.player).loop
		if busy && patience > 0 do patience -= 1
		else do rest -= 1
	}
}

scene_run_duration :: proc(r: ^Scene_Run) -> f32 {
	return f32(max(len(r.steps) - 1, 0)) * RUN_DT
}
