package anim

// Chains: clips linked into moves such as stand_unarmed_to_ladder -> ladder_unarmed_climb_up -> ladder_unarmed_to_stand_top.
//
// The graph lives in a JSON file (chains.json); the game owns the conditions. JSON only
// names flags ("on": "at_top"), the game sets them with chain_set_flag, and the player
// decides when to switch clips, carries root motion across the switch and keeps the
// hips continuous at the seam. Random exits ("on": "random") leave small choices to the
// player instead: fidgets and other variation the game has no opinion on.
//
//   {
//     "clips":  { "ladder_unarmed_climb_up": { "vertical_root_motion": true },
//                 "stand_unarmed_turn_left_90": { "turn_root_motion": true } },
//     "chains": {
//       "ladder_up": {
//         "start": "enter",
//         "interrupts": [ { "on": "hit", "to": "@fall" } ],
//         "states": {
//           "enter": { "clip": "stand_unarmed_to_ladder",
//                      "next": [ { "to": "climb", "on": "end", "align": "full" } ] },
//           "climb": { "clip": "ladder_unarmed_climb_up", "loop": true, "interruptible": true,
//                      "next": [ { "to": "top", "on": "at_top", "at": "cycle_end", "align": "full", "blend": 0.25 } ] },
//           "top":   { "clip": "ladder_unarmed_to_stand_top", "next": [ { "to": "done", "on": "end" } ] }
//         }
//       }
//     }
//   }
//
// Derived clips: an entry of "clips" with "from" makes a new clip out of another one, as
// it is on disk, to use under its own name like any other:
//   "crawl_fwd": { "from": "prone_unarmed_crawl_back_2", "reverse": true }
//             reverse  played backwards (clip_reverse)
//             mirror   left and right swapped
//             trim     [start, end], seconds of the source kept; end 0 for its end
//             They are added to the clips, so chain_load needs the dynamic array: pass
//             &clips, not clips[:].
//
// Clip options (applied to the clips when the file loads):
//             vertical_root_motion  the root's net rise or drop moves the root, not the
//                    body (clip_extract_vertical): ladders, climbs, stairs.
//             travel  "feet" or "hands": a clip downloaded "in place" gets the way it goes
//                    from what holds still on the ground, or on the ledge (clip_travel).
//                    Applied first of all; a clip made from it needs one of its own.
//             hands_down  metres his hands are brought down, the arms stretched and the back
//                    bent for it (clip_reach_down): pulling at something lower.
//             lean   degrees he bends forward from the hips, looking where he looked
//                    (clip_lean): with "legs", what was done standing, done crouched.
//             turn   degrees: turn the whole clip about the hips' start (clip_turn_by), for
//                    a clip recorded facing another way than the clips around it.
//                    Applied before the rest; positive turns towards +X (left), 180 faces it round.
//             intensity  0..100, 50 as recorded: how big the movements are around their
//                    average (Tune.intensity), the feet kept where they were. 65 makes a
//                    small gesture readable from a camera high above.
//             legs   another clip's name: hips and legs, and the way they travel, come from
//                    that one, the rest stays (clip_legs). A gesture whose legs were badly captured, or
//                    one to be made while standing or walking some other way.
//             turn_root_motion      the body's turn turns the character's heading, so
//                    what plays next carries on facing the new way (clip_extract_turn):
//                    turns, and moves that end facing elsewhere. Leave it off for clips
//                    that only fit together in the file's own frame (a set recorded
//                    facing a ladder or a wall): turning the heading would turn those.
// State:      clip, loop, speed (playback rate, default 1),
//             interruptible (chain interrupts may cut in, default false), next,
//             chance (with random exits, see "on").
//             clip   one clip name, or a pool to pick from for variation:
//                    ["stand_unarmed_idle_1", "stand_unarmed_idle_2"] or [{ "name": "stand_unarmed_idle_1", "weight": 3 }, "stand_unarmed_idle_2"]
//                    (weight default 1). A clip is picked each time the state is
//                    entered: with three or more, never the one it played last time (the
//                    state remembers until the player goes to another chain); with two,
//                    only a state that re-enters itself avoids the clip that just played.
//                    Picks come from the player's seed, so a run replays exactly.
//             loop   default: what the converter measured (every clip in the pool must
//                    agree); false for .anim files from before it stored that.
//             reroll a looping pool picks a new clip at every cycle end too (default
//                    false; tools/chaincheck says which pools join smoothly enough).
//                    The switch crossfades over "reroll_blend" seconds (default 0.2)
//                    and aligns "reroll_align" (default "horizontal") like a transition.
// Transition: to     a state of this chain, "done" (chain finished, game takes over),
//                    "@other_chain" (start that chain) or "@other_chain.state".
//             on     "end" (the clip finished; for a loop, a cycle finished) or a flag name,
//                    or "random": the player picks among the state's random exits by
//                    "weight" (default 1) when the clip finishes. A looping state also
//                    needs a "chance" (above 0, up to 1), rolled once at every cycle
//                    end: "chance": 0.25 leaves after four cycles on average. A state
//                    with three or more random exits never takes the same one twice in
//                    a row, unless that exit has "repeat": true. With two, the rule would
//                    make them alternate whatever they weigh, so it doesn't apply. Flags
//                    win over random exits at the same moment, wherever they are listed.
//                    "random" can't be mixed with "end" (give that exit a weight instead) or be
//                    an interrupt. Rolls come from the player's seed, like pool picks.
//             at     "now" (default) or "cycle_end": once the flag is seen it stays
//                    latched and the switch waits for the end of the current cycle, so
//                    hands and feet are where the next clip expects them.
//             align  "none" (default), "horizontal", "vertical" or "full": which part of
//                    the hips' jump between the two clips moves the root instead, so the
//                    body stays put on screen. Use "full" for clips from different sources
//                    (ladder start/loop/top differ by tens of centimetres); keep "none"
//                    or "horizontal" for ground locomotion so height doesn't drift.
//             heading  "keep" (default) or "body": the character's heading becomes the way
//                    his body faces as he leaves, so the next clip plays from there
//                    instead of spinning him back. For hits and deaths that catch a clip in
//                    which he turns round without his heading following: a glance over
//                    the shoulder at a run. Nothing moves on screen for it.
//             blend  crossfade seconds (default 0). The alignment is fed into the root
//                    over the same time. A flag seen while an earlier crossfade still
//                    runs waits for it to end, and the crossfade then runs HURRY times
//                    as fast: cutting it short would make the pose jump.
// Chain:      start, states, interrupts, and optionally
//             "ladder": { "state": "climb", "rungs_per_cycle": 2 }: the chain climbs a
//             ladder and that looping state's footholds are its rungs (rung spacing =
//             the state's rise per cycle / rungs_per_cycle). The sandbox fits and draws
//             the ladder from it; a game uses the spacing for its ladders.
// Transitions are checked in order; the first that fires wins. Interrupts are the
// same shape, apply to every interruptible state of the chain and win over "next".
// The file may use JSON5 (comments, trailing commas).

import "core:encoding/json"
import "core:fmt"
import "core:math"
import "core:mem"
import "core:mem/virtual"
import "core:os"
import "core:slice"
import "core:strings"

MAX_FLAGS :: 64
MAX_STATES :: 64 // per chain: the player remembers what each did last
// Random exits, or clips in a pool, a state needs before it stops repeating the last
// one. With fewer they would only alternate, and their weights mean nothing.
NO_REPEAT_MIN :: 3
HURRY :: 3 // how much faster a crossfade runs while a switch waits for it
Flags :: bit_set[0 ..< MAX_FLAGS]

Trigger :: enum u8 {
	Clip_End,
	Flag,
	Random, // picked by weight among the state's random exits at a clip or cycle end
}

Switch_At :: enum u8 {
	Now,
	Cycle_End,
}

