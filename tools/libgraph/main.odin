// libgraph: which clips can follow which, across whole mocap libraries.
//
//	odin run tools/libgraph -o:speed -- assets/game_ready assets/CMU assets/rokoko assets/mixamo_todo
//	odin run tools/libgraph -o:speed -- -out=libgraph -good=10 -max=200 assets/CMU
//
// Every take of every .fbx under the given folders is loaded (fbxclip), retargeted
// onto the model (assets/glb/player.glb) and described at its first and last frame by
// anim.describe_at: where the feet, hands and head are around the hips, how fast the
// hips and feet move, which way the body faces. The cost of following clip A with clip
// B is anim.desc_cost of A's end against B's start, centimetres of mismatch. The
// descriptor, the cost and their calibration live in anim/describe.odin, shared with
// tools/chaincheck, which measures every seam a chain plays the same way: use libgraph
// to find candidates and gaps across a library, then check chains with chaincheck.
//
// Writes into -out (default libgraph/):
//   report.txt  summary: stances, the connected core, dead ends, unreachable clips,
//               clips to fix (facing, long takes), per source
//   clips.tsv   one row per clip: features summary, degree, best next and previous
//   edges.tsv   every pair with cost below -keep (default 2 x -good), cheapest first
//
// An edge is "good" below -good centimetres (default anim.DESC_GOOD, 25): what a
// 0.15 - 0.3 s crossfade with "align" hides. The graph analysis (strongly connected
// components, dead ends) uses good edges only.
package libgraph

import "core:fmt"
import "core:math"
import "core:math/linalg"
import "core:os"
import "core:slice"
import "core:strconv"
import "core:strings"
import "core:time"
import rl "vendor:raylib"

import anim "../../anim"
import "../../fbxclip"

// The descriptor, its bones, stances and the join cost live in package anim
// (describe.odin), shared with chaincheck's seam check.
Desc :: anim.Desc
Stance :: anim.Stance
STANCE_NAMES := anim.STANCE_NAMES

Clip_Info :: struct {
	id:       string, // source-relative path without extension, plus "#take" for extra takes
	source:   string, // the folder given on the command line
	duration: f32,
	loops:    bool,
	tpose:    int,    // leading T-pose frames fbxclip cut off
	travel:   [3]f32, // root motion over the clip, metres
	start:    Desc,
	end:      Desc,
	s_stance: Stance,
	e_stance: Stance,
	turn:     f32,    // end facing - start facing, degrees, -180 .. 180
	// filled by the graph pass
	out_good: int,
	in_good:  int,
	scc:      int,
	next:     [3]Edge,
	prev:     [3]Edge,
}

Edge :: struct {
	other: int,
	cost:  f32,
}

Failure :: struct {
	path, err: string,
}

