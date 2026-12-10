// Sandbox: every clip in assets/anims/, every chain in chains.json and every FBX file
// in assets/fbx/, on assets/glb/player.glb.
//
//   odin run tools/fbx2anim -- assets/fbx assets/anims    (once, and whenever assets/fbx/ changes)
//   odin run .
//   odin run . -- -source=$HOME/Downloads/cmu                 (browse any folder of FBX files)
//
// FBX files play straight from the folder, any skeleton the converter understands
// (Mixamo, Unreal / UAL, CMU, Biped, Rokoko), without converting them first.
//
// Pick a clip or a chain in the Library panel. A chain is played through start to
// finish with its flags fired by the anim.Run settings, then can be scrubbed, stepped and
// replayed on the timeline; the Inspector lists its seams and, for ladder chains,
// every hand and foot hold measured against a ladder fitted to the climbing loop.
// The panels' Keys section lists the shortcuts.
//
// For screenshots and checks without a person at the keyboard:
//   odin run . -- -chain=ladder_up -at=5.1 -cam=side -shot=ladder.png
// opens that chain (or -clip=NAME, or -file=PART: the first FBX file whose path
// contains PART) at that time, saves one frame and quits.
package main

import "core:fmt"
import "core:math"
import "core:math/linalg"
import "core:os"
import "core:strconv"
import "core:strings"
import rl "vendor:raylib"
import rlgl "vendor:raylib/rlgl"

import "anim"
import "gui"

MODEL_PATH            :: "assets/glb/player.glb"
ANIM_DIR              :: "assets/anims"
CHAINS_PATH           :: "assets/chains.json"
MODEL_UNITS_PER_METRE :: 100 // player.glb is in centimetres
TRAVEL_RESET_METRES   :: 8   // a travelling clip starts over this far out
REPLAY_PAUSE          :: 0.6 // seconds the end of a chain holds before it replays

Mode :: enum {
	Clip,
	Chain,
	File, // an FBX file from the source folder
}

Sandbox :: struct {
	model:  rl.Model,
	clips:  []anim.Clip,
	rig:    anim.Rig, // the clips retargeted onto the model
	groups: []Clip_Group,
	chains: ^anim.Chain_Set, // nil if chains.json didn't load
	src_dir: string,
	files:  [dynamic]Source_File,
	src:    Source_Clip,
	// Renaming and trashing files (sources.odin).
	rename:       [128]u8,
	rename_len:   int,
	rename_row:   int,  // the row the name box was filled for, -1 if none
	focus_rename: bool, // put the keyboard in the name box next frame (R)
	edit_msg:     string,
	edit_ok:      bool,
	undo:         [dynamic]File_Op,
	rename_all:   bool, // the whole name is selected: typing replaces it
	// Tuning the selection (tune.odin).
	tune:         anim.Tune,
	tuned:        bool, // the selection's retarget is a tuned one
	save_name:    [128]u8,
	save_len:     int,
	save_row:     int,  // the selection the save name was filled for, -1 if none
	save_all:     bool,
	save_confirm: bool,
	tune_msg:     string,
	tune_ok:      bool,

	mode:      Mode,
	clip:      int,
	chain:     int,
	file:      int,
	run:       anim.Run,
	opts:      anim.Run_Options,
	run_dirty: bool,

	t:          f32, // seconds into the clip or the run
	playing:    bool,
	speed:      f32,
	loop:       bool,
	travel:     bool,
	held_end:   f32,

	show_mesh, show_bones, show_trail, show_contacts, show_ladder, follow: bool,
	snap:     bool,              // ladder holds moved onto the rungs by IK
	snap_rep: anim.Snap_Report,
	yaw, pitch, distance: f32,
	target:     [3]f32,

	filter:     [64]u8,
	filter_len: int,
	typing:     bool, // a text box (filter, file name) has the keyboard
}

Args :: struct {
	chain, clip, file, source, cam, shot: string,
	at:                     f32,
	has_at:                 bool,
}

