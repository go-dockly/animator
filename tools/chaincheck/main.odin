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
// For states with random exits it walks every branch: the seeds above count which exits
// they took, and an exit they all missed is played from its own state with even odds.
// Each branch prints how often it comes up (anim.exit_share) and its worst seam, and
// fails by the same limits.
//
// Exit status 1 if the file doesn't load, a chain doesn't finish, a seam pops more
// than anim.POP_BAD under any seed, a seam turns the body more than anim.TURN_BAD,
// the body goes through a ladder by more than anim.THROUGH_BAD, a rerolling pool has a
// take pair that pops, or a ladder pool's takes climb different heights; with -strict
// also if a hold misses the ladder by more than anim.HOLD_BAD, or IK can't reach a rung
// by anim.HOLD_OK. Needs a window (raylib loads the model's meshes): headless, run it
// under xvfb-run.
package chaincheck

import "core:fmt"
import "core:math"
import "core:os"
import "core:strconv"
import "core:strings"
import rl "vendor:raylib"

import anim "../../anim"

SEEDS :: u64(16) // runs per chain with pools or random exits: seed 1 (printed above) and 2 ..= SEEDS
BRANCH_SEEDS :: u64(256) // tries to reach a random exit the seeds above never took, starting at its state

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

// One random exit over the runs that took it: how often, and its worst seam.
Branch :: struct {
	state, exit: int,
	taken:       int,
	forced:      bool, // only came up when the run started at its state
	pop:         f32,
	facing:      f32, // the largest either way, signed
	cost:        f32,
}

// Count the random exits a run took and keep each one's worst seam.
branches_add :: proc(branches: []Branch, r: ^anim.Run, chain: int, forced := false) {
	note :: proc(branches: []Branch, state, exit: int, seg: ^anim.Run_Segment, forced: bool) {
		for &b in branches do if b.state == state && b.exit == exit {
			if b.taken == 0 do b.forced = forced
			b.taken += 1
			if seg == nil do return
			b.pop = max(b.pop, seg.pop)
			b.cost = max(b.cost, seg.cost)
			if abs(seg.facing) > abs(b.facing) do b.facing = seg.facing
		}
	}
	for &seg, k in r.segments {
		if k == 0 || seg.exit < 0 || r.segments[k - 1].chain != chain do continue
		note(branches, r.segments[k - 1].state, seg.exit, &seg, forced)
	}
	// An exit to "done" starts no segment.
	end := &r.steps[len(r.steps) - 1].player
	if end.done && end.last_exit >= 0 && end.chain == chain do note(branches, end.state, end.last_exit, nil, forced)
}

