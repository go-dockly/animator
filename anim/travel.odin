package anim

// Travel for a clip that was downloaded "in place": worked out from its feet.
//
// Walking on the spot, a foot that stands on the ground slides back under the body as fast
// as the body should be going forward. So wherever a foot is down, its speed turned round is
// the body's. A loop gets one steady velocity, the one most of the standing agrees on. A clip
// that plays once, or a loop that goes in fits and starts (a limp, a drunk, a heavy load
// dragged), gets it from moment to moment, carried through the time both feet are in the air. Hanging from a ledge the hands do the same. Switched on by the "travel" clip option:
// "feet" or "hands". Of 34 clips that came both ways it is out by 2 % on average, 5 % at worst
// (docs/04-in-place-clips.md).

import "core:math"
import "core:math/linalg"
import "core:slice"

TRAVEL_DOWN   :: 0.035 // metres over its lowest a foot or toe still counts as down
TRAVEL_RISE   :: 0.35  // metres a second it may rise or sink meanwhile
TRAVEL_SMOOTH :: 0.12  // seconds a one-shot's speed is smoothed over
TRAVEL_STEADY :: 0.25  // of a loop's speed its feet may slide at one steady speed; more, and its pace varies
TRAVEL_ALIKE  :: 0.2   // metres a second two feet may differ and both be standing
TRAVEL_HAS    :: 0.3   // metres: a clip that goes further than this isn't in place

// What holds on to the world while the body moves past it.
Travel_By :: enum {
	Feet,  // feet and toes on the ground
	Hands, // hands on a ledge or a bar
}

// The velocity of a standing foot, or toe, seen from the hips' travel, for one frame.
@(private = "file")
Stand :: struct {
	frame:  int,
	v:      [2]f32, // the body's: the foot's turned round
	weight: f32,
}

// Give the clip root motion from its feet, or its hands. Returns its speed over the clip,
// metres a second, and the share of the frames one was down; false, and nothing changed,
// without such bones or without one ever standing.
clip_travel :: proc(c: ^Clip, by := Travel_By.Feet) -> (speed, down: f32, ok: bool) {
	feet, hands := [4]string{"LeftToeBase", "RightToeBase", "LeftFoot", "RightFoot"}, [2]string{"LeftHand", "RightHand"}
	nb, nf := len(c.bones), c.frame_count
	if nf < 4 do return
	stands := make([dynamic]Stand, context.temp_allocator)
	seen := make([]bool, nf, context.temp_allocator)
	for name in (feet[:] if by == .Feet else hands[:]) {
		b := find_clip_bone(c^, name)
		if b < 0 do continue
		at :: proc(c: ^Clip, nb, f, b: int) -> [3]f32 {
			r := c.root_motion[f]
			return c.frames[f * nb + b].t + {r.x, 0, r.z}
		}
		// A foot stands at its lowest. A hand holds on where it is most of the time: on its way
		// to the next hold it may go over the ledge or drop under it.
		heights := make([]f32, nf, context.temp_allocator)
		for &h, f in heights do h = c.frames[f * nb + b].t.y
		slice.sort(heights)
		low := heights[0] if by == .Feet else heights[nf / 2]
		for f in 0 ..< nf - 1 {
			p, q := at(c, nb, f, b), at(c, nb, f + 1, b)
			v := (q - p) * c.fps
			h := abs((p.y + q.y) * 0.5 - low)
			if h > TRAVEL_DOWN || abs(v.y) > TRAVEL_RISE do continue
			append(&stands, Stand{f, {-v.x, -v.z}, (1 - h / TRAVEL_DOWN) * (1 - abs(v.y) / TRAVEL_RISE)})
			seen[f] = true
		}
	}
	if len(stands) == 0 do return
	for s in seen do if s do down += 1 / f32(nf - 1)

	// One steady velocity, for a loop: the point the standing velocities crowd round.
	middle :: proc(stands: []Stand) -> [2]f32 {
		m: [2]f32
		for axis in 0 ..< 2 {
			switch axis {
			case 0: slice.sort_by(stands, proc(a, b: Stand) -> bool {return a.v.x < b.v.x})
			case 1: slice.sort_by(stands, proc(a, b: Stand) -> bool {return a.v.y < b.v.y})
			}
			total, sum: f32
			for s in stands do total += s.weight
			for s in stands {
				sum += s.weight
				if sum >= total * 0.5 {
					m[axis] = s.v[axis]
					break
				}
			}
		}
		// The mean of those near the median: finer than one frame's difference.
		reach := max(linalg.length(m) * 0.35, 0.25)
		mean: [2]f32
		total: f32
		for s in stands do if linalg.length(s.v - m) < reach {
			mean += s.v * s.weight
			total += s.weight
		}
		return mean / total if total > 0 else m
	}
	steady := middle(stands[:])

	slide, weights: f32
	for st in stands {
		slide += linalg.length(st.v - steady) * st.weight
		weights += st.weight
	}

	v := make([][2]f32, nf, context.temp_allocator)
	if c.loop == .Loops && slide <= linalg.length(steady) * TRAVEL_STEADY * weights {
		for &x in v do x = steady
	} else {
		// From moment to moment: what stands, the gaps filled between, smoothed. A foot that
		// swings low over the ground looks like one that stands, but goes the other way: only
		// what slides back as fast as any counts. A loop carries on from its last frame to its
		// first; the two are the same pose.
		way := linalg.normalize0(steady)
		most := make([]f32, nf, context.temp_allocator)
		for &m in most do m = min(f32)
		for s in stands do most[s.frame] = max(most[s.frame], linalg.dot(s.v, way))
		n := make([]f32, nf, context.temp_allocator)
		for s in stands do if linalg.dot(s.v, way) > most[s.frame] - TRAVEL_ALIKE {
			v[s.frame] += s.v * s.weight
			n[s.frame] += s.weight
		}
		round := c.loop == .Loops
		cycle := nf - 1
		at :: proc(f, cycle: int, round: bool) -> int {return (f %% cycle) if round else clamp(f, 0, cycle - 1)}
		for f in 0 ..< cycle do if n[f] > 0 do v[f] /= n[f]
		raw := make([][2]f32, nf, context.temp_allocator)
		for f in 0 ..< cycle {
			raw[f] = v[f]
			if n[f] > 0 do continue
			back, ahead := 1, 1
			for back < cycle && n[at(f - back, cycle, round)] <= 0 do back += 1
			for ahead < cycle && n[at(f + ahead, cycle, round)] <= 0 do ahead += 1
			p, q := at(f - back, cycle, round), at(f + ahead, cycle, round)
			switch {
			case n[p] <= 0: raw[f] = v[q]
			case n[q] <= 0: raw[f] = v[p]
			case:           raw[f] = linalg.lerp(v[p], v[q], f32(back) / f32(back + ahead))
			}
		}
		w := max(int(TRAVEL_SMOOTH * c.fps * 0.5), 1)
		for f in 0 ..< cycle {
			sum: [2]f32
			for g in f - w ..= f + w do sum += raw[at(g, cycle, round)]
			v[f] = sum / f32(2 * w + 1)
		}
	}
	at: [2]f32
	for f in 0 ..< nf {
		c.root_motion[f] += {at.x, 0, at.y}
		at += v[f] / c.fps
	}
	end := c.root_motion[nf - 1]
	return math.sqrt(end.x * end.x + end.z * end.z) / clip_duration(c^), down, true
}