Align :: enum u8 {
	None,
	Horizontal,
	Vertical,
	Full,
}

DONE :: -1 // Transition.to_state: the chain is finished

Transition :: struct {
	trigger:  Trigger,
	flag:     int,      // Chain_Set.flags index, for .Flag
	at:       Switch_At,
	to_chain: int,      // index into Chain_Set.chains
	to_state: int,      // index into that chain's states, or DONE
	align:    Align,
	blend:    f32,
	weight:   f32,      // for .Random, > 0
	repeat:   bool,     // for .Random: may be taken twice in a row though there are others (NO_REPEAT_MIN)
	in_phase: bool,     // the next clip goes on at the same part of its cycle ("phase": "keep")
	to_body:  bool,     // the heading becomes the way the body faces ("heading": "body")
}

State :: struct {
	name:          string,
	clips:         []int, // the pool: indices into the clips passed to chain_load, at least one
	weights:       []f32, // per clip in the pool, > 0
	reroll:        Transition, // the switch to a new pick at a cycle end, if rerolls
	rerolls:       bool,
	loop:          bool,
	interruptible: bool,
	ways:          bool, // clips are the WAYS directions of one gait, not a pool (ways.odin)
	speed:         f32,
	next:          []Transition,
	chance:        f32, // that a random exit is taken at a cycle end (1 for a one-shot, 0 without random exits)
}

Chain :: struct {
	name:       string,
	start:      int,
	states:     []State,
	interrupts: []Transition,
	ladder:     Ladder_Hint,
}

Ladder_Hint :: struct {
	state:           int, // looping state that climbs the rungs, -1 if not a ladder chain
	rungs_per_cycle: int,
}

Chain_Set :: struct {
	chains: []Chain,
	scenes: []Scene,  // two characters in one recording (scene.odin)
	hauls:  []Haul_Way, // moving a limp body (haul.odin)
	flags:  []string, // every flag name used in the file
	arena:  virtual.Arena,
}

@(private)
Json_Transition :: struct {
	to, on, at, align, heading, phase: string,
	blend:  f32,
	weight: Maybe(f32),
	repeat: Maybe(bool),
}

@(private)
Json_State :: struct {
	clip:          json.Value, // a name, or an array of names / { "name", "weight" }
	ways:          string,     // instead of clip: the names of eight, with * for the direction
	loop:          Maybe(bool),
	reroll:        bool,
	reroll_blend:  Maybe(f32),
	reroll_align:  string,
	interruptible: bool,
	speed:         f32,
	chance:        Maybe(f32),
	next:          []Json_Transition,
}

@(private)
Json_Ladder :: struct {
	state:           string,
	rungs_per_cycle: int,
}

@(private)
Json_Chain :: struct {
	start:      string,
	interrupts: []Json_Transition,
	states:     map[string]Json_State,
	ladder:     Json_Ladder,
}

@(private)
Json_Clip :: struct {
	vertical_root_motion: bool,
	turn_root_motion:     bool,
	turn:                 f32, // degrees
	from:                 string, // derived from this clip
	reverse, mirror:      bool,
	trim:                 [2]f32, // seconds
	intensity:            Maybe(f32), // 0 .. 100, 50 as recorded
	legs:                 string, // hips and legs from this clip
	travel:               string, // "feet" or "hands"
	hands_down:           f32,    // metres
	lean:                 f32,    // degrees
}

@(private)
Json_Role :: struct {
	clip, then, from: string,
	at:               [2]f32,
	facing:           f32, // degrees
	lies:             f32,
	to_ground:        bool,
}

@(private)
Json_Contact :: struct {
	hold, on: string,
	from, to: f32,
	gap:      Maybe(f32),
}

@(private)
Json_Scene :: struct {
	attacker, victim: Json_Role,
	start, end:       f32,
	blend, settle:    Maybe(f32),
	speed:            Maybe(f32),
	reverse:          bool,
	carried:          string, // "before" or "after"
	held:             bool,
	contacts:         []Json_Contact,
	events:           map[string]f32,
}

@(private)
Json_Haul :: struct {
	chain, by, from: string,
	touch, let_go:         f32,
}

@(private)
Json_File :: struct {
	clips:  map[string]Json_Clip,
	chains: map[string]Json_Chain,
	scenes: map[string]Json_Scene,
	hauls:  map[string]Json_Haul,
}

// Load a chain file. Clip names are resolved against `clips` (the same slice you
// retarget from), and clip options such as vertical_root_motion are applied to those
// clips here, so call this before retargeting. If known_flags is given, a flag name
// the game doesn't know is an error too. Every problem is printed; any problem fails
// the whole file, so a typo can't silently break a move.
//
// Pass &clips (the dynamic array of clip_load_folder) if the file derives clips: they are
// appended to it. Take clips[:] for rig_make after this.
chain_load :: proc {
	chain_load_grow,
	chain_load_slice,
}

chain_load_slice :: proc(path: string, clips: []Clip, known_flags: []string = nil, allocator := context.allocator) -> (set: ^Chain_Set, ok: bool) {
	return chain_load_file(path, clips, nil, known_flags, allocator)
}

chain_load_grow :: proc(path: string, clips: ^[dynamic]Clip, known_flags: []string = nil, allocator := context.allocator) -> (set: ^Chain_Set, ok: bool) {
	return chain_load_file(path, clips[:], clips, known_flags, allocator)
}

