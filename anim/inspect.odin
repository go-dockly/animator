package anim

// Inspecting chains: a chain played through once at a fixed step, start to finish,
// and kept: one snapshot of the player per step, so a viewer can scrub, step and
// loop without simulating again, and a checker can judge every seam. Flags are fired
// by Run_Options instead of a game: a loop exits after so many cycles, through the
// exit picked for it. The sandbox, tools/chaincheck and the tests all use this.
//
// While recording it also notes what's needed to judge the chain:
//   segments  one per state visited: where it starts, how long the crossfade runs,
//             the hips jump between the clips and how much of it was aligned, the
//             largest sudden change in the hips' movement around the seam (a pop), and
//             how far the body's facing jumps there (the clip left ends facing one way,
//             the next starts facing another) and the join's pose cost (describe.odin,
//             the measure libgraph ranks whole libraries by)
//   contacts  hands and feet holding still (on a rung, on the ground)
//   ladder    for chains with a "ladder" hint: rungs fitted to the climbing loop's
//             footholds; every contact is then measured against it
//   limbs     each hand's and foot's world position, per step
//   holds     per step and limb, how far the hand or foot must move (run_holds):
//             onto its rung (snap, ladder chains) and / or to stay on one spot for
//             the whole contact (lock, feet), easing in and out over SNAP_RAMP steps
//             around each contact. run_pose moves it there by IK (limbs.odin).

import "core:fmt"
import "core:math"
import "core:math/linalg"
import "core:slice"
import "core:strings"
import rl "vendor:raylib"

RUN_DT        :: f32(1.0 / 60)
RUN_MAX_STEPS :: 60 * 60 // a chain that hasn't finished after a minute is cut there
CONTACT_SPEED :: 0.15    // m/s: slower than this, a hand or foot is holding on
CONTACT_STEPS :: 6       // and for at least this many steps
GROUND_HEIGHT :: 0.08    // metres: a foot hold lower than this stands on the floor

// Limits for judging a run. A pop is the largest change of the hips' movement from
// one step to the next around a seam, in metres; a hold is off the ladder by more
// than HOLD_BAD metres from a rung or the ladder's plane.
POP_OK   :: 0.02
POP_BAD  :: 0.05
HOLD_OK  :: 0.03
HOLD_BAD :: 0.08
// A joint this far past the rungs, on the side away from the climber and below the top,
// is the character climbing through the ladder. Toes and fingers reach a little past
// a rung they hold.
THROUGH_BAD :: 0.10
LADDER_HALF :: 0.22 // half the ladder's width, metres

// Snapping holds onto the fitted ladder: only holds this close to the ladder's plane
// are on a rung (a foot standing on the platform at the top is not), and the
// correction eases in and out over this many steps on either side of the hold.
SNAP_MAX_DZ :: 0.15
SNAP_RAMP   :: 10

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
	player: Chain_Player,
	root:   [3]f32, // model space, accumulated root movement
	yaw:    f32,    // radians, accumulated turn (turn_root_motion clips); the pose is turned by it about the root
}

Run_Segment :: struct {
	chain, state: int,
	clip:         int,    // the pick from the state's pool; a reroll starts a new segment
	first:        int,    // first step
	count:        int,    // steps
	blend:        int,    // steps of crossfade at the start
	pop:          f32,    // metres: largest sudden change of the hips' movement around the seam
	jump:         [3]f32, // world metres: hips gap between the two clips at the seam
	align:        [3]f32, // world metres: part of the gap the root moved instead
	facing:       f32,    // degrees: how far the next clip's first pose faces from the last one's (0 for the first segment)
	cost:         f32,    // centimetres: the join's pose mismatch, desc_cost of the last clip where it left off against the next one's start
	facing_ok:    bool,   // false if the model lacks a descriptor bone (desc_bones): no facing or cost
	exit:         int,    // which of the previous state's "next" led here, -1 for a reroll, an interrupt or the first segment
	interrupt:    int,    // which of the previous chain's interrupts led here, -1 for none
}

