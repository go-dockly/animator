// Checks the chain file against the clips and plays every chain through on a
// character, the same way the sandbox does (anim.run_record).
//
//   odin run tools/chaincheck                      # assets/chains.json on assets/glb/player.glb
//   odin run tools/chaincheck -- -strict           # holds that miss a ladder fail too
//   odin run tools/chaincheck -- -chains=other.json -model=other.glb -units=1
//
// For each chain it prints where each state starts (root position, metres: x right,
// y up, z forward), the travel per loop cycle, how much each seam pops (the largest
// change of the hips' movement from one step to the next around the switch), how far
// the body's facing jumps there (the next clip's first pose against the last one's:
// a jump past anim.TURN_BAD degrees is the character spinning round, and fails), the
// join's pose cost (anim.desc_cost, centimetres, as libgraph ranks joins: below
// anim.DESC_GOOD a short crossfade hides it), and for
// ladder chains how many hand and foot holds land on the fitted ladder, and whether
// IK can move every one of them onto its rung (anim.run_pose).
//
// For states with a clip pool it prints, for loops, the seam pop between every pair of
// takes as a reroll makes it (and whether "reroll": true is safe), and plays the chain
// again with seeds 2..SEEDS to find the worst seam any pick produces. A state whose
// "loop" is true though the converter measured a one-shot gets a note.
//
// Then it walks every way out of every state (random exits, "end", each flag, each
// interrupt), started at the state, with several picks from its pools and the flags fired
// at different moments, and prints each one's worst seam. They fail by the same limits;
// an interrupt, or a flag that cuts a one-shot short, may turn the body further
// (CUT_IN_TURN_BAD), as it cuts in anywhere.
//
// The chain a scene makes (two characters, anim/scene.odin) is also played as the scene:
// how smoothly both get into it, how near they come, and whether every contact meets, as
// recorded and after IK.
//
// Exit status 1 if the file doesn't load, a state leads nowhere for good, a seam pops more
// than anim.POP_BAD under any seed, a seam turns the body more than anim.TURN_BAD,
// the body goes through a ladder by more than anim.THROUGH_BAD, a loop on the ground
// rises or sinks by more than CREEP_BAD a cycle, a way out never comes up, a rerolling pool has a
// take pair that pops, or a ladder pool's takes climb different heights; with -strict
// also if a hold misses the ladder by more than anim.HOLD_BAD, or IK can't reach a rung
// by anim.HOLD_OK. Needs no window.
package chaincheck

import "core:fmt"
import "core:math"
import "core:math/linalg"
import "core:os"
import "core:slice"
import "core:strconv"
import "core:strings"

import anim "../../anim"
import "../../model"

SEEDS :: u64(16) // runs per chain with pools or random exits: seed 1 (printed above) and 2 ..= SEEDS
BRANCH_SEEDS :: u64(256) // tries at walking a state's random exits, starting there
// An interrupt cuts in anywhere, also while the body looks over its shoulder, so more
// turning is fair; this much is still a spin.
CUT_IN_TURN_BAD :: 120
CREEP_BAD :: f32(0.003) // metres a loop on the ground may rise or sink per cycle

// One pool: for a loop, the seam between every ordered pair of its takes as a reroll
// would make it (so you can tell whether "reroll": true is safe); for a ladder's
// climbing pool, whether every take climbs the same height per cycle (one rung grid).
check_pool :: proc(rig: ^anim.Rig, clips: []anim.Clip, c: anim.Chain, st: ^anim.State, si: int, problems: ^[dynamic]string) {
	names := make([]string, len(st.clips), context.temp_allocator)
	for k, i in st.clips do names[i] = clips[k].name
	fmt.printfln("  pool %s: %v%s", st.name, names, ", rerolls" if st.rerolls else "")
	if !st.loop do return

	align, blend := anim.Align.Horizontal, f32(0.2)
	if st.rerolls do align, blend = st.reroll.align, st.reroll.blend
	fmt.printfln("    take -> take seam pop, cm (align %v, blend %.2f s):", align, blend)
	fmt.printf("    %-20s", "")
	for i in 0 ..< len(st.clips) do fmt.printf(" %6d", i + 1)
	fmt.println()
	worst: f32 = 0
	for a, i in st.clips {
		fmt.printf("    %2d %-17s", i + 1, names[i])
		for b in st.clips {
			if a == b {
				fmt.printf(" %6s", "-")
				continue
			}
			pop := anim.seam_pop(rig, a, b, true, align, blend)
			worst = max(worst, pop)
			fmt.printf(" %6.1f", pop * 100)
		}
		fmt.println()
	}
	switch {
	case worst < anim.POP_OK:
		fmt.printfln("    worst %.1f cm: the takes join smoothly%s", worst * 100, "" if st.rerolls else "; \"reroll\": true is safe")
	case worst < anim.POP_BAD:
		fmt.printfln("    worst %.1f cm: rerolls show a small pop", worst * 100)
	case:
		fmt.printfln("    worst %.1f cm: too far apart to reroll%s", worst * 100, "  <-- POP" if st.rerolls else "")
		if st.rerolls do append(problems, fmt.tprintf("pool %s rerolls but a take pair pops %.1f cm", st.name, worst * 100))
	}

	if c.ladder.state == si {
		lo, hi := max(f32), min(f32)
		for k in st.clips {
			rt := rig.rts[k]
			rise := anim.rig_to_world(rig, rt.root_motion[len(rt.root_motion) - 1]).y
			lo, hi = min(lo, rise), max(hi, rise)
		}
		if hi - lo > 0.01 {
			fmt.printfln("    ladder: takes climb %.2f - %.2f m per cycle; rungs are fitted to %s", lo, hi, names[0])
			append(problems, fmt.tprintf("ladder pool %s: takes climb different heights per cycle", st.name))
		}
	}
}

