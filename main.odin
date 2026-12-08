// Retarget sandbox: plays every clip in anims/ on glb/player.glb.
//
//   odin run tools/fbx2anim -- fbx anims    (once, and whenever fbx/ changes)
//   odin run .
//
// LEFT / RIGHT  previous / next clip        SPACE  pause
// UP / DOWN     playback speed              M      root motion: travel / in place
// L             loop / play once            B      mesh, mesh + bones, bones
// mouse drag    orbit                       wheel  zoom
// C             clips / chains (chains.json)
//
// In chain mode LEFT / RIGHT pick a chain, 1-9 fire a flag the current state listens
// to (ENTER fires the first), R restarts.
package main

import "core:fmt"
import "core:math"
import "core:math/linalg"
import "core:strings"
import rl "vendor:raylib"
import rlgl "vendor:raylib/rlgl"

import "anim"

MODEL_PATH :: "glb/player.glb"
ANIM_DIR :: "anims"
CHAINS_PATH :: "chains.json"
MODEL_UNITS_PER_METRE :: 100 // player.glb is in centimetres
TRAVEL_RESET_METRES :: 8      // with root motion on, start over once this far out

Entry :: struct {
	name:  string,
	rt:    anim.Retarget,
	speed: f32, // travel speed in m/s, on this character
}

Mode :: enum {
	Clips,
	Chains,
}

View :: enum {
	Mesh,
	Mesh_And_Bones,
	Bones,
}

