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
// -way=90 sends him to his left in the states with ways (anim/ways.odin), -circle=8 round
// all the ways in eight seconds, facing where he faces.
// -fire=heard_noise@12,all_clear@30 scripts the game's events, in seconds; the panels'
// Events section does the same with buttons. After a scene that leaves a man in the other's
// arms it takes the flags of the chain "carry" and "lay_wounded_down" (-scene=lift_wounded
// -fire=walk@8,lay_wounded_down@12). -scene=drag_body and shoulder_body are the ways to move a dead
// man ("hauls"), their times counted from the moment he bends down; -victim=death.back has him
// fall another way.
package main

import "core:fmt"
import "core:math"
import "core:math/linalg"
import "core:os"
import "core:strconv"
import "core:strings"

import "vendor:glfw"

import "../owgpu/draw"
import "../owgpu/window"

import "anim"
import "gui"
import "model"
import "skin"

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
	model:  model.Model,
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
	pose:         []anim.Transform, // this frame's, the rig's own memory: posing another man (squad, scene) takes it
	posed_by_ik:  bool,        // it stands on the ground: not the clip's keyframe
	ground_state: anim.Ground_State, // eases the ground's changes while playing
	ground_t:     f32,         // the time ground_state is at
	handles:      [anim.Limb][3]f32, // hands and feet in the world this frame
	have_handles: bool,

	mode:      Mode,
	clip:      int,
	chain:     int,
	scene:     int,
	cues:      [dynamic]anim.Scene_Cue, // -fire, for scenes
	victim_from: [2]int, // -victim: chain and state, -1 for the scene's own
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
	victim:                 string,
	squad:                  bool,
	way, circle:            f32,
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
		case "-victim": a.victim = value
		case "-squad": a.squad = true
		case "-way":   a.way, _ = strconv.parse_f32(value)
		case "-circle": a.circle, _ = strconv.parse_f32(value)
		case "-seed":  a.seed, _ = strconv.parse_u64(value)
		case:          fmt.eprintfln("unknown argument %s (use -chain= -scene= -seed= -squad -way= -circle= -fire= -victim= -clip= -file= -source= -at= -cam=front|side|3/4|high -shot=)", arg)
		}
	}
	return
}