// A state with ways: how fast he goes in each of the eight directions, and whether
// changing direction, a full circle in WAY_CIRCLE seconds, moves the hips smoothly.
check_ways :: proc(rig: ^anim.Rig, set: ^anim.Chain_Set, ci, si: int, problems: ^[dynamic]string) {
	WAY_CIRCLE :: 6
	st := &set.chains[ci].states[si]
	fmt.printf("  ways %s, m/s:", st.name)
	lo, hi := max(f32), f32(0)
	for k, i in st.clips {
		rt := rig.rts[k]
		m := anim.rig_to_world(rig, rt.root_motion[len(rt.root_motion) - 1]) / rt.duration * st.speed
		v := math.sqrt(m.x * m.x + m.z * m.z)
		lo, hi = min(lo, v), max(hi, v)
		fmt.printf(" %s %.1f", anim.WAY_NAMES[i], v)
		off := math.atan2(m.x, m.z) - f32(i) * 2 * math.PI / anim.WAYS
		off = math.to_degrees(math.atan2(math.sin(off), math.cos(off)))
		if v < 0.1 do append(problems, fmt.tprintf("%s: %s goes nowhere (downloaded in place?)", st.name, rig.clips[k].name))
		else if abs(off) > 15 do append(problems, fmt.tprintf("%s: %s goes %.0f deg off its name", st.name, rig.clips[k].name, off))
	}
	if hi > lo * 1.5 do append(problems, fmt.tprintf("%s: he goes %.1f m/s one way and %.1f another", st.name, lo, hi))

	o: anim.Run_Options
	anim.run_options_reset(&o, set, ci)
	defer anim.run_options_destroy(&o)
	o.start, o.way_turns, o.limit = si + 1, 2 * math.PI / WAY_CIRCLE, WAY_CIRCLE
	append(&o.script, anim.Run_Event{1000, 0}) // nothing is to happen
	r: anim.Run
	defer anim.run_destroy(&r)
	anim.run_record(&r, set, ci, &o, rig)
	worst: f32
	for i in 2 ..< len(r.hips) do worst = max(worst, linalg.length(r.hips[i] - 2 * r.hips[i - 1] + r.hips[i - 2]))
	fmt.printfln("; round a circle the hips jerk %.1f cm at most", worst * 100)
	if worst >= anim.POP_BAD do append(problems, fmt.tprintf("%s: changing direction pops %.1f cm", st.name, worst * 100))
}

// The states from which no exit or interrupt ever leads to "done" or another chain.
dead_ends :: proc(c: ^anim.Chain, ci: int) -> []string {
	out := make([]bool, len(c.states), context.temp_allocator)
	for changed := true; changed; {
		changed = false
		for st, i in c.states do if !out[i] {
			leads :: proc(t: anim.Transition, ci: int, out: []bool) -> bool {
				return t.to_state == anim.DONE || t.to_chain != ci || out[t.to_state]
			}
			for t in st.next do if leads(t, ci, out) do out[i] = true
			if st.interruptible do for t in c.interrupts do if leads(t, ci, out) do out[i] = true
			if out[i] do changed = true
		}
	}
	names := make([dynamic]string, context.temp_allocator)
	for st, i in c.states do if !out[i] do append(&names, st.name)
	return names[:]
}

// One way out of a state: an exit of its "next", or one of the chain's interrupts (over
// every state it may cut into). How often the seeded runs took it, and its worst seam
// over them and the runs made to take it.
Branch :: struct {
	state, exit: int, // exit into the state's next; state -1: exit into the chain's interrupts
	taken:       int, // by the seeded runs
	walked:      int, // by the runs made to
	pop:         f32,
	facing:      f32, // the largest either way, signed
	cost:        f32,
	pop_at:      string, // clip -> clip
	facing_at:   string,
}

chain_branches :: proc(c: ^anim.Chain) -> []Branch {
	out := make([dynamic]Branch, context.temp_allocator)
	for st, si in c.states do for _, k in st.next do append(&out, Branch{state = si, exit = k})
	for _, k in c.interrupts do append(&out, Branch{state = -1, exit = k})
	return out[:]
}

// Count the exits a run took and keep each one's worst seam.
branches_add :: proc(branches: []Branch, r: ^anim.Run, chain: int, clips: []anim.Clip, made := false) {
	note :: proc(branches: []Branch, state, exit: int, seg: ^anim.Run_Segment, at: string, made: bool) {
		for &b in branches do if b.state == state && b.exit == exit {
			if made do b.walked += 1
			else do b.taken += 1
			if seg == nil do return
			b.cost = max(b.cost, seg.cost)
			if seg.pop > b.pop do b.pop, b.pop_at = seg.pop, at
			if abs(seg.facing) > abs(b.facing) do b.facing, b.facing_at = seg.facing, at
		}
	}
	for &seg, k in r.segments {
		if k == 0 || r.segments[k - 1].chain != chain do continue
		at := fmt.tprintf("%s -> %s", clips[r.segments[k - 1].clip].name, clips[seg.clip].name)
		if seg.exit >= 0 do note(branches, r.segments[k - 1].state, seg.exit, &seg, at, made)
		if seg.interrupt >= 0 do note(branches, -1, seg.interrupt, &seg, at, made)
	}
	// An exit to "done" starts no segment.
	end := &r.steps[len(r.steps) - 1].player
	if end.done && end.chain == chain {
		if end.last_exit >= 0 do note(branches, end.state, end.last_exit, nil, "", made)
		if end.last_interrupt >= 0 do note(branches, -1, end.last_interrupt, nil, "", made)
	}
}

