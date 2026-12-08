package main

// A chain played through once at a fixed step, start to finish, and kept: one
// snapshot of the player per step, so the timeline can scrub, step and loop
// without simulating again. Flags are fired by Run_Options instead of a game: a
// loop exits after so many cycles, through the exit picked for it.
//
// While recording it also notes what's needed to judge the chain:
//   segments  one per state visited: where it starts, how long the crossfade runs,
//             the hips jump between the clips and how much of it was aligned, and
//             the largest sudden change in the hips' movement around the seam (a pop)
//   contacts  hands and feet holding still (on a rung, on the ground)
//   ladder    for chains with a "ladder" hint: rungs fitted to the climbing loop's
//             footholds; every contact is then measured against it

import "core:math"
import "core:math/linalg"
import "core:strings"
import rl "vendor:raylib"

import "anim"

RUN_DT        :: f32(1.0 / 60)
RUN_MAX_STEPS :: 60 * 60 // a chain that hasn't finished after a minute is cut there
CONTACT_SPEED :: 0.15    // m/s: slower than this, a hand or foot is holding on
CONTACT_STEPS :: 6       // and for at least this many steps

Limb :: enum {
	Left_Hand,
	Right_Hand,
	Left_Foot,
	Right_Foot,
}

LIMB_BONES := [Limb]string {
	.Left_Hand  = "LeftHand",
	.Right_Hand = "RightHand",
	.Left_Foot  = "LeftToeBase",
	.Right_Foot = "RightToeBase",
}

is_foot :: proc(l: Limb) -> bool {
	return l == .Left_Foot || l == .Right_Foot
}

Run_Step :: struct {
	player: anim.Chain_Player,
	root:   [3]f32, // model space, accumulated root movement
}

Segment :: struct {
	chain, state: int,
	first:        int,    // first step
	count:        int,    // steps
	blend:        int,    // steps of crossfade at the start
	pop:          f32,    // metres: largest sudden change of the hips' movement around the seam
	jump:         [3]f32, // world metres: hips gap between the two clips at the seam
	align:        [3]f32, // world metres: part of the gap the root moved instead
}

Contact :: struct {
	limb:         Limb,
	pos:          [3]f32, // world metres
	first, last:  int,    // steps
	chain, state: int,
	rung_dy:      f32,    // metres off the fitted rung grid (ladder chains)
	plane_dz:     f32,    // metres off the fitted ladder plane (ladder chains)
	ground:       bool,   // a foot on the floor, not on a rung
}

GROUND_HEIGHT :: 0.08 // metres: a foot hold lower than this stands on the floor

Ladder :: struct {
	ok:          bool,
	x:           f32, // centre of the ladder, world x
	foot_z:      f32, // where the feet stand on the rungs, world z
	hand_z:      f32,
	pitch:       f32, // rung spacing, metres
	foot_phase:  f32, // a rung's height as the feet see it
	hand_phase:  f32, // the same rung grid, as the hands grip it
	top:         f32,
}

Run :: struct {
	chain:    int,
	steps:    [dynamic]Run_Step,
	hips:     [dynamic][3]f32, // world metres, per step
	segments: [dynamic]Segment,
	contacts: [dynamic]Contact,
	ladder:   Ladder,
	cut:      bool, // hit RUN_MAX_STEPS
}

// How the run fires flags: per state of the chain, the cycles a loop plays before
// leaving and which of its flag exits it takes.
Run_Options :: struct {
	chain:  int,
	cycles: [dynamic]int,
	exit:   [dynamic]int,
}

run_options_reset :: proc(o: ^Run_Options, set: ^anim.Chain_Set, chain: int) {
	o.chain = chain
	n := len(set.chains[chain].states)
	resize(&o.cycles, n)
	resize(&o.exit, n)
	for i in 0 ..< n {
		o.cycles[i] = 3
		o.exit[i] = 0
	}
}

run_options_destroy :: proc(o: ^Run_Options) {
	delete(o.cycles)
	delete(o.exit)
}

run_destroy :: proc(r: ^Run) {
	delete(r.steps)
	delete(r.hips)
	delete(r.segments)
	delete(r.contacts)
	r^ = {}
}

// The flags a state can leave by, in the order its transitions list them.
state_exits :: proc(st: ^anim.State, allocator := context.temp_allocator) -> []int {
	out := make([dynamic]int, allocator)
	for t in st.next do if t.trigger == .Flag {
		dup := false
		for f in out do if f == t.flag do dup = true
		if !dup do append(&out, t.flag)
	}
	return out[:]
}

