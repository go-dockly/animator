package main

// The sandbox's panels.
//
//   Library (left)     chains, every clip grouped by name prefix, then every FBX file
//                      in the source folder by subfolder, with a filter
//   Inspector (right)  the selection: clip or file facts or the chain's states, how the run
//                      fires its flags, its seams (pop, gap, alignment) and, for
//                      ladder chains, every hand and foot hold measured against the
//                      fitted ladder; then playback and view settings
//   Timeline (bottom)  play / pause, step, previous / next seam, and a bar to scrub:
//                      a chain's states as segments, crossfades shaded, seams ticked
//                      green / orange / red by how much the hips pop

import "core:fmt"
import "core:math"
import "core:slice"
import "core:strings"
import "core:time"

import mu "vendor:microui"

import "../owgpu/window"
import "anim"
import "gui"

UI_LEFT_W     :: 300
UI_RIGHT_W    :: 400
UI_TIMELINE_H :: 112
UI_MARGIN     :: 10
UI_KEY_W      :: 120

COL_OK    :: mu.Color{150, 205, 150, 255}
COL_WARN  :: mu.Color{235, 175, 95, 255}
COL_BAD   :: mu.Color{235, 110, 95, 255}
COL_DIM   :: mu.Color{150, 154, 165, 255}
COL_VALUE :: mu.Color{230, 214, 160, 255}
COL_SEL   :: mu.Color{70, 92, 140, 255}

STATE_COLORS := [?]mu.Color {
	{70, 104, 150, 255},
	{86, 128, 96, 255},
	{140, 104, 70, 255},
	{116, 86, 140, 255},
	{136, 76, 88, 255},
	{70, 128, 132, 255},
}

Clip_Group :: struct {
	name:    string,
	members: []int,
}

// Clips grouped by stance and weapon, the first two words of the naming grammar
// ("stand_rifle", "crouch_unarmed"); a name that doesn't follow it groups by its
// first word. Groups of one go to "other".
group_clips :: proc(clips: []anim.Clip) -> []Clip_Group {
	prefix :: proc(n: string) -> string {
		a := strings.index_byte(n, '_')
		if a <= 0 || strings.contains_rune(n, ' ') do return n if a <= 0 else n[:a]
		b := strings.index_byte(n[a + 1:], '_')
		if b <= 0 do return n[:a] // two words: not the grammar
		return n[:a + 1 + b]
	}
	names := make(map[string][dynamic]int, context.temp_allocator)
	for c, i in clips {
		p := prefix(c.name)
		if p not_in names do names[p] = make([dynamic]int, context.temp_allocator)
		append(&names[p], i)
	}
	groups := make([dynamic]Clip_Group)
	other := make([dynamic]int)
	keys := make([dynamic]string, context.temp_allocator)
	for k in names do append(&keys, k)
	slice.sort(keys[:])
	for k in keys {
		m := names[k]
		if len(m) == 1 {
			append(&other, m[0])
			continue
		}
		append(&groups, Clip_Group{strings.clone(k), slice.clone(m[:])})
	}
	if len(other) > 0 do append(&groups, Clip_Group{"other", other[:]})
	return groups[:]
}

panels :: proc(ui: ^gui.Ui, s: ^Sandbox) {
	if !ui.visible do return
	ctx := ui.ctx
	size := window.size()
	w, h := i32(size.x), i32(size.y)
	body_h := h - UI_TIMELINE_H - 3 * UI_MARGIN
	opts := mu.Options{.NO_CLOSE, .NO_RESIZE}

	place(ctx, "Library", {UI_MARGIN, UI_MARGIN, UI_LEFT_W, body_h})
	if mu.begin_window(ctx, "Library", {UI_MARGIN, UI_MARGIN, UI_LEFT_W, body_h}, opts) {
		panel_library(ctx, s)
		mu.end_window(ctx)
	}
	right := mu.Rect{w - UI_RIGHT_W - UI_MARGIN, UI_MARGIN, UI_RIGHT_W, body_h}
	place(ctx, "Inspector", right)
	if mu.begin_window(ctx, "Inspector", right, opts) {
		switch s.mode {
		case .Chain: panel_chain(ctx, s)
		case .Scene: panel_scene(ctx, s)
		case .Clip:
			panel_clip(ctx, s)
			panel_tune(ctx, s)
		case .File:
			panel_file(ctx, s)
			panel_tune(ctx, s)
		}
		panel_playback(ctx, s)
		panel_view(ctx, s)
		panel_keys(ctx)
		mu.end_window(ctx)
	}
	bottom := mu.Rect{UI_MARGIN, h - UI_TIMELINE_H - UI_MARGIN, w - 2 * UI_MARGIN, UI_TIMELINE_H}
	place(ctx, "Timeline", bottom)
	if mu.begin_window(ctx, "Timeline", bottom, opts | {.NO_SCROLL}) {
		panel_timeline(ctx, s)
		mu.end_window(ctx)
	}
}

// Keep a window where the layout wants it when the app window is resized.
@(private = "file")
place :: proc(ctx: ^mu.Context, title: string, r: mu.Rect) {
	if cnt := mu.get_container(ctx, title); cnt != nil && cnt.rect.w != 0 do cnt.rect = r
}

// ---------------------------------------------------------------------------
// Library
// ---------------------------------------------------------------------------

@(private = "file")
panel_library :: proc(ctx: ^mu.Context, s: ^Sandbox) {
	if s.chains != nil && .ACTIVE in mu.header(ctx, fmt.tprintf("Chains (%d)", len(s.chains.chains)), {.EXPANDED}) {
		mu.layout_row(ctx, {-1})
		for c, i in s.chains.chains {
			if select_button(ctx, c.name, s.mode == .Chain && s.chain == i) do select_chain(s, i)
		}
	}
	if s.chains != nil && len(s.chains.scenes) > 0 && .ACTIVE in mu.header(ctx, fmt.tprintf("Scenes (%d)", len(s.chains.scenes) + len(s.chains.hauls)), {.EXPANDED}) {
		mu.layout_row(ctx, {-1})
		for c, i in s.chains.scenes {
			mu.push_id(ctx, uintptr(i))
			if select_button(ctx, c.name, s.mode == .Scene && s.scene == i) do select_scene(s, i)
			mu.pop_id(ctx)
		}
		for h, k in s.chains.hauls {
			i := len(s.chains.scenes) + k
			mu.push_id(ctx, uintptr(i))
			if select_button(ctx, h.name, s.mode == .Scene && s.scene == i) do select_scene(s, i)
			mu.pop_id(ctx)
		}
	}
	mu.layout_row(ctx, {52, -1})
	mu.label(ctx, "filter")
	mu.textbox(ctx, s.filter[:], &s.filter_len)
	s.typing = s.typing || (ctx.focus_id != 0 && ctx.focus_id == ctx.last_id)
	filter := strings.to_lower(string(s.filter[:s.filter_len]), context.temp_allocator)

	if len(s.clips) > 0 && .ACTIVE in mu.header(ctx, fmt.tprintf("Clips (%d)", len(s.clips)), {.EXPANDED}) {
		library_clips(ctx, s, filter)
	}
	if .ACTIVE in mu.header(ctx, fmt.tprintf("Files: %s (%d)", s.src_dir, len(s.files)), {} if len(s.clips) > 0 else {.EXPANDED}) {
		library_files(ctx, s, filter)
	}
}