Run_Contact :: struct {
	limb:         Limb,
	pos:          [3]f32, // world metres
	first, last:  int,    // steps
	chain, state: int,
	rung_dy:      f32,    // metres off the fitted rung grid (ladder chains)
	plane_dz:     f32,    // metres off the fitted ladder plane (ladder chains)
	ground:       bool,   // a foot on the floor, not on a rung
}



Run_Ladder :: struct {
	ok:          bool,
	x:           f32, // centre of the ladder, world x
	foot_z:      f32, // where the feet stand on the rungs, world z
	hand_z:      f32,
	pitch:       f32, // rung spacing, metres
	foot_phase:  f32, // a rung's height as the feet see it
	hand_phase:  f32, // the same rung grid, as the hands grip it
	top:         f32,
	side:        f32, // which way is through the ladder from the climber: +1 or -1 along world z
}

Run :: struct {
	chain:    int,
	steps:    [dynamic]Run_Step,
	hips:     [dynamic][3]f32, // world metres, per step
	segments: [dynamic]Run_Segment,
	contacts: [dynamic]Run_Contact,
	ladder:   Run_Ladder,
	limbs:    [dynamic][Limb][3]f32, // per step: each hand / foot, world metres
	holds:    [dynamic][Limb][3]f32, // per step: world metres to move each hand / foot (run_holds)
	cut:      bool, // hit RUN_MAX_STEPS
}

// How the run fires flags: per state of the chain, the cycles a loop plays before
// leaving and which of its flag exits it takes the first time (then the next one, and so
// on, so a chain the player steers gets around). In a state with random exits the cycles
// count over the whole run, so an idle they keep leaving and coming back to still ends.
Run_Options :: struct {
	chain:  int,
	seed:   u64, // chain_start's seed: which clips the pools pick
	cycles: [dynamic]int,
	exit:   [dynamic]int,
	// A script instead: these flags are fired (chain_fire) at their times, in seconds,
	// and none of the above.
	script: [dynamic]Run_Event,
	start:  int, // state to begin in, plus one; 0 for the chain's own start
	limit:  f32, // seconds after which the run is cut, 0 for RUN_MAX_STEPS
}

Run_Event :: struct {
	time: f32,
	flag: int, // Chain_Set.flags index
}

run_options_reset :: proc(o: ^Run_Options, set: ^Chain_Set, chain: int) {
	o.chain = chain
	clear(&o.script)
	o.start = 0
	if o.seed == 0 do o.seed = 1
	n := len(set.chains[chain].states)
	resize(&o.cycles, n)
	resize(&o.exit, n)
	for i in 0 ..< n {
		// Long enough to see about three random exits.
		chance := set.chains[chain].states[i].chance
		o.cycles[i] = clamp(int(math.ceil(3 / chance)), 3, 12) if chance > 0 else 3
		o.exit[i] = 0
	}
}

run_options_destroy :: proc(o: ^Run_Options) {
	delete(o.cycles)
	delete(o.exit)
	delete(o.script)
}

run_destroy :: proc(r: ^Run) {
	delete(r.steps)
	delete(r.hips)
	delete(r.segments)
	delete(r.contacts)
	delete(r.holds)
	delete(r.limbs)
	r^ = {}
}

// The flags a state can leave by, in the order its transitions list them.
state_exits :: proc(st: ^State, allocator := context.temp_allocator) -> []int {
	out := make([dynamic]int, allocator)
	for t in st.next do if t.trigger == .Flag {
		dup := false
		for f in out do if f == t.flag do dup = true
		if !dup do append(&out, t.flag)
	}
	return out[:]
}

// Whether any state of the chain leaves by a random exit.
chain_has_random :: proc(c: ^Chain) -> bool {
	for s in c.states do if s.chance > 0 do return true
	return false
}