parse_args :: proc() -> (a: Args) {
	for arg in os.args[1:] {
		key, _, value := strings.partition(arg, "=")
		switch key {
		case "-chain": a.chain = value
		case "-clip":  a.clip = value
		case "-file":  a.file = value
		case "-source": a.source = value
		case "-cam":   a.cam = value
		case "-shot":  a.shot = value
		case "-at":    a.at, a.has_at = strconv.parse_f32(value)
		case:          fmt.eprintfln("unknown argument %s (use -chain= -clip= -file= -source= -at= -cam=front|side|3/4 -shot=)", arg)
		}
	}
	return
}

main :: proc() {
	args := parse_args()
	rl.SetConfigFlags({.MSAA_4X_HINT, .WINDOW_RESIZABLE})
	rl.InitWindow(1600, 900, "animator sandbox")
	rl.SetExitKey(.KEY_NULL) // ESC quits in the main loop, unless a text box has the keyboard
	defer rl.CloseWindow()
	rl.SetTargetFPS(60)

	s := Sandbox {
		speed = 1, loop = true, travel = true, playing = true,
		show_mesh = true, show_trail = true, show_contacts = true, show_ladder = true, follow = true, snap = true,
		yaw = 0.7, pitch = 0.25, distance = 5,
	}
	s.model = rl.LoadModel(MODEL_PATH)
	defer rl.UnloadModel(s.model)
	if s.model.skeleton.boneCount == 0 {
		fmt.eprintfln("%s has no skeleton", MODEL_PATH)
		return
	}

	s.src_dir = args.source if args.source != "" else DEFAULT_SOURCE_DIR
	s.files = list_sources(s.src_dir)
	s.src.row = -1
	s.rename_row = -1
	defer {
		sources_destroy(&s)
		for op in s.undo {
			delete(op.from)
			delete(op.to)
		}
		delete(s.undo)
		delete(s.edit_msg)
		delete(s.tune_msg)
	}
	s.tune = anim.TUNE_DEFAULT
	s.save_row = -1

	clips := anim.clip_load_folder(ANIM_DIR)
	defer {
		for &c in clips do anim.clip_destroy(&c)
		delete(clips)
	}
	s.clips = clips[:]
	s.rig = anim.Rig{model = s.model, to_world = 1, scale = 1.0 / MODEL_UNITS_PER_METRE}
	if len(clips) == 0 {
		fmt.eprintfln("no clips in %s/ (to convert: odin run tools/fbx2anim -- assets/fbx %s)", ANIM_DIR, ANIM_DIR)
		if len(s.files) == 0 {
			fmt.eprintfln("and no FBX files in %s/", s.src_dir)
			return
		}
	} else {
		// Chains before retargeting: the file's clip options (vertical root motion) change the clips.
		chains, chains_ok := anim.chain_load(CHAINS_PATH, s.clips)
		if chains_ok do s.chains = chains
		else do fmt.eprintfln("%s not loaded, no chains", CHAINS_PATH)

		rig_ok: bool
		s.rig, rig_ok = anim.rig_make(s.model, s.clips, MODEL_UNITS_PER_METRE)
		if !rig_ok do return
		if s.rig.rts[0].missing > 0 {
			fmt.printfln("note: %d model bones have no match in the clips and keep their rest pose", s.rig.rts[0].missing)
		}
	}
	defer anim.chain_set_destroy(s.chains)
	defer anim.rig_destroy(&s.rig)
	s.groups = group_clips(s.clips)
	defer anim.run_destroy(&s.run)
	defer anim.run_options_destroy(&s.opts)

	for c, i in s.clips do if c.name == "idle" do s.clip = i
	if args.clip != "" do for c, i in s.clips do if c.name == args.clip do s.clip = i
	if len(s.clips) == 0 && len(s.files) > 0 do select_file(&s, 0)
	if args.file != "" {
		found := false
		for r, i in s.files do if strings.contains(r.rel, args.file) {
			select_file(&s, i)
			found = true
			break
		}
		if !found do fmt.eprintfln("no FBX file in %s/ matches %s", s.src_dir, args.file)
	}
	if args.chain != "" && s.chains != nil {
		if i := anim.chain_find(s.chains, args.chain); i >= 0 do select_chain(&s, i)
		else do fmt.eprintfln("no chain %s", args.chain)
	}
	switch args.cam {
	case "front": s.yaw, s.pitch = 0, 0.12
	case "side":  s.yaw, s.pitch = math.PI / 2, 0.05
	case "3/4":   s.yaw, s.pitch = 0.7, 0.25
	}

	ui: gui.Ui
	gui.init(&ui)
	defer gui.destroy(&ui)

	camera := rl.Camera3D{up = {0, 1, 0}, fovy = 45, projection = .PERSPECTIVE}
	frames := 0
	for !rl.WindowShouldClose() {
		defer free_all(context.temp_allocator)
		frames += 1

		gui.begin(&ui)
		s.typing = false
		panels(&ui, &s)

		if s.run_dirty && s.mode == .Chain do record_run(&s)
		if args.has_at && frames == 1 {
			seek(&s, args.at)
			s.playing = args.shot == ""
		}

		// Keys (not while typing in a text box; ESC there leaves the box).
		if !s.typing {
			if rl.IsKeyPressed(.ESCAPE) do break
			if s.mode == .File {
				if rl.IsKeyPressed(.R) do s.focus_rename = true
				if rl.IsKeyPressed(.DELETE) || rl.IsKeyPressed(.BACKSPACE) do file_trash(&s)
				if rl.IsKeyPressed(.U) do file_undo(&s)
			}
			if rl.IsKeyPressed(.SPACE) do s.playing = !s.playing
			if rl.IsKeyPressed(.HOME) do seek(&s, 0)
			if rl.IsKeyPressed(.LEFT) || rl.IsKeyPressedRepeat(.LEFT) do step_frames(&s, -1)
			if rl.IsKeyPressed(.RIGHT) || rl.IsKeyPressedRepeat(.RIGHT) do step_frames(&s, 1)
			if rl.IsKeyPressed(.LEFT_BRACKET) do seek_seam(&s, -1)
			if rl.IsKeyPressed(.RIGHT_BRACKET) do seek_seam(&s, 1)
			if rl.IsKeyPressed(.UP) do select_next(&s, -1)
			if rl.IsKeyPressed(.DOWN) do select_next(&s, 1)
			if rl.IsKeyPressed(.F) do s.follow = !s.follow
			if rl.IsKeyPressed(.B) do s.show_bones = !s.show_bones
		}
		if !gui.has_mouse(&ui) {
			if rl.IsMouseButtonDown(.LEFT) {
				d := rl.GetMouseDelta()
				s.yaw -= d.x * 0.01
				s.pitch = clamp(s.pitch + d.y * 0.01, -1.2, 1.4)
			}
			s.distance = clamp(s.distance - rl.GetMouseWheelMove() * 0.4, 1.2, 25)
		}

		advance(&s, rl.GetFrameTime())

		// Pose and where the character stands.
		position, hips := pose(&s)
		want := hips if s.follow else s.target
		s.target = linalg.lerp(s.target, want, min(rl.GetFrameTime() * 8, 1)) if frames > 1 else hips
		camera.target = s.target
		camera.position = s.target + [3]f32{math.sin(s.yaw) * math.cos(s.pitch), math.sin(s.pitch), math.cos(s.yaw) * math.cos(s.pitch)} * s.distance

		rl.BeginDrawing()
		rl.ClearBackground({30, 32, 38, 255})
		rl.BeginMode3D(camera)
		rl.DrawGrid(40, 0.5)
		if s.mode == .Chain {
			if s.show_ladder && s.run.ladder.ok do draw_ladder(s.run.ladder)
			if s.show_trail do draw_trail(&s)
		}
		if s.show_mesh do rl.DrawModel(s.model, position, s.rig.scale, rl.WHITE)
		if s.mode == .Chain && s.show_contacts do draw_contacts(&s)
		if s.show_bones {
			rlgl.DrawRenderBatchActive()
			rlgl.DisableDepthTest()
			draw_bones(s.model, s.rig.to_world, position, s.rig.scale)
			rlgl.DrawRenderBatchActive()
			rlgl.EnableDepthTest()
		}
		rl.EndMode3D()
		gui.end(&ui)
		rl.EndDrawing()

		if args.shot != "" && frames == 3 {
			rl.TakeScreenshot(strings.clone_to_cstring(args.shot, context.temp_allocator))
			break
		}
	}
}

