// Checks the chain file against the clips and plays every chain through on a
// character, the same way the sandbox does (anim.run_record).
//
//   odin run tools/chaincheck                      # assets/chains.json on assets/glb/player.glb
//   odin run tools/chaincheck -- -strict           # holds that miss a ladder fail too
//   odin run tools/chaincheck -- -chains=other.json -model=other.glb -units=1
//
// For each chain it prints where each state starts (root position, metres: x right,
// y up, z forward), the travel per loop cycle, how much each seam pops (the largest
// change of the hips' movement from one step to the next around the switch), and for
// ladder chains how many hand and foot holds land on the fitted ladder, and whether
// IK can move every one of them onto its rung (anim.run_pose).
//
// Exit status 1 if the file doesn't load, a chain doesn't finish, or a seam pops more
// than anim.POP_BAD; with -strict also if a hold misses the ladder by more than
// anim.HOLD_BAD, or IK can't reach a rung by anim.HOLD_OK. Needs a window (raylib loads the model's meshes): headless, run it
// under xvfb-run.
package chaincheck

import "core:fmt"
import "core:os"
import "core:strconv"
import "core:strings"
import rl "vendor:raylib"

import anim "../../anim"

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
			fmt.printf("  %6.2fs  %-10s %-20s root (%5.2f, %5.2f, %5.2f) m", f32(seg.first) * anim.RUN_DT, name, clips[st.clip].name, root.x, root.y, root.z)
			if k > 0 {
				mark := ""
				if seg.pop >= anim.POP_BAD {
					mark = "  <-- POP"
					append(&problems, fmt.tprintf("seam into %s pops %.1f cm", name, seg.pop * 100))
				}
				fmt.printf("   seam pop %.1f cm%s", seg.pop * 100, mark)
			}
			if st.loop {
				rt := rig.rts[st.clip]
				cyc := anim.rig_to_world(&rig, rt.root_motion[len(rt.root_motion) - 1])
				fmt.printf("   each cycle (%.2f, %.2f, %.2f) m in %.2f s", cyc.x, cyc.y, cyc.z, rt.duration / st.speed)
			}
			fmt.println()
		}
		if r.cut do append(&problems, "did not finish within a minute")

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