// How often one of a state's random exits is taken over a long run, 0 .. 1 of all the
// random exits the state takes. Not quite its weight: an exit that can't repeat sits out
// the turn after its own, so the heavy ones come up less and the light ones more. With weights w summing to 1 the share works out in proportion
// to w * (1 - w), or to w for an exit that may repeat.
exit_share :: proc(st: ^State, exit: int) -> f32 {
	sum, total: f32
	n := 0
	for t in st.next do if t.trigger == .Random {
		sum += t.weight
		n += 1
	}
	if n == 0 do return 0
	share :: proc(t: Transition, sum: f32, n: int) -> f32 {
		w := t.weight / sum
		return w if t.repeat || n < NO_REPEAT_MIN else w * (1 - w)
	}
	for t in st.next do if t.trigger == .Random do total += share(t, sum, n)
	return share(st.next[exit], sum, n) / total
}

// Where a transition goes, as the chain file writes it: "state", "done" or "@chain.state".
transition_target :: proc(set: ^Chain_Set, chain: int, t: Transition) -> string {
	if t.to_state == DONE do return "done"
	name := set.chains[t.to_chain].states[t.to_state].name
	if t.to_chain == chain do return name
	return fmt.tprintf("@%s.%s", set.chains[t.to_chain].name, name)
}

// The flags a run of this chain can react to: its own exits' and interrupts', and those of
// the chains it goes on to.
chain_flags :: proc(set: ^Chain_Set, chain: int, allocator := context.temp_allocator) -> []int {
	seen := make([]bool, len(set.chains), context.temp_allocator)
	out := make([dynamic]int, allocator)
	visit :: proc(set: ^Chain_Set, chain: int, seen: []bool, out: ^[dynamic]int) {
		if seen[chain] do return
		seen[chain] = true
		c := &set.chains[chain]
		note :: proc(t: Transition, out: ^[dynamic]int) {
			if t.trigger == .Flag && !slice.contains(out[:], t.flag) do append(out, t.flag)
		}
		for st in c.states do for t in st.next do note(t, out)
		for t in c.interrupts do note(t, out)
		for st in c.states do for t in st.next do visit(set, t.to_chain, seen, out)
		for t in c.interrupts do visit(set, t.to_chain, seen, out)
	}
	visit(set, chain, seen, &out)
	return out[:]
}

// A facing jump at a seam, degrees, that reads as the character spinning round. Below
// it, a crossfade hides the difference (a bladed stance against a square one).
TURN_BAD :: 30

// A model bone by name, ignoring "mixamorig:"-style prefixes; -1 if missing.
model_bone :: proc(model: rl.Model, name: string) -> int {
	for i in 0 ..< int(model.skeleton.boneCount) {
		n := strings.truncate_to_byte(string(model.skeleton.bones[i].name[:]), 0)
		if k := strings.last_index_byte(n, ':'); k >= 0 do n = n[k + 1:]
		if n == name do return i
	}
	return -1
}