main :: proc() {
	model_path := "assets/glb/player.glb"
	units: f32 = 100
	out_dir := "libgraph"
	good: f32 = anim.DESC_GOOD
	keep: f32 = -1
	max_files := -1
	roots := make([dynamic]string)
	for arg in os.args[1:] {
		key, _, value := strings.partition(arg, "=")
		switch key {
		case "-model": model_path = value
		case "-units": units, _ = strconv.parse_f32(value)
		case "-out":   out_dir = value
		case "-good":  good, _ = strconv.parse_f32(value)
		case "-keep":  keep, _ = strconv.parse_f32(value)
		case "-max":   max_files, _ = strconv.parse_int(value)
		case:
			if strings.has_prefix(arg, "-") {
				fmt.eprintfln("unknown argument %s (use -model= -units= -out= -good= -keep= -max= FOLDER...)", arg)
				os.exit(2)
			}
			append(&roots, strings.trim_right(arg, "/\\"))
		}
	}
	if keep < 0 do keep = 2 * good
	if len(roots) == 0 {
		fmt.eprintln("usage: libgraph [-model=] [-units=] [-out=] [-good=cm] [-keep=cm] [-max=files] FOLDER...")
		os.exit(2)
	}

	rl.SetTraceLogLevel(.WARNING)
	rl.SetConfigFlags({.WINDOW_HIDDEN})
	rl.InitWindow(64, 64, "libgraph")
	defer rl.CloseWindow()
	model := rl.LoadModel(strings.clone_to_cstring(model_path))
	if model.skeleton.boneCount == 0 {
		fmt.eprintfln("%s: no skeleton", model_path)
		os.exit(1)
	}
	bones, missing := anim.desc_bones(model)
	if missing != "" {
		fmt.eprintfln("%s: no bone %s", model_path, missing)
		os.exit(1)
	}

	clips := make([dynamic]Clip_Info)
	failures := make([dynamic]Failure)
	stand_h: f32 = 0 // standing hips height, from the model's bind pose (set from the first retarget)
	t0 := time.now()
	files_seen := 0
	for root in roots {
		files := rl.LoadDirectoryFilesEx(strings.clone_to_cstring(root, context.temp_allocator), ".fbx", true)
		paths := make([]string, files.count)
		for i in 0 ..< files.count do paths[i] = strings.clone(string(files.paths[i]))
		rl.UnloadDirectoryFiles(files)
		slice.sort(paths)
		for path in paths {
			if max_files >= 0 && files_seen >= max_files do break
			files_seen += 1
			rel := path[len(root):]
			rel = strings.trim_left(rel, "/\\")
			if k := strings.last_index_byte(rel, '.'); k > 0 do rel = rel[:k]
			if strings.has_prefix(rel, "_") || strings.contains(rel, "/_") do continue // _review, _trash ...
			take, takes := 0, 1
			for take < takes {
				clip, info, err, ok := fbxclip.load(path, rel, take)
				takes = max(info.takes, 1)
				id := rel if take == 0 else fmt.aprintf("%s#%d", rel, take)
				take += 1
				if !ok {
					append(&failures, Failure{path = fmt.aprintf("%s#%d", path, take - 1), err = strings.clone(err)})
					continue
				}
				defer anim.clip_destroy(&clip)
				if info.still || clip.frame_count < 2 do continue
				rt, rt_ok := anim.retarget(model, clip)
				if !rt_ok {
					append(&failures, Failure{path = strings.clone(path), err = "cannot retarget"})
					continue
				}
				defer anim.retarget_destroy(&rt)
				if stand_h == 0 do stand_h = anim.bind_hips_height(model, rt, bones, units)
				ci := describe(rt, bones, units, stand_h)
				ci.id = id
				ci.source = root
				ci.loops = info.loops
				ci.tpose = info.tpose
				append(&clips, ci)
			}
			free_all(context.temp_allocator)
			if files_seen % 100 == 0 {
				fmt.eprintfln("%d files, %d clips, %.0f s", files_seen, len(clips), time.duration_seconds(time.since(t0)))
			}
		}
	}
	load_s := time.duration_seconds(time.since(t0))
	fmt.eprintfln("described %d clips from %d files in %.0f s (%d failed)", len(clips), files_seen, load_s, len(failures))

	t1 := time.now()
	edges := connect(clips[:], good, keep)
	graph_s := time.duration_seconds(time.since(t1))
	fmt.eprintfln("%d pairs compared, %d kept, in %.2f s", len(clips) * len(clips), len(edges), graph_s)

	os.make_directory_all(out_dir)
	write_report(fmt.tprintf("%s/report.txt", out_dir), clips[:], edges[:], failures[:], roots[:], good, stand_h, f32(load_s))
	write_clips(fmt.tprintf("%s/clips.tsv", out_dir), clips[:])
	write_edges(fmt.tprintf("%s/edges.tsv", out_dir), clips[:], edges[:])
	fmt.eprintfln("wrote %s/report.txt, clips.tsv, edges.tsv", out_dir)
}

// --- describing a clip ------------------------------------------------------------

describe :: proc(rt: anim.Retarget, bones: anim.Desc_Bones, units: f32, stand_h: f32) -> (ci: Clip_Info) {
	n := int(rt.animation.keyframeCount)
	ci.duration = rt.duration
	if len(rt.root_motion) > 0 {
		root :: proc(rt: anim.Retarget, f: int, units: f32) -> [3]f32 {return linalg.mul(1 / rt.correction, rt.root_motion[f]) / units}
		ci.travel = root(rt, len(rt.root_motion) - 1, units) - root(rt, 0, units)
	}
	floor := anim.clip_floor(rt, bones, units)
	ci.start = anim.describe_at(rt, bones, units, 0, floor)
	ci.end = anim.describe_at(rt, bones, units, f32(n - 1), floor)
	ci.s_stance = anim.stance_of(ci.start.hips_h, stand_h)
	ci.e_stance = anim.stance_of(ci.end.hips_h, stand_h)
	ci.turn = math.to_degrees(anim.desc_turn(ci.start, ci.end))
	return
}