// ---------------------------------------------------------------------------
// Selection and time
// ---------------------------------------------------------------------------

select_clip :: proc(s: ^Sandbox, i: int) {
	tune_reset(s)
	s.mode, s.clip, s.t, s.held_end = .Clip, i, 0, 0
	s.playing = true
}

select_chain :: proc(s: ^Sandbox, i: int) {
	tune_reset(s)
	if s.mode != .Chain || s.chain != i || len(s.opts.cycles) == 0 {
		anim.run_options_reset(&s.opts, s.chains, i)
	}
	s.mode, s.chain, s.t, s.held_end = .Chain, i, 0, 0
	s.playing = true
	// Record now, not at the next frame: the panels drawn after this in the same
	// frame must never see the previous chain's run with this chain selected.
	record_run(s)
}

// Play the selected chain through with the current run settings.
record_run :: proc(s: ^Sandbox) {
	anim.run_record(&s.run, s.chains, s.chain, &s.opts, &s.rig)
	s.snap_rep = anim.run_snap_report(&s.run, &s.rig, &s.rig.ik) if s.run.ladder.ok else {}
	s.run_dirty = false
	s.t = min(s.t, anim.run_duration(&s.run))
}

select_next :: proc(s: ^Sandbox, d: int) {
	switch s.mode {
	case .Chain:
		n := len(s.chains.chains)
		select_chain(s, (s.chain + d + n) % n)
	case .Clip:
		n := len(s.clips)
		if n > 0 do select_clip(s, (s.clip + d + n) % n)
	case .File:
		n := len(s.files)
		if n > 0 do select_file(s, (s.file + d + n) % n)
	}
}