run_record :: proc(r: ^Run, set: ^Chain_Set, chain: int, opts: ^Run_Options, rig: ^Rig) {
	run_destroy(r)
	r.chain = chain
	rts := rig.rts

	bones: [Limb]int
	for name, l in LIMB_BONES do bones[l] = model_bone(rig.model, name)

	p: Chain_Player
	chain_start(&p, set, chain, opts.seed)
	if opts.start > 0 {
		p.state = opts.start - 1
		p.clip = chain_pick(&p, chain_current(&p), -1)
	}
	root: [3]f32
	yaw: f32
	last_key := -1
	// Loop cycles each state of this chain played in earlier visits, and in this one.
	spent := make([]int, len(set.chains[chain].states), context.temp_allocator)
	left := make(map[int]int, context.temp_allocator) // by last_key: times each state was left by a flag
	here := 0
	last: Chain_Player

	max_steps := RUN_MAX_STEPS
	if opts.limit > 0 do max_steps = min(max_steps, int(opts.limit / RUN_DT))
	scripted := len(opts.script) > 0
	for step in 0 ..< max_steps {
		append(&r.steps, Run_Step{player = p, root = root, yaw = yaw})
		append(&r.hips, rig_to_world(rig, root + turn_model(rts[0], yaw, pose_bone(&p, rts, rts[0].hips))))
		if p.done && p.from_clip < 0 do break
		if step == max_steps - 1 {
			r.cut = true
			break
		}

		// Fire this state's exit once it has played long enough.
		st := chain_current(&p)
		key := p.chain * 1000 + p.state
		// A new visit: another state, or this one entered again (a reroll keeps its cycles).
		if key != last_key || (p.time < last.time && p.cycles == 0) {
			if last_key >= 0 {
				was := &set.chains[last.chain].states[last.state]
				took: Trigger = was.next[p.last_exit].trigger if p.last_exit >= 0 else .Clip_End
				if was.chance > 0 && last.chain == opts.chain do spent[last.state] += here + (1 if took == .Random else 0)
				if took == .Flag do left[last_key] += 1
			}
			last_key = key
			if !scripted do p.flags = {}
		}
		here = chain_cycles(&p, rts) if st.loop else 0
		last = p
		if scripted {
			t := f32(step) * RUN_DT
			for e in opts.script do if e.time >= t - RUN_DT * 0.5 && e.time < t + RUN_DT * 0.5 do chain_fire_id(&p, e.flag)
		}
		exits := state_exits(st)
		if len(exits) > 0 && !scripted {
			ours := p.chain == opts.chain
			flag := exits[((opts.exit[p.state] if ours else 0) + left[key]) %% len(exits)]
			dur := rts[p.clip].duration
			fire := p.time >= dur
			if st.loop {
				// A loop leaves after `want` cycles. A cycle_end exit switches at the end
				// of the cycle it was raised in, so it goes up during the last one.
				want := opts.cycles[p.state] if ours else 3
				done := here + (spent[p.state] if ours else 0)
				waits := false
				for tr in st.next do if tr.trigger == .Flag && tr.flag == flag do waits = tr.at == .Cycle_End
				fire = done >= (want - 1 if waits else want)
			}
			if fire do p.flags += {flag}
		}
		d, turn := chain_step(&p, rts, RUN_DT)
		root += turn_model(rts[0], yaw, d)
		yaw += turn
	}

	run_segments(r, rig)
	run_contacts(r, rig, bones)
	run_fit_ladder(r, set, rig)
	run_holds(r, snap = true, lock = true)
}

// Is this contact a rung hold to snap: on the fitted ladder's plane, not the floor,
// and for a hand, one the hand moved into. A hand that is still from the run's first
// step is the starting stance (standing at the ladder, hands at the waist), not a
// grip: nothing has moved yet.
snaps :: proc(r: ^Run, k: Run_Contact) -> bool {
	if !r.ladder.ok || k.ground || abs(k.plane_dz) >= SNAP_MAX_DZ do return false
	if !is_foot(k.limb) && k.first == 0 do return false
	return k.rung_dy != 0 || k.plane_dz != 0
}

// Per step, the correction of each limb, from its contacts:
//   snap  a rung hold (snaps) goes onto its rung and the ladder's plane
//   lock  a foot stays on one spot for the whole contact: where it stood on average
//         (or its rung point, when snapping), instead of drifting with the clip and
//         the blends between clips
// Without lock a snapped hold keeps its own small drift, moved as a whole. Either
// correction eases in over SNAP_RAMP steps before the contact and out after it, from
// what it is at the contact's first and last step.
run_holds :: proc(r: ^Run, snap, lock: bool) {
	resize(&r.holds, len(r.steps))
	for &h in r.holds do h = {}
	best := make([][Limb]f32, len(r.steps), context.temp_allocator) // weight of the hold in use
	for k in r.contacts {
		snapped := snap && snaps(r, k)
		locked := lock && is_foot(k.limb)
		if !snapped && !locked do continue
		target := k.pos
		if snapped do target += {0, -k.rung_dy, -k.plane_dz}
		// The move at step i: to the target if locked, else the whole contact by the snap.
		move :: proc(r: ^Run, k: Run_Contact, target: [3]f32, locked: bool, i: int) -> [3]f32 {
			if !locked do return target - k.pos
			return target - r.limbs[i][k.limb]
		}
		lo, hi := max(k.first - SNAP_RAMP, 0), min(k.last + SNAP_RAMP, len(r.steps) - 1)
		for i in lo ..= hi {
			w: f32 = 1
			at := clamp(i, k.first, k.last)
			if i < k.first do w = 1 - f32(k.first - i) / f32(SNAP_RAMP + 1)
			if i > k.last do w = 1 - f32(i - k.last) / f32(SNAP_RAMP + 1)
			w = w * w * (3 - 2 * w) // smoothstep, like the crossfades
			if w > best[i][k.limb] {
				best[i][k.limb] = w
				r.holds[i][k.limb] = move(r, k, target, locked, at) * w
			}
		}
	}
}