@(private = "file")
library_clips :: proc(ctx: ^mu.Context, s: ^Sandbox, filter: string) {
	mu.layout_row(ctx, {-1})
	if filter != "" {
		for c, i in s.clips {
			if !strings.contains(c.name, filter) do continue
			if select_button(ctx, c.name, s.mode == .Clip && s.clip == i) do select_clip(s, i)
		}
		return
	}
	for g in s.groups {
		has_sel := false
		for m in g.members do if s.mode == .Clip && m == s.clip do has_sel = true
		mu.push_id(ctx, g.name)
		if .ACTIVE in mu.begin_treenode(ctx, fmt.tprintf("%s (%d)", g.name, len(g.members)), {.EXPANDED} if has_sel else {}) {
			mu.layout_row(ctx, {-1})
			for m in g.members {
				if select_button(ctx, s.clips[m].name, s.mode == .Clip && s.clip == m) do select_clip(s, m)
			}
			mu.end_treenode(ctx)
		}
		mu.pop_id(ctx)
	}
}

// FBX files: flat when filtering, else a tree node per subfolder (files at the top
// of the folder first). Only the open folders' rows are laid out, so a dataset of
// thousands of files stays quick.
@(private = "file")
library_files :: proc(ctx: ^mu.Context, s: ^Sandbox, filter: string) {
	if len(s.files) == 0 {
		mu.layout_row(ctx, {-1})
		coloured(ctx, "no .fbx files here (use -source=DIR)", COL_DIM)
		return
	}
	mu.layout_row(ctx, {-1})
	if filter != "" {
		for r, i in s.files {
			if !strings.contains(strings.to_lower(r.rel, context.temp_allocator), filter) && !strings.contains(strings.to_lower(r.label, context.temp_allocator), filter) do continue
			mu.push_id(ctx, uintptr(i))
			if select_button(ctx, file_label(r, true), s.mode == .File && s.file == i) do select_file(s, i)
			mu.pop_id(ctx)
		}
		return
	}
	i := 0
	for i < len(s.files) {
		group := s.files[i].group
		end := i
		for end < len(s.files) && s.files[end].group == group do end += 1
		if group == "" {
			for k in i ..< end do file_row(ctx, s, k)
		} else {
			has_sel := s.mode == .File && s.file >= i && s.file < end
			mu.push_id(ctx, group)
			if .ACTIVE in mu.begin_treenode(ctx, fmt.tprintf("%s (%d)", group, end - i), {.EXPANDED} if has_sel else {}) {
				mu.layout_row(ctx, {-1})
				for k in i ..< end do file_row(ctx, s, k)
				mu.end_treenode(ctx)
			}
			mu.pop_id(ctx)
		}
		i = end
	}
}

@(private = "file")
file_row :: proc(ctx: ^mu.Context, s: ^Sandbox, i: int) {
	mu.push_id(ctx, uintptr(i))
	if select_button(ctx, file_label(s.files[i], false), s.mode == .File && s.file == i) do select_file(s, i)
	mu.pop_id(ctx)
}

@(private = "file")
file_label :: proc(r: Source_File, with_folder: bool) -> string {
	if !with_folder || r.group == "" do return r.label
	return fmt.tprintf("%s/%s", r.group, r.label)
}

@(private = "file")
select_button :: proc(ctx: ^mu.Context, label: string, selected: bool) -> bool {
	old := ctx.style.colors[.BUTTON]
	ctx.style.colors[.BUTTON] = COL_SEL if selected else {0, 0, 0, 0}
	defer ctx.style.colors[.BUTTON] = old
	return .SUBMIT in mu.button(ctx, label, .NONE, {})
}

// ---------------------------------------------------------------------------
// Inspector
// ---------------------------------------------------------------------------

@(private = "file")
panel_clip :: proc(ctx: ^mu.Context, s: ^Sandbox) {
	if .ACTIVE not_in mu.header(ctx, "Clip", {.EXPANDED}) do return
	c := s.clips[s.clip]
	rt := s.rig.rts[s.clip]
	travel := anim.rig_to_world(&s.rig, rt.root_motion[len(rt.root_motion) - 1])
	value_row(ctx, "name", c.name)
	value_row(ctx, "frames", fmt.tprintf("%d @ %.0f fps, %.2f s", c.frame_count, c.fps, rt.duration))
	value_row(ctx, "travel / cycle", fmt.tprintf("x %.2f  y %.2f  z %.2f m", travel.x, travel.y, travel.z))
	value_row(ctx, "speed", fmt.tprintf("%.2f m/s", math.sqrt(travel.x * travel.x + travel.z * travel.z) / rt.duration))
	// Set by chains.json's vertical_root_motion; a clip on the ground drifts a cm or two.
	value_row(ctx, "vertical root", "yes (chains.json)" if abs(travel.y) > 0.05 else "no")
	value_row(ctx, "bones not in clip", fmt.tprintf("%d", rt.missing))
	value_row(ctx, "rest pose", fmt.tprintf("%d bones lined up, up to %.0f deg", rt.aligned, rt.max_align) if rt.aligned > 0 else "matches the model")
	used := strings.builder_make(context.temp_allocator)
	if s.chains != nil {
		for ch in s.chains.chains do for st in ch.states do if slice.contains(st.clips, s.clip) {
			fmt.sbprintf(&used, "%s%s.%s", ", " if strings.builder_len(used) > 0 else "", ch.name, st.name)
		}
	}
	value_row(ctx, "in chains", strings.to_string(used) if strings.builder_len(used) > 0 else "-")
}