model_bone :: proc(model: rl.Model, name: string) -> int {
	for i in 0 ..< int(model.skeleton.boneCount) {
		n := strings.truncate_to_byte(string(model.skeleton.bones[i].name[:]), 0)
		if k := strings.last_index_byte(n, ':'); k >= 0 do n = n[k + 1:]
		if n == name do return i
	}
	return -1
}

// A bone's model-space position in a player's pose, blended like chain_apply.
pose_bone :: proc(p: ^anim.Chain_Player, rts: []anim.Retarget, bone: int) -> [3]f32 {
	key :: proc(rt: anim.Retarget, f: f32, bone: int) -> [3]f32 {
		last := int(rt.animation.keyframeCount) - 1
		i := clamp(int(f), 0, last)
		j := min(i + 1, last)
		a := rt.animation.keyframePoses[i][bone].translation
		b := rt.animation.keyframePoses[j][bone].translation
		return a + (b - a) * (f - f32(i))
	}
	if bone < 0 do return {}
	a, fa, b, fb, w := anim.chain_pose(p, rts)
	pa := key(rts[a], fa, bone)
	pb := key(rts[b], fb, bone)
	return pa + (pb - pa) * w
}

// Model space (root + pose) to world metres.
to_world :: proc(rt: anim.Retarget, v: [3]f32, scale: f32) -> [3]f32 {
	return linalg.mul(1 / rt.correction, v) * scale
}

run_record :: proc(r: ^Run, set: ^anim.Chain_Set, chain: int, opts: ^Run_Options, model: rl.Model, rts: []anim.Retarget, scale: f32) {
	run_destroy(r)
	r.chain = chain
	rt0 := rts[0]

	bones: [Limb]int
	for name, l in LIMB_BONES do bones[l] = model_bone(model, name)

	p: anim.Chain_Player
	anim.chain_start(&p, set, chain)
	root: [3]f32
	last_key := -1
	cycles := 0
	prev_t: f32 = 0

	for step in 0 ..< RUN_MAX_STEPS {
		append(&r.steps, Run_Step{player = p, root = root})
		append(&r.hips, to_world(rt0, root + pose_bone(&p, rts, rts[0].hips), scale))
		if p.done && p.from_clip < 0 do break
		if step == RUN_MAX_STEPS - 1 {
			r.cut = true
			break
		}

		// Fire this state's exit once it has played long enough.
		st := anim.chain_current(&p)
		key := p.chain * 1000 + p.state
		if key != last_key {
			last_key, cycles, prev_t = key, 0, 0
			p.flags = {}
		}
		exits := state_exits(st)
		if len(exits) > 0 {
			dur := rts[st.clip].duration
			fire := false
			if st.loop {
				if p.time < prev_t || p.time >= f32(cycles + 1) * dur do cycles += 1
				want := opts.cycles[p.state] if p.chain == opts.chain else 3
				fire = cycles >= want
			} else {
				fire = p.time >= dur
			}
			if fire {
				pick := opts.exit[p.state] if p.chain == opts.chain else 0
				p.flags += {exits[clamp(pick, 0, len(exits) - 1)]}
			}
		}
		prev_t = p.time
		root += anim.chain_update(&p, rts, RUN_DT)
	}

	run_segments(r, rts, scale)
	run_contacts(r, rts, bones, scale)
	run_fit_ladder(r, set, rts, scale)
}

@(private = "file")
run_segments :: proc(r: ^Run, rts: []anim.Retarget, scale: f32) {
	n := len(r.steps)
	jerk := make([]f32, n, context.temp_allocator)
	for i in 2 ..< n {
		a := r.hips[i] - r.hips[i - 1]
		b := r.hips[i - 1] - r.hips[i - 2]
		jerk[i] = linalg.length(a - b)
	}
	for i in 0 ..< n {
		p := &r.steps[i].player
		if i > 0 {
			q := &r.steps[i - 1].player
			if q.chain == p.chain && q.state == p.state {
				r.segments[len(r.segments) - 1].count += 1
				if p.from_clip >= 0 && r.segments[len(r.segments) - 1].blend == i - r.segments[len(r.segments) - 1].first {
					r.segments[len(r.segments) - 1].blend += 1
				}
				continue
			}
		}
		seg := Segment{chain = p.chain, state = p.state, first = i, count = 1}
		if i > 0 {
			rt := rts[anim.chain_current(p).clip]
			seg.jump = to_world(rt, p.last_jump, scale)
			seg.align = to_world(rt, p.last_align, scale)
			if p.from_clip >= 0 do seg.blend = 1
		}
		append(&r.segments, seg)
	}
	// The pop of a seam: around the switch and through its crossfade.
	for &s, k in r.segments {
		if k == 0 do continue
		lo := max(s.first - 2, 2)
		hi := min(s.first + s.blend + 3, n)
		for i in lo ..< hi do s.pop = max(s.pop, jerk[i])
	}
}