main :: proc() {
	args := parse_args()
	character, model_err := model.load(MODEL_PATH)
	if model_err != "" {
		fmt.eprintfln("%s: %s", MODEL_PATH, model_err)
		os.exit(1)
	}
	defer model.destroy(&character)
	g, open := window.open("sandbox", 1600, 900, {vsync = true, hidden = args.shot != ""})
	if !open do os.exit(1)
	defer window.close()

	s := Sandbox {
		speed = 1, loop = true, travel = true, playing = true,
		show_mesh = true, show_trail = true, show_contacts = true, show_ladder = true, follow = true, snap = true, lock = true, show_pins = true,
		yaw = 0.7, pitch = 0.25, distance = 5,
	}
	s.model = character
	v: View
	defer view_destroy(&v)
	if !view_init(&v, g, &s.model) do return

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
	s.rig = anim.Rig{skel = s.model.skeleton, to_world = 1, scale = 1.0 / MODEL_UNITS_PER_METRE}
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
		// Last, so that it isn't lost above a page of clips the chains miss.
		if n, one := unconverted(s.clips); n > 0 {
			fmt.eprintfln("%s/ is out of date: %d clips of %s/ are not converted, such as %s. To convert:\n  odin run tools/fbx2anim -- %s %s", ANIM_DIR, n, DEFAULT_SOURCE_DIR, one, DEFAULT_SOURCE_DIR, ANIM_DIR)
		}

		rig_ok: bool
		s.rig, rig_ok = anim.rig_make(s.model.skeleton, s.clips, MODEL_UNITS_PER_METRE)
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
	defer delete(s.cues)
	s.victim_from = -1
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
		if args.fire != "" do for part in strings.split(args.fire, ",", context.temp_allocator) {
			name, _, at := strings.partition(part, "@")
			if t, ok := strconv.parse_f32(at); ok do append(&s.cues, anim.Scene_Cue{t, name})
			else do fmt.eprintfln("-fire: %q is not flag@seconds", part)
		}
		if args.victim != "" {
			chain, _, state := strings.partition(args.victim, ".")
			s.victim_from[0] = anim.chain_find(s.chains, chain)
			if s.victim_from[0] >= 0 {
				for st, k in s.chains.chains[s.victim_from[0]].states do if st.name == state do s.victim_from[1] = k
			}
			if s.victim_from[1] < 0 {
				fmt.eprintfln("-victim: no state %s", args.victim)
				s.victim_from = -1
			}
		}
		if i := anim.scene_find(s.chains, args.scene); i >= 0 do select_scene(&s, i)
		else if k := anim.haul_find(s.chains, args.scene); k >= 0 do select_scene(&s, len(s.chains.scenes) + k)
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
			s.opts.way = math.to_radians(args.way)
			s.opts.way_turns = 2 * math.PI / args.circle if args.circle != 0 else 0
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
	gui.init(&ui, g, &v.canvas)
	defer gui.destroy(&ui)

	frames := 0
	for window.poll() {
		defer free_all(context.temp_allocator)
		frames += 1

		draw.canvas_begin(&v.canvas, window.size(), window.scale())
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
			if window.pressed(.ESCAPE) do break
			if s.mode == .File {
				if window.pressed(.R) do s.focus_rename = true
				if window.pressed(.DELETE) || window.pressed(.BACKSPACE) do file_trash(&s)
				if window.pressed(.U) do file_undo(&s)
			}
			if window.pressed(.SPACE) do s.playing = !s.playing
			if window.pressed(KEY_HOME) do seek(&s, 0)
			if key_repeats(.LEFT) do step_frames(&s, -1)
			if key_repeats(.RIGHT) do step_frames(&s, 1)
			if window.pressed(.LEFT_BRACKET) do seek_seam(&s, -1)
			if window.pressed(.RIGHT_BRACKET) do seek_seam(&s, 1)
			if window.pressed(.UP) do select_next(&s, -1)
			if window.pressed(.DOWN) do select_next(&s, 1)
			if window.pressed(.F) do s.follow = !s.follow
			if window.pressed(.B) do s.show_bones = !s.show_bones
			if window.pressed(.G) do s.ground = Ground_Kind((int(s.ground) + 1) % len(Ground_Kind))
		}
		pinning := s.show_pins && !plays_run(&s) && (s.drag.active || !gui.has_mouse(&ui)) && pin_mouse(&s, v.camera, s.handles, s.have_handles)
		if !pinning && !gui.has_mouse(&ui) {
			if window.button_down(.LEFT) {
				d := window.mouse_delta()
				s.yaw -= d.x * 0.01
				s.pitch = clamp(s.pitch + d.y * 0.01, -1.2, 1.4)
			}
			s.distance = clamp(s.distance - window.wheel().y * 0.4, 1.2, 25)
		}

		advance(&s, window.dt())

		// Pose and where the character stands.
		position, hips := pose(&s)
		s.handles, s.have_handles = pin_handles(&s, position)
		want := hips if s.follow else s.target
		s.target = linalg.lerp(s.target, want, min(window.dt() * 8, 1)) if frames > 1 else hips
		eye := s.target + [3]f32{math.sin(s.yaw) * math.cos(s.pitch), math.sin(s.pitch), math.cos(s.yaw) * math.cos(s.pitch)} * (s.distance + s.apart)
		v.camera = camera_make(eye, s.target, window.size())

		if s.ground == .Flat do draw_grid(&v)
		else do draw_ground(&v, ground_fn(s.ground), s.target)
		if s.mode == .Chain {
			if s.show_ladder && s.run.ladder.ok do draw_ladder(&v, s.run.ladder)
			if s.show_trail do draw_trail(&v, &s)
		}
		if s.mode != .Scene && s.pose != nil {
			place := anim.rig_place(&s.rig, position, s.heading)
			if s.show_mesh do skin.add(&v.skins, &v.man, s.pose, place)
			playing := -1
			if s.mode == .Clip do playing = s.clip
			if s.mode == .Chain && len(s.run.steps) > 0 do playing = s.run.steps[anim.run_step_at(&s.run, s.t)].player.clip
			draw_rifle(&v, &s, playing, s.pose, place)
			if s.show_bones do draw_bones(&v, s.model.skeleton, s.pose, place)
		}
		if s.mode == .Scene do draw_scene(&v, &s)
		if s.mode == .Chain && s.squad && s.show_mesh do draw_squad(&v, &s)
		if s.mode == .Chain && s.show_contacts do draw_contacts(&v, &s)
		if !plays_run(&s) && s.show_pins && s.have_handles do draw_pin_handles(&v, &s)
		gui.end(&ui)

		if args.shot != "" && frames == 3 do window.capture(args.shot)
		f := window.frame_begin() or_continue
		view_draw(&v, f)
		if !window.frame_end(f) do os.exit(1)
		if args.shot != "" && frames == 3 do break
	}
}