// --- the graph ----------------------------------------------------------------------

Pair :: struct {
	from, to: int,
	cost:     f32,
}

connect :: proc(clips: []Clip_Info, good, keep: f32) -> [dynamic]Pair {
	edges := make([dynamic]Pair)
	for &a in clips {
		for &e in a.next do e = {-1, max(f32)}
		for &e in a.prev do e = {-1, max(f32)}
	}
	for &a, i in clips {
		for &b, j in clips {
			if i == j do continue
			c := anim.desc_cost(a.end, b.start)
			if c < keep do append(&edges, Pair{i, j, c})
			if c < good {
				a.out_good += 1
				b.in_good += 1
			}
			insert_best(&a.next, j, c)
			insert_best(&b.prev, i, c)
		}
	}
	slice.sort_by(edges[:], proc(x, y: Pair) -> bool {return x.cost < y.cost})
	scc(clips, edges[:], good)
	return edges
}

insert_best :: proc(best: ^[3]Edge, other: int, c: f32) {
	if c >= best[2].cost do return
	k := 2
	for k > 0 && best[k - 1].cost > c {
		best[k] = best[k - 1]
		k -= 1
	}
	best[k] = {other, c}
}

// Tarjan's strongly connected components over the good edges; clips[i].scc numbers
// them, 0 being the largest.
scc :: proc(clips: []Clip_Info, edges: []Pair, good: f32) {
	n := len(clips)
	adj := make([][dynamic]int, n, context.temp_allocator)
	for e in edges do if e.cost < good do append(&adj[e.from], e.to)
	index := make([]int, n, context.temp_allocator)
	low := make([]int, n, context.temp_allocator)
	on := make([]bool, n, context.temp_allocator)
	comp := make([]int, n, context.temp_allocator)
	slice.fill(index, -1)
	stack := make([dynamic]int, context.temp_allocator)
	counter, ncomp := 0, 0
	// iterative DFS: (node, next edge position)
	Frame :: struct {
		v, i: int,
	}
	work := make([dynamic]Frame, context.temp_allocator)
	for s in 0 ..< n {
		if index[s] >= 0 do continue
		append(&work, Frame{s, 0})
		index[s], low[s] = counter, counter
		counter += 1
		append(&stack, s)
		on[s] = true
		for len(work) > 0 {
			top := &work[len(work) - 1]
			v := top.v
			if top.i < len(adj[v]) {
				w := adj[v][top.i]
				top.i += 1
				if index[w] < 0 {
					index[w], low[w] = counter, counter
					counter += 1
					append(&stack, w)
					on[w] = true
					append(&work, Frame{w, 0})
				} else if on[w] {
					low[v] = min(low[v], index[w])
				}
				continue
			}
			if low[v] == index[v] {
				for {
					w := pop(&stack)
					on[w] = false
					comp[w] = ncomp
					if w == v do break
				}
				ncomp += 1
			}
			pop(&work)
			if len(work) > 0 {
				u := work[len(work) - 1].v
				low[u] = min(low[u], low[v])
			}
		}
	}
	// renumber by size, largest first
	size := make([]int, ncomp, context.temp_allocator)
	for c in comp do size[c] += 1
	order := make([]int, ncomp, context.temp_allocator)
	for i in 0 ..< ncomp do order[i] = i
	Sorter :: struct {
		size: []int,
	}
	context.user_ptr = &Sorter{size}
	slice.sort_by(order, proc(a, b: int) -> bool {
		s := (^Sorter)(context.user_ptr).size
		return s[a] > s[b] || (s[a] == s[b] && a < b)
	})
	rank := make([]int, ncomp, context.temp_allocator)
	for c, r in order do rank[c] = r
	for &ci, i in clips do ci.scc = rank[comp[i]]
}