@(private = "file")
panel_file :: proc(ctx: ^mu.Context, s: ^Sandbox) {
	if .ACTIVE not_in mu.header(ctx, "File", {.EXPANDED}) do return
	if s.file < 0 || s.file >= len(s.files) do return
	r := s.files[s.file]
	value_row(ctx, "file", r.rel)
	file_edit(ctx, s, r)
	src := &s.src
	if !src.ok {
		mu.layout_row(ctx, {UI_KEY_W, -1})
		coloured(ctx, "not loaded", COL_DIM)
		coloured(ctx, src.err, COL_BAD)
		return
	}
	c := src.clip
	rt := src.rt
	info := src.info
	if info.takes > 1 do value_row(ctx, "take", fmt.tprintf("%d of %d: %s", r.take + 1, info.takes, src.take))
	else do value_row(ctx, "take", src.take)
	travel := anim.rig_to_world(&s.rig, rt.root_motion[len(rt.root_motion) - 1])
	value_row(ctx, "frames", fmt.tprintf("%d @ %.0f fps, %.2f s%s%s", c.frame_count, c.fps, rt.duration, " (from the keys)" if info.keyed else "",
		fmt.tprintf(", %d T-pose frame%s cut", info.tpose, "" if info.tpose == 1 else "s") if info.tpose > 0 else ""))
	kind := "pose (nothing moves)" if info.still else "loop" if info.loops else "one-shot"
	value_row(ctx, "kind", kind)
	value_row(ctx, "travel / cycle", fmt.tprintf("x %.2f  y %.2f  z %.2f m", travel.x, travel.y, travel.z))
	value_row(ctx, "speed", fmt.tprintf("%.2f m/s", math.sqrt(travel.x * travel.x + travel.z * travel.z) / max(rt.duration, 1e-4)))
	core := len(anim.MIXAMO_CORE)
	mu.layout_row(ctx, {UI_KEY_W, -1})
	coloured(ctx, "mixamo bones", COL_DIM)
	coloured(ctx, fmt.tprintf("%d of %d core%s", info.core, core, fmt.tprintf(" (%d renamed)", info.renamed) if info.renamed > 0 else ""),
		COL_OK if info.core == core else COL_WARN if info.core >= core - 4 else COL_BAD)
	value_row(ctx, "bones in file", fmt.tprintf("%d", len(c.bones)))
	value_row(ctx, "bones not in clip", fmt.tprintf("%d", rt.missing))
	value_row(ctx, "rest pose", fmt.tprintf("%d bones lined up, up to %.0f deg", rt.aligned, rt.max_align) if rt.aligned > 0 else "matches the model")
	if info.core < core {
		missing := strings.builder_make(context.temp_allocator)
		core_names := anim.MIXAMO_CORE
		for want in core_names {
			found := false
			for b in c.bones do if b.name == want do found = true
			if !found do fmt.sbprintf(&missing, "%s%s", ", " if strings.builder_len(missing) > 0 else "", want)
		}
		mu.layout_row(ctx, {UI_KEY_W, -1})
		coloured(ctx, "missing", COL_DIM)
		coloured(ctx, strings.to_string(missing), COL_WARN)
		if .ACTIVE in mu.begin_treenode(ctx, "bone names in file") {
			mu.layout_row(ctx, {-1})
			for b in c.bones do coloured(ctx, b.name, COL_DIM)
			mu.end_treenode(ctx)
		}
	}
}

// Name box, rename / trash / undo, and what the last of those did.
@(private = "file")
file_edit :: proc(ctx: ^mu.Context, s: ^Sandbox, r: Source_File) {
	if s.rename_row != s.file {
		stem := file_stem(r.rel)
		n := copy(s.rename[:], stem)
		s.rename_len = n
		s.rename_row = s.file
	}
	mu.layout_row(ctx, {UI_KEY_W, -70, -1})
	coloured(ctx, "name", COL_DIM)
	id := mu.get_id(ctx, uintptr(&s.rename[0]))
	if s.focus_rename {
		mu.set_focus(ctx, id)
		s.focus_rename = false
		s.rename_all = true // R: ready to type a new name
	}
	res := name_box(ctx, s, s.rename[:], &s.rename_len, &s.rename_all)
	if .SUBMIT in res || .SUBMIT in mu.button(ctx, "rename") {
		mu.set_focus(ctx, 0)
		file_rename(s, string(s.rename[:s.rename_len]))
		return // the rows changed
	}
	if ctx.focus_id == id && window.pressed(.ESCAPE) {
		mu.set_focus(ctx, 0)
		s.rename_row = -1 // refill with the current name
	}
	mu.layout_row(ctx, {UI_KEY_W, 110, -1})
	mu.label(ctx, "")
	if .SUBMIT in mu.button(ctx, "trash (DEL)") {
		file_trash(s)
		return
	}
	if .SUBMIT in mu.button(ctx, fmt.tprintf("undo (U)%s", fmt.tprintf("  %d", len(s.undo)) if len(s.undo) > 0 else "")) {
		file_undo(s)
		return
	}
	if s.edit_msg != "" {
		mu.layout_row(ctx, {UI_KEY_W, -1})
		mu.label(ctx, "")
		coloured(ctx, s.edit_msg, COL_OK if s.edit_ok else COL_BAD)
	}
	if r.takes > 1 {
		mu.layout_row(ctx, {UI_KEY_W, -1})
		mu.label(ctx, "")
		coloured(ctx, fmt.tprintf("rename and trash act on the whole file (%d takes)", r.takes), COL_DIM)
	}
}

// A text box whose whole text can be selected, so a new name replaces it: by a
// double click, SHIFT+A or CMD/CTRL+A. Typing or BACKSPACE then replaces the text;
// a single click drops the selection. (microui's own text box has no selection.)
@(private = "file")
name_box :: proc(ctx: ^mu.Context, s: ^Sandbox, buf: []u8, n: ^int, all: ^bool) -> mu.Result_Set {
	@(static) last_click: time.Tick
	@(static) last_id: mu.Id
	id := mu.get_id(ctx, uintptr(&buf[0]))
	r := mu.layout_next(ctx)
	over := mu.rect_overlaps_vec2(r, ctx.mouse_pos)
	if .LEFT in ctx.mouse_pressed_bits && over {
		now := time.tick_now()
		all^ = last_id == id && time.duration_seconds(time.tick_diff(last_click, now)) < 0.35
		last_click, last_id = now, id
	}
	if ctx.focus_id == id {
		if (window.shift_down() || window.cmd_down()) && window.pressed(.A) {
			all^ = true
			strings.builder_reset(&ctx.text_input) // not an 'A' in the name
		}
		if all^ && (strings.builder_len(ctx.text_input) > 0 || .BACKSPACE in ctx.key_pressed_bits) {
			n^ = 0
			all^ = false
			ctx.key_pressed_bits -= {.BACKSPACE}
		}
	}
	res := mu.textbox_raw(ctx, buf, n, id, r)
	if ctx.focus_id == id {
		s.typing = true
		if all^ && n^ > 0 {
			font := ctx.style.font
			w := min(ctx.text_width(font, string(buf[:n^])), r.w - 2 * ctx.style.padding)
			h := ctx.text_height(font)
			mu.draw_rect(ctx, {r.x + ctx.style.padding, r.y + (r.h - h) / 2, w, h}, {90, 140, 220, 110})
		}
	} else {
		all^ = false
	}
	return res
}