@(private)
chain_load_file :: proc(path: string, clips_in: []Clip, grow: ^[dynamic]Clip, known_flags: []string, allocator: mem.Allocator) -> (set: ^Chain_Set, ok: bool) {
	clips := clips_in
	data, read_err := os.read_entire_file_from_path(path, context.temp_allocator)
	if read_err != nil {
		fmt.eprintfln("chains: cannot read %s: %v", path, read_err)
		return nil, false
	}

	// Clip options give the clips new tracks; they belong with the clips, not the set.
	clip_allocator := context.allocator
	set = new(Chain_Set, allocator)
	if virtual.arena_init_growing(&set.arena) != nil {
		free(set, allocator)
		return nil, false
	}
	// On any failure the set is freed here and nil returned, so a caller's
	// `defer chain_set_destroy(set)` is safe either way.
	reject :: proc(set: ^Chain_Set, allocator: mem.Allocator) -> (^Chain_Set, bool) {
		chain_set_destroy(set, allocator)
		return nil, false
	}
	context.allocator = virtual.arena_allocator(&set.arena)

	file: Json_File
	if err := json.unmarshal(data, &file, .JSON5, context.temp_allocator); err != nil {
		fmt.eprintfln("chains: %s: %v", path, err)
		return reject(set, allocator)
	}

	errors := 0
	fail :: proc(errors: ^int, format: string, args: ..any) {
		fmt.eprint("chains: ")
		fmt.eprintfln(format, ..args)
		errors^ += 1
	}

	clip_index :: proc(clips: []Clip, name: string) -> int {
		for c, i in clips do if c.name == name do return i
		return -1
	}

	intensity :: proc(name: string, opt: Json_Clip, errors: ^int) -> (v: f32, keep_feet: bool) {
		v = opt.intensity.? or_else 50
		if v < 0 || v > 100 {
			fail(errors, "clips: %q: \"intensity\" is 0 to 100, not %.0f", name, v)
			v = 50
		}
		return v, v != 50
	}

	// "walk_*" is eight clips, one for each way (ways.odin), and so is a * in what they are
	// made from.
	starred := make([dynamic]string, context.temp_allocator)
	for name in file.clips do if strings.contains(name, "*") do append(&starred, name)
	for name in starred {
		opt := file.clips[name]
		delete_key(&file.clips, name)
		for way in WAY_NAMES {
			one := opt
			own, _ := strings.replace(name, "*", way, 1, context.temp_allocator)
			one.from, _ = strings.replace(opt.from, "*", way, 1, context.temp_allocator)
			one.legs, _ = strings.replace(opt.legs, "*", way, 1, context.temp_allocator)
			if own in file.clips do fail(&errors, "clips: %q is in %q already", own, name)
			else do file.clips[own] = one
		}
	}

	// Derived clips, before any option changes what they are made from. In name order, so
	// the clips' indices are the same every time.
	derived := make([dynamic]string, context.temp_allocator)
	for name, opt in file.clips {
		if opt.from != "" do append(&derived, name)
		else if opt.reverse || opt.mirror || opt.trim != {} do fail(&errors, "clips: %q: \"reverse\", \"mirror\" and \"trim\" need a \"from\"", name)
	}
	slice.sort(derived[:])
	if len(derived) > 0 && grow == nil {
		fail(&errors, "clips: %q is derived from another clip: pass &clips to chain_load, not clips[:]", derived[0])
	} else {
		on_disk := clips
		for name in derived {
			opt := file.clips[name]
			i := clip_index(on_disk, opt.from)
			if i < 0 {
				fail(&errors, "clips: %q: no clip named %q to derive it from", name, opt.from)
				continue
			}
			if clip_index(clips, name) >= 0 {
				fail(&errors, "clips: %q: there is already a clip of that name", name)
				continue
			}
			src := on_disk[i]
			t := TUNE_DEFAULT
			t.mirror = opt.mirror
			t.intensity, t.keep_feet = intensity(name, opt, &errors)
			if opt.trim != {} {
				first := int(math.round(opt.trim[0] * src.fps))
				last := int(math.round(opt.trim[1] * src.fps)) if opt.trim[1] > 0 else src.frame_count - 1
				if first < 0 || last > src.frame_count - 1 || last - first < 2 {
					fail(&errors, "clips: %q: \"trim\" %v doesn't fit in the %.2f s of %q", name, opt.trim, clip_duration(src), opt.from)
					continue
				}
				t.trim = {first, last}
			}
			made := clip_tuned(src, t, nil, clip_allocator)
			delete(made.name, clip_allocator)
			made.name = strings.clone(name, clip_allocator)
			made.loop = src.loop if opt.trim == {} else .Once
			if opt.reverse do clip_reverse(&made)
			append(grow, made)
			clips = grow[:]
			on_disk = clips[:len(on_disk)]
		}
	}

	// Scenes: a copy of each role's clip, and a chain with a state for each, compiled with
	// the others below.
	scene_names := make([dynamic]string, context.temp_allocator)
	for name in file.scenes do append(&scene_names, name)
	slice.sort(scene_names[:])
	set.scenes = make([]Scene, len(scene_names))
	if len(scene_names) > 0 && grow == nil {
		fail(&errors, "scenes: they need clips of their own: pass &clips to chain_load, not clips[:]")
		return reject(set, allocator)
	}
	for sname, n in scene_names {
		js := file.scenes[sname]
		scene := &set.scenes[n]
		scene.name = strings.clone(sname)
		scene.blend = js.blend.? or_else 0.25
		scene.settle = js.settle.? or_else 0.35
		speed := js.speed.? or_else 1
		if speed <= 0 {
			fail(&errors, "scenes: %s: \"speed\" must be more than 0, not %.2f", sname, speed)
			speed = 1
		}
		// Seconds of the recording -> seconds of the scene. A stretch of it that plays backwards
		// ends where it began.
		scene_time :: proc(js: Json_Scene, end, speed, t: f32) -> f32 {
			return (end - t if js.reverse else t - js.start) / speed
		}
		end := js.end
		if i := clip_index(clips, js.attacker.clip); i >= 0 && end <= 0 do end = clip_duration(clips[i])
		switch js.carried {
		case "":
		case "before": scene.carried = .Before
		case "after":  scene.carried = .After
		case:          fail(&errors, "scenes: %s: \"carried\" must be before or after, not %q", sname, js.carried)
		}
		scene.held = js.held
		if js.held && scene.carried != .After do fail(&errors, "scenes: %s: \"held\" needs \"carried\": \"after\"", sname)
		if js.attacker.lies != 0 || js.attacker.to_ground do fail(&errors, "scenes: %s: \"lies\" and \"to_ground\" are the victim's", sname)
		if js.victim.lies != 0 {
			scene.lies = scene_time(js, end, speed, js.victim.lies)
			if scene.lies <= 0 do fail(&errors, "scenes: %s: \"lies\" %.2f isn't after the start", sname, js.victim.lies)
			if scene.carried == .Before do fail(&errors, "scenes: %s: he can't lie there and be carried", sname)
		}
		if scene.blend < 0 || scene.settle < 0 do fail(&errors, "scenes: %s: negative blend or settle", sname)
		if sname in file.chains {
			fail(&errors, "scenes: %s: there is a chain of that name, and the scene makes one", sname)
			continue
		}
		jc := Json_Chain{start = "attacker"}
		jc.states = make(map[string]Json_State, context.temp_allocator)
		lengths: [Role]f32
		sink: []f32 // how far "to_ground" lowers the victim at each frame
		for jr, role in ([Role]Json_Role{.Attacker = js.attacker, .Victim = js.victim}) {
			i := clip_index(clips, jr.clip)
			if i < 0 {
				fail(&errors, "scenes: %s: %s: no clip named %q", sname, ROLE_NAMES[role], jr.clip)
				continue
			}
			src := clips[i]
			first := int(math.round(js.start * src.fps))
			last := int(math.round(js.end * src.fps)) if js.end > 0 else src.frame_count - 1
			if first < 0 || last > src.frame_count - 1 || last - first < 2 {
				fail(&errors, "scenes: %s: %.2f - %.2f s doesn't fit in the %.2f s of %q", sname, js.start, js.end, clip_duration(src), jr.clip)
				continue
			}
			made, spot, facing := scene_clip(src, fmt.tprintf("%s_%s", sname, ROLE_NAMES[role]), first, last, js.reverse, clip_allocator)
			if jr.to_ground {
				sink = clip_to_ground(&made, context.temp_allocator)
				if sink == nil do fail(&errors, "scenes: %s: %q never goes down, so there is nothing to put on the ground", sname, jr.clip)
			}
			made.fps *= speed
			lengths[role] = clip_duration(made)
			append(grow, made)
			clips = grow[:]
			r := &scene.roles[role]
			r.clip = len(clips) - 1
			// "at" and "facing" move the whole recording about the stage's origin.
			f := math.to_radians(jr.facing)
			moved := yaw_vec(f, {spot.x, 0, spot.y})
			r.spot = {moved.x + jr.at.x, moved.z + jr.at.y}
			r.facing = wrap_angle(facing + f)
			then := jr.then if jr.then != "" else "done"
			next := make([]Json_Transition, 1, context.temp_allocator)
			next[0] = {to = then, on = "end", align = "horizontal", blend = 0.3 if then != "done" else 0}
			jc.states[ROLE_NAMES[role]] = Json_State{clip = json.String(clips[r.clip].name), loop = false, next = next}
		}
		scene.duration = min(lengths[.Attacker], lengths[.Victim])
		if abs(lengths[.Attacker] - lengths[.Victim]) > 0.05 {
			fail(&errors, "scenes: %s: the attacker's clip is %.2f s, the victim's %.2f s: not one recording?", sname, lengths[.Attacker], lengths[.Victim])
		}
		if len(jc.states) == 2 do file.chains[sname] = jc

		contacts := make([dynamic]Scene_Contact)
		for c in js.contacts {
			who, _, what := strings.partition(c.hold, ".")
			other, _, bone := strings.partition(c.on, ".")
			sc := Scene_Contact{on = strings.clone(bone), from = scene_time(js, end, speed, c.from), to = scene_time(js, end, speed, c.to), gap = c.gap.? or_else 0.08}
			if js.reverse do sc.from, sc.to = sc.to, sc.from
			found := false
			for name, role in ROLE_NAMES do if name == who {
				for limb_name, limb in LIMB_NAMES do if limb_name == what {
					sc.role, sc.limb, found = role, limb, true
				}
			}
			if !found do fail(&errors, "scenes: %s: \"hold\" must be attacker or victim, a dot and left_hand, right_hand, left_foot or right_foot, not %q", sname, c.hold)
			if found && bone == "" && len(sink) > 0 && sc.role == .Attacker && other == ROLE_NAMES[.Victim] {
				// when the hands are on him
			} else if found && (other != ROLE_NAMES[.Victim if sc.role == .Attacker else .Attacker] || bone == "") {
				fail(&errors, "scenes: %s: \"on\" must be the other one and a bone, like victim.RightHand, not %q", sname, c.on)
			}
			if sc.from < 0 || sc.to < sc.from || sc.to > scene.duration + 0.05 do fail(&errors, "scenes: %s: contact %.2f - %.2f s is outside the scene", sname, c.from, c.to)
			append(&contacts, sc)
		}
		scene.contacts = contacts[:]
		if sink != nil && lengths[.Attacker] > 0 {
			a := &clips[scene.roles[.Attacker].clip]
			for &s, f in sink {
				on: f32
				for c in contacts do if c.on == "" do on = max(on, contact_weight(c, f32(f) / a.fps))
				s *= on
			}
			clip_reach_down(a, sink)
		}
		events := make([dynamic]Scene_Event)
		for name, time in js.events {
			at := scene_time(js, end, speed, time)
			if at < 0 || at > scene.duration do fail(&errors, "scenes: %s: event %q at %.2f s is outside the scene", sname, name, time)
			append(&events, Scene_Event{strings.clone(name), at})
		}
		slice.sort_by(events[:], proc(a, b: Scene_Event) -> bool {return a.time < b.time})
		scene.events = events[:]
	}

	// Clip options.
	for name, opt in file.clips {
		i := clip_index(clips, name)
		if i < 0 {
			fail(&errors, "clips: no clip named %q", name)
			continue
		}
		if v, keep := intensity(name, opt, &errors); v != 50 && opt.from == "" {
			t := TUNE_DEFAULT
			t.intensity, t.keep_feet = v, keep
			made := clip_tuned(clips[i], t, nil, clip_allocator)
			made.loop = clips[i].loop
			clip_destroy(&clips[i], clip_allocator)
			clips[i] = made
		}
		if opt.travel != "" {
			by: Travel_By
			switch opt.travel {
			case "feet":  by = .Feet
			case "hands": by = .Hands
			case:         fail(&errors, "clips: %q: \"travel\" must be feet or hands, not %q", name, opt.travel)
			}
			r := clips[i].root_motion[clips[i].frame_count - 1]
			if r.x * r.x + r.z * r.z > TRAVEL_HAS * TRAVEL_HAS {
				fail(&errors, "clips: %q travels %.2f m as it is: it needs no \"travel\"", name, math.sqrt(r.x * r.x + r.z * r.z))
			} else if _, _, moved := clip_travel(&clips[i], by); !moved {
				fail(&errors, "clips: %q: its %s never stand still, so there is no travel to work out", name, opt.travel)
			}
		}
		if opt.hands_down != 0 {
			if opt.hands_down < 0 || opt.hands_down > 0.6 do fail(&errors, "clips: %q: \"hands_down\" is 0 to 0.6 m, not %.2f", name, opt.hands_down)
			down := make([]f32, clips[i].frame_count, context.temp_allocator)
			for &d in down do d = opt.hands_down
			clip_reach_down(&clips[i], down)
		}
		if opt.lean != 0 {
			if abs(opt.lean) > 60 do fail(&errors, "clips: %q: \"lean\" is -60 to 60 degrees, not %.0f", name, opt.lean)
			else do clip_lean(&clips[i], opt.lean)
		}
		if opt.turn != 0 do clip_turn_by(&clips[i], math.to_radians(opt.turn))
		if opt.legs != "" {
			j := clip_index(clips, opt.legs)
			switch {
			case j < 0:                    fail(&errors, "clips: %q: no clip named %q to take the legs from", name, opt.legs)
			case j == i:                   fail(&errors, "clips: %q: \"legs\" must be another clip", name)
			case file.clips[opt.legs].legs != "": fail(&errors, "clips: %q: %q has its legs from another clip itself", name, opt.legs)
			case:
				clips[i].legs = j + 1
				if clip_loops_on(clips[i], clips[j]) do clips[i].loop = .Loops
			}
		}
		if opt.vertical_root_motion do clip_extract_vertical(&clips[i])
		if opt.turn_root_motion && clips[i].root_yaw == nil do clip_extract_turn(&clips[i], clip_allocator)
	}

	// Chains, sorted by name so indices are stable.
	chain_names := make([dynamic]string, context.temp_allocator)
	for name in file.chains do append(&chain_names, name)
	slice.sort(chain_names[:])
	set.chains = make([]Chain, len(chain_names))
	flags := make([dynamic]string)

	flag_index :: proc(flags: ^[dynamic]string, name: string) -> int {
		for f, i in flags do if f == name do return i
		append(flags, strings.clone(name))
		return len(flags) - 1
	}

	// Pass 1: names, so transitions can point forward.
	state_names := make([][]string, len(chain_names), context.temp_allocator)
	for cname, ci in chain_names {
		jc := file.chains[cname]
		names := make([dynamic]string, context.temp_allocator)
		for sname in jc.states do append(&names, sname)
		slice.sort(names[:])
		state_names[ci] = names[:]
		c := &set.chains[ci]
		c.name = strings.clone(cname)
		c.states = make([]State, len(names))
		c.start = -1
		for sname, si in names {
			c.states[si].name = strings.clone(sname)
			if sname == jc.start do c.start = si
		}
		if len(names) > MAX_STATES do fail(&errors, "%s: %d states, more than %d", cname, len(names), MAX_STATES)
		if len(names) == 0 {
			fail(&errors, "%s: no states", cname)
		} else if c.start < 0 {
			fail(&errors, "%s: start state %q not found (states: %v)", cname, jc.start, names)
		}
	}

	compile :: proc(
		jt: Json_Transition, ci: int, where_: string,
		chain_names: []string, state_names: [][]string, flags: ^[dynamic]string, known: []string, errors: ^int,
	) -> (t: Transition) {
		t.to_chain = ci
		switch {
		case jt.to == "done":
			t.to_state = DONE
		case strings.has_prefix(jt.to, "@"):
			target, _, state := strings.partition(jt.to[1:], ".")
			t.to_chain = -1
			for n, i in chain_names do if n == target do t.to_chain = i
			if t.to_chain < 0 {
				fail(errors, "%s: no chain %q", where_, target)
				t.to_chain, t.to_state = ci, DONE
				break
			}
			t.to_state = -2 // resolved to the target's start below
			if state != "" {
				t.to_state = -3
				for n, i in state_names[t.to_chain] do if n == state do t.to_state = i
				if t.to_state == -3 {
					fail(errors, "%s: chain %q has no state %q", where_, target, state)
					t.to_state = DONE
				}
			}
		case:
			t.to_state = -3
			for n, i in state_names[ci] do if n == jt.to do t.to_state = i
			if t.to_state == -3 {
				fail(errors, "%s: no state %q (use \"done\" to end the chain or \"@chain\" to start another)", where_, jt.to)
				t.to_state = DONE
			}
		}

		switch jt.on {
		case "end":
			t.trigger = .Clip_End
		case "random":
			t.trigger = .Random
			t.weight = jt.weight.? or_else 1
			t.repeat = jt.repeat.? or_else false
			if t.weight <= 0 do fail(errors, "%s: weight must be above 0", where_)
			if jt.at == "now" do fail(errors, "%s: a random exit waits for the clip or cycle to end, it can't be \"at\": \"now\"", where_)
		case "":
			fail(errors, "%s: missing \"on\"", where_)
		case:
			t.trigger = .Flag
			if known != nil && !slice.contains(known, jt.on) {
				fail(errors, "%s: unknown flag %q (the game knows %v)", where_, jt.on, known)
			}
			t.flag = flag_index(flags, jt.on)
			if t.flag >= MAX_FLAGS {
				fail(errors, "%s: more than %d flags", where_, MAX_FLAGS)
				t.flag = 0
			}
		}

		if jt.weight != nil && t.trigger != .Random do fail(errors, "%s: \"weight\" is for \"on\": \"random\"", where_)
		if jt.repeat != nil && t.trigger != .Random do fail(errors, "%s: \"repeat\" is for \"on\": \"random\"", where_)

		switch jt.at {
		case "", "now":
			t.at = .Now
		case "cycle_end":
			t.at = .Cycle_End
		case:
			fail(errors, "%s: \"at\" must be \"now\" or \"cycle_end\", not %q", where_, jt.at)
		}

		switch jt.align {
		case "", "none":
			t.align = .None
		case "horizontal":
			t.align = .Horizontal
		case "vertical":
			t.align = .Vertical
		case "full":
			t.align = .Full
		case:
			fail(errors, "%s: \"align\" must be none, horizontal, vertical or full, not %q", where_, jt.align)
		}

		switch jt.heading {
		case "", "keep":
		case "body":
			t.to_body = true
		case:
			fail(errors, "%s: \"heading\" must be keep or body, not %q", where_, jt.heading)
		}

		switch jt.phase {
		case "", "start":
		case "keep":
			t.in_phase = true
		case:
			fail(errors, "%s: \"phase\" must be start or keep, not %q", where_, jt.phase)
		}

		if jt.blend < 0 do fail(errors, "%s: negative blend", where_)
		t.blend = max(jt.blend, 0)
		return
	}

	// Pass 2: states and transitions.
	for cname, ci in chain_names {
		jc := file.chains[cname]
		c := &set.chains[ci]
		for sname, si in state_names[ci] {
			js := jc.states[sname]
			s := &c.states[si]
			where_ := fmt.tprintf("%s.%s", cname, sname)
			// The pool: "name", or an array of "name" / { "name": ..., "weight": ... }.
			pool := make([dynamic]int)
			weights := make([dynamic]f32)
			add :: proc(pool: ^[dynamic]int, weights: ^[dynamic]f32, clips: []Clip, name: string, weight: f32, where_: string, errors: ^int) {
				i := clip_index(clips, name)
				if i < 0 {
					fail(errors, "%s: no clip named %q", where_, name)
					return
				}
				if weight <= 0 {
					fail(errors, "%s: clip %q: weight must be above 0", where_, name)
					return
				}
				for k in pool do if k == i {
					fail(errors, "%s: clip %q is in the pool twice (use \"weight\")", where_, name)
					return
				}
				append(pool, i)
				append(weights, weight)
			}
			if js.ways != "" {
				s.ways = true
				if js.clip != nil do fail(&errors, "%s: \"ways\" or \"clip\", not both", where_)
				if strings.count(js.ways, "*") != 1 do fail(&errors, "%s: \"ways\" needs one * for the direction", where_)
				for way in WAY_NAMES {
					name, _ := strings.replace(js.ways, "*", way, 1, context.temp_allocator)
					add(&pool, &weights, clips, name, 1, where_, &errors)
				}
				if len(pool) == WAYS do for i in pool {
					a, b := clips[pool[0]], clips[i]
					if abs(clip_duration(a) - clip_duration(b)) > 0.01 do fail(&errors, "%s: %s and %s are not equally long, %.2f and %.2f s", where_, a.name, b.name, clip_duration(a), clip_duration(b))
					if b.root_yaw != nil do fail(&errors, "%s: %s turns the heading (turn_root_motion); ways can't", where_, b.name)
				}
				for len(pool) < WAYS { // placeholders, so the rest of the file is checked too
					append(&pool, 0)
					append(&weights, 1)
				}
				if js.reroll do fail(&errors, "%s: ways are no pool to \"reroll\"", where_)
			} else do #partial switch v in js.clip {
			case json.String:
				add(&pool, &weights, clips, string(v), 1, where_, &errors)
			case json.Array:
				for e, k in v {
					#partial switch ev in e {
					case json.String:
						add(&pool, &weights, clips, string(ev), 1, where_, &errors)
					case json.Object:
						name, _ := ev["name"].(json.String)
						weight: f32 = 1
						#partial switch w in ev["weight"] {
						case json.Float:   weight = f32(w)
						case json.Integer: weight = f32(w)
						case nil:
						case: fail(&errors, "%s: clip[%d]: \"weight\" must be a number", where_, k)
						}
						if name == "" {
							fail(&errors, "%s: clip[%d]: missing \"name\"", where_, k)
						} else {
							add(&pool, &weights, clips, string(name), weight, where_, &errors)
						}
					case:
						fail(&errors, "%s: clip[%d] must be a name or { \"name\", \"weight\" }", where_, k)
					}
				}
				if len(v) == 0 do fail(&errors, "%s: empty clip pool", where_)
			case nil:
				fail(&errors, "%s: missing \"clip\"", where_)
			case:
				fail(&errors, "%s: \"clip\" must be a name or a list of them", where_)
			}
			placeholder := len(pool) == 0
			if placeholder {
				// Keep going with a placeholder so the rest of the file is checked too.
				append(&pool, 0)
				append(&weights, 1)
			}
			s.clips, s.weights = pool[:], weights[:]

			// Loop: as written, else as the converter measured the pool's clips.
			if l, set_ok := js.loop.?; set_ok {
				s.loop = l
			} else {
				loops, once := 0, 0
				if !placeholder do for i in s.clips {
					switch clips[i].loop {
					case .Loops:   loops += 1
					case .Once:    once += 1
					case .Unknown:
					}
				}
				if loops > 0 && once > 0 {
					fail(&errors, "%s: the pool mixes loops and one-shots; split it or set \"loop\"", where_)
				}
				s.loop = loops > 0 && once == 0
			}

			s.rerolls = js.reroll
			if js.reroll {
				if !s.loop do fail(&errors, "%s: \"reroll\" needs a looping state", where_)
				if len(s.clips) < 2 do fail(&errors, "%s: \"reroll\" needs a pool of two or more clips", where_)
				blend: f32 = js.reroll_blend.? or_else 0.2
				if blend < 0 do fail(&errors, "%s: negative reroll_blend", where_)
				s.reroll = compile(
					{to = sname, on = "end", align = js.reroll_align if js.reroll_align != "" else "horizontal", blend = max(blend, 0)},
					ci, fmt.tprintf("%s reroll", where_), chain_names[:], state_names, &flags, known_flags, &errors,
				)
			}
			if s.ways && !s.loop do fail(&errors, "%s: \"ways\" must loop", where_)
			s.interruptible = js.interruptible
			s.speed = js.speed if js.speed > 0 else 1
			s.next = make([]Transition, len(js.next))
			for jt, k in js.next {
				s.next[k] = compile(jt, ci, fmt.tprintf("%s next[%d]", where_, k), chain_names[:], state_names, &flags, known_flags, &errors)
			}
			if len(js.next) == 0 {
				fail(&errors, "%s: no \"next\"; end with { \"to\": \"done\", \"on\": \"end\" }", where_)
			}
			has: bit_set[Trigger]
			for t in s.next do has += {t.trigger}
			if .Random in has {
				if .Clip_End in has do fail(&errors, "%s: \"random\" and \"end\" exits together: make the \"end\" one random too, with a weight", where_)
				s.chance = 1
				if chance, given := js.chance.?; given {
					if !s.loop do fail(&errors, "%s: \"chance\" is for looping states; a clip that plays once always takes a random exit", where_)
					if !(chance > 0 && chance <= 1) do fail(&errors, "%s: \"chance\" must be above 0 and at most 1", where_)
					s.chance = chance
				} else if s.loop {
					fail(&errors, "%s: a loop with random exits needs a \"chance\" per cycle", where_)
				}
			} else if js.chance != nil {
				fail(&errors, "%s: \"chance\" without a random exit", where_)
			}
			if s.loop && has & {.Flag, .Random} == {} && len(jc.interrupts) == 0 {
				fail(&errors, "%s: loops forever (no flag or random transition)", where_)
			}
		}
		c.ladder.state = -1
		if jc.ladder.state != "" {
			for n, i in state_names[ci] do if n == jc.ladder.state do c.ladder.state = i
			if c.ladder.state < 0 {
				fail(&errors, "%s ladder: no state %q", cname, jc.ladder.state)
			} else if !c.states[c.ladder.state].loop {
				fail(&errors, "%s ladder: state %q must loop", cname, jc.ladder.state)
			}
			c.ladder.rungs_per_cycle = jc.ladder.rungs_per_cycle if jc.ladder.rungs_per_cycle > 0 else 1
		}
		c.interrupts = make([]Transition, len(jc.interrupts))
		for jt, k in jc.interrupts {
			c.interrupts[k] = compile(jt, ci, fmt.tprintf("%s interrupts[%d]", cname, k), chain_names[:], state_names, &flags, known_flags, &errors)
			if c.interrupts[k].trigger == .Random do fail(&errors, "%s interrupts[%d]: an interrupt can't be random", cname, k)
		}
	}

	// "@chain" targets start at that chain's start state.
	for &c in set.chains {
		for &s in c.states do for &t in s.next do if t.to_state == -2 do t.to_state = set.chains[t.to_chain].start
		for &t in c.interrupts do if t.to_state == -2 do t.to_state = set.chains[t.to_chain].start
	}

	// Ways to move a body.
	haul_names := make([dynamic]string, context.temp_allocator)
	for name in file.hauls do append(&haul_names, name)
	slice.sort(haul_names[:])
	set.hauls = make([]Haul_Way, len(haul_names))
	for name, n in haul_names {
		jh := file.hauls[name]
		w := &set.hauls[n]
		w^ = {name = strings.clone(name), chain = -1, touch = jh.touch, let_go = jh.let_go, heave = -1, leave = -1, before = -1}
		found := false
		for by_name, by in HAUL_BY_NAMES do if by_name == jh.by do w.by, found = by, true
		if !found do fail(&errors, "hauls: %s: \"by\" must be wrists or shoulder, not %q", name, jh.by)
		for c, i in chain_names do if c == jh.chain do w.chain = i
		if w.chain < 0 {
			fail(&errors, "hauls: %s: no chain %q", name, jh.chain)
			continue
		}
		for st, i in set.chains[w.chain].states {
			if st.name == "let_go" do w.leave = i
			if st.name == "heave" do w.heave = i
		}
		if w.leave < 0 do fail(&errors, "hauls: %s: the chain %s has no state \"let_go\"", name, jh.chain)
		if w.by == .Shoulder && w.heave < 0 do fail(&errors, "hauls: %s: the chain %s has no state \"heave\"", name, jh.chain)
		target, _, state := strings.partition(strings.trim_prefix(jh.from, "@"), ".")
		for c, i in chain_names do if c == target {
			w.before = {i, set.chains[i].start}
			for st, k in set.chains[i].states do if st.name == state do w.before[1] = k
		}
		if w.before[0] < 0 do fail(&errors, "hauls: %s: \"from\" must be a chain he comes from, not %q", name, jh.from)
	}

	// The scenes' chains and what comes before them, now that everything has an index.
	for &scene in set.scenes {
		scene.chain = -1
		for name, i in chain_names do if name == scene.name do scene.chain = i
		if scene.chain < 0 do continue
		js := file.scenes[scene.name]
		for jr, role in ([Role]Json_Role{.Attacker = js.attacker, .Victim = js.victim}) {
			r := &scene.roles[role]
			for st, si in set.chains[scene.chain].states do if st.name == ROLE_NAMES[role] do r.state = si
			// Into the next chain without twisting the body to its stance.
			if next := set.chains[scene.chain].states[r.state].next; len(next) == 1 && next[0].to_chain >= 0 && next[0].to_state >= 0 {
				if into := set.chains[next[0].to_chain].states[next[0].to_state].clips; len(into) > 0 {
					clip_lead_into(&clips[r.clip], clips[into[0]], clip_allocator)
				}
			}
			r.before = {-1, -1}
			if jr.from == "" do continue
			target, _, state := strings.partition(strings.trim_prefix(jr.from, "@"), ".")
			for name, i in chain_names do if name == target {
				r.before = {i, set.chains[i].start}
				for st, si in set.chains[i].states do if st.name == state do r.before[1] = si
				if state != "" && set.chains[i].states[r.before[1]].name != state do r.before[0] = -1
			}
			if r.before[0] < 0 do fail(&errors, "scenes: %s: %s: \"from\": no %q", scene.name, ROLE_NAMES[role], jr.from)
		}
	}

	set.flags = flags[:]
	if errors > 0 {
		fmt.eprintfln("chains: %s: %d error(s), file not loaded", path, errors)
		return reject(set, allocator)
	}
	return set, true
}

