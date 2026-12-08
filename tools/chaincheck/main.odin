// Checks chains.json against the clips and runs every chain on a character,
// reporting each seam and the largest sudden change in the hips' movement between two
// frames (a pop at a seam shows up there; a fast but smooth clip doesn't).
//
//   odin run tools/chaincheck -- [assets/chains.json] [assets/glb/player.glb]
//
// Flags are fired automatically: loops get their exit flag after 3 cycles. Root
// positions are in metres, character space (x right, y up, z forward); use them to
// place anchors: e.g. the ladder's bottom anchor sits where "climb" starts minus
// "enter"'s offset, and a ladder of height h needs (h - fixed rise) / cycle rise cycles.
package chaincheck

import "core:fmt"
import "core:math/linalg"
import "core:os"
import rl "vendor:raylib"

import anim "../../anim"

DT :: 1.0 / 60

main :: proc() {
	chains_path := len(os.args) > 1 ? os.args[1] : "assets/chains.json"
	model_path := len(os.args) > 2 ? os.args[2] : "assets/glb/player.glb"

	rl.SetTraceLogLevel(.WARNING)
	rl.SetConfigFlags({.WINDOW_HIDDEN})
	rl.InitWindow(64, 64, "chaincheck")
	defer rl.CloseWindow()

	clips := anim.clip_load_folder("assets/anims")
	set, ok := anim.chain_load(chains_path, clips[:])
	if !ok do os.exit(1)
	fmt.printfln("%s: %d chains, flags %v", chains_path, len(set.chains), set.flags)

	model := rl.LoadModel(fmt.ctprint(model_path))
	rts := make([]anim.Retarget, len(clips))
	for c, i in clips do rts[i], _ = anim.retarget(model, c)

	for c, ci in set.chains {
		fmt.printfln("\n== %s", c.name)
		p: anim.Chain_Player
		anim.chain_start(&p, set, ci)
		root: [3]f32
		prev_hips := hips_world(&p, rts, root)
		prev_step: [3]f32
		first := true
		worst: f32 = 0
		worst_at := ""
		last_state := -1
		last_chain := -1
		cycles := 0
		prev_t: f32 = 0
		for step in 0 ..< 60 * 40 {
			st := anim.chain_current(&p)
			if p.state != last_state || p.chain != last_chain {
				up := linalg.mul(1 / rts[st.clip].correction, root)
				fmt.printf("  %6.2fs  -> %-10s (%s)  root (%.2f, %.2f, %.2f) m", f32(step) * DT, st.name, clips[st.clip].name,
					up.x / M, up.y / M, up.z / M)
				if st.loop {
					rt := rts[st.clip]
					cyc := linalg.mul(1 / rt.correction, rt.root_motion[len(rt.root_motion) - 1]) / M
					fmt.printf("   each cycle (%.2f, %.2f, %.2f) m in %.2f s", cyc.x, cyc.y, cyc.z, rt.duration / st.speed)
				}
				fmt.println()
				last_state, last_chain, cycles, prev_t = p.state, p.chain, 0, 0
			}
			// Fire the exit flag of a loop after 3 cycles.
			if st.loop {
				if p.time < prev_t || p.time >= f32(cycles + 1) * rts[st.clip].duration do cycles += 1
				if cycles >= 3 do for t in st.next do if t.trigger == .Flag {
					anim.chain_set_flag(&p, set.flags[t.flag])
					break
				}
			}
			prev_t = p.time
			root += anim.chain_update(&p, rts, DT)
			if p.done && p.from_clip < 0 do break
			h := hips_world(&p, rts, root)
			// A pop is a sudden change of the hips' velocity, not a fast clip.
			step_v := h - prev_hips
			jerk := linalg.length(step_v - prev_step) / M
			prev_step = step_v
			if first {
				first = false
				jerk = 0
			}
			if d := jerk; d > worst {
				worst = d
				worst_at = fmt.aprintf("%.2fs in %s", f32(step + 1) * DT, anim.chain_current(&p).name)
			}
			prev_hips = h
		}
		end := linalg.mul(1 / rts[0].correction, root)
		fmt.printfln("  done: root (%.2f, %.2f, %.2f) m, largest change of hips step %.3f m (%s)%s", end.x / M, end.y / M, end.z / M, worst, worst_at,
			"  <-- POP" if worst > 0.03 else "")
	}
}

M :: 100 // player.glb units per metre

// Hips in model space, root included, blended the way chain_apply blends.
hips_world :: proc(p: ^anim.Chain_Player, rts: []anim.Retarget, root: [3]f32) -> [3]f32 {
	a, fa, b, fb, w := anim.chain_pose(p, rts)
	ha := frame_hips(rts[a], fa)
	hb := frame_hips(rts[b], fb)
	// The alignment still owed to the root is where the hips are drawn relative to now.
	return root + ha + (hb - ha) * w
}

frame_hips :: proc(rt: anim.Retarget, f: f32) -> [3]f32 {
	return anim.hips_at(rt, f / rt.fps, false)
}