KEY_HOME :: window.Key(glfw.KEY_HOME) // not among owgpu's names

// Pressed, or held down long enough to repeat.
key_repeats :: proc(k: window.Key) -> bool {
	DELAY :: 0.4
	EVERY :: 0.035 // seconds
	@(static) held: f32
	if window.pressed(k) {
		held = 0
		return true
	}
	if !window.down(k) do return false
	held += window.dt()
	if held < DELAY do return false
	held -= EVERY
	return true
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
	if i >= len(s.chains.scenes) {
		haul := i - len(s.chains.scenes)
		from := s.victim_from
		if from[0] < 0 do from = {anim.chain_find(s.chains, "death"), -1}
		anim.haul_record(&s.scene_run, s.chains, haul, &s.rig, s.cues[:] if len(s.cues) > 0 else HAUL_CUES[s.chains.hauls[haul].by], from, max(s.opts.seed, 1))
		return
	}
	cues := s.cues[:]
	if len(cues) == 0 && s.chains.scenes[i].carried == .After do cues = HOSTAGE_CUES if s.chains.scenes[i].held else CARRY_CUES
	anim.scene_record(&s.scene_run, s.chains, i, &s.rig, cues = cues, victim_from = s.victim_from)
}

// What he does with the man on his arms unless told otherwise.
@(rodata)
CARRY_CUES := []anim.Scene_Cue{{7.5, "walk"}, {10.5, "run"}, {12.5, "halt"}, {13.5, "turn_left"}, {17, "lay_wounded_down"}}

@(rodata)
HOSTAGE_CUES := []anim.Scene_Cue{{7.5, "back"}, {11, "halt"}, {13, "release"}, {20.5, "halt"}}

@(rodata)
HAUL_CUES := [anim.Haul_By][]anim.Scene_Cue {
	.Wrists   = {{2.5, "walk"}, {6, "left"}, {9.5, "straight"}, {12, "drop"}},
	.Shoulder = {{7, "walk"}, {9, "left"}, {11, "straight"}, {12, "halt"}, {13.5, "drop"}},
}

// The two characters at the timeline's time.
scene_step :: proc(s: ^Sandbox) -> ^[anim.Role]anim.Animator {
	n := len(s.scene_run.steps)
	if n == 0 do return nil
	return &s.scene_run.steps[clamp(int(s.t / anim.RUN_DT + 0.5), 0, n - 1)]
}

// On the grey copy of the model (View.victim).
VICTIM_TINT :: [4]f32{1, 165.0 / 255, 95.0 / 255, 1}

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
		for &a in men {
			anim.chain_go(&a.player, s.opts.way + s.opts.way_turns * f32(step) * anim.RUN_DT)
			anim.animator_update(&a, anim.RUN_DT)
		}
	}
}

draw_squad :: proc(v: ^View, s: ^Sandbox) {
	if len(s.squad_steps) == 0 do return
	men := s.squad_steps[clamp(anim.run_step_at(&s.run, s.t), 0, len(s.squad_steps) - 1)]
	for &a in men {
		pose, place := anim.animator_pose(&a), anim.animator_place(&a)
		skin.add(&v.skins, &v.man, pose, place)
		draw_rifle(v, s, a.player.clip, pose, place)
	}
}

