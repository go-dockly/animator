// Sandbox: every clip in assets/anims/, every chain in chains.json and every FBX file
// in assets/game_ready/, on assets/glb/player.glb.
//
//   odin run tools/fbx2anim -- assets/game_ready assets/anims    (once, and whenever assets/game_ready/ changes)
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
// opens that chain (or -scene=NAME: two characters, or -clip=NAME, or -file=PART: the first FBX file whose path
// contains PART) at that time, saves one frame and quits. -seed=N plays the chain with
// the pool picks and random exits of that seed, as chaincheck names them.
// -chain=guard_patrol.trip starts in that state, however rarely the chain gets there by
// itself, and -squad shows four more of them beside, each his own man.
// -fire=heard_noise@12,all_clear@30 scripts the game's events, in seconds; the panels'
// Events section does the same with buttons.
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

// Test ground for anim.limb_ground: a sideways slope (the left foot higher), or
// steps up along +Z.
Ground_Kind :: enum {
	Flat,
	Slope,
	Steps,
}

SLOPE_RISE  :: 0.35 // metres per metre, across
STEP_HEIGHT :: 0.15
STEP_DEPTH  :: 0.4

ground_slope :: proc(x, z: f32, user: rawptr) -> (f32, bool) {return x * SLOPE_RISE, true}
ground_steps :: proc(x, z: f32, user: rawptr) -> (f32, bool) {
	return math.floor((z + STEP_DEPTH / 2) / STEP_DEPTH) * STEP_HEIGHT, true
}

ground_fn :: proc(k: Ground_Kind) -> anim.Ground {
	switch k {
	case .Flat:  return nil
	case .Slope: return ground_slope
	case .Steps: return ground_steps
	}
	return nil
}

Mode :: enum {
	Clip,
	Chain,
	Scene, // two characters in one recording
	File, // an FBX file from the source folder
}

// Chains and scenes play a recorded run from start to end; clips and files just play.
plays_run :: proc(s: ^Sandbox) -> bool {
	return s.mode == .Chain || s.mode == .Scene
}

Sandbox :: struct {
	model:  rl.Model,
	clips:  []anim.Clip,
	rig:    anim.Rig, // the clips retargeted onto the model
	heading: quaternion128, // the character's turn this frame (turn_root_motion clips), set by pose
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
	pins:         [dynamic]anim.Pin, // with the tuning: hands and feet dragged in the viewport
	drag:         Drag,
	show_pins:    bool,
	ground:       Ground_Kind, // what the character stands on (anim.limb_ground)
	posed_by_ik:  bool,        // this frame's pose is s.rig.ik.pose (ground, holds)
	ground_state: anim.Ground_State, // eases the ground's changes while playing
	ground_t:     f32,         // the time ground_state is at
	handles:      [anim.Limb][3]f32, // hands and feet in the world this frame
	have_handles: bool,

	mode:      Mode,
	clip:      int,
	chain:     int,
	scene:     int,
	scene_run: anim.Scene_Run,
	squad:       bool, // four more characters playing the chain beside the run's, each his own man
	squad_steps: [dynamic][SQUAD]anim.Animator, // one per step of the run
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

	grey: []rl.MaterialMap, // the model's textures in grey, for the second character (swap_textures)
	show_mesh, show_bones, show_trail, show_contacts, show_ladder, follow: bool,
	snap:     bool,              // ladder holds moved onto the rungs by IK
	lock:     bool,              // feet held on one spot while they stand, by IK
	snap_rep: anim.Snap_Report,
	lock_rep: anim.Lock_Report,
	yaw, pitch, distance: f32,
	apart: f32, // metres between two characters: the camera steps back by it
	target:     [3]f32,

	filter:     [64]u8,
	filter_len: int,
	typing:     bool, // a text box (filter, file name) has the keyboard
}