chain_set_destroy :: proc(set: ^Chain_Set, allocator := context.allocator) {
	if set == nil do return
	virtual.arena_destroy(&set.arena)
	free(set, allocator)
}

chain_find :: proc(set: ^Chain_Set, name: string) -> int {
	for c, i in set.chains do if c.name == name do return i
	return -1
}

// ---------------------------------------------------------------------------------
// Player: one per character.

Chain_Player :: struct {
	set:      ^Chain_Set,
	chain:    int,
	state:    int,
	clip:     int,   // the current state's pick from its pool (index into the clips); with ways, the nearest
	way:      f32,   // which way he goes in a state with ways, radians from the heading (ways.odin),
	way_want: f32,   // and which way he is to: set it with chain_go
	rng:      u64,   // picks; seeded by chain_start, so a run with the same seed replays exactly
	time:     f32,   // seconds into the current state's clip (playback speed applied)
	cycles:   int,   // loop cycles finished in this state before the current pick (rerolls)
	flags:    Flags, // conditions the game keeps current (chain_set_flag); chain_start clears them
	once:     Flags, // flags raised by chain_fire: dropped when a transition on them is taken, or on going to another chain
	latched:  int,   // index into state.next waiting for cycle end, -1 if none
	waiting:  int,   // a switch waiting for the running crossfade: next[waiting - 1], or interrupts[-waiting - 1]; 0 for none
	rolled:   int,   // the last cycle of the current pick whose end rolled for a random exit
	done:     bool,  // reached "done"; the last clip holds its final frame
	// Per state of the current chain, plus one (0: nothing yet): the random exit it took
	// last and the clip it played last, so neither comes up twice in a row (NO_REPEAT_MIN).
	exit_memory: [MAX_STATES]i16,
	clip_memory: [MAX_STATES]i32,

	// Crossfade from the previous state, which keeps playing until the blend ends.
	from_clip:   int,    // -1: no crossfade
	from_part:   Part,   // what it played
	from_time:   f32,
	from_loop:   bool,
	from_speed:  f32,
	from_yaw:    f32,    // its pose is turned by this about the root: back by what the heading jumped (Transition.to_body)
	blend_time:  f32,
	blend_len:   f32,
	align_total: [3]f32, // alignment fed into the root over the blend
	align_done:  [3]f32, // part of align_total already fed

	// The last switch, for tools: how far apart the two clips put the hips (model
	// space) and how much of that the transition's "align" moved the root.
	last_jump:   [3]f32,
	last_align:  [3]f32,
	last_start:  f32,    // where in the new clip it began, seconds ("phase": "keep")
	last_turn:   f32,    // how far the heading jumped to face the body's way
	// and which clip it left, where (time) and whether that one looped, to measure the
	// facing jump at the seam (inspect.odin).
	last_from:      int,
	last_from_time: f32,
	last_from_loop: bool,
	// and which of the state's "next" it took, -1 for a reroll or an interrupt, and which
	// of the chain's interrupts, -1 for the others. Set when the chain finishes ("done")
	// too.
	last_exit:      int,
	last_interrupt: int,
}

