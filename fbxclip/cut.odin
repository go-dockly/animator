package fbxclip

// Cutting clips out of a long take: a minute of acting holds a man putting his hands up, a
// loop of him standing like that and how he goes down on the floor. The take stays whole in
// assets/takes, a line in its cuts.tsv makes a clip of a stretch of it (tools/fbx2anim).
//
// A loop is closed: near the two ends asked for, the two moments most alike are looked up, and
// the last of it is blended into what came before the first, so that it ends in the very pose
// and motion it starts with. Someone who stands or sits doesn't creep away over it either.
//
// Every cut starts over the origin facing +Z, whichever way the actor faced by then.

import "core:fmt"
import "core:math"
import "core:math/linalg"
import "core:strconv"
import "core:strings"

import "../anim"

CUT_SEARCH :: 1.5  // seconds around the ends of a loop in which better ones are looked for
CUT_BLEND  :: 0.5  // seconds blended at its end
CUT_FPS    :: 30   // no more frames a second than this: suits record 100
CUT_CREEP  :: 0.12 // of his hips' height a second: slower than that he isn't going anywhere

// How well a loop met: metres (of a man with hips at 1 m) the joints are apart where it is closed.
Cut_Info :: struct {
	from, to: f32, // seconds of the take it became
	gap:      f32,
}

// A stretch of a clip as a clip of its own. `to` 0 is the end. The message says why not.
cut :: proc(take: anim.Clip, name: string, from, to: f32, loop: bool, allocator := context.allocator) -> (clip: anim.Clip, info: Cut_Info, err: string) {
	src := thinned(take)
	nb := len(src.bones)
	hips := -1
	for b, i in src.bones do if b.name == "Hips" do hips = i
	if hips < 0 do return {}, {}, "no Hips bone"
	first := int(math.round(from * src.fps))
	last := int(math.round(to * src.fps)) if to > 0 else src.frame_count - 1
	if first < 0 || last > src.frame_count - 1 || last - first < 2 {
		return {}, {}, fmt.tprintf("%.2f - %.2f s doesn't fit in its %.2f s", from, to, anim.clip_duration(src))
	}
	tall := max(src.bones[hips].rest.t.y, 1e-3)

	blend := 0
	if loop {
		reach := min(int(CUT_SEARCH * src.fps), (last - first) / 4)
		best := max(f32)
		a0, b0 := first, last
		for a in max(a0 - reach, 1) ..= min(a0 + reach, src.frame_count - 2) {
			for b in max(b0 - reach, a + 2) ..= min(b0 + reach, src.frame_count - 2) {
				if d := unlike(src, hips, a, b); d < best do best, first, last = d, a, b
			}
		}
		info.gap = best / tall
		blend = min(int(CUT_BLEND * src.fps), first, (last - first) / 3)
	}
	info.from, info.to = f32(first) / src.fps, f32(last) / src.fps

	// The poses where they were in the room.
	nf := last - first + 1
	frames := make([]anim.Pose, nf * nb, context.temp_allocator)
	at :: proc(src: anim.Clip, f, b: int) -> anim.Pose {
		p := src.frames[f * len(src.bones) + b]
		p.t += src.root_motion[f]
		return p
	}
	start, end := at(src, first, hips).t, at(src, last, hips).t
	far := [3]f32{end.x - start.x, 0, end.z - start.z}
	for k in 0 ..< nf {
		w := smooth(f32(k - (nf - 1 - blend)) / f32(blend)) if blend > 0 && k > nf - 1 - blend else 0
		for b in 0 ..< nb {
			p := at(src, first + k, b)
			if w > 0 {
				q := at(src, first + k - (nf - 1), b)
				p.t += (q.t + far - p.t) * w
				p.r = linalg.quaternion_slerp(p.r, q.r, w)
			}
			frames[k * nb + b] = p
		}
	}
	if loop && linalg.length(far) < CUT_CREEP * tall * f32(nf - 1) / src.fps {
		for k in 0 ..< nf do for b in 0 ..< nb do frames[k * nb + b].t -= far * (f32(k) / f32(nf - 1))
	}

	poses := make([]Pose64, nf * nb, context.temp_allocator)
	for &p, i in poses {
		q := frames[i]
		p.t = {f64(q.t.x - start.x), f64(q.t.y), f64(q.t.z - start.z)}
	}
	for &p, i in poses {
		r := frames[i].r
		p.r = {f64(r.x), f64(r.y), f64(r.z), f64(r.w)}
	}
	root, _ := root_track(poses, nf, nb, hips, f64(src.fps), loop)

	clip = {name = strings.clone(name, allocator), fps = src.fps, frame_count = nf, loop = .Loops if loop else .Once}
	clip.bones = make([]anim.Clip_Bone, nb, allocator)
	for b, i in src.bones do clip.bones[i] = {name = strings.clone(b.name, allocator), parent = b.parent, rest = b.rest}
	clip.root_motion = make([][3]f32, nf, allocator)
	clip.frames = make([]anim.Pose, nf * nb, allocator)
	for k in 0 ..< nf {
		clip.root_motion[k] = {f32(root[k].x), f32(root[k].y), f32(root[k].z)}
		for b in 0 ..< nb {
			p := &clip.frames[k * nb + b]
			p^ = frames[k * nb + b]
			p.t -= {start.x, 0, start.z} + clip.root_motion[k]
		}
	}
	if yaw, ok := anim.clip_facing(clip, 0); ok do anim.clip_turn_by(&clip, -yaw)
	return clip, info, ""
}

