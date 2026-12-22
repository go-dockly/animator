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
// a jump past anim.TURN_BAD degrees is the character spinning round, and fails), the join's pose cost (anim.desc_cost, centimetres, as libgraph ranks
// joins: below anim.DESC_GOOD a short crossfade hides it), and for
// ladder chains how many hand and foot holds land on the fitted ladder, and whether
// IK can move every one of them onto its rung (anim.run_pose).
//
// For states with a clip pool it prints, for loops, the seam pop between every pair of
// takes as a reroll makes it (and whether "reroll": true is safe), and plays the chain
// again with seeds 2..SEEDS to find the worst seam any pick produces. A state whose
// "loop" disagrees with what the converter measured for its clips gets a note.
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

SEEDS :: u64(16) // runs per pooled chain: seed 1 (printed above) and 2 ..= SEEDS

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
		if r.cut do append(&problems, "did not finish within a minute")

		// Pools: how their takes join, and the chain's seams under other picks.
		pooled := false
		for &st, si in c.states {
			for k in st.clips {
				measured := clips[k].loop
				if measured != .Unknown && (measured == .Loops) != st.loop {
					fmt.printfln("  note: %s has \"loop\": %v but %s %s (renamed or mis-sorted?)",
						st.name, st.loop, clips[k].name, "loops" if measured == .Loops else "is a one-shot")
				}
			}
			if len(st.clips) < 2 do continue
			pooled = true
			check_pool(&rig, clips[:], c, &st, si, &problems)
		}
		if pooled {
			worst: f32 = 0
			worst_at := ""
			unfinished := 0
			for seed in u64(2) ..= SEEDS {
				o2: anim.Run_Options
				o2.seed = seed
				anim.run_options_reset(&o2, set, ci)
				r2: anim.Run
				anim.run_record(&r2, set, ci, &o2, &rig)
				if r2.cut do unfinished += 1
				for seg, k in r2.segments {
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
			if unfinished > 0 do append(&problems, fmt.tprintf("%d seeds did not finish within a minute", unfinished))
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