main :: proc() {
	rl.SetConfigFlags({.MSAA_4X_HINT, .WINDOW_RESIZABLE})
	rl.InitWindow(1280, 800, "animator: retarget sandbox")
	defer rl.CloseWindow()
	rl.SetTargetFPS(60)

	model := rl.LoadModel(MODEL_PATH)
	defer rl.UnloadModel(model)
	if model.skeleton.boneCount == 0 {
		fmt.eprintfln("%s has no skeleton", MODEL_PATH)
		return
	}
	scale: f32 = 1.0 / MODEL_UNITS_PER_METRE

	clips := anim.clip_load_folder(ANIM_DIR)
	defer {
		for &c in clips do anim.clip_destroy(&c)
		delete(clips)
	}
	if len(clips) == 0 {
		fmt.eprintfln("no clips in %s/ - run: odin run tools/fbx2anim -- fbx %s", ANIM_DIR, ANIM_DIR)
		return
	}

	// Chains before retargeting: the file's clip options (vertical root motion) change the clips.
	chains, chains_ok := anim.chain_load(CHAINS_PATH, clips[:])
	defer anim.chain_set_destroy(chains)
	if !chains_ok do fmt.eprintfln("%s not loaded, chain mode off", CHAINS_PATH)

	// One retarget per clip, in clip order (chains refer to clips by index).
	entries := make([dynamic]Entry)
	rts := make([]anim.Retarget, len(clips))
	defer {
		for &rt in rts do anim.retarget_destroy(&rt)
		delete(rts)
		delete(entries)
	}
	for c, i in clips {
		rt, ok := anim.retarget(model, c)
		if !ok do return
		rts[i] = rt
		travel := rt.root_motion[len(rt.root_motion) - 1] * scale
		append(&entries, Entry{name = c.name, rt = rt, speed = linalg.length(travel) / rt.duration})
	}
	if entries[0].rt.missing > 0 {
		fmt.printfln("note: %d model bones have no match in the clips and keep their rest pose", entries[0].rt.missing)
	}

	current := 0
	for e, i in entries {
		if e.name == "idle" do current = i
	}
	time: f32 = 0
	playback: f32 = 1
	paused, travel, loop := false, true, true
	view := View.Mesh
	mode := Mode.Clips
	chain := 0
	player: anim.Chain_Player
	chain_root: [3]f32 // model space, accumulated from chain_update
	done_for: f32 = 0
	if chains_ok do anim.chain_start(&player, chains, chain)

	yaw: f32 = 0.6
	distance: f32 = 4.5
	camera := rl.Camera3D{up = {0, 1, 0}, fovy = 45, projection = .PERSPECTIVE}

	for !rl.WindowShouldClose() {
		defer free_all(context.temp_allocator)

		// Input
		if rl.IsKeyPressed(.C) && chains_ok do mode = .Chains if mode == .Clips else .Clips
		if mode == .Clips {
			if rl.IsKeyPressed(.RIGHT) do current, time = (current + 1) % len(entries), 0
			if rl.IsKeyPressed(.LEFT) do current, time = (current + len(entries) - 1) % len(entries), 0
		} else {
			restart := rl.IsKeyPressed(.R) || (player.done && done_for > 1.5)
			if rl.IsKeyPressed(.RIGHT) do chain, restart = (chain + 1) % len(chains.chains), true
			if rl.IsKeyPressed(.LEFT) do chain, restart = (chain + len(chains.chains) - 1) % len(chains.chains), true
			if restart {
				anim.chain_start(&player, chains, chain)
				chain_root, done_for = {}, 0
			}
			listens := chain_listens(&player)
			for f, k in listens {
				if rl.IsKeyPressed(rl.KeyboardKey(int(rl.KeyboardKey.ONE) + k)) || (k == 0 && rl.IsKeyPressed(.ENTER)) {
					anim.chain_set_flag(&player, chains.flags[f])
				}
			}
		}
		if rl.IsKeyPressed(.UP) do playback = min(playback * 1.25, 4)
		if rl.IsKeyPressed(.DOWN) do playback = max(playback / 1.25, 0.05)
		if rl.IsKeyPressed(.SPACE) do paused = !paused
		if rl.IsKeyPressed(.M) do travel, time = !travel, 0
		if rl.IsKeyPressed(.L) do loop, time = !loop, 0
		if rl.IsKeyPressed(.B) {
			switch view {
			case .Mesh:           view = .Mesh_And_Bones
			case .Mesh_And_Bones: view = .Bones
			case .Bones:          view = .Mesh
			}
		}
		if rl.IsMouseButtonDown(.LEFT) do yaw -= rl.GetMouseDelta().x * 0.01
		distance = clamp(distance - rl.GetMouseWheelMove() * 0.4, 1.5, 15)

		e := &entries[current]
		dt := rl.GetFrameTime() * playback
		if paused do dt = 0
		time += dt

		// Pose
		frame := anim.frame_at(e.rt, time, loop)
		if mode == .Clips {
			rl.UpdateModelAnimation(model, e.rt.animation, frame)
		} else {
			before := player.state + player.chain * 1000
			chain_root += anim.chain_update(&player, rts, dt)
			// Flags in the sandbox are one-off key presses; a game keeps them current.
			if player.state + player.chain * 1000 != before do player.flags = {}
			if player.done do done_for += dt
			anim.chain_apply(&player, model, rts)
		}

		// The retarget knows how the model's axes relate to clip space (Y-up, facing +Z),
		// so standing the model up is just the inverse of that correction.
		to_world := 1 / e.rt.correction
		model.transform = rl.QuaternionToMatrix(to_world)

		position: [3]f32
		if mode == .Chains {
			position = linalg.mul(to_world, chain_root) * scale
		} else if travel {
			position = linalg.mul(to_world, anim.root_motion_at(e.rt, time, loop)) * scale
			if linalg.length(position) > TRAVEL_RESET_METRES {
				time = 0
				position = {}
			}
		}

		camera.target = position + [3]f32{0, 1, 0}
		camera.position = camera.target + [3]f32{math.sin(yaw) * distance, 0.6, math.cos(yaw) * distance}

		// Draw
		rl.BeginDrawing()
		rl.ClearBackground({30, 32, 38, 255})
		rl.BeginMode3D(camera)
		rl.DrawGrid(20, 1)
		if view != .Bones {
			rl.DrawModel(model, position, scale, rl.WHITE)
		}
		if view != .Mesh {
			rlgl.DrawRenderBatchActive()
			rlgl.DisableDepthTest()
			draw_bones(model, to_world, position, scale)
			rlgl.DrawRenderBatchActive()
			rlgl.EnableDepthTest()
		}
		rl.EndMode3D()
		if mode == .Clips {
			draw_hud(entries[:], current, frame, playback, paused, travel, loop, view)
		} else {
			draw_chain_hud(&player, chains, clips[:], rts, chain, playback, paused)
		}
		rl.EndDrawing()
	}
}

draw_bones :: proc(model: rl.Model, to_world: quaternion128, position: [3]f32, scale: f32) {
	world :: proc(p: [3]f32, to_world: quaternion128, position: [3]f32, scale: f32) -> [3]f32 {
		return position + linalg.mul(to_world, p) * scale
	}
	for i in 0 ..< int(model.skeleton.boneCount) {
		p := world(model.currentPose[i].translation, to_world, position, scale)
		rl.DrawSphere(p, 0.012, rl.GOLD)
		if parent := int(model.skeleton.bones[i].parent); parent >= 0 {
			rl.DrawLine3D(world(model.currentPose[parent].translation, to_world, position, scale), p, rl.ORANGE)
		}
	}
}