// Start a chain. `seed` decides every pick from a pool in this run: the same seed
// and the same flags give the same clips.
chain_start :: proc(p: ^Chain_Player, set: ^Chain_Set, chain: int, seed: u64 = 1) {
	p^ = Chain_Player{set = set, chain = chain, state = set.chains[chain].start, latched = -1, from_clip = -1, last_from = -1, last_exit = -1, last_interrupt = -1}
	p.rng = seed
	p.clip = chain_pick(p, chain_current(p), -1)
	p.clip_memory[p.state] = i32(p.clip + 1)
}

// splitmix64: small, fast, and good enough to pick clips.
@(private)
chain_rand :: proc(p: ^Chain_Player) -> f32 {
	p.rng += 0x9E3779B97F4A7C15
	z := p.rng
	z = (z ~ (z >> 30)) * 0xBF58476D1CE4E5B9
	z = (z ~ (z >> 27)) * 0x94D049BB133111EB
	z ~= z >> 31
	return f32(z >> 40) / f32(1 << 24)
}

// A clip from the state's pool by weight, other than `avoid` when there is a choice.
@(private)
chain_pick :: proc(p: ^Chain_Player, st: ^State, avoid: int) -> int {
	if st.ways do return part_main(way_part(st, p.way))
	if len(st.clips) == 1 do return st.clips[0]
	total: f32 = 0
	for c, k in st.clips do if c != avoid do total += st.weights[k]
	x := chain_rand(p) * total
	last := -1
	for c, k in st.clips {
		if c == avoid do continue
		last = c
		x -= st.weights[k]
		if x < 0 do return c
	}
	return last
}