@(private = "file")
panel_tune :: proc(ctx: ^mu.Context, s: ^Sandbox) {
	frames := 0
	fps: f32 = 30
	label := ""
	switch s.mode {
	case .Clip:
		if len(s.clips) == 0 do return
		frames, fps = s.clips[s.clip].frame_count, s.clips[s.clip].fps
		label = s.clips[s.clip].name
	case .File:
		if !s.src.ok do return
		frames, fps = s.src.clip.frame_count, s.src.clip.fps
		label = file_stem(s.files[s.file].rel)
	case .Chain, .Scene:
		return
	}
	if .ACTIVE not_in mu.header(ctx, "Tune", {.EXPANDED}) do return
	before := s.tune
	t := &s.tune

	mu.layout_row(ctx, {UI_KEY_W, -70, -1})
	coloured(ctx, "overdrive", COL_DIM)
	mu.slider(ctx, &t.overdrive, 0, 100, 1, "%.0f")
	coloured(ctx, fmt.tprintf("x%.2f", anim.tune_speed(t^)), COL_DIM)

	coloured(ctx, "arm space", COL_DIM)
	mu.slider(ctx, &t.arm_space, 0, 100, 1, "%.0f")
	coloured(ctx, fmt.tprintf("%+.0f deg", anim.tune_arm_degrees(t^)), COL_DIM)

	coloured(ctx, "arm height", COL_DIM)
	mu.slider(ctx, &t.arm_height, 0, 100, 1, "%.0f")
	coloured(ctx, fmt.tprintf("%+.0f deg", anim.tune_arm_height_degrees(t^)), COL_DIM)

	coloured(ctx, "intensity", COL_DIM)
	mu.slider(ctx, &t.intensity, 0, 100, 1, "%.0f")
	coloured(ctx, fmt.tprintf("%.0f%%", anim.tune_intensity(t^) * 100), COL_DIM)

	coloured(ctx, "height", COL_DIM)
	mu.slider(ctx, &t.height, 0, 100, 1, "%.0f")
	coloured(ctx, fmt.tprintf("%+.0f cm", anim.tune_height_metres(t^) * 100), COL_DIM)

	coloured(ctx, "elbows", COL_DIM)
	mu.slider(ctx, &t.elbow, 0, 100, 1, "%.0f")
	coloured(ctx, fmt.tprintf("%+.0f deg", anim.tune_elbow_degrees(t^)), COL_DIM)

	first, last := anim.tune_range(t^, frames)
	lo, hi := f32(first), f32(last)
	coloured(ctx, "trim", COL_DIM)
	range_slider(ctx, &lo, &hi, 0, f32(frames - 1))
	coloured(ctx, fmt.tprintf("%.1f s", (hi - lo) / fps), COL_DIM)
	if int(lo) != first do t.trim[0] = int(lo)
	if int(hi) != last do t.trim[1] = -1 if int(hi) >= frames - 1 else int(hi)

	mu.layout_row(ctx, {UI_KEY_W, 110, -1})
	mu.label(ctx, "")
	mu.checkbox(ctx, "mirror", &t.mirror)
	if .SUBMIT in mu.button(ctx, "reset") {
		t^ = anim.TUNE_DEFAULT
		if len(s.pins) > 0 {
			clear(&s.pins)
			tune_apply(s) // the sliders may not have changed
		}
	}
	mu.label(ctx, "")
	mu.checkbox(ctx, "keep feet", &t.keep_feet)
	mu.checkbox(ctx, "lock feet", &t.lock_feet)

	if t^ != before do tune_apply(s)

	// Pins, made by dragging a hand or foot in the viewport.
	mu.layout_row(ctx, {UI_KEY_W, -1})
	coloured(ctx, "pins", COL_DIM)
	mu.checkbox(ctx, "drag hands and feet to pin them", &s.show_pins)
	pins_changed := false
	del := -1
	rt := current_rt(s)
	for &p, i in s.pins {
		mu.push_id(ctx, uintptr(i + 1))
		mu.layout_row(ctx, {UI_KEY_W, -90, 60, -1})
		if .SUBMIT in mu.button(ctx, fmt.tprintf("%s @%d", limb_name(p.limb), p.key)) && rt != nil {
			seek(s, f32(p.key) / rt.fps)
		}
		pa, pb := f32(p.first), f32(p.last)
		range_slider(ctx, &pa, &pb, 0, f32(frames - 1), min_gap = 0)
		if int(pa) != p.first || int(pb) != p.last {
			p.first, p.last = int(pa), int(pb)
			p.key = clamp(p.key, p.first, p.last)
			pins_changed = true
		}
		if .CHANGE in mu.checkbox(ctx, "fixed", &p.fixed) do pins_changed = true
		if .SUBMIT in mu.button(ctx, "x") do del = i
		mu.pop_id(ctx)
	}
	if del >= 0 do pin_delete(s, del)
	else if pins_changed do tune_apply(s)

	// Save as .anim.
	row := s.clip if s.mode == .Clip else s.file + 100000
	if s.save_row != row {
		s.save_len = copy(s.save_name[:], label)
		s.save_row = row
		s.save_confirm = false
	}
	mu.layout_row(ctx, {UI_KEY_W, -90, -1})
	coloured(ctx, "save as", COL_DIM)
	res := name_box(ctx, s, s.save_name[:], &s.save_len, &s.save_all)
	if .SUBMIT in res || .SUBMIT in mu.button(ctx, "save .anim") {
		mu.set_focus(ctx, 0)
		tune_save(s, string(s.save_name[:s.save_len]))
	}
	if s.tune_msg != "" {
		mu.layout_row(ctx, {UI_KEY_W, -1})
		mu.label(ctx, "")
		coloured(ctx, s.tune_msg, COL_OK if s.tune_ok else COL_BAD)
	}
}

// A slider with two handles, for a range of whole numbers (frames): drag either
// handle, or click the track to move the nearer one there. The handles stay at least
// min_gap apart.
@(private = "file")
range_slider :: proc(ctx: ^mu.Context, lo, hi: ^f32, low, high: f32, min_gap: f32 = 1) {
	@(static) dragging: int // 1 lo, 2 hi, while the mouse is down
	id := mu.get_id(ctx, uintptr(lo))
	r := mu.layout_next(ctx)
	mu.update_control(ctx, id, r)
	THUMB :: 10
	span := max(high - low, 1)
	value_at :: proc(x: f32, r: mu.Rect, low, span: f32) -> f32 {
		k := (x - f32(r.x) - THUMB / 2) / max(f32(r.w) - THUMB, 1)
		return math.round(low + clamp(k, 0, 1) * span)
	}
	x_of :: proc(v: f32, r: mu.Rect, low, span: f32) -> i32 {
		return r.x + i32((v - low) / span * (f32(r.w) - THUMB))
	}

	if ctx.focus_id == id && .LEFT in ctx.mouse_down_bits {
		v := value_at(f32(ctx.mouse_pos.x), r, low, span)
		if .LEFT in ctx.mouse_pressed_bits || dragging == 0 {
			// The nearer handle; when they touch, the side the click is on.
			dl, dh := abs(v - lo^), abs(v - hi^)
			dragging = 1 if dl < dh || (dl == dh && v <= lo^) else 2
		}
		if dragging == 1 do lo^ = clamp(v, low, hi^ - min_gap)
		else do hi^ = clamp(v, lo^ + min_gap, high)
	} else if ctx.focus_id != id {
		dragging = 0
	}

	mu.draw_control_frame(ctx, id, r, .BASE)
	xl, xh := x_of(lo^, r, low, span), x_of(hi^, r, low, span)
	mu.draw_rect(ctx, {xl + THUMB / 2, r.y + r.h / 2 - 3, xh - xl, 6}, ctx.style.colors[.BUTTON_HOVER])
	for x in ([]i32{xl, xh}) do mu.draw_rect(ctx, {x, r.y + 2, THUMB, r.h - 4}, ctx.style.colors[.BUTTON_FOCUS])
	mu.draw_control_text(ctx, fmt.tprintf("%.0f - %.0f", lo^, hi^), r, .TEXT, {.ALIGN_CENTER})
}