// --- output -------------------------------------------------------------------------


write_report :: proc(path: string, clips: []Clip_Info, edges: []Pair, failures: []Failure, roots: []string, good, stand_h, load_s: f32) {
	b := strings.builder_make()
	defer strings.builder_destroy(&b)
	n := len(clips)
	fmt.sbprintfln(&b, "libgraph: %d clips from %v, described in %.0f s", n, roots, load_s)
	fmt.sbprintfln(&b, "good edge: below %.0f cm of mismatch; standing hips height %.2f m\n", good, stand_h)

	// per source
	fmt.sbprintln(&b, "== sources")
	fmt.sbprintfln(&b, "  %-24s %6s %8s %8s %8s %8s %8s", "source", "clips", "in core", "no exit", "no entry", "loops", "T-pose")
	fmt.sbprintln(&b, "  (T-pose: clips that started with a calibration T-pose, cut off when loading)")
	core_n := 0
	for c in clips do if c.scc == 0 do core_n += 1
	for root in roots {
		total, core, dead, unreach, loops, tposed := 0, 0, 0, 0, 0, 0
		for c in clips do if c.source == root {
			total += 1
			if c.scc == 0 do core += 1
			if c.out_good == 0 do dead += 1
			if c.in_good == 0 do unreach += 1
			if c.loops do loops += 1
			if c.tpose > 0 do tposed += 1
		}
		fmt.sbprintfln(&b, "  %-24s %6d %7d%% %7d%% %7d%% %7d%% %7d%%", root, total, pct(core, total), pct(dead, total), pct(unreach, total), pct(loops, total), pct(tposed, total))
	}
	good_edges := 0
	for e in edges do if e.cost < good do good_edges += 1
	fmt.sbprintfln(&b, "\n  %d good edges (%.1f per clip). The core (largest set of clips that can all reach", good_edges, f32(good_edges) / f32(max(n, 1)))
	fmt.sbprintfln(&b, "  each other through good edges) holds %d clips (%d%%).", core_n, pct(core_n, n))
	sizes := make(map[int]int, context.temp_allocator)
	for c in clips do sizes[c.scc] += 1
	islands, singles := 0, 0
	for k, v in sizes do if k != 0 {
		if v > 1 do islands += 1
		else do singles += 1
	}
	fmt.sbprintfln(&b, "  Outside it: %d smaller islands, %d clips that connect to nothing both ways.\n", islands, singles)

	// stances
	fmt.sbprintln(&b, "== stances (start -> end, by hips height)")
	m: [Stance][Stance]int
	for c in clips do m[c.s_stance][c.e_stance] += 1
	fmt.sbprintf(&b, "  %-12s", "start \\ end")
	for s in Stance do fmt.sbprintf(&b, " %8s", STANCE_NAMES[s])
	fmt.sbprintln(&b)
	for s in Stance {
		fmt.sbprintf(&b, "  %-12s", STANCE_NAMES[s])
		for e in Stance do fmt.sbprintf(&b, " %8d", m[s][e])
		fmt.sbprintln(&b)
	}
	fmt.sbprintln(&b, "  Off the diagonal are the bridges: clips that change stance (lie down, get up ...).")
	fmt.sbprintln(&b, "  Bridges per stance pair, best few:")
	for s in Stance do for e in Stance do if s != e && m[s][e] > 0 {
		names := make([dynamic]string, context.temp_allocator)
		for c in clips do if c.s_stance == s && c.e_stance == e && len(names) < 6 do append(&names, c.id)
		fmt.sbprintfln(&b, "    %s -> %s (%d): %s", STANCE_NAMES[s], STANCE_NAMES[e], m[s][e], strings.join(names[:], ", ", context.temp_allocator))
	}
	for s in Stance do for e in Stance do if s != e && m[s][e] == 0 {
		fmt.sbprintfln(&b, "    %s -> %s: NONE", STANCE_NAMES[s], STANCE_NAMES[e])
	}

	// clips to fix
	fmt.sbprintln(&b, "\n== clips that start turned away from +Z (more than 60 degrees) and that nothing leads into")
	off, turned := 0, 0
	for c in clips do if abs(math.to_degrees(c.start.facing)) > 60 {
		turned += 1
		if c.in_good == 0 do off += 1
	}
	fmt.sbprintfln(&b, "  %d of %d start turned; %d of those have a clip that ends facing the same way (like", turned, n, turned - off)
	fmt.sbprintfln(&b, "  stand_unarmed_to_ladder, which turns to the ladder). The other %d can't be reached: turn them at conversion.", off)
	shown := 0
	for c in clips do if abs(math.to_degrees(c.start.facing)) > 60 && c.in_good == 0 && shown < 15 {
		fmt.sbprintfln(&b, "    %-50s starts at %4.0f deg", c.id, math.to_degrees(c.start.facing))
		shown += 1
	}
	fmt.sbprintln(&b, "\n== long takes (over 12 s): several actions in one file; cut them")
	long := 0
	total_long: f32 = 0
	for c in clips do if c.duration > 12 {
		long += 1
		total_long += c.duration
	}
	fmt.sbprintfln(&b, "  %d clips, %.0f minutes in all", long, total_long / 60)

	// best connected and dead ends, among non-loops and loops
	fmt.sbprintln(&b, "\n== hubs: clips the most others can follow")
	idx := make([]int, n, context.temp_allocator)
	for i in 0 ..< n do idx[i] = i
	all := clips
	context.user_ptr = &all
	slice.sort_by(idx, proc(a, b: int) -> bool {
		cs := (^[]Clip_Info)(context.user_ptr)^
		return cs[a].in_good > cs[b].in_good
	})
	for i in idx[:min(12, n)] do fmt.sbprintfln(&b, "  %4d in %4d out  %s", clips[i].in_good, clips[i].out_good, clips[i].id)

	if len(failures) > 0 {
		fmt.sbprintfln(&b, "\n== failed to load (%d)", len(failures))
		for f in failures[:min(20, len(failures))] do fmt.sbprintfln(&b, "  %s: %s", f.path, f.err)
	}
	if err := os.write_entire_file(path, transmute([]u8)strings.to_string(b)); err != nil do fmt.eprintfln("%s: %v", path, err)
}