// Roll for a random exit at the end of a clip or cycle: with the state's chance, one of
// its random exits by weight, as an index into st.next; -1 to stay. Not the one the
// state took last, unless it may repeat or there are fewer than NO_REPEAT_MIN.
@(private)
chain_roll :: proc(p: ^Chain_Player, st: ^State) -> int {
	if st.chance <= 0 do return -1 // no random exits: leave the seed's sequence alone
	if st.chance < 1 && chain_rand(p) >= st.chance do return -1
	n := 0
	for t in st.next do if t.trigger == .Random do n += 1
	avoid := int(p.exit_memory[p.state]) - 1
	if avoid >= 0 && (n < NO_REPEAT_MIN || st.next[avoid].repeat) do avoid = -1
	total: f32 = 0
	last := -1
	for t, k in st.next do if t.trigger == .Random && k != avoid {
		total += t.weight
		last = k
	}
	if n < 2 do return last
	x := chain_rand(p) * total
	for t, k in st.next {
		if t.trigger != .Random || k == avoid do continue
		x -= t.weight
		if x < 0 do return k
	}
	return last
}

// A flag's id, to set it every frame without looking up its name: -1 if no chain
// in the set uses it (setting it then does nothing).
chain_flag_id :: proc(set: ^Chain_Set, name: string) -> int {
	for f, i in set.flags do if f == name do return i
	return -1
}