Args :: struct {
	chain, clip, file, source, cam, shot: string,
	at:                     f32,
	has_at:                 bool,
	seed:                   u64,
	fire:                   string,
	squad:                  bool,
	scene:                  string,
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
		case "-scene": a.scene = value
		case "-fire":  a.fire = value
		case "-squad": a.squad = true
		case "-seed":  a.seed, _ = strconv.parse_u64(value)
		case:          fmt.eprintfln("unknown argument %s (use -chain= -scene= -seed= -squad -fire= -clip= -file= -source= -at= -cam=front|side|3/4|high -shot=)", arg)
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
		show_mesh = true, show_trail = true, show_contacts = true, show_ladder = true, follow = true, snap = true, lock = true, show_pins = true,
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
		for g in s.grey do rl.UnloadTexture(g.texture)
		delete(s.grey)
		sources_destroy(&s)
		for op in s.undo {
			delete(op.from)
			delete(op.to)
		}
		delete(s.undo)
		delete(s.edit_msg)
		delete(s.tune_msg)
		delete(s.pins)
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
		fmt.eprintfln("no clips in %s/ (to convert: odin run tools/fbx2anim -- assets/game_ready %s)", ANIM_DIR, ANIM_DIR)
		if len(s.files) == 0 {
			fmt.eprintfln("and no FBX files in %s/", s.src_dir)
			return
		}
	} else {
		// Chains before retargeting: the file's clip options (vertical root motion) change the clips.
		chains, chains_ok := anim.chain_load(CHAINS_PATH, &clips)
		s.clips = clips[:] // the file may have derived some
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
	defer delete(s.squad_steps)
	defer anim.scene_run_destroy(&s.scene_run)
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
	if args.scene != "" && s.chains != nil {
		if i := anim.scene_find(s.chains, args.scene); i >= 0 do select_scene(&s, i)
		else do fmt.eprintfln("no scene %s", args.scene)
	}
	if args.chain != "" && s.chains != nil {
		s.opts.seed = args.seed // 0 (not given) becomes 1
		name, _, state := strings.partition(args.chain, ".")
		if i := anim.chain_find(s.chains, name); i >= 0 {
			select_chain(&s, i)
			if state != "" {
				for st, k in s.chains.chains[i].states do if st.name == state do s.opts.start = k + 1
				if s.opts.start == 0 do fmt.eprintfln("no state %s in %s", state, name)
			}
			s.squad = args.squad
			record_run(&s)
			script_events(&s, args.fire)
		} else do fmt.eprintfln("no chain %s", args.chain)
	}
	switch args.cam {
	case "front": s.yaw, s.pitch = 0, 0.12
	case "side":  s.yaw, s.pitch = math.PI / 2, 0.05
	case "3/4":   s.yaw, s.pitch = 0.7, 0.25
	case "high":  s.yaw, s.pitch, s.distance = HIGH_CAMERA[0], HIGH_CAMERA[1], HIGH_CAMERA[2]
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
			if rl.IsKeyPressed(.G) do s.ground = Ground_Kind((int(s.ground) + 1) % len(Ground_Kind))
		}
		pinning := s.show_pins && !plays_run(&s) && (s.drag.active || !gui.has_mouse(&ui)) && pin_mouse(&s, camera, s.handles, s.have_handles)
		if !pinning && !gui.has_mouse(&ui) {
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
		s.handles, s.have_handles = pin_handles(&s, position)
		want := hips if s.follow else s.target
		s.target = linalg.lerp(s.target, want, min(rl.GetFrameTime() * 8, 1)) if frames > 1 else hips
		camera.target = s.target
		camera.position = s.target + [3]f32{math.sin(s.yaw) * math.cos(s.pitch), math.sin(s.pitch), math.cos(s.yaw) * math.cos(s.pitch)} * (s.distance + s.apart)

		rl.BeginDrawing()
		rl.ClearBackground({30, 32, 38, 255})
		rl.BeginMode3D(camera)
		if s.ground == .Flat do rl.DrawGrid(40, 0.5)
		else do draw_ground(ground_fn(s.ground), s.target)
		if s.mode == .Chain {
			if s.show_ladder && s.run.ladder.ok do draw_ladder(s.run.ladder)
			if s.show_trail do draw_trail(&s)
		}
		if s.mode == .Scene do draw_scene(&s)
		else if s.show_mesh do rl.DrawModel(s.model, position, s.rig.scale, rl.WHITE)
		if s.mode == .Chain && s.squad && s.show_mesh do draw_squad(&s)
		if s.mode == .Chain && s.show_contacts do draw_contacts(&s)
		if !plays_run(&s) && s.show_pins && s.have_handles do draw_pin_handles(&s)
		if s.show_bones && s.mode != .Scene {
			rlgl.DrawRenderBatchActive()
			rlgl.DisableDepthTest()
			draw_bones(s.model, s.heading * s.rig.to_world, position, s.rig.scale)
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

// Script the selected chain's run from "flag@seconds,flag@seconds" (-fire).
script_events :: proc(s: ^Sandbox, list: string) {
	if list == "" do return
	for part in strings.split(list, ",", context.temp_allocator) {
		name, _, at := strings.partition(part, "@")
		t, ok := strconv.parse_f32(at)
		flag := anim.chain_flag_id(s.chains, name)
		if !ok || flag < 0 {
			fmt.eprintfln("-fire: %q is not flag@seconds with a flag of the chain file (%v)", part, s.chains.flags)
			continue
		}
		append(&s.opts.script, anim.Run_Event{t, flag})
	}
	record_run(s)
}

// Play the selected chain through with the current run settings.
record_run :: proc(s: ^Sandbox) {
	anim.run_record(&s.run, s.chains, s.chain, &s.opts, &s.rig)
	record_squad(s)
	apply_holds(s)
	s.run_dirty = false
	s.t = min(s.t, anim.run_duration(&s.run))
}

// The run's holds for the sandbox's snap and lock switches, and how they went.
apply_holds :: proc(s: ^Sandbox) {
	anim.run_holds(&s.run, s.snap, s.lock)
	s.snap_rep = anim.run_snap_report(&s.run, &s.rig, &s.rig.ik) if s.run.ladder.ok && s.snap else {}
	s.lock_rep = anim.run_lock_report(&s.run, &s.rig, &s.rig.ik) if s.lock else {}
}

select_scene :: proc(s: ^Sandbox, i: int) {
	tune_reset(s)
	s.mode, s.scene, s.t, s.held_end = .Scene, i, 0, 0
	s.playing = true
	anim.scene_record(&s.scene_run, s.chains, i, &s.rig)
}

// The two characters at the timeline's time.
scene_step :: proc(s: ^Sandbox) -> ^[anim.Role]anim.Animator {
	n := len(s.scene_run.steps)
	if n == 0 do return nil
	return &s.scene_run.steps[clamp(int(s.t / anim.RUN_DT + 0.5), 0, n - 1)]
}

// The victim is drawn with a grey copy of the model's texture, so the tint shows as it is.
VICTIM_TINT :: rl.Color{255, 165, 95, 255}

// Swaps the model's textures (and plain colours) with their grey copies, made the first time.
swap_textures :: proc(s: ^Sandbox) {
	if s.grey == nil {
		s.grey = make([]rl.MaterialMap, s.model.materialCount)
		for &g, i in s.grey {
			m := s.model.materials[i].maps[rl.MaterialMapIndex.ALBEDO]
			image := rl.LoadImageFromTexture(m.texture)
			defer rl.UnloadImage(image)
			rl.ImageColorTint(&image, m.color)
			rl.ImageColorGrayscale(&image)
			rl.ImageFormat(&image, .UNCOMPRESSED_R8G8B8A8)
			rl.ImageColorBrightness(&image, 90)
			g = m
			g.texture = rl.LoadTextureFromImage(image)
			g.color = rl.WHITE
		}
	}
	for &g, i in s.grey do g, s.model.materials[i].maps[rl.MaterialMapIndex.ALBEDO] = s.model.materials[i].maps[rl.MaterialMapIndex.ALBEDO], g
}

HIGH_CAMERA :: [3]f32{0.7, 0.9, 12} // yaw, pitch, distance: about how a game of this kind looks down

SQUAD :: 4
SQUAD_GAP :: 1.6 // metres between two

// The others' runs: the same chain from the same moment, each with his own seed and pace.
record_squad :: proc(s: ^Sandbox) {
	clear(&s.squad_steps)
	if !s.squad do return
	men: [SQUAD]anim.Animator
	for &a, i in men {
		a = anim.Animator{rig = &s.rig, chains = s.chains}
		a.position.x = SQUAD_GAP * f32(i / 2 + 1) * (1 if i % 2 == 0 else -1)
		anim.animator_individual(&a, s.opts.seed * 100 + u64(i))
		anim.animator_play_chain(&a, s.chain)
		anim.animator_scatter(&a)
	}
	next := 0
	for step in 0 ..< len(s.run.steps) {
		append(&s.squad_steps, men)
		for next < len(s.opts.script) && s.opts.script[next].time <= f32(step) * anim.RUN_DT {
			for &a in men do anim.chain_fire_id(&a.player, s.opts.script[next].flag)
			next += 1
		}
		for &a in men do anim.animator_update(&a, anim.RUN_DT)
	}
}

draw_squad :: proc(s: ^Sandbox) {
	if len(s.squad_steps) == 0 do return
	men := s.squad_steps[clamp(anim.run_step_at(&s.run, s.t), 0, len(s.squad_steps) - 1)]
	kept := s.model.transform
	for &a in men do anim.animator_draw(&a)
	s.model.transform = kept
}

draw_scene :: proc(s: ^Sandbox) {
	both := scene_step(s)
	if both == nil do return
	for role in anim.Role {
		a := both[role] // a copy: posing keeps ground state
		if s.show_mesh {
			if role == .Victim do swap_textures(s)
			anim.animator_draw(&a, VICTIM_TINT if role == .Victim else rl.WHITE)
			if role == .Victim do swap_textures(s)
		}
		if s.show_contacts do for h in a.holds do if h.weight > 0 do rl.DrawSphere(h.target, 0.03, {235, 205, 110, 255})
	}
}

select_next :: proc(s: ^Sandbox, d: int) {
	switch s.mode {
	case .Chain:
		n := len(s.chains.chains)
		select_chain(s, (s.chain + d + n) % n)
	case .Scene:
		n := len(s.chains.scenes)
		select_scene(s, (s.scene + d + n) % n)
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
	if s.mode == .Scene do return anim.scene_run_duration(&s.scene_run)
	if rt := current_rt(s); rt != nil do return rt.duration
	return 0
}

seek :: proc(s: ^Sandbox, t: f32) {
	s.t = clamp(t, 0, sandbox_duration(s)) if plays_run(s) else max(t, 0)
	s.held_end = 0
}

// One keyframe (clip) or one step (chain); pauses.
step_frames :: proc(s: ^Sandbox, n: int) {
	s.playing = false
	if plays_run(s) {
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
	if !plays_run(s) {
		rt := current_rt(s)
		if rt == nil do return
		s.t += dt * s.speed
		if !s.loop && s.t >= rt.duration {
			s.t = rt.duration
			s.playing = false
		}
		return
	}
	end := sandbox_duration(s)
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
	s.heading = 1
	defer s.model.transform = rl.QuaternionToMatrix(s.heading * s.rig.to_world)
	ground := ground_fn(s.ground)
	ik := &s.rig.ik
	s.posed_by_ik = ground != nil
	s.apart = 0
	if s.mode == .Scene {
		// The camera looks between the two; draw_scene poses them one after the other.
		if both := scene_step(s); both != nil {
			a, v := anim.animator_hips(&both[.Attacker]), anim.animator_hips(&both[.Victim])
			hips = (a + v) * 0.5
			s.apart = linalg.length(a - v) * 1.4 // the panels take half the width
		}
		return
	}
	if s.mode == .Chain && len(s.run.steps) > 0 {
		k := anim.run_step_at(&s.run, s.t)
		position, hips = anim.rig_to_world(&s.rig, s.run.steps[k].root), s.run.hips[k]
		s.heading = anim.yaw_rotation(s.run.steps[k].yaw)
		if s.squad do s.apart = SQUAD_GAP * SQUAD * 0.8 // all of them in the picture
		if ground == nil {
			anim.run_pose(&s.run, k, &s.rig, ik, s.snap || s.lock)
			return
		}
		anim.run_pose_ik(&s.run, k, &s.rig, ik) // with the holds, if any
	} else {
		rtp := current_rt(s)
		if rtp == nil do return
		rt := rtp^
		// A turning clip turns the character, with or without travel.
		path, yaw := anim.root_path_at(rt, s.t, s.loop)
		s.heading = anim.yaw_rotation(yaw)
		if s.travel {
			position = anim.rig_to_world(&s.rig, path)
			if linalg.length(position) > TRAVEL_RESET_METRES {
				s.t = 0
				position = {}
				s.heading = 1
			}
		}
		hips = position + linalg.mul(s.heading, anim.rig_to_world(&s.rig, anim.hips_at(rt, s.t, s.loop)))
		if ground == nil {
			rl.UpdateModelAnimation(s.model, rt.animation, anim.frame_at(rt, s.t, s.loop))
			return
		}
		if !ik.ready do ik^ = anim.limb_ik_make(s.model)
		anim.sample_pose(rt, anim.frame_at(rt, s.t, s.loop), ik.pose)
	}
	// Stand on the ground: the character's floor is the ground under it.
	if y, ok := ground(position.x, position.z, nil); ok {
		position.y += y
		hips.y += y
	}
	// While playing, ease like a game would; paused, scrubbing or jumping: exact.
	dt := s.t - s.ground_t
	s.ground_t = s.t
	if !s.playing || dt <= 0 || dt > 0.25 do s.ground_state.ready = false
	anim.limb_ground(ik, &s.rig, ground, nil, position, s.heading, state = &s.ground_state, dt = dt)
	anim.limb_ik_upload(ik, s.model)
	return
}

// ---------------------------------------------------------------------------
// Scene drawing
// ---------------------------------------------------------------------------

draw_ladder :: proc(l: anim.Run_Ladder) {
	RAIL :: rl.Color{150, 118, 80, 255}
	RUNG :: rl.Color{186, 150, 104, 255}
	// Rungs sit where the feet stand; the rails run just behind them.
	z := l.foot_z
	left, right := l.x - anim.LADDER_HALF, l.x + anim.LADDER_HALF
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

// Hands and feet as handles to drag (pins), with depth testing off so they show
// through the body; a pinned limb at its pin's frames gets a ring.
draw_pin_handles :: proc(s: ^Sandbox) {
	rlgl.DrawRenderBatchActive()
	rlgl.DisableDepthTest()
	frame := 0
	if rt := current_rt(s); rt != nil do frame = int(anim.frame_at(rt^, s.t, s.loop) + 0.5)
	for w, limb in s.handles {
		col := rl.Color{240, 200, 80, 220} if !anim.is_foot(limb) else rl.Color{110, 190, 250, 220}
		if s.drag.active && s.pins[s.drag.pin].limb == limb do col = rl.Color{255, 120, 90, 255}
		rl.DrawSphere(w, 0.035, col)
		for p in s.pins {
			if p.limb != limb || frame < p.first || frame > p.last do continue
			rl.DrawCircle3D(w, 0.07, {0, 1, 0}, math.to_degrees(s.yaw), rl.Color{255, 255, 255, 200}) // facing the camera
		}
	}
	rlgl.DrawRenderBatchActive()
	rlgl.EnableDepthTest()
}

// The test ground around a point: a shaded surface over 5 x 5 m with grid lines.
draw_ground :: proc(ground: anim.Ground, around: [3]f32) {
	CELL :: 0.1
	N :: 25 // cells each side
	cx := math.round(around.x / CELL) * CELL
	cz := math.round(around.z / CELL) * CELL
	at :: proc(ground: anim.Ground, x, z: f32) -> [3]f32 {
		y, _ := ground(x, z, nil)
		return {x, y, z}
	}
	for i in -N ..< N {
		for j in -N ..< N {
			x0, z0 := cx + f32(i) * CELL, cz + f32(j) * CELL
			a, b := at(ground, x0, z0), at(ground, x0 + CELL, z0)
			c, d := at(ground, x0 + CELL, z0 + CELL), at(ground, x0, z0 + CELL)
			shade := u8(52 + 10 * ((i + j) & 1))
			col := rl.Color{shade, shade + 4, shade + 12, 255}
			rl.DrawTriangle3D(a, d, c, col)
			rl.DrawTriangle3D(a, c, b, col)
			if (i % 5) == 0 do rl.DrawLine3D(a + {0, 0.002, 0}, d + {0, 0.002, 0}, rl.Color{120, 125, 140, 255})
			if (j % 5) == 0 do rl.DrawLine3D(a + {0, 0.002, 0}, b + {0, 0.002, 0}, rl.Color{120, 125, 140, 255})
		}
	}
}