// How locking the feet went over a run: plants held still, the furthest a foot had
// slid within one (what the lock takes out), and plants IK couldn't hold.
Lock_Report :: struct {
	plants:       int,
	largest:      f32, // metres
	out_of_reach: int,
	worst_miss:   f32,
}

run_lock_report :: proc(r: ^Run, rig: ^Rig, ik: ^Limb_IK) -> (rep: Lock_Report) {
	for k in r.contacts {
		if !is_foot(k.limb) do continue
		rep.plants += 1
		miss: f32 = 0
		for i in k.first ..= k.last {
			rep.largest = max(rep.largest, linalg.length(r.limbs[i][k.limb] - k.pos))
			miss = max(miss, run_pose_ik(r, i, rig, ik)[k.limb])
		}
		if miss > HOLD_OK {
			rep.out_of_reach += 1
			rep.worst_miss = max(rep.worst_miss, miss)
		}
	}
	return
}

// Pose the model at a step of the run, with the holds (run_holds) applied by IK when
// `use_holds` is set. Returns, per limb, how far it stays from where it should be
// (world metres; 0 when reached).
run_pose :: proc(r: ^Run, step: int, rig: ^Rig, ik: ^Limb_IK, use_holds: bool) -> (missed: [Limb]f32) {
	held := false
	if use_holds && step < len(r.holds) do for off in r.holds[step] do if off != {} do held = true
	if !held {
		chain_apply(&r.steps[step].player, rig.model, rig.rts)
		return
	}
	missed = run_pose_ik(r, step, rig, ik)
	limb_ik_upload(ik, rig.model)
	return
}

// The pose of a step with its holds snapped, into ik.pose, without posing the model.
run_pose_ik :: proc(r: ^Run, step: int, rig: ^Rig, ik: ^Limb_IK) -> (missed: [Limb]f32) {
	if !ik.ready do ik^ = limb_ik_make(rig.model)
	chain_sample(&r.steps[step].player, rig.rts, ik.pose)
	if step >= len(r.holds) do return
	for off, limb in r.holds[step] {
		if off == {} do continue
		c := ik.limbs[limb]
		if !c.ok do continue
		// The pose is unturned: turn the world offset back by the heading.
		target := ik.pose[c.end].translation + turn_model(rig.rts[0], -r.steps[step].yaw, rig_from_world(rig, off))
		missed[limb] = limb_reach(ik, limb, target) * rig.scale
	}
	return
}

// How snapping went over a whole run: holds moved, the largest move, and the holds
// whose rung was out of reach (by more than HOLD_OK) with the worst miss.
Snap_Report :: struct {
	holds:         int,
	largest:       f32, // metres
	out_of_reach:  int,
	worst_miss:    f32, // metres
	worst:         Run_Contact,
}

run_snap_report :: proc(r: ^Run, rig: ^Rig, ik: ^Limb_IK) -> (rep: Snap_Report) {
	for k in r.contacts {
		if !snaps(r, k) do continue
		rep.holds += 1
		rep.largest = max(rep.largest, linalg.length([2]f32{k.rung_dy, k.plane_dz}))
		miss: f32 = 0
		for i in k.first ..= k.last do miss = max(miss, run_pose_ik(r, i, rig, ik)[k.limb])
		if miss > HOLD_OK {
			rep.out_of_reach += 1
			if miss > rep.worst_miss do rep.worst_miss, rep.worst = miss, k
		}
	}
	return
}