// Walk every way out of every state and judge its seam: WALKS runs for each, started at
// the state, with other picks from the pools each time. Random exits come up with even
// odds; flags and interrupts are fired a third, two thirds or a whole way through the clip.
check_branches :: proc(rig: ^anim.Rig, set: ^anim.Chain_Set, clips: []anim.Clip, ci: int, branches: []Branch, problems: ^[dynamic]string) {
	WALKS :: 12
	c := &set.chains[ci]

	// One run from `state`, firing `flag` (-1 for none) at `part` of its first clip.
	walk :: proc(rig: ^anim.Rig, set: ^anim.Chain_Set, clips: []anim.Clip, ci, state, flag: int, seed: u64, branches: []Branch) {
		c := &set.chains[ci]
		st := &c.states[state]
		start, chance := c.start, st.chance
		weights := make([]f32, len(st.next), context.temp_allocator)
		for &t, k in st.next do weights[k], t.weight = t.weight, 1
		c.start = state
		st.chance = 1 if chance > 0 && flag < 0 else 0
		o: anim.Run_Options
		o.seed = seed
		anim.run_options_reset(&o, set, ci)
		o.way = f32(seed) * math.PI * 2 / 12 // a different way each, for states with ways
		p: anim.Chain_Player
		anim.chain_start(&p, set, ci, seed)
		dur := rig.rts[p.clip].duration / st.speed
		if flag >= 0 {
			parts := [3]f32{0.33, 0.66, 0.97}
			append(&o.script, anim.Run_Event{dur * parts[seed % 3], flag})
		}
		o.limit = dur + 2 // the exit, and its crossfade
		r: anim.Run
		anim.run_record(&r, set, ci, &o, rig)
		// Only the first exit was asked for.
		if len(r.segments) > 2 do resize(&r.segments, 2)
		branches_add(branches, &r, ci, clips, made = true)
		anim.run_destroy(&r)
		anim.run_options_destroy(&o)
		c.start, st.chance = start, chance
		for &t, k in st.next do t.weight = weights[k]
	}

	for &st, si in c.states {
		ends := false
		for t in st.next do if t.trigger == .Clip_End do ends = true
		if st.chance > 0 || ends {
			// Random and "end" exits: until each came up often enough.
			for seed in u64(1) ..= BRANCH_SEEDS {
				walk(rig, set, clips, ci, si, -1, seed, branches)
				enough := true
				for b in branches do if b.state == si && st.next[b.exit].trigger != .Flag && b.walked < WALKS do enough = false
				if enough do break
			}
		}
		for t in st.next do if t.trigger == .Flag do for seed in u64(1) ..= WALKS do walk(rig, set, clips, ci, si, t.flag, seed, branches)
		if st.interruptible do for t in c.interrupts do for seed in u64(1) ..= WALKS do walk(rig, set, clips, ci, si, t.flag, seed, branches)
	}

	print :: proc(set: ^anim.Chain_Set, ci: int, b: Branch, t: anim.Transition, from: string, odds: string, turn_limit: f32, problems: ^[dynamic]string) {
		to := anim.transition_target(set, ci, t)
		why := set.flags[t.flag] if t.trigger == .Flag else "end" if t.trigger == .Clip_End else odds
		fmt.printf("    %-10s -> %-22s %-12s", from, to, why)
		if b.taken + b.walked == 0 {
			fmt.println("  <-- NEVER TAKEN")
			append(problems, fmt.tprintf("%s -> %s on %s never came up", from, to, why))
			return
		}
		if t.to_state != anim.DONE {
			fmt.printf(" pop %3.1f cm   facing %+4.0f deg   join %2.0f cm", b.pop * 100, b.facing, b.cost)
			if b.pop >= anim.POP_BAD {
				fmt.printf("  <-- POP (%s)", b.pop_at)
				append(problems, fmt.tprintf("%s -> %s pops %.1f cm (%s)", from, to, b.pop * 100, b.pop_at))
			}
			if abs(b.facing) >= turn_limit {
				fmt.printf("  <-- TURN (%s)", b.facing_at)
				append(problems, fmt.tprintf("%s -> %s turns the body %.0f deg (%s)", from, to, b.facing, b.facing_at))
			}
		}
		fmt.println()
	}

	fmt.println("  every way out, worst seam of each:")
	for b in branches {
		if b.state < 0 {
			any := false
			for st in c.states do if st.interruptible do any = true
			if !any do continue
			print(set, ci, b, c.interrupts[b.exit], "(cuts in)", "", CUT_IN_TURN_BAD, problems)
			continue
		}
		st := &c.states[b.state]
		// A flag that cuts a one-shot short can find the body turned anyhow, like an interrupt.
		t := st.next[b.exit]
		limit := f32(CUT_IN_TURN_BAD) if t.trigger == .Flag && t.at == .Now && !st.loop else anim.turn_bad(t.blend)
		print(set, ci, b, t, st.name, fmt.tprintf("random %.0f%%", anim.exit_share(st, b.exit) * 100), limit, problems)
	}
	for st in c.states do if st.loop && st.chance > 0 {
		fmt.printfln("    %s takes a random exit at %.0f%% of its cycle ends, after %.1f on average", st.name, st.chance * 100, 1 / st.chance)
	}
}

// How a contact's limb and bone are apart in the recording at the worst moment, and how
// far IK leaves the limb from where it should be.
CONTACT_BAD :: f32(0.35) // metres: they weren't touching, the spacing or the times are off
CONTACT_MISS :: f32(0.05)