@(private = "file")
panel_chain :: proc(ctx: ^mu.Context, s: ^Sandbox) {
	set := s.chains
	c := &set.chains[s.chain]
	r := &s.run
	cur := run_current(s)

	if .ACTIVE in mu.header(ctx, "Chain", {.EXPANDED}) {
		value_row(ctx, "name", c.name)
		value_row(ctx, "run", fmt.tprintf("%.2f s, %d states%s", anim.run_duration(r), len(r.segments), "  (cut at 60 s)" if r.cut else ""))
		for st, i in c.states {
			label := fmt.tprintf("%s%s", st.name, " (start)" if i == c.start else "")
			mu.layout_row(ctx, {UI_KEY_W, -1})
			coloured(ctx, label, COL_VALUE if cur != nil && cur.chain == s.chain && cur.state == i else COL_DIM)
			pool := strings.builder_make(context.temp_allocator)
			for c, k in st.clips do fmt.sbprintf(&pool, "%s%s", " | " if k > 0 else "", s.clips[c].name)
			mu.label(ctx, fmt.tprintf("%s%s%s%s", strings.to_string(pool), ", loop" if st.loop else "", ", reroll" if st.rerolls else "", fmt.tprintf(", x%.2f", st.speed) if st.speed != 1 else ""))
		}
	}

	// How the run leaves each state that waits for a flag.
	if .ACTIVE in mu.header(ctx, "Run", {.EXPANDED}) {
		mu.layout_row(ctx, {UI_KEY_W, -1})
		mu.label(ctx, "")
		if .CHANGE in mu.checkbox(ctx, "lock feet while they stand (IK)", &s.lock) do apply_holds(s)
		pooled := false
		for st in c.states do if len(st.clips) > 1 || st.chance > 0 do pooled = true
		if pooled {
			// Pools and random exits go by the run's seed: step it to see other picks.
			mu.layout_row(ctx, {UI_KEY_W, 30, 30, -1})
			coloured(ctx, "seed", COL_DIM)
			if .SUBMIT in mu.button(ctx, "<") && s.opts.seed > 1 {
				s.opts.seed -= 1
				s.run_dirty = true
			}
			if .SUBMIT in mu.button(ctx, ">") {
				s.opts.seed += 1
				s.run_dirty = true
			}
			mu.label(ctx, fmt.tprintf("%d", s.opts.seed))
		}
		mu.layout_row(ctx, {UI_KEY_W, -1})
		mu.label(ctx, "")
		if .CHANGE in mu.checkbox(ctx, "four more beside him", &s.squad) do s.run_dirty = true
		ways := false
		for st in c.states do ways |= st.ways
		if ways {
			// Which way he goes, from the way he faces, and round all the ways.
			mu.layout_row(ctx, {UI_KEY_W, -1})
			coloured(ctx, "goes", COL_DIM)
			deg := math.round(math.to_degrees(s.opts.way))
			if .CHANGE in mu.slider(ctx, &deg, -180, 180, 5, "%.0f deg") {
				s.opts.way = math.to_radians(deg)
				s.run_dirty = true
			}
			mu.label(ctx, "")
			round := s.opts.way_turns != 0
			if .CHANGE in mu.checkbox(ctx, "round in a circle", &round) {
				s.opts.way_turns = 2 * math.PI / 8 if round else 0
				s.run_dirty = true
			}
		}
		if s.lock {
			lr := s.lock_rep
			mu.layout_row(ctx, {UI_KEY_W, -1})
			coloured(ctx, "locked", COL_DIM)
			if lr.out_of_reach > 0 {
				coloured(ctx, fmt.tprintf("%d plants, %d out of reach", lr.plants, lr.out_of_reach), COL_BAD)
			} else {
				coloured(ctx, fmt.tprintf("%d plants, slid up to %.1f cm", lr.plants, lr.largest * 100), COL_OK if lr.plants > 0 else COL_DIM)
			}
		}
		any := false
		for &st, i in c.states {
			if st.chance > 0 {
				any = true
				value_row(ctx, fmt.tprintf("%s random", st.name), fmt.tprintf("%.0f%% a cycle", st.chance * 100) if st.loop else "at its end")
				for t, k in st.next do if t.trigger == .Random {
					value_row(ctx, fmt.tprintf("  %.0f%%", anim.exit_share(&st, k) * 100), anim.transition_target(set, s.chain, t))
				}
			}
			exits := anim.state_exits(&st)
			if len(exits) == 0 do continue
			any = true
			mu.push_id(ctx, st.name)
			if st.loop {
				mu.layout_row(ctx, {UI_KEY_W, -1})
				coloured(ctx, fmt.tprintf("%s cycles", st.name), COL_DIM)
				v := f32(s.opts.cycles[i])
				if .CHANGE in mu.slider(ctx, &v, 1, 12, 1, "%.0f") {
					s.opts.cycles[i] = int(v)
					s.run_dirty = true
				}
			}
			if len(exits) > 1 {
				widths := make([]i32, len(exits) + 1, context.temp_allocator)
				widths[0] = UI_KEY_W
				for k in 1 ..< len(widths) do widths[k] = (UI_RIGHT_W - UI_KEY_W - 40) / i32(len(exits))
				mu.layout_row(ctx, widths)
				coloured(ctx, fmt.tprintf("%s exit", st.name), COL_DIM)
				for f, k in exits {
					if select_button(ctx, set.flags[f], s.opts.exit[i] == k) {
						s.opts.exit[i] = k
						s.run_dirty = true
					}
				}
			} else {
				value_row(ctx, fmt.tprintf("%s exit", st.name), set.flags[exits[0]])
			}
			mu.pop_id(ctx)
		}
		if !any {
			mu.layout_row(ctx, {-1})
			coloured(ctx, "every state ends with its clip", COL_DIM)
		}
	}

	// The game's side: fire a flag where the timeline stands. With any event the run goes by
	// them alone, not by the settings above.
	flags := anim.chain_flags(set, s.chain)
	if len(flags) > 0 && .ACTIVE in mu.header(ctx, "Events", {.EXPANDED}) {
		mu.layout_row(ctx, {-1})
		coloured(ctx, fmt.tprintf("fire at %.1f s:", s.t), COL_DIM)
		w := i32(UI_RIGHT_W - 40) / 3
		mu.layout_row(ctx, {w, w, w})
		for f in flags do if .SUBMIT in mu.button(ctx, set.flags[f]) {
			append(&s.opts.script, anim.Run_Event{s.t, f})
			s.run_dirty = true
		}
		remove := -1
		for e, k in s.opts.script {
			mu.push_id(ctx, uintptr(k))
			mu.layout_row(ctx, {30, 60, -1})
			if .SUBMIT in mu.button(ctx, "x") do remove = k
			if .SUBMIT in mu.button(ctx, fmt.tprintf("%.1f s", e.time)) do seek(s, e.time)
			mu.label(ctx, set.flags[e.flag])
			mu.pop_id(ctx)
		}
		if remove >= 0 {
			ordered_remove(&s.opts.script, remove)
			s.run_dirty = true
		}
	}

	if len(r.segments) > 1 && .ACTIVE in mu.header(ctx, "Seams", {.EXPANDED}) {
		mu.layout_row(ctx, {-1})
		coloured(ctx, "pop: sudden change of the hips' movement, cm", COL_DIM)
		coloured(ctx, "x/y/z: right / up / forward", COL_DIM)
		for k in 1 ..< len(r.segments) {
			a, b := r.segments[k - 1], r.segments[k]
			mu.push_id(ctx, uintptr(k))
			mu.layout_row(ctx, {-58, -1})
			name := fmt.tprintf("%s -> %s", seg_name(s, a), seg_name(s, b))
			if .SUBMIT in mu.button(ctx, name, .NONE, {}) do seek(s, f32(b.first) * anim.RUN_DT)
			coloured(ctx, fmt.tprintf("%.1f", b.pop * 100), grade(b.pop, anim.POP_OK, anim.POP_BAD))
			mu.layout_row(ctx, {14, -1})
			mu.label(ctx, "")
			// What "align" moved into the root, and what it left for the crossfade to hide.
			left := b.jump - b.align
			detail := fmt.tprintf("root moved %.0f/%.0f/%.0f cm", b.align.x * 100, b.align.y * 100, b.align.z * 100) if b.align != {} else "not aligned"
			if left != {} && math.abs(left.x) + math.abs(left.y) + math.abs(left.z) > 0.005 {
				detail = fmt.tprintf("%s, %.0f/%.0f/%.0f cm left to the blend", detail, left.x * 100, left.y * 100, left.z * 100)
			}
			coloured(ctx, fmt.tprintf("%s, blend %.2f s", detail, f32(b.blend) * anim.RUN_DT), COL_DIM)
			mu.pop_id(ctx)
		}
	}

	if r.ladder.ok && .ACTIVE in mu.header(ctx, "Ladder holds", {.EXPANDED}) {
		l := r.ladder
		rc := &set.chains[r.chain] // the run's chain, which has the ladder hint
		value_row(ctx, "rung spacing", fmt.tprintf("%.3f m (fitted to %s)", l.pitch, rc.states[rc.ladder.state].name))
		mu.layout_row(ctx, {UI_KEY_W, -1})
		mu.label(ctx, "")
		if .CHANGE in mu.checkbox(ctx, "snap holds onto the rungs (IK)", &s.snap) do apply_holds(s)
		rep := s.snap_rep
		mu.layout_row(ctx, {UI_KEY_W, -1})
		coloured(ctx, "snapped", COL_DIM)
		if rep.out_of_reach > 0 {
			coloured(ctx, fmt.tprintf("%d holds, up to %.1f cm; %d out of reach (%.1f cm short)", rep.holds, rep.largest * 100, rep.out_of_reach, rep.worst_miss * 100), COL_BAD)
		} else {
			coloured(ctx, fmt.tprintf("%d holds, up to %.1f cm, all reached", rep.holds, rep.largest * 100), COL_OK if rep.holds > 0 else COL_DIM)
		}
		mu.layout_row(ctx, {-1})
		coloured(ctx, "off the rung grid (dy) and the ladder plane (dz), cm", COL_DIM)
		mu.layout_row(ctx, {46, 70, 76, 60, -1})
		coloured(ctx, "time", COL_DIM)
		coloured(ctx, "state", COL_DIM)
		coloured(ctx, "limb", COL_DIM)
		coloured(ctx, "dy", COL_DIM)
		coloured(ctx, "dz", COL_DIM)
		sorted := slice.clone(r.contacts[:], context.temp_allocator)
		slice.sort_by(sorted, proc(a, b: anim.Run_Contact) -> bool {return a.first < b.first})
		for k, i in sorted {
			if k.chain != s.chain do continue
			mu.push_id(ctx, uintptr(i))
			mu.layout_row(ctx, {46, 70, 76, 60, -1})
			if .SUBMIT in mu.button(ctx, fmt.tprintf("%.2f", f32(k.first) * anim.RUN_DT), .NONE, {}) do seek(s, f32(k.first) * anim.RUN_DT)
			mu.label(ctx, s.chains.chains[k.chain].states[k.state].name)
			mu.label(ctx, limb_name(k.limb))
			if k.ground {
				coloured(ctx, "floor", COL_DIM)
				coloured(ctx, "", COL_DIM)
			} else {
				coloured(ctx, fmt.tprintf("%+.1f", k.rung_dy * 100), grade(abs(k.rung_dy), anim.HOLD_OK, anim.HOLD_BAD))
				coloured(ctx, fmt.tprintf("%+.1f", k.plane_dz * 100), grade(abs(k.plane_dz), anim.HOLD_OK, anim.HOLD_BAD))
			}
			mu.pop_id(ctx)
		}
	}
}

