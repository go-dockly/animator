package main

// Tuning the selected clip or file in the sandbox (anim.Tune: overdrive, arm space,
// trim, mirror) and saving the result as an .anim in assets/anims/.
//
// The tuning applies to whatever is selected in Clip or File mode: each change
// retargets the tuned clip in place of the original. Selecting something else puts
// the original back, so a tuning is only kept by saving it.

import "core:fmt"
import "core:math/linalg"
import "core:os"
import "core:strings"
import rl "vendor:raylib"

import "anim"

// The original clip of the selection and where its retarget lives, nil in Chain mode
// or when the selected file didn't load.
@(private = "file")
tune_target :: proc(s: ^Sandbox) -> (base: ^anim.Clip, rt: ^anim.Retarget) {
	switch s.mode {
	case .Clip:
		if len(s.rig.rts) == 0 do return nil, nil
		return &s.clips[s.clip], &s.rig.rts[s.clip]
	case .File:
		if !s.src.ok do return nil, nil
		return &s.src.clip, &s.src.rt
	case .Chain, .Scene:
	}
	return nil, nil
}

// Retarget the selection with the current tuning (or none).
tune_apply :: proc(s: ^Sandbox) {
	base, rtp := tune_target(s)
	if base == nil do return
	clip := base^
	tuned := !anim.tune_is_default(s.tune) || len(s.pins) > 0
	if tuned do clip = anim.clip_tuned(base^, s.tune, s.pins[:])
	defer if tuned do anim.clip_destroy(&clip)
	rt, ok := anim.retarget(s.model, clip)
	if !ok do return
	anim.retarget_destroy(rtp)
	rtp^ = rt
	s.tuned = tuned
	s.t = min(s.t, rt.duration)
}

// Back to no tuning, restoring the selection's original retarget. Call before the
// selection changes.
tune_reset :: proc(s: ^Sandbox) {
	clear(&s.pins)
	s.drag = {}
	if s.tuned {
		s.tune = anim.TUNE_DEFAULT
		tune_apply(s)
	}
	s.tune = anim.TUNE_DEFAULT
	s.tuned = false
	s.save_row = -1
	s.save_confirm = false
}

// Save the selection, tuned, as assets/anims/<name>.anim. An existing file is only
// replaced on a second call with the same name (confirm).
tune_save :: proc(s: ^Sandbox, typed: string) {
	base, _ := tune_target(s)
	if base == nil do return
	name := strings.trim_space(typed)
	if msg := check_file_name(name); msg != "" || strings.contains(name, "/") {
		tune_message(s, false, msg if msg != "" else "a name, not a path: it goes in " + ANIM_DIR)
		return
	}
	path := fmt.tprintf("%s/%s.anim", ANIM_DIR, name)
	if os.exists(path) && !s.save_confirm {
		s.save_confirm = true
		tune_message(s, false, fmt.tprintf("%s exists: save again to replace it", path))
		return
	}
	s.save_confirm = false
	clip := anim.clip_tuned(base^, s.tune, s.pins[:])
	defer anim.clip_destroy(&clip)
	delete(clip.name)
	clip.name = strings.clone(name)
	if !os.exists(ANIM_DIR) do os.make_directory_all(ANIM_DIR)
	if !anim.clip_save(clip, path) {
		tune_message(s, false, fmt.tprintf("cannot write %s", path))
		return
	}
	known := false
	for c in s.clips do if c.name == name do known = true
	tune_message(s, true, fmt.tprintf("saved %s%s", path, "" if known else " (in Clips after a restart)"))
}

@(private = "file")
tune_message :: proc(s: ^Sandbox, ok: bool, msg: string) {
	delete(s.tune_msg)
	s.tune_msg = strings.clone(msg)
	s.tune_ok = ok
}

// ---- Pins: dragging a hand or foot in the viewport ----
//
// In Clip and File mode every hand and foot has a handle. Dragging one pauses
// playback and moves the limb at the current frame: a new pin there (or the one
// already set at this frame) takes the drag as its offset, and the clip is tuned
// again as the mouse moves. The Tune section lists the pins: their frame range, fixed
// or moving with the motion, delete.