// Play a scene as a game would, the attacker a little off his spot, and judge it.
check_scene :: proc(rig: ^anim.Rig, set: ^anim.Chain_Set, si: int, ik: ^anim.Limb_IK, problems: ^[dynamic]string) {
	s := &set.scenes[si]
	r: anim.Scene_Run
	defer anim.scene_run_destroy(&r)
	anim.scene_record(&r, set, si, rig)
	fmt.printfln("  scene of %.2f s; attacker's spot %.2f m from the victim", s.duration, spot_distance(rig, s))
	for e in s.events do fmt.printfln("    %5.2fs  %s", e.time, e.name)

	// Pops while they get into it: the hips' sudden changes over the blend and the settling.
	last := min(r.first + int(max(s.blend, s.settle) / anim.RUN_DT) + 3, len(r.steps))
	for role in anim.Role {
		pop: f32 = 0
		for i in max(r.first - 2, 2) ..< last {
			a, b, c := &r.steps[i - 2][role], &r.steps[i - 1][role], &r.steps[i][role]
			d := anim.animator_hips(c) - 2 * anim.animator_hips(b) + anim.animator_hips(a)
			pop = max(pop, math.sqrt(d.x * d.x + d.y * d.y + d.z * d.z))
		}
		fmt.printf("    %s gets into it with a pop of %.1f cm", anim.ROLE_NAMES[role], pop * 100)
		if pop >= anim.POP_BAD {
			fmt.print("  <-- POP")
			append(problems, fmt.tprintf("the %s pops %.1f cm on starting the scene", anim.ROLE_NAMES[role], pop * 100))
		}
		fmt.println()
	}

	// How fast each comes in and how fast his clip starts off: far apart, and "from" is not
	// what the actor was doing.
	speed :: proc(a, b: [3]f32, steps: int) -> f32 {
		d := b - a
		return math.sqrt(d.x * d.x + d.z * d.z) / (f32(steps) * anim.RUN_DT)
	}
	SPAN :: 12 // steps, 0.2 s
	if r.first > SPAN do for role in anim.Role {
		comes := speed(anim.animator_hips(&r.steps[r.first - 1 - SPAN][role]), anim.animator_hips(&r.steps[r.first - 1][role]), SPAN)
		a, _ := anim.scene_role_at(s, rig, role, 0)
		b, _ := anim.scene_role_at(s, rig, role, SPAN * anim.RUN_DT)
		fmt.printfln("    %s comes in at %.1f m/s, his clip starts at %.1f", anim.ROLE_NAMES[role], comes, speed(a, b, SPAN))
	}

	near := max(f32)
	for i in 0 ..< len(r.steps) do if i < r.first || r.times[i] >= 0 {
		d := anim.animator_hips(&r.steps[i][.Attacker]) - anim.animator_hips(&r.steps[i][.Victim])
		near = min(near, math.sqrt(d.x * d.x + d.y * d.y + d.z * d.z))
	}
	fmt.printfln("    hips never closer than %.2f m", near)

	for c in s.contacts {
		if c.on == "" {
			// A hand on him, wherever: to the nearest of his bones.
			apart, at: f32
			for i in r.first ..< len(r.steps) {
				t := r.times[i]
				if t < c.from || t > c.to do continue
				both := &r.steps[i]
				hand := anim.animator_bone(&both[c.role], anim.model_bone(rig.skel, anim.LIMB_END_BONES[c.limb]))
				off := max(f32)
				for b in 0 ..< len(rig.skel.bones) {
					d := hand - anim.animator_bone(&both[.Victim if c.role == .Attacker else .Attacker], b)
					off = min(off, math.sqrt(d.x * d.x + d.y * d.y + d.z * d.z))
				}
				if off > apart do apart, at = off, t
			}
			fmt.printf("    %s.%s on him, %.2f - %.2f s: up to %.0f cm from the nearest bone (at %.2f s)", anim.ROLE_NAMES[c.role], anim.LIMB_NAMES[c.limb], c.from, c.to, apart * 100, at)
			if apart > CONTACT_BAD {
				fmt.print("  <-- APART")
				append(problems, fmt.tprintf("%s.%s is %.0f cm from the man it holds", anim.ROLE_NAMES[c.role], anim.LIMB_NAMES[c.limb], apart * 100))
			}
			fmt.println()
			continue
		}
		apart, miss: f32
		at: f32
		for i in r.first ..< len(r.steps) {
			t := r.times[i]
			if t < c.from || t > c.to do continue
			both := &r.steps[i]
			mine, other := &both[c.role], &both[.Victim if c.role == .Attacker else .Attacker]
			d := anim.animator_bone(mine, anim.model_bone(rig.skel, anim.LIMB_END_BONES[c.limb])) - anim.animator_bone(other, anim.model_bone(rig.skel, c.on))
			if l := math.sqrt(d.x * d.x + d.y * d.y + d.z * d.z); l > apart do apart, at = l, t
			anim.chain_sample(&mine.player, rig.rts, ik.pose)
			h := mine.holds[c.limb]
			local := linalg.mul(1 / anim.yaw_rotation(mine.yaw), h.target - mine.position)
			miss = max(miss, anim.limb_reach(ik, c.limb, anim.rig_from_world(rig, local), h.weight) * rig.scale)
		}
		what := fmt.tprintf("%s.%s on %s", anim.ROLE_NAMES[c.role], anim.LIMB_NAMES[c.limb], c.on)
		fmt.printf("    contact %s, %.2f - %.2f s: up to %.0f cm apart as recorded (at %.2f s), %.1f cm short after IK", what, c.from, c.to, apart * 100, at, miss * 100)
		if apart > CONTACT_BAD {
			fmt.print("  <-- APART")
			append(problems, fmt.tprintf("contact %s is %.0f cm apart in the recording: wrong spacing or times", what, apart * 100))
		} else if miss > CONTACT_MISS {
			fmt.print("  <-- SHORT")
			append(problems, fmt.tprintf("contact %s ends %.0f cm short", what, miss * 100))
		}
		fmt.println()
	}
}