// "chain.state" of a character.
chain_state_name :: proc(s: ^Sandbox, a: ^anim.Animator) -> string {
	if !a.in_chain do return ""
	c := &s.chains.chains[a.player.chain]
	return fmt.tprintf("%s.%s", c.name, c.states[a.player.state].name)
}

@(private = "file")
panel_scene :: proc(ctx: ^mu.Context, s: ^Sandbox) {
	if .ACTIVE not_in mu.header(ctx, "Scene", {.EXPANDED}) do return
	if s.scene >= len(s.chains.scenes) {
		w := &s.chains.hauls[s.scene - len(s.chains.scenes)]
		mu.layout_row(ctx, {UI_KEY_W, -1})
		value_row(ctx, "name", w.name)
		value_row(ctx, "by", anim.HAUL_BY_NAMES[w.by])
		value_row(ctx, "body", "limp from here on")
		return
	}
	scene := &s.chains.scenes[s.scene]
	mu.layout_row(ctx, {UI_KEY_W, -1})
	value_row(ctx, "name", scene.name)
	value_row(ctx, "length", fmt.tprintf("%.2f s", scene.duration))
	for role in anim.Role {
		r := &scene.roles[role]
		value_row(ctx, anim.ROLE_NAMES[role], fmt.tprintf("at %.2f, %.2f m, %.0f deg", r.spot.x, r.spot.y, math.to_degrees(r.facing)))
	}
	start := f32(s.scene_run.first) * anim.RUN_DT
	for e in scene.events {
		mu.push_id(ctx, e.name)
		mu.layout_row(ctx, {UI_KEY_W, -1})
		if .SUBMIT in mu.button(ctx, fmt.tprintf("%.2f s", e.time)) do seek(s, start + e.time)
		mu.label(ctx, e.name)
		mu.pop_id(ctx)
	}
	for c in scene.contacts {
		value_row(ctx, anim.LIMB_NAMES[c.limb], fmt.tprintf("on %s, %.2f - %.2f s", c.on if c.on != "" else "him", c.from, c.to))
	}
}