// The take at CUT_FPS if it has more, in temporary memory.
@(private = "file")
thinned :: proc(c: anim.Clip) -> anim.Clip {
	if c.fps <= CUT_FPS * 1.05 || c.frame_count < 2 do return c
	nb := len(c.bones)
	out := c
	out.fps = CUT_FPS
	out.frame_count = int(f32(c.frame_count - 1) / c.fps * CUT_FPS) + 1
	out.frames = make([]anim.Pose, out.frame_count * nb, context.temp_allocator)
	out.root_motion = make([][3]f32, out.frame_count, context.temp_allocator)
	for k in 0 ..< out.frame_count {
		f := f32(k) / CUT_FPS * c.fps
		i := min(int(f), c.frame_count - 2)
		w := f - f32(i)
		out.root_motion[k] = linalg.lerp(c.root_motion[i], c.root_motion[i + 1], w)
		for b in 0 ..< nb {
			p, q := c.frames[i * nb + b], c.frames[(i + 1) * nb + b]
			out.frames[k * nb + b] = {t = linalg.lerp(p.t, q.t, w), r = linalg.quaternion_slerp(p.r, q.r, w)}
		}
	}
	return out
}

@(private = "file")
smooth :: proc(t: f32) -> f32 {
	x := clamp(t, 0, 1)
	return x * x * (3 - 2 * x)
}

// How far two moments are from being the same: the joints about the hips, and where they are going.
@(private = "file")
unlike :: proc(c: anim.Clip, hips, a, b: int) -> f32 {
	nb := len(c.bones)
	about :: proc(c: anim.Clip, hips, f, i: int) -> [3]f32 {
		nb := len(c.bones)
		h := c.frames[f * nb + hips].t
		p := c.frames[f * nb + i].t
		return {p.x - h.x, p.y, p.z - h.z}
	}
	sum: f32
	for i in 0 ..< nb {
		pa, pb := about(c, hips, a, i), about(c, hips, b, i)
		va := about(c, hips, a + 1, i) - about(c, hips, a - 1, i)
		vb := about(c, hips, b + 1, i) - about(c, hips, b - 1, i)
		sum += linalg.length(pa - pb) + linalg.length(va - vb) * c.fps * 0.05
	}
	return sum / f32(nb)
}

// One line of cuts.tsv: name, take, from, to, loop or once, note.
Cut :: struct {
	name, take: string,
	from, to:   f32,
	loop:       bool,
}

// The lines of a cuts.tsv, without the head line, comments and empty ones. The strings are
// slices of the text.
cuts_parse :: proc(text: string, allocator := context.allocator) -> (cuts: []Cut, err: string) {
	list := make([dynamic]Cut, allocator)
	rest := text
	n := 0
	for line in strings.split_lines_iterator(&rest) {
		n += 1
		if n == 1 || strings.trim_space(line) == "" || line[0] == '#' do continue
		f := strings.split(line, "\t", context.temp_allocator)
		if len(f) < 5 do return list[:], fmt.tprintf("line %d: %d columns, not name, take, from, to, plays", n, len(f))
		c := Cut{name = f[0], take = f[1]}
		ok1, ok2: bool
		c.from, ok1 = strconv.parse_f32(f[2])
		c.to, ok2 = strconv.parse_f32(f[3])
		if !ok1 || !ok2 do return list[:], fmt.tprintf("line %d: %q - %q aren't seconds", n, f[2], f[3])
		switch f[4] {
		case "loop": c.loop = true
		case "once":
		case: return list[:], fmt.tprintf("line %d: loop or once, not %q", n, f[4])
		}
		append(&list, c)
	}
	return list[:], ""
}