// A man picked up: from every way the chain he lies in can leave him, then carried about and laid
// down by every scene that begins that way. Nobody may jump anywhere.
check_carry :: proc(rig: ^anim.Rig, set: ^anim.Chain_Set, si: int, problems: ^[dynamic]string) {
	s := &set.scenes[si]
	if s.carried != .After do return
	downs := make([dynamic]string, context.temp_allocator)
	if !s.held do for &d in set.scenes do if d.carried == .Before do append(&downs, d.name)
	if len(downs) == 0 do append(&downs, "")
	from := s.roles[.Victim].before
	states := len(set.chains[from[0]].states) if from[0] >= 0 && s.lies > 0 else 1
	worst: f32
	where_: string
	runs := 0
	for down in downs do for st in 0 ..< states do for seed in u64(1) ..= 4 {
		cues := []anim.Scene_Cue{{8, "walk"}, {10, "run"}, {12, "halt"}, {13, "turn_left"}, {17, "turn_right"}, {21, down}}
		if s.held do cues = {{7, "back"}, {10, "halt"}, {12, "back"}, {14, "release"}, {30, ""}}
		r: anim.Scene_Run
		defer anim.scene_run_destroy(&r)
		victim_from := [2]int{from[0], st} if from[0] >= 0 && s.lies > 0 else {-1, -1}
		anim.scene_record(&r, set, si, rig, seed = seed, cues = cues[:len(cues) - (0 if down != "" else 1)], victim_from = victim_from)
		runs += 1
		for i in r.first ..< len(r.steps) do for role in anim.Role {
			d := anim.animator_hips(&r.steps[i][role]) - 2 * anim.animator_hips(&r.steps[i - 1][role]) + anim.animator_hips(&r.steps[i - 2][role])
			if pop := math.sqrt(d.x * d.x + d.y * d.y + d.z * d.z); pop > worst {
				worst = pop
				a := &r.steps[i][role]
				where_ = fmt.tprintf("%s, %.2f s into the run, seed %d%s, %s.%s", anim.ROLE_NAMES[role], f32(i) * anim.RUN_DT, seed,
					fmt.tprintf(", from %s.%s", set.chains[victim_from[0]].name, set.chains[victim_from[0]].states[st].name) if victim_from[0] >= 0 else "",
					set.chains[a.player.chain].name, set.chains[a.player.chain].states[a.player.state].name)
			}
		}
	}
	fmt.printf("  taken along %d times: worst pop %.1f cm (%s)", runs, worst * 100, where_)
	if worst >= anim.POP_BAD {
		fmt.print("  <-- POP")
		append(problems, fmt.tprintf("carrying pops %.1f cm (%s)", worst * 100, where_))
	}
	fmt.println()
}

// A body moved by one man, from every way "death" leaves it: it must stay whole, hold on to him,
// come along, and lie still on the ground in the end.
HAUL_LENGTH :: f32(0.03) // metres a bone may give
HAUL_FAST   :: f32(9)    // metres a second a joint may go
HAUL_THROUGH :: f32(0.03) // metres a joint may be in the ground
HAUL_FOLDED :: f32(0.75) // head to knees when he lies there, of what it is on a man who stands straight