@(private = "file")
panel_playback :: proc(ctx: ^mu.Context, s: ^Sandbox) {
	if .ACTIVE not_in mu.header(ctx, "Playback", {.EXPANDED}) do return
	mu.layout_row(ctx, {UI_KEY_W, -1})
	coloured(ctx, "speed", COL_DIM)
	mu.slider(ctx, &s.speed, 0.05, 2, 0.05, "x%.2f")
	mu.layout_row(ctx, {-1})
	mu.checkbox(ctx, "replay when done" if plays_run(s) else "loop", &s.loop)
	if !plays_run(s) do mu.checkbox(ctx, "root motion (travel)", &s.travel)
}

@(private = "file")
panel_view :: proc(ctx: ^mu.Context, s: ^Sandbox) {
	if .ACTIVE not_in mu.header(ctx, "View", {.EXPANDED}) do return
	mu.layout_row(ctx, {120, 120, -1})
	mu.checkbox(ctx, "mesh", &s.show_mesh)
	mu.checkbox(ctx, "bones", &s.show_bones)
	mu.checkbox(ctx, "follow", &s.follow)
	mu.checkbox(ctx, "hips path", &s.show_trail)
	mu.checkbox(ctx, "holds", &s.show_contacts)
	mu.checkbox(ctx, "ladder", &s.show_ladder)
	mu.layout_row(ctx, {UI_KEY_W, 80, 80, -1})
	coloured(ctx, "ground", COL_DIM)
	for k in Ground_Kind {
		if select_button(ctx, fmt.tprintf("%v", k), s.ground == k) do s.ground = k
	}
	mu.layout_row(ctx, {UI_KEY_W, 58, 58, 58, -1})
	coloured(ctx, "camera", COL_DIM)
	if .SUBMIT in mu.button(ctx, "front") do s.yaw, s.pitch = 0, 0.12
	if .SUBMIT in mu.button(ctx, "side") do s.yaw, s.pitch = math.PI / 2, 0.05
	if .SUBMIT in mu.button(ctx, "3/4") do s.yaw, s.pitch = 0.7, 0.25
	if .SUBMIT in mu.button(ctx, "high") do s.yaw, s.pitch, s.distance = HIGH_CAMERA[0], HIGH_CAMERA[1], HIGH_CAMERA[2]
}

@(private = "file")
panel_keys :: proc(ctx: ^mu.Context) {
	if .ACTIVE not_in mu.header(ctx, "Keys") do return
	rows := [?][2]string {
		{"SPACE", "play / pause"},
		{"LEFT / RIGHT", "step a frame"},
		{"[ / ]", "previous / next seam"},
		{"HOME", "back to the start"},
		{"UP / DOWN", "previous / next clip, chain or file"},
		{"R", "rename the file (ENTER to apply, ESC to cancel)"},
		{"SHIFT+A", "in a name box: select the whole name (or double click)"},
		{"DEL", "move the file to _trash/ (U undoes)"},
		{"drag / wheel", "orbit / zoom"},
		{"F", "follow the hips"},
		{"G", "ground: flat, slope, steps"},
		{"F1", "hide the panels"},
	}
	for r in rows do value_row(ctx, r[0], r[1])
}

// ---------------------------------------------------------------------------
// Timeline
// ---------------------------------------------------------------------------