// Something like a rifle through both hands, in clips made for one: to see where it points.
draw_rifle :: proc(v: ^View, s: ^Sandbox, clip: int, pose: []anim.Transform, place: matrix[4, 4]f32) {
	if !s.show_mesh || clip < 0 || clip >= len(s.clips) || !strings.contains(s.clips[clip].name, "_rifle_") do return
	palm :: proc(s: ^Sandbox, pose: []anim.Transform, place: matrix[4, 4]f32, side: string) -> (at: [3]f32, ok: bool) {
		i := anim.model_bone(s.model.skeleton, fmt.tprintf("%sHandMiddle1", side))
		if i < 0 do i = anim.model_bone(s.model.skeleton, fmt.tprintf("%sHand", side))
		if i < 0 do return
		p := pose[i].translation
		return (place * [4]f32{p.x, p.y, p.z, 1}).xyz, true
	}
	grip, ok := palm(s, pose, place, "Right")
	fore, fore_ok := palm(s, pose, place, "Left")
	d := fore - grip
	if !ok || !fore_ok || linalg.length(d) < 0.12 || linalg.length(d) > 0.75 do return // a hand is off it
	d = linalg.normalize(d)
	WOOD, STEEL :: [4]u8{140, 98, 58, 255}, [4]u8{88, 92, 100, 255}
	draw.shape_cylinder(&v.solid, grip - d * 0.32, grip - d * 0.02, 0.032, 6, WOOD)
	draw.shape_cylinder(&v.solid, grip - d * 0.02, grip + d * 0.45, 0.024, 6, WOOD)
	draw.shape_cylinder(&v.solid, grip + d * 0.45, grip + d * 0.8, 0.011, 6, STEEL)
}

draw_scene :: proc(v: ^View, s: ^Sandbox) {
	both := scene_step(s)
	if both == nil do return
	for role in anim.Role {
		a := both[role] // a copy: posing keeps ground state
		if s.show_mesh {
			pose, place := anim.animator_pose(&a), anim.animator_place(&a)
			if role == .Victim do skin.add(&v.skins, &v.victim, pose, place, VICTIM_TINT)
			else do skin.add(&v.skins, &v.man, pose, place)
		}
		if s.show_contacts do for h in a.holds do if h.weight > 0 do view_ball(v, h.target, 0.03, {235, 205, 110, 255})
	}
}