check_haul :: proc(rig: ^anim.Rig, set: ^anim.Chain_Set, k: int) -> (failed: bool) {
	w := &set.hauls[k]
	death := anim.chain_find(set, "death")
	if death < 0 do return
	fmt.printfln("\n== haul %s, by the %s", w.name, anim.HAUL_BY_NAMES[w.by])
	cues := []anim.Scene_Cue{{3, "walk"}, {5, "left"}, {7, "right"}, {9, "straight"}, {10, "drop"}}
	if w.by == .Shoulder do cues = {{6.5, "walk"}, {8.5, "left"}, {10.5, "right"}, {12.5, "halt"}, {13.5, "drop"}}
	limb := [?][2]anim.Limp_Point{{.Left_Shoulder, .Left_Elbow}, {.Left_Elbow, .Left_Wrist}, {.Right_Shoulder, .Right_Elbow}, {.Right_Elbow, .Right_Wrist},
		{.Left_Hip, .Left_Knee}, {.Left_Knee, .Left_Ankle}, {.Right_Hip, .Right_Knee}, {.Right_Knee, .Right_Ankle}, {.Neck, .Head}, {.Hips, .Belly}}
	gives, fast, through, off, near, moved, rest: f32 = 0, 0, 0, 0, max(f32), max(f32), 0
	runs, restless := 0, 0
	gives_at, fast_at, folded_at, high_at, through_at, belly_at: string
	high: f32
	belly := max(f32)
	folded := max(f32)
	for st, si in set.chains[death].states do for seed in u64(1) ..= 2 {
		r: anim.Scene_Run
		defer anim.scene_run_destroy(&r)
		anim.haul_record(&r, set, k, rig, cues, {death, si}, seed)
		runs += 1
		start := r.steps[r.first][.Victim].limp.p[.Hips]
		for i in r.first ..< len(r.steps) {
			c, b := &r.steps[i][.Attacker], &r.steps[i][.Victim]
			if !b.limp.on do continue
			at := fmt.tprintf("%s, seed %d, %.2f s, %s", st.name, seed, r.times[i], set.chains[c.player.chain].states[c.player.state].name)
			for pair in limb {
				d := b.limp.p[pair[0]] - b.limp.p[pair[1]]
				want := rig.limp.rest[pair[0]] - rig.limp.rest[pair[1]]
				if g := abs(math.sqrt(d.x * d.x + d.y * d.y + d.z * d.z) - math.sqrt(want.x * want.x + want.y * want.y + want.z * want.z)); g > gives do gives, gives_at = g, fmt.tprintf("%v to %v, %s", pair[0], pair[1], at)
			}
			for p, point in b.limp.p {
				if anim.LIMP_RADIUS[point] == 0 do continue
				if -p.y > through do through, through_at = -p.y, fmt.tprintf("%v, %s", point, at)
				d := p - r.steps[i - 1][.Victim].limp.p[point]
				if !r.steps[i - 1][.Victim].limp.on do continue
				if v := math.sqrt(d.x * d.x + d.y * d.y + d.z * d.z) / anim.RUN_DT; !(v <= fast) do fast, fast_at = v, fmt.tprintf("%v, %s", point, at)
			}
			// In between: where he has him.
			t := r.times[i]
			if t < cues[0].time || t > cues[len(cues) - 1].time do continue
			if w.by == .Shoulder {
				d := b.limp.p[.Hips] - anim.animator_bone(c, anim.model_bone(rig.skel, "RightArm"))
				off = max(off, math.sqrt(d.x * d.x + d.y * d.y + d.z * d.z))
			} else {
				// His hands are held on the wrists: do his arms get there?
				for side in ([2]string{"Left", "Right"}) {
					at: [3][3]f32
					for part, n in ([3]string{"Arm", "ForeArm", "Hand"}) do at[n] = anim.animator_bone(c, anim.model_bone(rig.skel, fmt.tprintf("%s%s", side, part)))
					span :: proc(a, b: [3]f32) -> f32 {
						d := a - b
						return math.sqrt(d.x * d.x + d.y * d.y + d.z * d.z)
					}
					off = max(off, span(c.holds[.Left_Hand if side == "Left" else .Right_Hand].target, at[0]) - span(at[0], at[1]) - span(at[1], at[2]))
				}
			}
			d := anim.animator_hips(c) - b.limp.p[.Hips]
			near = min(near, math.sqrt(d.x * d.x + d.y * d.y + d.z * d.z))
		}
		last := &r.steps[len(r.steps) - 1][.Victim]
		if !anim.limp_asleep(last) do restless += 1
		if up := linalg.mul(anim.limp_pelvis(last), [3]f32{0, 0, 1}).y; up < belly do belly, belly_at = up, fmt.tprintf("%s, seed %d", st.name, seed)
		for p, point in last.limp.p do if p.y > high do high, high_at = p.y, fmt.tprintf("%v, %s, seed %d", point, st.name, seed)
		rest = max(rest, last.limp.p[.Hips].y)
		straight := proc(p: [anim.Limp_Point][3]f32) -> f32 {
			d := p[.Head] - (p[.Left_Knee] + p[.Right_Knee]) / 2
			return math.sqrt(d.x * d.x + d.y * d.y + d.z * d.z)
		}
		if f := straight(last.limp.p) / straight(rig.limp.rest); f < folded do folded, folded_at = f, fmt.tprintf("%s, seed %d", st.name, seed)
		d := last.limp.p[.Hips] - start
		moved = min(moved, math.sqrt(d.x * d.x + d.z * d.z))
	}
	bad :: proc(failed: ^bool, is_bad: bool, format: string, args: ..any) {
		fmt.print("    ")
		fmt.printf(format, ..args)
		if is_bad {
			fmt.print("  <-- FAIL")
			failed^ = true
		}
		fmt.println()
	}
	fmt.printfln("  %d bodies", runs)
	bad(&failed, gives > HAUL_LENGTH, "bones give up to %.1f cm (%s)", gives * 100, gives_at)
	bad(&failed, !(fast <= HAUL_FAST), "joints go up to %.1f m/s (%s)", fast, fast_at)
	bad(&failed, through > HAUL_THROUGH, "at most %.1f cm into the ground (%s)", max(through, 0) * 100, through_at)
	bad(&failed, off > (0.32 if w.by == .Shoulder else 0.02), "%s by at most %.0f cm", "hips off the shoulder" if w.by == .Shoulder else "his arms too short for the wrists", off * 100)
	bad(&failed, moved < 1, "every body moved %.1f m or more", moved)
	bad(&failed, restless > 0 || rest > 0.35, "%d still moving in the end, hips up to %.0f cm high", restless, rest * 100)
	bad(&failed, high > 0.4, "nothing of him higher than %.0f cm then (%s)", high * 100, high_at)
	bad(&failed, belly < 0.3, "ends up on his back (%s is the furthest from it, %.0f deg)", belly_at, math.to_degrees(math.acos(clamp(belly, -1, 1))))
	bad(&failed, folded < HAUL_FOLDED, "lies stretched out to %.0f%% or more (%s)", folded * 100, folded_at)
	return
}

spot_distance :: proc(rig: ^anim.Rig, s: ^anim.Scene) -> f32 {
	a, _ := anim.scene_role_at(s, rig, .Attacker, 0)
	v, _ := anim.scene_role_at(s, rig, .Victim, 0)
	d := a - v
	return math.sqrt(d.x * d.x + d.z * d.z)
}