sandbox_duration :: proc(s: ^Sandbox) -> f32 {
	if s.mode == .Chain do return anim.run_duration(&s.run)
	if rt := current_rt(s); rt != nil do return rt.duration
	return 0
}

seek :: proc(s: ^Sandbox, t: f32) {
	s.t = clamp(t, 0, sandbox_duration(s)) if s.mode == .Chain else max(t, 0)
	s.held_end = 0
}

// One keyframe (clip) or one step (chain); pauses.
step_frames :: proc(s: ^Sandbox, n: int) {
	s.playing = false
	if s.mode == .Chain {
		seek(s, (math.round(s.t / anim.RUN_DT) + f32(n)) * anim.RUN_DT)
	} else if rt := current_rt(s); rt != nil {
		fps := rt.fps
		seek(s, (math.round(s.t * fps) + f32(n)) / fps)
	}
}

// To the previous / next seam, landing a few steps before it so the switch plays.
seek_seam :: proc(s: ^Sandbox, dir: int) {
	if s.mode != .Chain do return
	now := anim.run_step_at(&s.run, s.t)
	LEAD :: 6
	if dir > 0 {
		for seg in s.run.segments[1:] {
			if seg.first - LEAD > now + 1 {
				seek(s, f32(seg.first - LEAD) * anim.RUN_DT)
				return
			}
		}
	} else {
		#reverse for seg in s.run.segments[1:] {
			if seg.first - LEAD < now - 1 {
				seek(s, f32(seg.first - LEAD) * anim.RUN_DT)
				return
			}
		}
		seek(s, 0)
	}
}

