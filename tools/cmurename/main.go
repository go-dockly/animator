// cmurename sorts the numbered CMU FBX files into named clips in folders, the
// way go-dockly/animator names its clips (walk_drunk, run_turn_left_90, ...).
//
//	go run ./tools/cmurename .            rename FBX/02_01.fbx -> FBX/locomotion/walk/walk_001.fbx ...
//	go run ./tools/cmurename -n .         only print what would move
//	go run ./tools/cmurename -undo .      put everything back to the CMU numbers
//	go run ./tools/cmurename plan .       rebuild plan.tsv from the naming rules (on the numbered files)
//
// The moves come from plan.tsv (old path, new path, CMU description), built into
// the program. Every move is appended to _changes.log in the dataset folder in
// the animator sandbox's format, so each clip's CMU trial stays on record. Files
// already moved, renamed or trashed are skipped; nothing is ever overwritten.
package main

import (
	_ "embed"
	"flag"
	"fmt"
	"io/fs"
	"os"
	"path/filepath"
	"sort"
	"strings"
)

//go:embed plan.tsv
var embeddedPlan string

func main() {
	if len(os.Args) > 1 && os.Args[1] == "plan" {
		planCmd(os.Args[2:])
		return
	}
	dry := flag.Bool("n", false, "dry run: print the moves, change nothing")
	undo := flag.Bool("undo", false, "move everything back to the CMU numbers")
	planFile := flag.String("plan", "", "use this plan.tsv instead of the built-in one")
	flag.Usage = func() {
		fmt.Fprintln(os.Stderr, "usage: cmurename [-n] [-undo] [-plan FILE] DATASET_DIR\n       cmurename plan [-index FILE] [-o FILE] DATASET_DIR")
		flag.PrintDefaults()
	}
	flag.Parse()
	if flag.NArg() != 1 {
		flag.Usage()
		os.Exit(2)
	}
	text := embeddedPlan
	if *planFile != "" {
		b, err := os.ReadFile(*planFile)
		check(err)
		text = string(b)
	}
	moves, err := parsePlan(text)
	check(err)
	check(apply(flag.Arg(0), moves, *dry, *undo))
}

func planCmd(args []string) {
	fl := flag.NewFlagSet("plan", flag.ExitOnError)
	index := fl.String("index", "tools/cmurename/cmu-mocap-index-text.txt", "cgspeed's CMU index")
	out := fl.String("o", "tools/cmurename/plan.tsv", "where to write the plan")
	fl.Parse(args)
	if fl.NArg() != 1 {
		fmt.Fprintln(os.Stderr, "usage: cmurename plan [-index FILE] [-o FILE] DATASET_DIR")
		os.Exit(2)
	}
	desc, err := readIndex(*index)
	check(err)
	moves, err := makePlan(desc, filepath.Join(fl.Arg(0), "FBX"))
	check(err)
	check(writePlan(*out, moves))
	folders := map[string]int{}
	for _, m := range moves {
		folders[filepath.Dir(m.new)]++
	}
	fmt.Printf("%d files into %d folders -> %s\n", len(moves), len(folders), *out)
}

func apply(dir string, moves []move, dry, undo bool) error {
	var todo []move
	skipped := 0
	for _, m := range moves {
		if undo {
			m.old, m.new = m.new, m.old
		}
		if !exists(filepath.Join(dir, m.old)) {
			skipped++
			continue
		}
		if exists(filepath.Join(dir, m.new)) {
			return fmt.Errorf("stop: %s already exists (nothing moved)", m.new)
		}
		todo = append(todo, m)
	}
	if dry {
		for _, m := range todo {
			fmt.Printf("%s -> %s\n", m.old, m.new)
		}
		fmt.Printf("would move %d, skip %d (not there: already moved, renamed or trashed)\n", len(todo), skipped)
		return nil
	}

	log, err := os.OpenFile(filepath.Join(dir, "_changes.log"), os.O_APPEND|os.O_CREATE|os.O_WRONLY, 0o644)
	if err != nil {
		return err
	}
	defer log.Close()
	what := "rename"
	if undo {
		what = "undo"
	}
	for _, m := range todo {
		dst := filepath.Join(dir, m.new)
		if err := os.MkdirAll(filepath.Dir(dst), 0o755); err != nil {
			return err
		}
		if err := os.Rename(filepath.Join(dir, m.old), dst); err != nil {
			return err
		}
		if _, err := fmt.Fprintf(log, "%s\t%s\t%s\n", what, m.old, m.new); err != nil {
			return err
		}
	}
	if undo {
		removeEmptyDirs(filepath.Join(dir, "FBX"))
	}
	fmt.Printf("moved %d, skipped %d (not there: already moved, renamed or trashed)\n", len(todo), skipped)
	return nil
}

// removeEmptyDirs drops folders left empty by -undo, deepest first. A folder
// holding nothing but Finder's .DS_Store counts as empty.
func removeEmptyDirs(root string) {
	var dirs []string
	filepath.WalkDir(root, func(p string, d fs.DirEntry, err error) error {
		if err == nil && d.IsDir() && p != root {
			dirs = append(dirs, p)
		}
		return nil
	})
	sort.Slice(dirs, func(i, j int) bool {
		return strings.Count(dirs[i], string(os.PathSeparator)) > strings.Count(dirs[j], string(os.PathSeparator))
	})
	for _, d := range dirs {
		entries, _ := os.ReadDir(d)
		if len(entries) == 1 && entries[0].Name() == ".DS_Store" {
			os.Remove(filepath.Join(d, ".DS_Store"))
			entries = nil
		}
		if len(entries) == 0 {
			os.Remove(d)
		}
	}
}

func exists(p string) bool {
	_, err := os.Stat(p)
	return err == nil
}

func check(err error) {
	if err != nil {
		fmt.Fprintln(os.Stderr, "cmurename:", err)
		os.Exit(1)
	}
}
