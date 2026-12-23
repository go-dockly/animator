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
// start, end         seconds of the recording to use (default all of it).
// blend              crossfade into the clips (default 0.25 s).
// settle             seconds the attacker takes to slip onto his spot (default 0.35).
// contacts           a hand or foot ("left_hand", "right_hand", "left_foot", "right_foot")
//                    held on a bone of the other one by IK, "from" - "to" in seconds of
//                    the recording, "gap" metres off the bone (default 0.08).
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
	contacts: []Scene_Contact, // times from the scene's start
	events:   []Scene_Event,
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
	on:       string, // the other one's bone
	from, to: f32,
	gap:      f32,
}

Scene_Event :: struct {
	name: string,
	time: f32,
}

// Seconds a contact's hold eases in before it and out after it.
CONTACT_RAMP :: 0.12

// A role's copy of its clip: the part from frame `first` to `last`, moved so the body
// starts over the root and, if it starts facing away, turned to face forward; a clip that
// ends facing another way turns the character (clip_extract_turn). Returns where that
// puts the character on the stage the clip was recorded on.
@(private)
scene_clip :: proc(src: Clip, name: string, first, last: int, allocator := context.allocator) -> (c: Clip, spot: [2]f32, facing: f32) {
	t := TUNE_DEFAULT
	t.trim = {first, last}
	c = clip_tuned(src, t, nil, allocator)
	delete(c.name, allocator)
	c.name = clone_string(name, allocator)
	c.loop = .Once
	hips := find_clip_bone(c, "Hips")
	if hips < 0 do return
	at := c.frames[hips].t
	for &p in c.frames do p.t -= {at.x, 0, at.z}
	spot = {src.root_motion[first].x + at.x, src.root_motion[first].z + at.z}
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

Scene_Play :: struct {
	scene:     ^Scene,
	actors:    [Role]^Animator,
	on:        [Role]bool, // still in the scene
	waiting:   bool,       // for crossfades that were still running at scene_start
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

// The stage laid around the victim: his body where it is, his heading as it is.
@(private)
scene_stage :: proc(s: ^Scene, victim: ^Animator) -> (stage: [3]f32, yaw: f32) {
	hips, heading := scene_role_at(s, victim.rig, .Victim, 0)
	yaw = victim.yaw - heading
	stage = animator_hips(victim) - linalg.mul(yaw_rotation(yaw), hips)
	stage.y = victim.position.y
	return
}

// How far the attacker is from the spot the scene starts him on, metres, and how far he
// would have to turn, radians. For deciding whether to offer the scene.
scene_distance :: proc(set: ^Chain_Set, scene: int, attacker, victim: ^Animator) -> (distance, turn: f32) {
	s := &set.scenes[scene]
	stage, yaw := scene_stage(s, victim)
	hips, heading := scene_role_at(s, attacker.rig, .Attacker, 0)
	d := stage + linalg.mul(yaw_rotation(yaw), hips) - animator_hips(attacker)
	return math.sqrt(d.x * d.x + d.z * d.z), wrap_angle(yaw + heading - attacker.yaw)
}

// Where to walk to for it: the attacker's spot and heading in the world.
scene_spot :: proc(set: ^Chain_Set, scene: int, attacker, victim: ^Animator) -> (position: [3]f32, yaw: f32) {
	s := &set.scenes[scene]
	stage, stage_yaw := scene_stage(s, victim)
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
	play.stage, play.stage_yaw = scene_stage(s, play.actors[.Victim])
	for a, role in play.actors {
		r := &s.roles[role]
		_, heading := scene_role_at(s, a.rig, role, 0)
		play.was[role] = animator_hips(a)
		play.off_yaw[role] = wrap_angle(a.yaw - play.stage_yaw - heading)
		if a.in_chain {
			a.player.done = false
			delta := chain_take(&a.player, a.rig.rts, Transition{to_chain = s.chain, to_state = r.state, align = .Horizontal, blend = s.blend})
			a.position += linalg.mul(yaw_rotation(a.yaw), rig_to_world(a.rig, delta))
			a.player.last_exit, a.player.last_interrupt = -1, -1
		} else {
			animator_play_chain(a, s.chain)
			a.player.state = r.state
			a.player.clip = r.clip
		}
		play.on[role] = true
	}
	scene_place(play)
}

// Put both where the scene has them, holding hands and all.
@(private)
scene_place :: proc(play: ^Scene_Play) {
	s := play.scene
	// From where he was and how he moved into the recording's path: he may stand while the
	// actor was already running.
	in_ := blend_weight(play.time, s.settle)
	for a, role in play.actors {
		if !play.on[role] do continue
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
	}
	for a, role in play.actors {
		now: bit_set[Limb]
		if play.on[role] do for c in s.contacts {
			if c.role != role do continue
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
	if time < c.from do return blend_weight(time - (c.from - CONTACT_RAMP), CONTACT_RAMP) if time > c.from - CONTACT_RAMP else 0
	if time > c.to do return 1 - blend_weight(time - c.to, CONTACT_RAMP)
	return 1
}

// Where a contact's hand or foot goes: `gap` off the other one's bone, on the side it
// comes from. World metres.
scene_target :: proc(play: ^Scene_Play, c: Scene_Contact) -> (target: [3]f32, ok: bool) {
	mine, other := play.actors[c.role], play.actors[.Victim if c.role == .Attacker else .Attacker]
	on := model_bone(other.rig.model, c.on)
	if on < 0 do return {}, false
	bone := animator_bone(other, on)
	d := animator_bone(mine, model_bone(mine.rig.model, LIMB_END_BONES[c.limb])) - bone
	l := linalg.length(d)
	if l < 1e-4 do return bone, true
	return bone + d * (min(l, c.gap) / l), true
}

// The bones IK moves for a limb (limbs.odin): the wrist, the ankle.
LIMB_END_BONES := [Limb]string{.Left_Hand = "LeftHand", .Right_Hand = "RightHand", .Left_Foot = "LeftFoot", .Right_Foot = "RightFoot"}

// A bone in world metres, as animated (without holds and ground).
animator_bone :: proc(a: ^Animator, bone: int) -> [3]f32 {
	if bone < 0 do return a.position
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
			animator_update(a, dt)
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
	any := false
	for a, role in play.actors {
		animator_update(a, dt)
		if !play.on[role] do continue
		p := &a.player
		play.on[role] = a.in_chain && p.chain == play.scene.chain && p.state == play.scene.roles[role].state
		if play.on[role] do p.time = min(play.time, a.rig.rts[p.clip].duration) // one clock
		if play.on[role] && !p.done do any = true
	}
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

scene_record :: proc(r: ^Scene_Run, set: ^Chain_Set, scene: int, rig: ^Rig, off: [2]f32 = {0.25, -0.35}, off_yaw: f32 = 0.35, seed: u64 = 1) {
	scene_run_destroy(r)
	s := &set.scenes[scene]
	both: [Role]Animator
	for &a, role in both {
		a = Animator{rig = rig, chains = set, seed = seed + u64(role)}
		before := s.roles[role].before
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
	// The lead: what each did before. Played once to see where that takes them, so the
	// attacker can start out from where it takes him to his spot, give or take; from there
	// nobody is moved but by his own steps.
	lead := SCENE_LEAD if s.roles[.Attacker].before[0] >= 0 && s.roles[.Victim].before[0] >= 0 else 0
	after := both
	for _ in 0 ..< lead do for &a in after do animator_update(&a, RUN_DT)
	{
		spot, yaw := scene_spot(set, scene, &after[.Attacker], &after[.Victim])
		want := spot + linalg.mul(yaw_rotation(yaw), [3]f32{-off.x, 0, off.y})
		turn := wrap_angle(yaw + off_yaw - after[.Attacker].yaw)
		walked := linalg.mul(yaw_rotation(turn), animator_hips(&after[.Attacker]) - attacker.position)
		attacker.position = {want.x - walked.x, victim.position.y, want.z - walked.z}
		attacker.yaw = wrap_angle(attacker.yaw + turn)
	}
	record(r, both, -1)
	for _ in 0 ..< lead {
		for &a in both do animator_update(&a, RUN_DT)
		record(r, both, -1)
	}
	play: Scene_Play
	scene_start(&play, set, scene, attacker, victim)
	for scene_update(&play, RUN_DT) {
		if !play.waiting && r.first == 0 do r.first = len(r.steps)
		record(r, both, play.time if !play.waiting else -1)
		if len(r.steps) > RUN_MAX_STEPS do break
	}
	for _ in 0 ..< SCENE_TAIL {
		record(r, both, -1)
		for &a in both do animator_update(&a, RUN_DT)
	}
}

scene_run_duration :: proc(r: ^Scene_Run) -> f32 {
	return f32(max(len(r.steps) - 1, 0)) * RUN_DT
}
