// Retarget sandbox: plays every clip in anims/ on glb/player.glb.
//
//   odin run tools/fbx2anim -- fbx anims    (once, and whenever fbx/ changes)
//   odin run .
//
// LEFT / RIGHT  previous / next clip        SPACE  pause
// UP / DOWN     playback speed              M      root motion: travel / in place
// L             loop / play once            B      mesh, mesh + bones, bones
// mouse drag    orbit                       wheel  zoom
package main

import "core:fmt"
import "core:math"
import "core:math/linalg"
import rl "vendor:raylib"
import rlgl "vendor:raylib/rlgl"

import "anim"

MODEL_PATH :: "glb/player.glb"
ANIM_DIR :: "anims"
MODEL_UNITS_PER_METRE :: 100 // player.glb is in centimetres
TRAVEL_RESET_METRES :: 8      // with root motion on, start over once this far out

Entry :: struct {
	name:  string,
	rt:    anim.Retarget,
	speed: f32, // travel speed in m/s, on this character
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
	entries := make([dynamic]Entry)
	defer {
		for &e in entries do anim.retarget_destroy(&e.rt)
		delete(entries)
	}
	for c in clips {
		if rt, ok := anim.retarget(model, c); ok {
			travel := rt.root_motion[len(rt.root_motion) - 1] * scale
			append(&entries, Entry{name = c.name, rt = rt, speed = linalg.length(travel) / rt.duration})
		}
	}
	if len(entries) == 0 {
		fmt.eprintfln("no clips in %s/ - run: odin run tools/fbx2anim -- fbx %s", ANIM_DIR, ANIM_DIR)
		return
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

	yaw: f32 = 0.6
	distance: f32 = 4.5
	camera := rl.Camera3D{up = {0, 1, 0}, fovy = 45, projection = .PERSPECTIVE}

	for !rl.WindowShouldClose() {
		defer free_all(context.temp_allocator)

		// Input
		if rl.IsKeyPressed(.RIGHT) do current, time = (current + 1) % len(entries), 0
		if rl.IsKeyPressed(.LEFT) do current, time = (current + len(entries) - 1) % len(entries), 0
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
		if !paused do time += rl.GetFrameTime() * playback

		// Pose
		frame := anim.frame_at(e.rt, time, loop)
		rl.UpdateModelAnimation(model, e.rt.animation, frame)

		// The retarget knows how the model's axes relate to clip space (Y-up, facing +Z),
		// so standing the model up is just the inverse of that correction.
		to_world := 1 / e.rt.correction
		model.transform = rl.QuaternionToMatrix(to_world)

		position: [3]f32
		if travel {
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
		draw_hud(entries[:], current, frame, playback, paused, travel, loop, view)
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
		"LEFT/RIGHT clip   SPACE pause   UP/DOWN speed   M root motion   L loop   B bones   drag orbit   wheel zoom",
	}
	ly := rl.GetScreenHeight() - i32(len(lines)) * 24 - 12
	for l in lines {
		rl.DrawText(l, x, ly, 18, rl.RAYWHITE)
		ly += 24
	}
	rl.DrawFPS(rl.GetScreenWidth() - 90, 12)
}
