// libsort builds the game library from assets/plan/library.tsv: it renames the
// game_ready clips to the naming grammar and copies the dataset clips that fill
// a slot into assets/game_ready under their slot names. chains.json follows the
// renames.
//
//	go run ./tools/libsort -n      only print what would change
//	go run ./tools/libsort         rename and copy, then rewrite chains.json
//	go run ./tools/libsort -undo   put everything back
//
// Run it from the repo root. Nothing is ever overwritten, and the datasets are
// only read: a copy leaves its source in place, so archive the dataset folders
// once you are happy with the result. Rows already done are skipped, so it is
// safe to run again. -undo deletes a copy only while its source still exists,
// so it never loses a clip whose dataset has been archived.
//
// library.tsv columns: name, action (rename | copy), source (repo-relative
// path), slot (from slots.tsv, or "-"), note. The name is the file name in
// assets/game_ready without ".fbx".
package main

import (
	"bufio"
	"bytes"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"regexp"
	"sort"
	"strings"
)

const (
	libDir     = "assets/game_ready"
	manifest   = "assets/plan/library.tsv"
	chainsFile = "assets/chains.json"
)

// stance_weapon_action[...]: lowercase words joined by '_', at least three.
var grammar = regexp.MustCompile(`^[a-z0-9]+_[a-z0-9]+(_[a-z0-9]+)+$`)

type row struct {
	line                       int
	name, action, source, slot string
}

func (r row) dest() string { return filepath.Join(libDir, r.name+".fbx") }

func main() {
	dry := flag.Bool("n", false, "dry run: print what would change, change nothing")
	undo := flag.Bool("undo", false, "put everything back")
	file := flag.String("manifest", manifest, "the library table")
	flag.Usage = func() {
		fmt.Fprintln(os.Stderr, "usage: libsort [-n] [-undo] [-manifest FILE]   (run from the repo root)")
		flag.PrintDefaults()
	}
	flag.Parse()
	rows, err := read(*file)
	if err == nil {
		err = check(rows, *undo)
	}
	if err != nil {
		fmt.Fprintln(os.Stderr, "libsort:", err)
		os.Exit(1)
	}
	if *undo {
		err = runUndo(rows, *dry)
	} else {
		err = run(rows, *dry)
	}
	if err != nil {
		fmt.Fprintln(os.Stderr, "libsort:", err)
		os.Exit(1)
	}
}

func read(path string) ([]row, error) {
	f, err := os.Open(path)
	if err != nil {
		return nil, err
	}
	defer f.Close()
	var rows []row
	sc := bufio.NewScanner(f)
	for n := 1; sc.Scan(); n++ {
		line := sc.Text()
		if n == 1 || strings.TrimSpace(line) == "" || strings.HasPrefix(line, "#") {
			continue
		}
		c := strings.Split(line, "\t")
		if len(c) < 4 {
			return nil, fmt.Errorf("%s:%d: want name, action, source, slot, note", path, n)
		}
		rows = append(rows, row{line: n, name: c[0], action: c[1], source: c[2], slot: c[3]})
	}
	return rows, sc.Err()
}

// check: names follow the grammar and are unique, actions are known, no source is used twice.
func check(rows []row, undo bool) error {
	var problems []string
	names := map[string]int{}
	sources := map[string]int{}
	for _, r := range rows {
		if !grammar.MatchString(r.name) {
			problems = append(problems, fmt.Sprintf("line %d: %q doesn't follow stance_weapon_action", r.line, r.name))
		}
		if l, ok := names[r.name]; ok {
			problems = append(problems, fmt.Sprintf("line %d: %q is already the name on line %d", r.line, r.name, l))
		}
		names[r.name] = r.line
		if r.action != "rename" && r.action != "copy" {
			problems = append(problems, fmt.Sprintf("line %d: action %q (want rename or copy)", r.line, r.action))
		}
		if r.action == "rename" && filepath.Dir(r.source) != libDir {
			problems = append(problems, fmt.Sprintf("line %d: rename only within %s, not %s", r.line, libDir, r.source))
		}
		if l, ok := sources[r.source]; ok {
			problems = append(problems, fmt.Sprintf("line %d: %s is already used on line %d", r.line, r.source, l))
		}
		sources[r.source] = r.line
	}
	if len(problems) > 0 {
		return errors.New("library.tsv:\n  " + strings.Join(problems, "\n  "))
	}
	return nil
}

func exists(p string) bool { _, err := os.Stat(p); return err == nil }