select_next :: proc(s: ^Sandbox, d: int) {
	switch s.mode {
	case .Chain:
		n := len(s.chains.chains)
		select_chain(s, (s.chain + d + n) % n)
	case .Scene:
		n := len(s.chains.scenes) + len(s.chains.hauls)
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

// The pose for the current time, into s.pose (nil with nothing to show, or two men);
// returns the root's and the hips' world positions in metres.
pose :: proc(s: ^Sandbox) -> (position, hips: [3]f32) {
	s.heading = 1
	s.pose = nil
	ground := ground_fn(s.ground)
	ik := &s.rig.ik
	if !ik.ready do ik^ = anim.limb_ik_make(s.model.skeleton)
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
		anim.run_pose(&s.run, k, &s.rig, ik) // with the holds, if any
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
		anim.sample_pose(rt, anim.frame_at(rt, s.t, s.loop), ik.pose)
	}
	s.pose = ik.pose
	if ground == nil do return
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
	return
}

// ---------------------------------------------------------------------------
// Scene drawing
// ---------------------------------------------------------------------------

// Twenty metres each way, a line every half metre.
draw_grid :: proc(v: ^View) {
	N :: 20
	STEP :: 0.5
	for i in -N ..= N {
		col := [4]u8{127, 127, 127, 255} if i == 0 else [4]u8{191, 191, 191, 255}
		at := f32(i) * STEP
		view_line(v, {at, 0, -N * STEP}, {at, 0, N * STEP}, col)
		view_line(v, {-N * STEP, 0, at}, {N * STEP, 0, at}, col)
	}
}

draw_ladder :: proc(v: ^View, l: anim.Run_Ladder) {
	RAIL :: [4]u8{150, 118, 80, 255}
	RUNG :: [4]u8{186, 150, 104, 255}
	// Rungs sit where the feet stand; the rails run just behind them.
	z := l.foot_z
	left, right := l.x - anim.LADDER_HALF, l.x + anim.LADDER_HALF
	draw.shape_cylinder(&v.solid, {left, 0, z}, {left, l.top, z}, 0.025, 6, RAIL)
	draw.shape_cylinder(&v.solid, {right, 0, z}, {right, l.top, z}, 0.025, 6, RAIL)
	first := l.foot_phase - math.floor(l.foot_phase / l.pitch) * l.pitch
	if first < 0.1 do first += l.pitch
	for y := first; y < l.top; y += l.pitch {
		draw.shape_cylinder(&v.solid, {left, y, z}, {right, y, z}, 0.016, 6, RUNG)
	}
	// Where the hands grip on the same rungs: a faint line per rung.
	for y := l.hand_phase - math.floor(l.hand_phase / l.pitch) * l.pitch; y < l.top; y += l.pitch {
		view_line(v, {left, y, l.hand_z}, {right, y, l.hand_z}, {235, 205, 110, 70})
	}
}

draw_trail :: proc(v: ^View, s: ^Sandbox) {
	r := &s.run
	now := anim.run_step_at(r, s.t)
	for i in 1 ..< len(r.hips) {
		col := [4]u8{120, 170, 240, 220} if i <= now else [4]u8{120, 170, 240, 60}
		view_line(v, r.hips[i - 1], r.hips[i], col)
	}
}

draw_contacts :: proc(v: ^View, s: ^Sandbox) {
	r := &s.run
	now := anim.run_step_at(r, s.t)
	for c in r.contacts {
		col := [4]u8{110, 200, 230, 255} if anim.is_foot(c.limb) else [4]u8{235, 205, 110, 255}
		if anim.off_ladder(r, c) do col = {235, 110, 95, 255}
		if c.first > now do col.a = 70
		size: f32 = 0.035 if now >= c.first && now <= c.last else 0.022
		view_ball(v, c.pos, size, col)
	}
}

draw_bones :: proc(v: ^View, skel: anim.Skeleton, pose: []anim.Transform, place: draw.Mat4) {
	at :: proc(place: draw.Mat4, t: anim.Transform) -> [3]f32 {
		return (place * [4]f32{t.translation.x, t.translation.y, t.translation.z, 1}).xyz
	}
	for b, i in skel.bones {
		p := at(place, pose[i])
		draw.shape_sphere(&v.overlay, p, 0.012, {255, 203, 0, 255}, 8, 8)
		if b.parent >= 0 do draw.shape_line(&v.overlay, at(place, pose[b.parent]), p, {255, 161, 0, 255})
	}
}

// Hands and feet as handles to drag (pins), over the scene so they show through the
// body; a pinned limb at its pin's frames gets a ring.
draw_pin_handles :: proc(v: ^View, s: ^Sandbox) {
	frame := 0
	if rt := current_rt(s); rt != nil do frame = int(anim.frame_at(rt^, s.t, s.loop) + 0.5)
	for w, limb in s.handles {
		col := [4]u8{240, 200, 80, 220} if !anim.is_foot(limb) else [4]u8{110, 190, 250, 220}
		if s.drag.active && s.pins[s.drag.pin].limb == limb do col = [4]u8{255, 120, 90, 255}
		draw.shape_sphere(&v.overlay, w, 0.035, col)
		for p in s.pins {
			if p.limb != limb || frame < p.first || frame > p.last do continue
			ring :: proc(centre: [3]f32, yaw: f32, i: int) -> [3]f32 { // facing the camera
				sn, cs := math.sincos(2 * math.PI * f32(i) / 36)
				return centre + 0.07 * [3]f32{cs * math.cos(yaw), sn, -cs * math.sin(yaw)}
			}
			for i in 0 ..< 36 do draw.shape_line(&v.overlay, ring(w, s.yaw, i), ring(w, s.yaw, i + 1), {255, 255, 255, 200})
		}
	}
}

// The test ground around a point: a shaded surface over 5 x 5 m with grid lines.
draw_ground :: proc(v: ^View, ground: anim.Ground, around: [3]f32) {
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
			col := [4]u8{shade, shade + 4, shade + 12, 255}
			draw.shape_quad(&v.solid, a, d, c, b, col)
			if (i % 5) == 0 do view_line(v, a + {0, 0.002, 0}, d + {0, 0.002, 0}, [4]u8{120, 125, 140, 255})
			if (j % 5) == 0 do view_line(v, a + {0, 0.002, 0}, b + {0, 0.002, 0}, [4]u8{120, 125, 140, 255})
		}
	}
}