chain_set_flag_id :: proc(p: ^Chain_Player, id: int, on := true) {
	if id < 0 || id >= MAX_FLAGS do return
	if on do p.flags += {id}
	else do p.flags -= {id}
	p.once -= {id}
}

chain_set_flag :: proc(p: ^Chain_Player, name: string, on := true) {
	chain_set_flag_id(p, chain_flag_id(p.set, name), on)
}

// Tell the chain that something happened: like chain_set_flag, but the flag drops by
// itself once a transition on it is taken. For events (a noise heard, a hit, a corner
// reached) rather than conditions the game keeps current. It waits if the state can't
// react yet, until the player goes to another chain: a noise heard during a search is old
// news once the guard is back on patrol. Take it back with chain_set_flag(p, name, false).
chain_fire :: proc(p: ^Chain_Player, name: string) {
	chain_fire_id(p, chain_flag_id(p.set, name))
}

chain_fire_id :: proc(p: ^Chain_Player, id: int) {
	if id < 0 || id >= MAX_FLAGS do return
	p.flags += {id}
	p.once += {id}
}

chain_current :: proc(p: ^Chain_Player) -> ^State {
	return &p.set.chains[p.chain].states[p.state]
}

// Advance by dt seconds. Returns the root's movement this step in model space (rotate
// by 1/rt.correction for world space, like root_motion_at), including root motion and
// seam alignment, and how far the heading turned (radians about the character's up,
// from clips with a yaw track: clip_extract_turn). The movement is in the heading the
// step started with (each part of it walked under the heading halfway through that
// part); add `turn` to the heading after moving. Several switches in one
// step are handled (up to 8).
//
// During a crossfade the outgoing clip keeps playing and the root motion and turn of
// both clips are blended by the same weight as the pose, so speed eases from one clip
// to the next.
chain_step :: proc(p: ^Chain_Player, rts: []Retarget, dt: f32) -> (delta: [3]f32, turn: f32) {
	w: f32 = 1 // weight of the current state's root motion this step
	from: [3]f32
	from_turn: f32
	if p.from_clip >= 0 {
		if p.waiting != 0 do p.blend_time = min(p.blend_time + dt * (HURRY - 1), p.blend_len)
		rt_a := rts[p.from_clip]
		t1 := p.from_time + dt * p.from_speed
		from, from_turn = part_move(p.from_part, rts, p.from_time, t1, p.from_loop)
		from = turn_model(rt_a, p.from_yaw + from_turn * 0.5, from)
		p.from_time = t1

		w = blend_weight(p.blend_time + dt * 0.5, p.blend_len)
		p.blend_time += dt
		fed := p.align_total * blend_weight(p.blend_time, p.blend_len)
		delta += fed - p.align_done
		p.align_done = fed
		if p.blend_time >= p.blend_len {
			p.align_total, p.align_done = {}, {}
			p.from_clip = -1
		}
	}
	way_ease(p, dt)
	own, own_turn, jumped := chain_advance(p, rts, dt)
	return delta + from * (1 - w) + own * w, from_turn * (1 - w) + own_turn * w + jumped
}

// chain_step without the turn: the root's movement only. For clips that don't turn
// (no turn_root_motion) the two are the same.
chain_update :: proc(p: ^Chain_Player, rts: []Retarget, dt: f32) -> (delta: [3]f32) {
	delta, _ = chain_step(p, rts, dt)
	return
}