draw_hud :: proc(entries: []Entry, current: int, frame, playback: f32, paused, travel, loop: bool, view: View) {
	x: i32 = 16
	y: i32 = 16
	for e, i in entries {
		color := rl.RAYWHITE if i == current else rl.Fade(rl.LIGHTGRAY, 0.55)
		label := fmt.ctprintf("%s %s", ">" if i == current else " ", e.name)
		rl.DrawText(label, x, y, 18, color)
		y += 20
	}

	e := entries[current]
	lines := [?]cstring {
		fmt.ctprintf("%s   frame %.1f / %d   %.2f s", e.name, frame, e.rt.animation.keyframeCount - 1, e.rt.duration),
		fmt.ctprintf("travel %.2f m/s on this character (clip x%.2f size)   bones not in clip: %d", e.speed, e.rt.scale / MODEL_UNITS_PER_METRE, e.rt.missing),
		fmt.ctprintf("speed x%.2f%s   root motion: %s   %s   view: %v", playback, "  [paused]" if paused else "", "travel" if travel else "in place", "loop" if loop else "once", view),
		"LEFT/RIGHT clip   SPACE pause   UP/DOWN speed   M root motion   L loop   B bones   C chains   drag orbit   wheel zoom",
	}
	ly := rl.GetScreenHeight() - i32(len(lines)) * 24 - 12
	for l in lines {
		rl.DrawText(l, x, ly, 18, rl.RAYWHITE)
		ly += 24
	}
	rl.DrawFPS(rl.GetScreenWidth() - 90, 12)
}

// Flags the current state reacts to: its own transitions, then the chain's interrupts.
chain_listens :: proc(p: ^anim.Chain_Player) -> []int {
	out := make([dynamic]int, context.temp_allocator)
	if p.done do return out[:]
	st := anim.chain_current(p)
	add :: proc(out: ^[dynamic]int, ts: []anim.Transition) {
		for t in ts do if t.trigger == .Flag {
			found := false
			for f in out do if f == t.flag do found = true
			if !found do append(out, t.flag)
		}
	}
	add(&out, st.next)
	if st.interruptible do add(&out, p.set.chains[p.chain].interrupts)
	return out[:]
}

draw_chain_hud :: proc(p: ^anim.Chain_Player, set: ^anim.Chain_Set, clips: []anim.Clip, rts: []anim.Retarget, current: int, playback: f32, paused: bool) {
	x: i32 = 16
	y: i32 = 16
	for c, i in set.chains {
		color := rl.RAYWHITE if i == current else rl.Fade(rl.LIGHTGRAY, 0.55)
		rl.DrawText(fmt.ctprintf("%s %s", ">" if i == current else " ", c.name), x, y, 18, color)
		y += 20
		if i != current do continue
		for s, si in c.states {
			active := p.chain == i && p.state == si
			state_color := rl.GOLD if active else rl.Fade(rl.LIGHTGRAY, 0.7)
			rl.DrawText(fmt.ctprintf("      %s%s  (%s%s)", s.name, " <" if active else "", clips[s.clip].name, ", loop" if s.loop else ""), x, y, 16, state_color)
			y += 18
		}
	}

	st := anim.chain_current(p)
	listens := chain_listens(p)
	flags := strings.builder_make(context.temp_allocator)
	for f, k in listens do fmt.sbprintf(&flags, "%d: %s%s   ", k + 1, set.flags[f], " (latched)" if p.latched >= 0 && st.next[p.latched].flag == f && st.next[p.latched].trigger == .Flag else "")
	shown := p.time
	if st.loop do shown = math.mod(p.time, rts[st.clip].duration)
	status := "done" if p.done else fmt.tprintf("%s.%s  %s  %.2f / %.2f s", set.chains[p.chain].name, st.name, clips[st.clip].name, shown, rts[st.clip].duration)
	if p.from_clip >= 0 do status = fmt.tprintf("%s   blending from %s", status, clips[p.from_clip].name)
	lines := [?]cstring {
		fmt.ctprint(status),
		fmt.ctprintf("flags   %s", strings.to_string(flags) if len(listens) > 0 else "(none, waits for clip end)"),
		fmt.ctprintf("speed x%.2f%s", playback, "  [paused]" if paused else ""),
		"LEFT/RIGHT chain   1-9 / ENTER fire flag   R restart   SPACE pause   UP/DOWN speed   B bones   C clips",
	}
	ly := rl.GetScreenHeight() - i32(len(lines)) * 24 - 12
	for l in lines {
		rl.DrawText(l, x, ly, 18, rl.RAYWHITE)
		ly += 24
	}
	rl.DrawFPS(rl.GetScreenWidth() - 90, 12)
}
