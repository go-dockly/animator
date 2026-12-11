package main

import (
	"bufio"
	"fmt"
	"os"
	"path/filepath"
	"regexp"
	"sort"
	"strconv"
	"strings"
)

// A move of one file, paths relative to the dataset folder (FBX/02_01.fbx).
type move struct {
	old, new, desc string
}

// Files that were named by hand in the sandbox before this tool: they keep their
// name and only move into a folder.
var handNamed = map[string]string{
	"inspect_engine":    "work",
	"jump_up_straight":  "jump",
	"swing_pole":        "climb",
	"walk_across_roof":  "climb",
	"walk_around_attic": "climb",
	"walk_forward":      "locomotion/walk",
}

var (
	reSubject = regexp.MustCompile(`^Subject #(\d+)`)
	reTrial   = regexp.MustCompile(`^(\d+)_(\d+)\t(.*)$`)
	reNumber  = regexp.MustCompile(`^(\d+)_(\d+)$`)
	reName    = regexp.MustCompile(`^[a-z0-9_]+$`)
)

// readIndex reads cgspeed's cmu-mocap-index-text.txt: trial id -> description.
func readIndex(path string) (map[string]string, error) {
	f, err := os.Open(path)
	if err != nil {
		return nil, err
	}
	defer f.Close()
	desc := map[string]string{}
	sc := bufio.NewScanner(f)
	for sc.Scan() {
		if m := reTrial.FindStringSubmatch(strings.TrimRight(sc.Text(), "\r")); m != nil {
			desc[m[1]+"_"+m[2]] = strings.TrimSpace(m[3])
		}
	}
	return desc, sc.Err()
}

type trial struct {
	id              string
	subject, number int
}

// makePlan names every numbered FBX file directly in fbxDir.
func makePlan(desc map[string]string, fbxDir string) ([]move, error) {
	entries, err := os.ReadDir(fbxDir)
	if err != nil {
		return nil, err
	}
	var trials []trial
	var moves []move
	taken := map[string]bool{}
	for _, e := range entries {
		stem, ok := strings.CutSuffix(e.Name(), ".fbx")
		if e.IsDir() || !ok {
			continue
		}
		if m := reNumber.FindStringSubmatch(stem); m != nil {
			s, _ := strconv.Atoi(m[1])
			n, _ := strconv.Atoi(m[2])
			trials = append(trials, trial{stem, s, n})
		} else if folder, ok := handNamed[stem]; ok {
			taken[stem] = true
			moves = append(moves, move{"FBX/" + e.Name(), "FBX/" + folder + "/" + e.Name(), "named by hand"})
		}
	}
	sort.Slice(trials, func(i, j int) bool {
		if trials[i].subject != trials[j].subject {
			return trials[i].subject < trials[j].subject
		}
		return trials[i].number < trials[j].number
	})

	// Group trials by name; repeats are numbered afterwards.
	type key struct{ name, role string }
	groups := map[key][]trial{}
	var order []key
	final := map[string]string{}
	base := map[string]string{} // trial id -> name before numbering, for the folder
	for _, t := range trials {
		d := desc[t.id]
		var n named
		if d != "" {
			if n, err = baseName(t.subject, d); err != nil {
				return nil, err
			}
		} else {
			n.name = subjectTopic[t.subject]
		}
		if n.name == "" { // nothing known anywhere: keep the id, sort it by eye
			final[t.id] = "unknown_" + t.id
			base[t.id] = "unknown"
			continue
		}
		base[t.id] = n.name
		k := key{n.name, n.role}
		if groups[k] == nil {
			order = append(order, k)
		}
		groups[k] = append(groups[k], t)
	}
	// The two halves of a two-person take share a number and sort side by side:
	// pair_pull_resist_1_a, pair_pull_resist_1_b. Repeats are zero padded so they sort.
	for _, k := range order {
		ts := groups[k]
		tail := ""
		if k.role != "" {
			tail = "_" + k.role
		}
		if len(ts) == 1 && !taken[k.name+tail] {
			final[ts[0].id] = k.name + tail
			continue
		}
		width := 1
		if len(ts) >= 100 {
			width = 3
		} else if len(ts) >= 10 {
			width = 2
		}
		n := 0
		for _, t := range ts {
			n++
			for taken[fmt.Sprintf("%s_%0*d%s", k.name, width, n, tail)] {
				n++
			}
			final[t.id] = fmt.Sprintf("%s_%0*d%s", k.name, width, n, tail)
		}
	}

	seen := map[string]bool{}
	for s := range taken {
		seen[s] = true
	}
	for _, t := range trials {
		name := final[t.id]
		if seen[name] {
			return nil, fmt.Errorf("two files named %s", name)
		}
		seen[name] = true
		if !reName.MatchString(name) {
			return nil, fmt.Errorf("bad name %q", name)
		}
		folder := folderFor(t.subject, base[t.id])
		if folder == "" {
			return nil, fmt.Errorf("no folder for %s (%s)", name, t.id)
		}
		moves = append(moves, move{"FBX/" + t.id + ".fbx", "FBX/" + folder + "/" + name + ".fbx", desc[t.id]})
	}
	return moves, nil
}

func writePlan(path string, moves []move) error {
	var b strings.Builder
	b.WriteString("old\tnew\tdescription\n")
	for _, m := range moves {
		fmt.Fprintf(&b, "%s\t%s\t%s\n", m.old, m.new, m.desc)
	}
	return os.WriteFile(path, []byte(b.String()), 0o644)
}

func parsePlan(text string) ([]move, error) {
	var moves []move
	for i, line := range strings.Split(strings.TrimRight(text, "\n"), "\n") {
		if i == 0 {
			continue
		}
		f := strings.SplitN(strings.TrimRight(line, "\r"), "\t", 3)
		if len(f) < 2 {
			return nil, fmt.Errorf("plan line %d: %q", i+1, line)
		}
		m := move{old: filepath.ToSlash(f[0]), new: filepath.ToSlash(f[1])}
		if len(f) == 3 {
			m.desc = f[2]
		}
		moves = append(moves, m)
	}
	return moves, nil
}