@(private = "file")
run_segments :: proc(r: ^Run, rig: ^Rig) {
	n := len(r.steps)
	bones, missing := desc_bones(rig.model)
	units := 1 / rig.scale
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
			if q.chain == p.chain && q.state == p.state && q.clip == p.clip && p.time >= q.time {
				r.segments[len(r.segments) - 1].count += 1
				if p.from_clip >= 0 && r.segments[len(r.segments) - 1].blend == i - r.segments[len(r.segments) - 1].first {
					r.segments[len(r.segments) - 1].blend += 1
				}
				continue
			}
		}
		seg := Run_Segment{chain = p.chain, state = p.state, clip = p.clip, first = i, count = 1, exit = -1, interrupt = -1}
		if i > 0 {
			seg.exit, seg.interrupt = p.last_exit, p.last_interrupt
			seg.jump = rig_to_world(rig, turn_model(rig.rts[0], r.steps[i].yaw, p.last_jump))
			seg.align = rig_to_world(rig, turn_model(rig.rts[0], r.steps[i].yaw, p.last_align))
			if p.from_clip >= 0 do seg.blend = 1
			if p.last_from >= 0 && missing == "" {
				a, b := rig.rts[p.last_from], rig.rts[p.clip]
				// A loop left at a cycle end left its last frame, not the first it wraps to.
				fa := frame_at(a, p.last_from_time, p.last_from_loop)
				if p.last_from_loop && p.last_from_time > 0 && fa < 1e-3 do fa = f32(a.animation.keyframeCount - 1)
				da := describe_at(a, bones, units, fa, clip_floor(a, bones, units))
				db := describe_at(b, bones, units, 0, clip_floor(b, bones, units))
				da = desc_turned(da, -p.last_turn) // as seen from the new heading
				seg.facing = math.to_degrees(desc_turn(da, db))
				seg.cost = desc_cost(da, db)
				seg.facing_ok = true
			}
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
run_contacts :: proc(r: ^Run, rig: ^Rig, bones: [Limb]int) {
	resize(&r.limbs, len(r.steps))
	for limb in Limb {
		if bones[limb] < 0 do continue
		prev: [3]f32
		start := -1
		sum: [3]f32
		flush :: proc(r: ^Run, limb: Limb, start, end: int, sum: [3]f32) {
			if start < 0 || end - start < CONTACT_STEPS do return
			p := &r.steps[start].player
			append(&r.contacts, Run_Contact{
				limb = limb, pos = sum / f32(end - start), first = start, last = end - 1,
				chain = p.chain, state = p.state,
			})
		}
		for i in 0 ..< len(r.steps) {
			s := &r.steps[i]
			w := rig_to_world(rig, s.root + turn_model(rig.rts[0], s.yaw, pose_bone(&s.player, rig.rts, bones[limb])))
			r.limbs[i][limb] = w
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
run_fit_ladder :: proc(r: ^Run, set: ^Chain_Set, rig: ^Rig) {
	c := &set.chains[r.chain]
	if c.ladder.state < 0 do return
	// Rung spacing from the pool's first clip; tools/chaincheck warns when the
	// pool's clips climb different heights per cycle.
	st := c.states[c.ladder.state]
	rt := rig.rts[st.clips[0]]
	rise := rig_to_world(rig, rt.root_motion[len(rt.root_motion) - 1]).y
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
	l^ = Run_Ladder{ok = true, x = fx, foot_z = fz, hand_z = hz, pitch = pitch, foot_phase = fp, hand_phase = hp}
	for k in r.contacts do if k.chain == r.chain && k.state == c.ladder.state do l.top = max(l.top, k.pos.y)
	l.top += 2 * pitch
	// The climber's side is where the hips are during the loop.
	hips_z: f32 = 0
	n := 0
	for s, i in r.steps {
		if s.player.chain != r.chain || s.player.state != c.ladder.state do continue
		hips_z += r.hips[i].z
		n += 1
	}
	l.side = 1 if n == 0 || hips_z / f32(n) < fz else -1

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
off_ladder :: proc(r: ^Run, c: Run_Contact) -> bool {
	return r.ladder.ok && !c.ground && (abs(c.rung_dy) > HOLD_BAD || abs(c.plane_dz) > HOLD_BAD)
}

// How far a point of the body is past the rungs, metres: on the far side of the plane
// the feet stand on, between the rails and below the top rung. 0 when it isn't.
ladder_through :: proc(l: Run_Ladder, p: [3]f32) -> f32 {
	if !l.ok || abs(p.x - l.x) > LADDER_HALF || p.y > l.top - l.pitch * 0.5 do return 0
	return max((p.z - l.foot_z) * l.side, 0)
}

// The worst any joint goes through the ladder over a run, posed as the sandbox plays it
// (holds snapped and feet locked by IK). Hold distances alone don't show this: a ladder
// fitted to a loop whose feet trail its hands has every hold on it and the body inside.
Through_Report :: struct {
	worst: f32, // metres past the rungs
	bone:  string,
	step:  int,
}

THROUGH_BONES :: [?]string {
	"Hips", "Spine2", "Head", "LeftArm", "RightArm", "LeftForeArm", "RightForeArm", "LeftHand", "RightHand",
	"LeftLeg", "RightLeg", "LeftFoot", "RightFoot", "LeftToeBase", "RightToeBase",
}

run_through_report :: proc(r: ^Run, rig: ^Rig, ik: ^Limb_IK) -> (rep: Through_Report) {
	if !r.ladder.ok do return
	run_holds(r, true, true)
	names := THROUGH_BONES
	bones: [len(names)]int
	for name, i in names do bones[i] = model_bone(rig.model, name)
	for s, i in r.steps {
		run_pose_ik(r, i, rig, ik)
		for b, k in bones {
			if b < 0 do continue
			w := rig_to_world(rig, s.root + turn_model(rig.rts[0], s.yaw, ik.pose[b].translation))
			if d := ladder_through(r.ladder, w); d > rep.worst do rep = {d, names[k], i}
		}
	}
	return
}

// The step a run is at, for a time in seconds.
run_step_at :: proc(r: ^Run, t: f32) -> int {
	return clamp(int(t / RUN_DT), 0, max(len(r.steps) - 1, 0))
}

run_duration :: proc(r: ^Run) -> f32 {
	return f32(max(len(r.steps) - 1, 0)) * RUN_DT
}

run_segment_at :: proc(r: ^Run, step: int) -> ^Run_Segment {
	for &seg in r.segments do if step >= seg.first && step < seg.first + seg.count do return &seg
	return nil
}

// The pop of a seam from clip a into clip b on this rig: a plays one cycle (a loop)
// or through (a one-shot), then switches to b with this align and blend, as a reroll
// or a transition would. For judging pools: which takes join smoothly.
seam_pop :: proc(rig: ^Rig, a, b: int, a_loop: bool, align: Align, blend: f32) -> f32 {
	flags := []string{"go"}
	go := Transition{trigger = .Flag, flag = 0, at = .Cycle_End, to_chain = 0, to_state = 1, align = align, blend = blend}
	if !a_loop do go = Transition{trigger = .Clip_End, to_chain = 0, to_state = 1, align = align, blend = blend}
	done := Transition{trigger = .Clip_End, to_chain = 0, to_state = DONE}
	one := []f32{1}
	states := []State{
		{name = "a", clips = []int{a}, weights = one, loop = a_loop, speed = 1, next = []Transition{go}},
		{name = "b", clips = []int{b}, weights = one, loop = false, speed = 1, next = []Transition{done}},
	}
	set := Chain_Set{chains = []Chain{{name = "pair", start = 0, states = states, ladder = {state = -1}}}, flags = flags}
	opts: Run_Options
	defer run_options_destroy(&opts)
	run_options_reset(&opts, &set, 0)
	opts.cycles[0] = 1
	r: Run
	defer run_destroy(&r)
	run_record(&r, &set, 0, &opts, rig)
	if len(r.segments) < 2 do return 0
	return r.segments[1].pop
}