func run(rows []row, dry bool) error {
	// A rename whose target is another row's source (a -> b while b -> c) goes
	// through a temporary name first, so nothing is overwritten on the way.
	srcs := map[string]bool{}
	for _, r := range rows {
		srcs[r.source] = true
	}
	done, todo, missing := 0, 0, 0
	type step struct{ from, to string }
	var later []step
	renames := map[string]string{}
	for _, r := range rows {
		if r.action != "rename" {
			continue
		}
		old := strings.TrimSuffix(filepath.Base(r.source), ".fbx")
		renames[old] = r.name
		if r.source == r.dest() {
			continue
		}
		switch {
		case exists(r.dest()) && !exists(r.source):
			done++
		case !exists(r.source):
			fmt.Printf("missing  %s\n", r.source)
			missing++
		case exists(r.dest()) && !srcs[r.dest()]:
			return fmt.Errorf("%s exists already: won't overwrite it with %s", r.dest(), r.source)
		default:
			todo++
			fmt.Printf("rename   %s -> %s\n", r.source, r.dest())
			if dry {
				continue
			}
			tmp := r.dest() + ".libsort"
			if err := os.Rename(r.source, tmp); err != nil {
				return err
			}
			later = append(later, step{tmp, r.dest()})
		}
	}
	for _, s := range later {
		if exists(s.to) {
			return fmt.Errorf("%s exists already: %s is left next to it", s.to, s.from)
		}
		if err := os.Rename(s.from, s.to); err != nil {
			return err
		}
	}
	for _, r := range rows {
		if r.action != "copy" {
			continue
		}
		switch {
		case exists(r.dest()):
			done++
		case !exists(r.source):
			fmt.Printf("missing  %s\n", r.source)
			missing++
		default:
			todo++
			fmt.Printf("copy     %s -> %s\n", r.source, r.dest())
			if !dry {
				if err := copyFile(r.source, r.dest()); err != nil {
					return err
				}
			}
		}
	}
	changed, err := rewriteChains(renames, dry)
	if err != nil {
		return err
	}
	verb := map[bool]string{true: "would change", false: "changed"}[dry]
	fmt.Printf("\n%d files %s, %d already done, %d sources missing; %d clip references in %s %s\n",
		todo, verb, done, missing, changed, chainsFile, verb)
	if !dry && todo > 0 {
		fmt.Println("now: rm -rf assets/anims && odin run tools/fbx2anim -- assets/game_ready assets/anims")
	}
	if missing > 0 {
		return fmt.Errorf("%d sources missing (see above)", missing)
	}
	return nil
}

func runUndo(rows []row, dry bool) error {
	back := map[string]string{}
	undone, kept := 0, 0
	for _, r := range rows {
		switch r.action {
		case "copy":
			if !exists(r.dest()) {
				continue
			}
			if !exists(r.source) {
				fmt.Printf("keep     %s (its source %s is gone: archived?)\n", r.dest(), r.source)
				kept++
				continue
			}
			fmt.Printf("remove   %s\n", r.dest())
			undone++
			if !dry {
				if err := os.Remove(r.dest()); err != nil {
					return err
				}
			}
		case "rename":
			old := strings.TrimSuffix(filepath.Base(r.source), ".fbx")
			back[r.name] = old
			if r.source == r.dest() || !exists(r.dest()) || exists(r.source) {
				continue
			}
			fmt.Printf("rename   %s -> %s\n", r.dest(), r.source)
			undone++
			if !dry {
				if err := os.Rename(r.dest(), r.source); err != nil {
					return err
				}
			}
		}
	}
	changed, err := rewriteChains(back, dry)
	if err != nil {
		return err
	}
	fmt.Printf("\n%d undone, %d copies kept; %d clip references in %s\n", undone, kept, changed, chainsFile)
	return nil
}

func copyFile(from, to string) error {
	in, err := os.Open(from)
	if err != nil {
		return err
	}
	defer in.Close()
	out, err := os.OpenFile(to, os.O_WRONLY|os.O_CREATE|os.O_EXCL, 0o644)
	if err != nil {
		return err
	}
	if _, err := io.Copy(out, in); err != nil {
		out.Close()
		os.Remove(to)
		return err
	}
	return out.Close()
}