// Walk every random exit of the chain and judge its seam. `branches` has what the
// seeded runs took; an exit they missed is played from its own state, with even odds,
// until it comes up.
check_branches :: proc(rig: ^anim.Rig, set: ^anim.Chain_Set, ci: int, branches: []Branch, problems: ^[dynamic]string) {
	c := &set.chains[ci]
	for &b in branches {
		if b.taken > 0 do continue
		st := &c.states[b.state]
		start, chance := c.start, st.chance
		weights := make([]f32, len(st.next), context.temp_allocator)
		for &t, k in st.next do weights[k], t.weight = t.weight, 1
		c.start, st.chance = b.state, 1
		for seed in u64(1) ..= BRANCH_SEEDS {
			o: anim.Run_Options
			o.seed = seed
			anim.run_options_reset(&o, set, ci)
			r: anim.Run
			anim.run_record(&r, set, ci, &o, rig)
			branches_add(branches, &r, ci, forced = true)
			anim.run_destroy(&r)
			anim.run_options_destroy(&o)
			if b.taken > 0 do break
		}
		c.start, st.chance = start, chance
		for &t, k in st.next do t.weight = weights[k]
	}

	for &st, si in c.states {
		if st.chance <= 0 do continue
		if st.loop {
			fmt.printfln("  random from %s: %.0f%% a cycle, after %.1f cycles on average", st.name, st.chance * 100, 1 / st.chance)
		} else {
			fmt.printfln("  random from %s, when it ends:", st.name)
		}
		for b in branches {
			if b.state != si do continue
			t := st.next[b.exit]
			to := anim.transition_target(set, ci, t)
			fmt.printf("    %3.0f%% -> %-12s", anim.exit_share(&st, b.exit) * 100, to)
			if b.taken == 0 {
				fmt.println(" never taken  <-- UNWALKED")
				append(problems, fmt.tprintf("random exit %s -> %s never came up", st.name, to))
				continue
			}
			fmt.printf(" taken %d times%s", b.taken, " (only when started there)" if b.forced else "")
			if t.to_state != anim.DONE {
				fmt.printf("   worst: seam pop %.1f cm   facing %+.0f deg   join %.0f cm", b.pop * 100, b.facing, b.cost)
				if b.pop >= anim.POP_BAD {
					fmt.print("  <-- POP")
					append(problems, fmt.tprintf("random exit %s -> %s pops %.1f cm", st.name, to, b.pop * 100))
				}
				if abs(b.facing) >= anim.TURN_BAD {
					fmt.print("  <-- TURN")
					append(problems, fmt.tprintf("random exit %s -> %s turns the body %.0f deg", st.name, to, b.facing))
				}
			}
			fmt.println()
		}
	}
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

	rl.SetTraceLogLevel(.WARNING)
	rl.SetConfigFlags({.WINDOW_HIDDEN})
	rl.InitWindow(64, 64, "chaincheck")
	defer rl.CloseWindow()

	clips := anim.clip_load_folder(anims_dir)
	if len(clips) == 0 {
		fmt.eprintfln("no clips in %s", anims_dir)
		os.exit(1)
	}
	set, ok := anim.chain_load(chains_path, clips[:])
	if !ok do os.exit(1)
	model := rl.LoadModel(strings.clone_to_cstring(model_path))
	rig, rig_ok := anim.rig_make(model, clips[:], units)
	if !rig_ok {
		fmt.eprintfln("%s: cannot retarget onto this model", model_path)
		os.exit(1)
	}
	fmt.printfln("%s: %d chains, flags %v", chains_path, len(set.chains), set.flags)

	ik := anim.limb_ik_make(model)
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
					if abs(seg.facing) >= anim.TURN_BAD {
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
		// Random exits can keep a run going; without them, a minute means it is stuck.
		random := anim.chain_has_random(&set.chains[ci])
		if r.cut {
			if random do fmt.println("  note: cut off after a minute; random exits kept it going")
			else do append(&problems, "did not finish within a minute")
		}
		branches := make([dynamic]Branch, context.temp_allocator)
		for st, si in c.states do for t, k in st.next do if t.trigger == .Random do append(&branches, Branch{state = si, exit = k})
		branches_add(branches[:], &r, ci)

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
			if len(st.clips) < 2 do continue
			pooled = true
			check_pool(&rig, clips[:], c, &st, si, &problems)
		}
		if pooled || random {
			worst, worst_turn: f32
			worst_at, worst_turn_at := "", ""
			unfinished := 0
			for seed in u64(2) ..= SEEDS {
				o2: anim.Run_Options
				o2.seed = seed
				anim.run_options_reset(&o2, set, ci)
				r2: anim.Run
				anim.run_record(&r2, set, ci, &o2, &rig)
				if r2.cut && !random do unfinished += 1
				branches_add(branches[:], &r2, ci)
				for seg, k in r2.segments {
					if k > 0 && abs(seg.facing) > abs(worst_turn) {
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
			if abs(worst_turn) >= anim.TURN_BAD {
				append(&problems, fmt.tprintf("with other picks a seam turns the body %.0f deg (%s)", worst_turn, worst_turn_at))
			}
			if unfinished > 0 do append(&problems, fmt.tprintf("%d seeds did not finish within a minute", unfinished))
		}

		if random do check_branches(&rig, set, ci, branches[:], &problems)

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
			for p in problems do fmt.printfln("  FAIL: %s", p)
		} else {
			fmt.println("  ok")
		}
		anim.run_destroy(&r)
		anim.run_options_destroy(&opts)
		free_all(context.temp_allocator)
	}
	if failed > 0 {
		fmt.printfln("\n%d of %d chains failed", failed, len(set.chains))
		os.exit(1)
	}
}