@(private = "file")
run_contacts :: proc(r: ^Run, rts: []anim.Retarget, bones: [Limb]int, scale: f32) {
	for limb in Limb {
		if bones[limb] < 0 do continue
		prev: [3]f32
		start := -1
		sum: [3]f32
		flush :: proc(r: ^Run, limb: Limb, start, end: int, sum: [3]f32) {
			if start < 0 || end - start < CONTACT_STEPS do return
			p := &r.steps[start].player
			append(&r.contacts, Contact{
				limb = limb, pos = sum / f32(end - start), first = start, last = end - 1,
				chain = p.chain, state = p.state,
			})
		}
		for i in 0 ..< len(r.steps) {
			s := &r.steps[i]
			w := to_world(rts[0], s.root + pose_bone(&s.player, rts, bones[limb]), scale)
			still := i > 0 && linalg.length(w - prev) / RUN_DT < CONTACT_SPEED
			if still {
				if start < 0 {
					start, sum = i - 1, prev
				}
				sum += w
			} else {
				flush(r, limb, start, i, sum)
				start = -1
			}
			prev = w
		}
		flush(r, limb, start, len(r.steps), sum)
	}
}

// Rungs from the climbing loop's footholds: the spacing is the loop's rise per cycle
// over its rungs per cycle, the heights are where the feet stand, the ladder's plane
// is where the feet and hands are along z. Every contact is then measured against it.
@(private = "file")
run_fit_ladder :: proc(r: ^Run, set: ^anim.Chain_Set, rts: []anim.Retarget, scale: f32) {
	c := &set.chains[r.chain]
	if c.ladder.state < 0 do return
	st := c.states[c.ladder.state]
	rt := rts[st.clip]
	rise := to_world(rt, rt.root_motion[len(rt.root_motion) - 1], scale).y
	if rise <= 0 do return
	pitch := rise / f32(c.ladder.rungs_per_cycle)

	// Circular mean of the heights modulo the spacing: the grid's phase.
	phase_of :: proc(r: ^Run, chain, state: int, pitch: f32, feet: bool) -> (phase, x, z: f32, ok: bool) {
		s, cs: f32
		n := 0
		for k in r.contacts {
			if k.chain != chain || k.state != state || is_foot(k.limb) != feet do continue
			a := 2 * math.PI * k.pos.y / pitch
			s += math.sin(a)
			cs += math.cos(a)
			x += k.pos.x
			z += k.pos.z
			n += 1
		}
		if n == 0 do return
		phase = math.atan2(s, cs) / (2 * math.PI) * pitch
		return phase, x / f32(n), z / f32(n), true
	}
	fp, fx, fz, fok := phase_of(r, r.chain, c.ladder.state, pitch, true)
	if !fok do return
	hp, _, hz, hok := phase_of(r, r.chain, c.ladder.state, pitch, false)
	if !hok do hp, hz = fp, fz

	l := &r.ladder
	l^ = Ladder{ok = true, x = fx, foot_z = fz, hand_z = hz, pitch = pitch, foot_phase = fp, hand_phase = hp}
	for k in r.contacts do if k.chain == r.chain && k.state == c.ladder.state do l.top = max(l.top, k.pos.y)
	l.top += 2 * pitch

	off :: proc(y, phase, pitch: f32) -> f32 {
		d := y - phase
		return d - math.round(d / pitch) * pitch
	}
	for &k in r.contacts {
		if is_foot(k.limb) && k.pos.y < GROUND_HEIGHT {
			k.ground = true
		} else if is_foot(k.limb) {
			k.rung_dy = off(k.pos.y, l.foot_phase, pitch)
			k.plane_dz = k.pos.z - l.foot_z
		} else {
			k.rung_dy = off(k.pos.y, l.hand_phase, pitch)
			k.plane_dz = k.pos.z - l.hand_z
		}
	}
}

// A hold that misses the fitted ladder (ladder chains only; floor holds never do).
off_ladder :: proc(r: ^Run, c: Contact) -> bool {
	return r.ladder.ok && !c.ground && (abs(c.rung_dy) > HOLD_BAD || abs(c.plane_dz) > HOLD_BAD)
}

// The step a run is at, for a time in seconds.
run_step_at :: proc(r: ^Run, t: f32) -> int {
	return clamp(int(t / RUN_DT), 0, max(len(r.steps) - 1, 0))
}

run_duration :: proc(r: ^Run) -> f32 {
	return f32(max(len(r.steps) - 1, 0)) * RUN_DT
}