// `jumped`: the part of the turn that no clip made (Transition.to_body); not in `turn`.
@(private)
chain_advance :: proc(p: ^Chain_Player, rts: []Retarget, dt: f32) -> (delta: [3]f32, turn, jumped: f32) {
	if p.done do return

	remaining := dt
	for _ in 0 ..< 8 {
		st := chain_current(p)
		if st.ways do p.clip = part_main(way_part(st, p.way))
		rt := rts[p.clip]
		chain := &p.set.chains[p.chain]
		dur := max(rt.duration, 1e-4)
		t0 := p.time
		t1 := t0 + remaining * st.speed

		// Where this step would cross a cycle end (loop) or the clip end (once).
		boundary: f32 = -1
		if st.loop {
			if b := (math.floor(t0 / dur) + 1) * dur; t1 >= b do boundary = b
		} else if t1 >= dur {
			boundary = dur
		}

		// Which transition fires, and when.
		pick: ^Transition
		exit, interrupt := -1, -1 // pick's index in st.next or the chain's interrupts
		at := t1
		busy := p.from_clip >= 0 // still fading in: flags wait
		if !busy && p.waiting > 0 {
			exit = p.waiting - 1
			pick, at = &st.next[exit], t0
		}
		if !busy && p.waiting < 0 {
			interrupt = -p.waiting - 1
			pick, at = &chain.interrupts[interrupt], t0
		}
		if st.interruptible && interrupt < 0 {
			for &t, k in chain.interrupts {
				if t.trigger == .Flag && t.flag in p.flags {
					if busy do p.waiting = -(k + 1)
					else do pick, at, exit, interrupt = &t, t0, -1, k
					break
				}
			}
		}
		if pick == nil {
			for &t, k in st.next {
				fires_now := t.trigger == .Flag && t.flag in p.flags
				if fires_now && t.at == .Now {
					if !busy {
						pick, at, exit = &t, t0, k
						break
					}
					if p.waiting == 0 do p.waiting = k + 1
				}
				if fires_now && t.at == .Cycle_End && p.latched < 0 do p.latched = k
				if boundary >= 0 && (t.trigger == .Clip_End || p.latched == k) {
					pick, at, exit = &t, boundary, k
					break
				}
			}
		}
		if pick == nil && boundary >= 0 {
			// Once per cycle: a step that ends right on the boundary can see it twice.
			if cycle := int(math.round(boundary / dur)); cycle > p.rolled {
				p.rolled = cycle
				if k := chain_roll(p, st); k >= 0 {
					pick, at, exit = &st.next[k], boundary, k
					p.exit_memory[p.state] = i16(k + 1)
				}
			}
		}
		reroll := false
		if pick == nil && boundary >= 0 && st.loop && st.rerolls {
			// No exit this cycle: carry on with a fresh pick from the pool.
			pick, at, reroll = &st.reroll, boundary, true
		}
		if pick == nil && boundary >= 0 && !st.loop {
			// Clip finished with nothing to go to: hold the last frame.
			at = dur
		}

		// Movement goes the way the heading faces by then (halfway through its own turn).
		move, piece := part_move(part_now(p), rts, t0, at, st.loop)
		delta += turn_model(rt, jumped + turn + piece * 0.5, move)
		turn += piece
		p.time = at
		if pick == nil {
			return
		}
		remaining = max(t1 - at, 0) / st.speed
		cycles := p.cycles + int(math.floor(at / dur + 1e-4))
		aligned, jump := chain_take(p, rts, pick^)
		jumped += jump
		delta += turn_model(rt, jumped + turn, aligned)
		p.last_exit, p.last_interrupt = exit, interrupt
		if pick.trigger == .Flag && pick.flag in p.once {
			p.flags -= {pick.flag}
			p.once -= {pick.flag}
		}
		if reroll do p.cycles = cycles
		if p.done || remaining <= 0 do return
		if p.from_clip >= 0 && p.blend_time == 0 {
			// A crossfade starts inside this step. Its weight is still 0, so the rest of
			// the step moves like the outgoing clip; the new clip's time runs on silently.
			rt_a := rts[p.from_clip]
			ta := p.from_time + remaining * p.from_speed
			gone, rest := part_move(p.from_part, rts, p.from_time, ta, p.from_loop)
			delta += turn_model(rt_a, jumped + p.from_yaw + turn + rest * 0.5, gone)
			turn += rest
			p.from_time = ta
			p.time += remaining * chain_current(p).speed
			return
		}
	}
	return
}

// Switch. Returns how far the heading jumps (Transition.to_body) and how far the root moves
// at once, in that new heading.
@(private)
chain_take :: proc(p: ^Chain_Player, rts: []Retarget, t: Transition) -> (delta: [3]f32, turn: f32) {
	from := chain_current(p)
	from_part := part_now(p)
	rt_a := rts[p.clip]
	if t.to_state == DONE {
		p.done = true
		p.latched = -1
		return
	}
	to := &p.set.chains[t.to_chain].states[t.to_state]
	if t.to_chain != p.chain {
		p.exit_memory, p.clip_memory = {}, {}
		p.flags -= p.once
		p.once = {}
	}
	same := t.to_chain == p.chain && t.to_state == p.state
	avoid := p.clip if same else int(p.clip_memory[t.to_state]) - 1 if len(to.clips) >= NO_REPEAT_MIN else -1
	if to.ways && !from.ways do p.way = p.way_want // off in the right direction from the first step
	pick := chain_pick(p, to, avoid)
	p.clip_memory[t.to_state] = i32(pick + 1)
	rt_b := rts[pick]
	to_part := way_part(to, p.way) if to.ways else Part{pick, pick, 0}
	start: f32 = 0 // where in B
	if t.in_phase && from.loop && to.loop do start = math.mod(p.time / max(rt_a.duration, 1e-4), 1) * rt_b.duration

	// Alignment: the jump between where A leaves the hips and where B starts them.
	if t.to_body do turn = wrap_angle(part_facing(from_part, rts, p.time, from.loop) - part_facing(to_part, rts, start, to.loop))
	jump := turn_model(rt_a, -turn, part_hips(from_part, rts, p.time, from.loop)) - part_hips(to_part, rts, start, to.loop)
	up := rotate(rt_a.correction, {0, 1, 0})
	vertical := up * (jump[0] * up[0] + jump[1] * up[1] + jump[2] * up[2])
	align: [3]f32
	switch t.align {
	case .None:
	case .Horizontal: align = jump - vertical
	case .Vertical:   align = vertical
	case .Full:       align = jump
	}
	p.last_jump, p.last_align, p.last_turn, p.last_start = jump, align, turn, start
	p.from_yaw = -turn
	p.last_from, p.last_from_time, p.last_from_loop = p.clip, p.time, from.loop

	if t.blend > 0 {
		p.from_clip, p.from_time, p.from_loop, p.from_speed = p.clip, p.time, from.loop, from.speed
		p.from_part = from_part
		p.blend_time, p.blend_len = 0, t.blend
		// Alignment still owed by a blend this one cuts short carries over.
		p.align_total = turn_model(rt_a, -turn, p.align_total - p.align_done) + align
		p.align_done = {}
	} else {
		delta = align + turn_model(rt_a, -turn, p.align_total - p.align_done)
		p.align_total, p.align_done = {}, {}
		p.from_clip = -1
	}

	p.chain, p.state, p.clip, p.time, p.latched, p.waiting, p.rolled, p.cycles = t.to_chain, t.to_state, pick, start, -1, 0, 0, 0
	return
}

// Loop cycles finished in the current state, across rerolls.
chain_cycles :: proc(p: ^Chain_Player, rts: []Retarget) -> int {
	return p.cycles + int(p.time / max(rts[p.clip].duration, 1e-4))
}

// The weight of the current state's pose; what is left is the outgoing one's.
chain_weight :: proc(p: ^Chain_Player) -> f32 {
	return blend_weight(p.blend_time, p.blend_len) if p.from_clip >= 0 && p.blend_len > 0 else 1
}

// Crossfade weight: smoothstep, so the weight starts and stops changing gently and the
// hips' speed has no kink at either end of the blend.
blend_weight :: proc(time, length: f32) -> f32 {
	if length <= 0 do return 1
	x := clamp(time / length, 0, 1)
	return x * x * (3 - 2 * x)
}