main :: proc() {
	chains_path := "assets/chains.json"
	model_path := "assets/glb/player.glb"
	anims_dir := "assets/anims"
	units: f32 = 100 // player.glb is in centimetres
	strict := false
	for arg in os.args[1:] {
		key, _, value := strings.partition(arg, "=")
		switch key {
		case "-chains": chains_path = value
		case "-model":  model_path = value
		case "-anims":  anims_dir = value
		case "-units":  units, _ = strconv.parse_f32(value)
		case "-strict": strict = true
		case:
			fmt.eprintfln("unknown argument %s (use -chains= -model= -anims= -units= -strict)", arg)
			os.exit(2)
		}
	}

	clips := anim.clip_load_folder(anims_dir)
	if len(clips) == 0 {
		fmt.eprintfln("no clips in %s", anims_dir)
		os.exit(1)
	}
	set, ok := anim.chain_load(chains_path, &clips)
	if !ok do os.exit(1)
	character, model_err := model.load(model_path)
	if model_err != "" {
		fmt.eprintfln("%s: %s", model_path, model_err)
		os.exit(1)
	}
	rig, rig_ok := anim.rig_make(character.skeleton, clips[:], units)
	if !rig_ok {
		fmt.eprintfln("%s: cannot retarget onto this model", model_path)
		os.exit(1)
	}
	fmt.printfln("%s: %d chains, flags %v", chains_path, len(set.chains), set.flags)

	ik := anim.limb_ik_make(character.skeleton)
	defer anim.limb_ik_destroy(&ik)

	failed := 0
	for c, ci in set.chains {
		opts: anim.Run_Options
		anim.run_options_reset(&opts, set, ci)
		r: anim.Run
		anim.run_record(&r, set, ci, &opts, &rig)

		fmt.printfln("\n== %s  (%.2f s)", c.name, anim.run_duration(&r))
		problems := make([dynamic]string, context.temp_allocator)
		for seg, k in r.segments {
			st := set.chains[seg.chain].states[seg.state]
			root := anim.rig_to_world(&rig, r.steps[seg.first].root)
			name := st.name if seg.chain == ci else fmt.tprintf("%s.%s", set.chains[seg.chain].name, st.name)
			fmt.printf("  %6.2fs  %-10s %-20s root (%5.2f, %5.2f, %5.2f) m", f32(seg.first) * anim.RUN_DT, name, clips[seg.clip].name, root.x, root.y, root.z)
			if k > 0 {
				mark := ""
				if seg.pop >= anim.POP_BAD {
					mark = "  <-- POP"
					append(&problems, fmt.tprintf("seam into %s pops %.1f cm", name, seg.pop * 100))
				}
				fmt.printf("   seam pop %.1f cm%s", seg.pop * 100, mark)
				if seg.facing_ok {
					turn_mark := ""
					if anim.seg_spins(&r, seg) {
						turn_mark = "  <-- TURN"
						append(&problems, fmt.tprintf("seam into %s turns the body %.0f deg", name, seg.facing))
					}
					fmt.printf("   facing %+.0f deg%s   join %.0f cm", seg.facing, turn_mark, seg.cost)
				}
			}
			if st.loop {
				rt := rig.rts[seg.clip]
				cyc := anim.rig_to_world(&rig, rt.root_motion[len(rt.root_motion) - 1])
				fmt.printf("   each cycle (%.2f, %.2f, %.2f) m in %.2f s", cyc.x, cyc.y, cyc.z, rt.duration / st.speed)
				if rt.root_yaw != nil do fmt.printf(", turning %+.0f deg", math.to_degrees(rt.root_yaw[len(rt.root_yaw) - 1]))
			}
			fmt.println()
		}
		// Random exits, or a player steering, can keep a chain going for ever; what may not
		// happen is a state it never gets out of.
		random := anim.chain_has_random(&set.chains[ci])
		if r.cut do fmt.println("  note: the run was cut off after a minute")
		for name in dead_ends(&set.chains[ci], ci) do append(&problems, fmt.tprintf("from %s no way leads to the end or to another chain", name))
		branches := chain_branches(&set.chains[ci])
		branches_add(branches, &r, ci, clips[:])

		// Pools: how their takes join, and the chain's seams under other picks.
		pooled := false
		for &st, si in c.states {
			for k in st.clips {
				measured := clips[k].loop
				// The other way round, a loop played once, is fine: it ends where it starts.
				if st.loop && measured == .Once {
					fmt.printfln("  note: %s has \"loop\": true but %s is a one-shot (renamed or mis-sorted?)", st.name, clips[k].name)
				}
			}
			// A loop on the ground that rises or sinks a little: ladders and stairs climb
			// much more for the ground they cover.
			if st.loop do for k in st.clips {
				m := anim.rig_to_world(&rig, rig.rts[k].root_motion[len(rig.rts[k].root_motion) - 1])
				if abs(m.y) > CREEP_BAD && abs(m.y) < max(0.1, 0.2 * math.sqrt(m.x * m.x + m.z * m.z)) {
					append(&problems, fmt.tprintf("%s: %s %s %.1f cm every cycle", st.name, clips[k].name, "climbs" if m.y > 0 else "sinks", abs(m.y) * 100))
				}
			}
			for k in st.clips do if dead := anim.clip_dead_joints(rig.rts[k], rig.skel); len(dead) > 0 {
				append(&problems, fmt.tprintf("%s: %s: %v never leaves the rest pose: lost in the capture (\"legs\" can replace legs)", st.name, clips[k].name, dead))
			}
			if len(st.clips) < 2 do continue
			pooled = true
			if st.ways {
				check_ways(&rig, set, ci, si, &problems)
				continue
			}
			check_pool(&rig, clips[:], c, &st, si, &problems)
		}
		if pooled || random {
			worst, worst_turn: f32
			worst_at, worst_turn_at := "", ""
			for seed in u64(2) ..= SEEDS {
				o2: anim.Run_Options
				o2.seed = seed
				anim.run_options_reset(&o2, set, ci)
				o2.way = f32(seed) * math.PI * 2 / 16
				r2: anim.Run
				anim.run_record(&r2, set, ci, &o2, &rig)
				branches_add(branches, &r2, ci, clips[:])
				for seg, k in r2.segments {
					if k > 0 && abs(seg.facing) > abs(worst_turn) && anim.seg_spins(&r2, seg) {
						worst_turn = seg.facing
						worst_turn_at = fmt.tprintf("seed %d, into %s (%s)", seed, set.chains[seg.chain].states[seg.state].name, clips[seg.clip].name)
					}
					if k == 0 || seg.pop <= worst do continue
					worst = seg.pop
					worst_at = fmt.tprintf("seed %d, into %s (%s)", seed, set.chains[seg.chain].states[seg.state].name, clips[seg.clip].name)
				}
				anim.run_destroy(&r2)
				anim.run_options_destroy(&o2)
			}
			if worst_at != "" {
				fmt.printf("  seeds 2-%d: worst seam pop %.1f cm (%s)", SEEDS, worst * 100, worst_at)
				if worst >= anim.POP_BAD {
					fmt.print("  <-- POP")
					append(&problems, fmt.tprintf("with other picks a seam pops %.1f cm (%s)", worst * 100, worst_at))
				}
				fmt.println()
			}
			if worst_turn != 0 {
				append(&problems, fmt.tprintf("with other picks a seam turns the body %.0f deg (%s)", worst_turn, worst_turn_at))
			}
		}

		check_branches(&rig, set, clips[:], ci, branches, &problems)
		for s, si in set.scenes do if s.chain == ci {
			check_scene(&rig, set, si, &ik, &problems)
			check_carry(&rig, set, si, &problems)
		}

		// Feet locked on their plants by IK, as the sandbox plays them.
		lr := anim.run_lock_report(&r, &rig, &ik)
		if lr.plants > 0 {
			fmt.printf("  feet: %d plants locked by IK, slides up to %.1f cm taken out", lr.plants, lr.largest * 100)
			if lr.out_of_reach > 0 {
				fmt.printf("; %d out of reach (%.1f cm short)", lr.out_of_reach, lr.worst_miss * 100)
				if strict do append(&problems, fmt.tprintf("%d foot plants out of reach", lr.out_of_reach))
			}
			fmt.println()
		}

		if r.ladder.ok {
			on, off, floor := 0, 0, 0
			worst: anim.Run_Contact
			worst_off: f32 = 0
			for h in r.contacts {
				if h.ground {
					floor += 1
					continue
				}
				if anim.off_ladder(&r, h) {
					off += 1
					if d := max(abs(h.rung_dy), abs(h.plane_dz)); d > worst_off do worst, worst_off = h, d
				} else {
					on += 1
				}
			}
			fmt.printf("  ladder: rungs %.3f m apart; holds: %d on the ladder, %d off, %d on the floor", r.ladder.pitch, on, off, floor)
			if off > 0 {
				fmt.printf(" (worst: %s %v at %.2fs, %.0f cm off the rungs, %.0f cm off the plane)",
					set.chains[worst.chain].states[worst.state].name, worst.limb, f32(worst.first) * anim.RUN_DT, worst.rung_dy * 100, worst.plane_dz * 100)
				if strict do append(&problems, fmt.tprintf("%d holds miss the ladder", off))
			}
			fmt.println()

			// The same holds snapped onto the rungs by IK, as the sandbox plays them.
			rep := anim.run_snap_report(&r, &rig, &ik)
			fmt.printf("  snapped: %d holds moved onto the rungs by IK, largest move %.1f cm", rep.holds, rep.largest * 100)
			if rep.out_of_reach > 0 {
				w := rep.worst
				fmt.printf("; %d out of reach (worst: %s %v at %.2fs, %.1f cm short)", rep.out_of_reach,
					set.chains[w.chain].states[w.state].name, w.limb, f32(w.first) * anim.RUN_DT, rep.worst_miss * 100)
				if strict do append(&problems, fmt.tprintf("%d holds out of reach", rep.out_of_reach))
			} else if rep.holds > 0 {
				fmt.print(", all reached")
			}
			fmt.println()

			// The body has to stay on its own side of the rungs until it is over the top.
			th := anim.run_through_report(&r, &rig, &ik)
			fmt.printf("  body: up to %.1f cm past the rungs", th.worst * 100)
			if th.worst > 0 {
				s := &r.steps[th.step].player
				fmt.printf(" (%s %s at %.2fs)", set.chains[s.chain].states[s.state].name, th.bone, f32(th.step) * anim.RUN_DT)
			}
			if th.worst > anim.THROUGH_BAD {
				fmt.print("  <-- THROUGH")
				append(&problems, fmt.tprintf("climbs through the ladder: %s %.0f cm past the rungs", th.bone, th.worst * 100))
			}
			fmt.println()
		}

		if len(problems) > 0 {
			failed += 1
			for p, i in problems do if !slice.contains(problems[:i], p) do fmt.printfln("  FAIL: %s", p)
		} else {
			fmt.println("  ok")
		}
		anim.run_destroy(&r)
		anim.run_options_destroy(&opts)
		free_all(context.temp_allocator)
	}
	for k in 0 ..< len(set.hauls) {
		if check_haul(&rig, set, k) do failed += 1
		else do fmt.println("  ok")
	}
	if failed > 0 {
		fmt.printfln("\n%d of %d chains and hauls failed", failed, len(set.chains) + len(set.hauls))
		os.exit(1)
	}
}