pct :: proc(a, b: int) -> int {return 0 if b == 0 else int(math.round(100 * f32(a) / f32(b)))}

write_clips :: proc(path: string, clips: []Clip_Info) {
	b := strings.builder_make()
	defer strings.builder_destroy(&b)
	fmt.sbprintln(&b, "id\tsource\tseconds\tloops\tstart\tend\tstart_yaw\tturn\ttravel_m\ttravel_right_m\ttravel_fwd_m\tin\tout\tcore\tnext1\tcost1\tnext2\tcost2\tnext3\tcost3\tprev1\tcost1")
	for c in clips {
		// travel_right: the character's right is -X when it faces +Z
		fmt.sbprintf(&b, "%s\t%s\t%.2f\t%v\t%s\t%s\t%.0f\t%.0f\t%.2f\t%.2f\t%.2f\t%d\t%d\t%v", c.id, c.source, c.duration, c.loops,
			STANCE_NAMES[c.s_stance], STANCE_NAMES[c.e_stance], math.to_degrees(c.start.facing), c.turn, linalg.length(c.travel.xz), -c.travel.x, c.travel.z, c.in_good, c.out_good, c.scc == 0)
		for e in c.next do fmt.sbprintf(&b, "\t%s\t%.1f", clips[e.other].id if e.other >= 0 else "", e.cost)
		e := c.prev[0]
		fmt.sbprintfln(&b, "\t%s\t%.1f", clips[e.other].id if e.other >= 0 else "", e.cost)
	}
	if err := os.write_entire_file(path, transmute([]u8)strings.to_string(b)); err != nil do fmt.eprintfln("%s: %v", path, err)
}

write_edges :: proc(path: string, clips: []Clip_Info, edges: []Pair) {
	b := strings.builder_make()
	defer strings.builder_destroy(&b)
	fmt.sbprintln(&b, "from\tto\tcost_cm")
	for e in edges do fmt.sbprintfln(&b, "%s\t%s\t%.1f", clips[e.from].id, clips[e.to].id, e.cost)
	if err := os.write_entire_file(path, transmute([]u8)strings.to_string(b)); err != nil do fmt.eprintfln("%s: %v", path, err)
}