advance :: proc(s: ^Sandbox, dt: f32) {
	if !s.playing do return
	if s.mode != .Chain {
		rt := current_rt(s)
		if rt == nil do return
		s.t += dt * s.speed
		if !s.loop && s.t >= rt.duration {
			s.t = rt.duration
			s.playing = false
		}
		return
	}
	end := anim.run_duration(&s.run)
	if s.t < end {
		s.t = min(s.t + dt * s.speed, end)
		return
	}
	if !s.loop {
		s.playing = false
		return
	}
	s.held_end += dt
	if s.held_end >= REPLAY_PAUSE do seek(s, 0)
}

// Pose the model for the current time; returns the root's and the hips' world
// positions in metres.
pose :: proc(s: ^Sandbox) -> (position, hips: [3]f32) {
	s.model.transform = rl.QuaternionToMatrix(s.rig.to_world)
	if s.mode == .Chain && len(s.run.steps) > 0 {
		k := anim.run_step_at(&s.run, s.t)
		anim.run_pose(&s.run, k, &s.rig, &s.rig.ik, s.snap)
		return anim.rig_to_world(&s.rig, s.run.steps[k].root), s.run.hips[k]
	}
	rtp := current_rt(s)
	if rtp == nil do return
	rt := rtp^
	rl.UpdateModelAnimation(s.model, rt.animation, anim.frame_at(rt, s.t, s.loop))
	if s.travel {
		position = anim.rig_to_world(&s.rig, anim.root_motion_at(rt, s.t, s.loop))
		if linalg.length(position) > TRAVEL_RESET_METRES {
			s.t = 0
			position = {}
		}
	}
	return position, position + anim.rig_to_world(&s.rig, anim.hips_at(rt, s.t, s.loop))
}

// ---------------------------------------------------------------------------
// Scene drawing
// ---------------------------------------------------------------------------

draw_ladder :: proc(l: anim.Run_Ladder) {
	RAIL :: rl.Color{150, 118, 80, 255}
	RUNG :: rl.Color{186, 150, 104, 255}
	HALF :: 0.22
	// Rungs sit where the feet stand; the rails run just behind them.
	z := l.foot_z
	left, right := l.x - HALF, l.x + HALF
	rl.DrawCylinderEx({left, 0, z}, {left, l.top, z}, 0.025, 0.025, 6, RAIL)
	rl.DrawCylinderEx({right, 0, z}, {right, l.top, z}, 0.025, 0.025, 6, RAIL)
	first := l.foot_phase - math.floor(l.foot_phase / l.pitch) * l.pitch
	if first < 0.1 do first += l.pitch
	for y := first; y < l.top; y += l.pitch {
		rl.DrawCylinderEx({left, y, z}, {right, y, z}, 0.016, 0.016, 6, RUNG)
	}
	// Where the hands grip on the same rungs: a faint line per rung.
	for y := l.hand_phase - math.floor(l.hand_phase / l.pitch) * l.pitch; y < l.top; y += l.pitch {
		rl.DrawLine3D({left, y, l.hand_z}, {right, y, l.hand_z}, {235, 205, 110, 70})
	}
}

draw_trail :: proc(s: ^Sandbox) {
	r := &s.run
	now := anim.run_step_at(r, s.t)
	for i in 1 ..< len(r.hips) {
		col := rl.Color{120, 170, 240, 220} if i <= now else rl.Color{120, 170, 240, 60}
		rl.DrawLine3D(r.hips[i - 1], r.hips[i], col)
	}
}

draw_contacts :: proc(s: ^Sandbox) {
	r := &s.run
	now := anim.run_step_at(r, s.t)
	for c in r.contacts {
		col := rl.Color{110, 200, 230, 255} if anim.is_foot(c.limb) else rl.Color{235, 205, 110, 255}
		if anim.off_ladder(r, c) do col = {235, 110, 95, 255}
		if c.first > now do col.a = 70
		size: f32 = 0.035 if now >= c.first && now <= c.last else 0.022
		rl.DrawSphere(c.pos, size, col)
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