Drag :: struct {
	active:       bool,
	pin:          int,
	plane_point:  [3]f32, // world: the handle where the drag began
	plane_normal: [3]f32, // towards the camera
	start_offset: [3]f32, // the pin's offset when the drag began (clip metres)
}

PIN_HANDLE_PIXELS :: 14

// The handles' world positions, from the model as posed this frame.
pin_handles :: proc(s: ^Sandbox, position: [3]f32) -> (at: [anim.Limb][3]f32, ok: bool) {
	rt := current_rt(s)
	if rt == nil || plays_run(s) do return
	frame := int(anim.frame_at(rt^, s.t, s.loop) + 0.5)
	frame = clamp(frame, 0, int(rt.animation.keyframeCount) - 1)
	poses := rt.animation.keyframePoses[frame]
	if s.posed_by_ik do poses = raw_data(s.rig.ik.pose) // as drawn: on the ground
	for names, limb in anim.LIMB_CHAINS {
		b := anim.model_bone(s.model, names[2])
		if b < 0 do return
		at[limb] = position + linalg.mul(s.heading, anim.rig_to_world(&s.rig, poses[b].translation))
	}
	return at, true
}

// The current frame of the tuned clip (what pins count in).
@(private = "file")
pin_frame :: proc(s: ^Sandbox) -> int {
	rt := current_rt(s)
	if rt == nil do return 0
	return clamp(int(anim.frame_at(rt^, s.t, s.loop) + 0.5), 0, int(rt.animation.keyframeCount) - 1)
}

// A world-space move -> clip metres, for the selection's clip.
@(private = "file")
world_to_clip :: proc(s: ^Sandbox, v: [3]f32) -> [3]f32 {
	rt := current_rt(s)
	if rt == nil do return {}
	model := anim.rig_from_world(&s.rig, linalg.mul(1 / s.heading, v))
	return linalg.mul(1 / rt.correction, model) / rt.scale
}

// Mouse handling for pins; returns true while it has the mouse (no camera orbit).
pin_mouse :: proc(s: ^Sandbox, camera: rl.Camera3D, handles: [anim.Limb][3]f32, have: bool) -> bool {
	mouse := rl.GetMousePosition()
	if s.drag.active {
		if !rl.IsMouseButtonDown(.LEFT) {
			s.drag.active = false
			return true
		}
		ray := rl.GetScreenToWorldRay(mouse, camera)
		denom := linalg.dot(ray.direction, s.drag.plane_normal)
		if abs(denom) < 1e-6 do return true
		d := linalg.dot(s.drag.plane_point - ray.position, s.drag.plane_normal) / denom
		hit := ray.position + ray.direction * d
		p := &s.pins[s.drag.pin]
		p.offset = s.drag.start_offset + world_to_clip(s, hit - s.drag.plane_point)
		tune_apply(s)
		return true
	}
	if !have || !rl.IsMouseButtonPressed(.LEFT) do return false
	best, best_d := anim.Limb(0), f32(PIN_HANDLE_PIXELS)
	found := false
	for w, limb in handles {
		sp := rl.GetWorldToScreen(w, camera)
		if d := linalg.length(sp - mouse); d < best_d {
			best, best_d, found = limb, d, true
		}
	}
	if !found do return false

	s.playing = false
	frame := pin_frame(s)
	idx := -1
	for p, i in s.pins do if p.limb == best && p.key == frame do idx = i
	if idx < 0 {
		append(&s.pins, anim.Pin{limb = best, first = frame, last = frame, key = frame})
		idx = len(s.pins) - 1
	}
	s.drag = Drag{
		active       = true,
		pin          = idx,
		plane_point  = handles[best],
		plane_normal = linalg.normalize(camera.position - camera.target),
		start_offset = s.pins[idx].offset,
	}
	return true
}

pin_delete :: proc(s: ^Sandbox, i: int) {
	ordered_remove(&s.pins, i)
	s.drag = {}
	tune_apply(s)
}