// rewriteChains renames clip references in chains.json and nothing else: the
// keys of the top-level "clips" object and the "from" and "legs" in it, "clip" values, the names in a "clip"
// pool (strings, or "name" in { "name", "weight" }). A chain or state that
// happens to share a clip's name keeps its name. The file's layout is kept:
// only those strings are replaced, in place.
func rewriteChains(renames map[string]string, dry bool) (int, error) {
	data, err := os.ReadFile(chainsFile)
	if errors.Is(err, os.ErrNotExist) {
		return 0, nil
	}
	if err != nil {
		return 0, err
	}
	spans, err := clipRefs(data)
	if err != nil {
		return 0, fmt.Errorf("%s: %w", chainsFile, err)
	}
	type edit struct {
		start, end int
		to         string
	}
	var edits []edit
	for _, s := range spans {
		if to, ok := renames[s.name]; ok && to != s.name {
			edits = append(edits, edit{s.start, s.end, to})
		}
	}
	if len(edits) == 0 || dry {
		return len(edits), nil
	}
	sort.Slice(edits, func(i, j int) bool { return edits[i].start > edits[j].start })
	for _, e := range edits {
		data = append(data[:e.start], append([]byte(`"`+e.to+`"`), data[e.end:]...)...)
	}
	if err := json.Unmarshal(blankComments(data), new(any)); err != nil {
		return 0, fmt.Errorf("%s: rewrite broke the JSON: %w", chainsFile, err)
	}
	return len(edits), os.WriteFile(chainsFile, data, 0o644)
}

type span struct {
	start, end int
	name       string
}

func clipRefs(data []byte) ([]span, error) {
	data = blankComments(data)
	dec := json.NewDecoder(bytes.NewReader(data))
	type frame struct {
		object bool
		key    string // the current key (objects), or the key this array is the value of
		inClip bool   // an array, or an object in an array, that is a "clip" pool
	}
	var stack []frame
	var spans []span
	expectKey := false
	push := func(object bool) {
		f := frame{object: object}
		if n := len(stack); n > 0 {
			p := stack[n-1]
			f.inClip = p.key == "clip" && p.object || p.inClip && !p.object
			if !p.object {
				f.key = p.key
			}
		}
		stack = append(stack, f)
	}
	for {
		tok, err := dec.Token()
		if err == io.EOF {
			return spans, nil
		}
		if err != nil {
			return nil, err
		}
		end := int(dec.InputOffset())
		switch t := tok.(type) {
		case json.Delim:
			switch t {
			case '{':
				push(true)
				expectKey = true
			case '[':
				push(false)
			case '}', ']':
				stack = stack[:len(stack)-1]
				if n := len(stack); n > 0 && stack[n-1].object {
					expectKey = true
				}
			}
			continue
		case string:
			f := &stack[len(stack)-1]
			start := end - len(t) - 2
			ok := start >= 0 && string(data[start:end]) == `"`+t+`"`
			ref := false
			if f.object && expectKey {
				f.key = t
				ref = len(stack) == 2 && stack[0].key == "clips" // a key of the top-level "clips" object
				expectKey = false
				if ref && ok {
					spans = append(spans, span{start, end, t})
				}
				continue
			}
			switch {
			case f.object && f.key == "clip":
				ref = true
			case len(stack) == 3 && stack[0].key == "clips" && (f.key == "from" || f.key == "legs"):
				ref = true // what a clip is made from
			case !f.object && f.inClip:
				ref = true
			case f.object && f.inClip && f.key == "name":
				ref = true
			}
			if ref && ok {
				spans = append(spans, span{start, end, t})
			}
		}
		if n := len(stack); n > 0 && stack[n-1].object {
			expectKey = true
		}
	}
}

// blankComments puts spaces in place of the // and /* */ comments chains.json has (it is
// JSON5), which encoding/json can't read. Everything else stays where it is, so offsets
// into the result are offsets into data.
func blankComments(data []byte) []byte {
	out := bytes.Clone(data)
	inString := false
	for i := 0; i < len(out); i++ {
		switch {
		case inString:
			if out[i] == '\\' {
				i++
			} else if out[i] == '"' {
				inString = false
			}
		case out[i] == '"':
			inString = true
		case out[i] == '/' && i+1 < len(out) && (out[i+1] == '/' || out[i+1] == '*'):
			end := "\n"
			if out[i+1] == '*' {
				end = "*/"
			}
			n := bytes.Index(out[i+2:], []byte(end))
			stop := len(out)
			if n >= 0 {
				stop = i + 2 + n
				if end == "*/" {
					stop += 2
				}
			}
			for ; i < stop; i++ {
				if out[i] != '\n' {
					out[i] = ' '
				}
			}
			i--
		}
	}
	return out
}