@(private = "file")
panel_timeline :: proc(ctx: ^mu.Context, s: ^Sandbox) {
	total := sandbox_duration(s)
	mu.layout_row(ctx, {70, 34, 34, 34, 34, -1})
	if .SUBMIT in mu.button(ctx, "pause" if s.playing else "play") do s.playing = !s.playing
	if .SUBMIT in mu.button(ctx, "|<") do seek(s, 0)
	if .SUBMIT in mu.button(ctx, "<") do step_frames(s, -1)
	if .SUBMIT in mu.button(ctx, ">") do step_frames(s, 1)
	if .SUBMIT in mu.button(ctx, ">|") do seek_seam(s, 1)
	status := ""
	if s.mode == .Chain {
		if seg := anim.run_segment_at(&s.run, anim.run_step_at(&s.run, s.t)); seg != nil {
			p := &s.run.steps[anim.run_step_at(&s.run, s.t)].player
			status = fmt.tprintf("%s  (%s)%s", seg_name(s, seg^), s.clips[p.clip].name,
				fmt.tprintf("   blending from %s", s.clips[p.from_clip].name) if p.from_clip >= 0 else "")
		}
	} else if both := scene_step(s); s.mode == .Scene && both != nil {
		a, v := chain_state_name(s, &both[.Attacker]), chain_state_name(s, &both[.Victim])
		status = fmt.tprintf("attacker %s   victim %s", a, v)
	} else if rt := current_rt(s); rt != nil {
		name := s.clips[s.clip].name if s.mode == .Clip else s.files[s.file].rel
		status = fmt.tprintf("%s   frame %.1f / %d", name, anim.frame_at(rt^, s.t, s.loop), len(rt.poses) - 1)
	}
	mu.label(ctx, fmt.tprintf("%.2f / %.2f s   %s", s.t if plays_run(s) else math.mod(s.t, max(total, 1e-4)), total, status))

	// The bar.
	mu.layout_row(ctx, {-1}, 46)
	r := mu.layout_next(ctx)
	id := mu.get_id(ctx, "timeline")
	mu.update_control(ctx, id, r, {.HOLD_FOCUS})
	if ctx.focus_id == id && .LEFT in ctx.mouse_down_bits && total > 0 {
		x := clamp(f32(ctx.mouse_pos.x - r.x) / f32(r.w), 0, 1)
		seek(s, x * total)
	}
	mu.draw_rect(ctx, r, {22, 23, 28, 255})
	font := ctx.style.font
	x_of :: proc(r: mu.Rect, t, total: f32) -> i32 {
		return r.x + i32(f32(r.w) * clamp(t / max(total, 1e-4), 0, 1))
	}

	if s.mode == .Chain {
		run := &s.run
		for seg, k in run.segments {
			x0 := x_of(r, f32(seg.first) * anim.RUN_DT, total)
			x1 := x_of(r, f32(seg.first + seg.count) * anim.RUN_DT, total)
			box := mu.Rect{x0, r.y, max(x1 - x0, 1), r.h - 12}
			mu.draw_rect(ctx, box, STATE_COLORS[seg.state % len(STATE_COLORS)])
			if seg.blend > 0 {
				xb := x_of(r, f32(seg.first + seg.blend) * anim.RUN_DT, total)
				mu.draw_rect(ctx, {x0, r.y, max(xb - x0, 1), r.h - 12}, {255, 255, 255, 40})
			}
			mu.push_clip_rect(ctx, box)
			mu.draw_text(ctx, font, seg_name(s, seg), {x0 + 5, r.y + 4}, {235, 236, 240, 255})
			mu.draw_text(ctx, font, s.clips[seg.clip].name, {x0 + 5, r.y + 18}, {200, 202, 210, 200})
			mu.pop_clip_rect(ctx)
			if k > 0 do mu.draw_rect(ctx, {x0 - 1, r.y - 2, 3, r.h - 8}, grade(seg.pop, anim.POP_OK, anim.POP_BAD))
		}
		// Holds along the bottom: feet below, hands above.
		for c in run.contacts {
			x0 := x_of(r, f32(c.first) * anim.RUN_DT, total)
			x1 := x_of(r, f32(c.last) * anim.RUN_DT, total)
			y := r.y + r.h - (5 if anim.is_foot(c.limb) else 10)
			col := mu.Color{110, 200, 230, 255} if anim.is_foot(c.limb) else mu.Color{235, 205, 110, 255}
			if anim.off_ladder(run, c) do col = COL_BAD
			mu.draw_rect(ctx, {x0, y, max(x1 - x0, 2), 3}, col)
		}
	} else if s.mode == .Scene {
		// One lane each: what the attacker does above, the victim below; the events.
		run := &s.scene_run
		haul := s.scene >= len(s.chains.scenes)
		scene := &s.chains.scenes[0 if haul else s.scene]
		lane := (r.h - 12) / 2
		for role, l in anim.Role {
			first := 0
			for i in 1 ..= len(run.steps) {
				if i < len(run.steps) {
					p, q := &run.steps[i][role].player, &run.steps[first][role].player
					limp := run.steps[i][role].limp.on == run.steps[first][role].limp.on
					if p.chain == q.chain && p.state == q.state && limp do continue
				}
				a := &run.steps[first][role]
				x0, x1 := x_of(r, f32(first) * anim.RUN_DT, total), x_of(r, f32(i) * anim.RUN_DT, total)
				box := mu.Rect{x0, r.y + i32(l) * lane, max(x1 - x0 - 1, 1), lane - 1}
				in_scene := a.limp.on || a.player.chain == (s.chains.hauls[s.scene - len(s.chains.scenes)].chain if haul else scene.chain)
				mu.draw_rect(ctx, box, STATE_COLORS[l] if in_scene else mu.Color{52, 55, 64, 255})
				mu.push_clip_rect(ctx, box)
				mu.draw_text(ctx, font, "limp" if a.limp.on else chain_state_name(s, a), {x0 + 5, box.y + 1}, {235, 236, 240, 255})
				mu.pop_clip_rect(ctx)
				first = i
			}
		}
		start := f32(run.first) * anim.RUN_DT
		if !haul do for e in scene.events {
			x := x_of(r, start + e.time, total)
			mu.draw_rect(ctx, {x, r.y, 2, r.h - 12}, COL_BAD)
		}
		if !haul do for c in scene.contacts {
			x0, x1 := x_of(r, start + c.from, total), x_of(r, start + c.to, total)
			mu.draw_rect(ctx, {x0, r.y + r.h - 9, max(x1 - x0, 2), 4}, {235, 205, 110, 255})
		}
	} else if rt := current_rt(s); rt != nil {
		mu.draw_rect(ctx, {r.x, r.y, r.w, r.h - 12}, STATE_COLORS[0])
		// A tick every keyframe when they fit, else every 10.
		every := 1 if f32(r.w) / f32(len(rt.poses)) > 6 else 10
		for f := 0; f < len(rt.poses); f += every {
			x := x_of(r, f32(f) / rt.fps, total)
			mu.draw_rect(ctx, {x, r.y + r.h - 12, 1, 4 if f % (every * 5) != 0 else 8}, {150, 154, 165, 160})
		}
	}
	// Playhead.
	t := s.t if plays_run(s) else math.mod(s.t, max(total, 1e-4))
	if !plays_run(s) && !s.loop do t = min(s.t, total)
	x := x_of(r, t, total)
	mu.draw_rect(ctx, {x - 1, r.y - 3, 2, r.h + 3}, {245, 245, 250, 255})
}

// ---------------------------------------------------------------------------
// Rows and colours
// ---------------------------------------------------------------------------

value_row :: proc(ctx: ^mu.Context, label, value: string) {
	mu.layout_row(ctx, {UI_KEY_W, -1})
	coloured(ctx, label, COL_DIM)
	coloured(ctx, value, COL_VALUE)
}

coloured :: proc(ctx: ^mu.Context, text: string, col: mu.Color) {
	old := ctx.style.colors[.TEXT]
	ctx.style.colors[.TEXT] = col
	mu.label(ctx, text)
	ctx.style.colors[.TEXT] = old
}

grade :: proc(v, ok, bad: f32) -> mu.Color {
	if v < ok do return COL_OK
	if v < bad do return COL_WARN
	return COL_BAD
}

limb_name :: proc(l: anim.Limb) -> string {
	switch l {
	case .Left_Hand:  return "left hand"
	case .Right_Hand: return "right hand"
	case .Left_Foot:  return "left foot"
	case .Right_Foot: return "right foot"
	}
	return ""
}

seg_name :: proc(s: ^Sandbox, seg: anim.Run_Segment) -> string {
	c := s.chains.chains[seg.chain]
	if seg.chain == s.chain do return c.states[seg.state].name
	return fmt.tprintf("%s.%s", c.name, c.states[seg.state].name)
}

run_current :: proc(s: ^Sandbox) -> ^anim.Chain_Player {
	if s.mode != .Chain || len(s.run.steps) == 0 do return nil
	return &s.run.steps[anim.run_step_at(&s.run, s.t)].player
}
