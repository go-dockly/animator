package main

// Tuning the selected clip or file in the sandbox (anim.Tune: overdrive, arm space,
// trim, mirror) and saving the result as an .anim in assets/anims/.
//
// The tuning applies to whatever is selected in Clip or File mode: each change
// retargets the tuned clip in place of the original. Selecting something else puts
// the original back, so a tuning is only kept by saving it.

import "core:fmt"
import "core:os"
import "core:strings"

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
	case .Chain:
	}
	return nil, nil
}

// Retarget the selection with the current tuning (or none).
tune_apply :: proc(s: ^Sandbox) {
	base, rtp := tune_target(s)
	if base == nil do return
	clip := base^
	tuned := !anim.tune_is_default(s.tune)
	if tuned do clip = anim.clip_tuned(base^, s.tune)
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
	clip := anim.clip_tuned(base^, s.tune)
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
