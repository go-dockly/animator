package main

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

const chainsSample = `{
  "clips": {
    "climb_ladder": { "vertical_root_motion": true }
  },
  "chains": {
    "run_stop": {
      "start": "run",
      "states": {
        "run":   { "clip": ["run_1", { "name": "run_2", "weight": 2 }], "reroll": true,
                   "next": [ { "to": "brake", "on": "stop" } ] },
        "brake": { "clip": "run_stop", "next": [ { "to": "done", "on": "end" } ] },
        "climb": { "clip": "climb_ladder" }
      }
    }
  }
}`

// Only clip references change: the chain "run_stop" and the state "run" keep
// their names although clips of those names are renamed.
func TestRewriteChainsTouchesOnlyClips(t *testing.T) {
	dir := t.TempDir()
	wd, _ := os.Getwd()
	defer os.Chdir(wd)
	os.Chdir(dir)
	os.MkdirAll("assets", 0o755)
	os.WriteFile(chainsFile, []byte(chainsSample), 0o644)
	renames := map[string]string{
		"run_1": "stand_unarmed_run_fwd_1", "run_2": "stand_unarmed_run_fwd_2",
		"run_stop": "stand_unarmed_run_stop", "climb_ladder": "ladder_unarmed_climb_up", "run": "stand_unarmed_run_x",
	}
	n, err := rewriteChains(renames, false)
	if err != nil {
		t.Fatal(err)
	}
	if n != 5 {
		t.Errorf("%d references changed, want 5", n)
	}
	got, _ := os.ReadFile(chainsFile)
	s := string(got)
	for _, want := range []string{`"run_stop": {`, `"start": "run"`, `"run":   {`, `"clip": "stand_unarmed_run_stop"`,
		`"stand_unarmed_run_fwd_1"`, `{ "name": "stand_unarmed_run_fwd_2", "weight": 2 }`, `"ladder_unarmed_climb_up": { "vertical_root_motion": true }`,
		`"clip": "ladder_unarmed_climb_up"`, `"to": "brake"`} {
		if !strings.Contains(s, want) {
			t.Errorf("missing %s in\n%s", want, s)
		}
	}
	// and back
	back := map[string]string{}
	for k, v := range renames {
		back[v] = k
	}
	if _, err := rewriteChains(back, false); err != nil {
		t.Fatal(err)
	}
	if got, _ := os.ReadFile(chainsFile); string(got) != chainsSample {
		t.Errorf("undo didn't restore the file:\n%s", got)
	}
}

// The file is JSON5: comments stay, even with quotes in them, and what a clip is made from is
// a reference too.
func TestRewriteChainsKeepsComments(t *testing.T) {
	wd, _ := os.Getwd()
	defer os.Chdir(wd)
	os.Chdir(t.TempDir())
	os.MkdirAll("assets", 0o755)
	const before = `{
  // "walk" isn't renamed here, nor "run
  "clips": { "limp": { "from": "walk", "legs": "walk" /* "walk" */ } },
  "scenes": { "s": { "victim": { "clip": "walk", "from": "@walk" } } }, // http://walk
  "chains": { "walk": { "states": { "a": { "clip": "walk" } } } }
}`
	want := strings.NewReplacer(`"from": "walk"`, `"from": "stroll"`, `"legs": "walk"`, `"legs": "stroll"`, `"clip": "walk"`, `"clip": "stroll"`).Replace(before)
	os.WriteFile(chainsFile, []byte(before), 0o644)
	if n, err := rewriteChains(map[string]string{"walk": "stroll"}, false); err != nil || n != 4 {
		t.Fatalf("%d references changed, want 4: %v", n, err)
	}
	if got, _ := os.ReadFile(chainsFile); string(got) != want {
		t.Errorf("got\n%s\nwant\n%s", got, want)
	}
}

func TestRunRenamesCopiesAndUndoes(t *testing.T) {
	dir := t.TempDir()
	wd, _ := os.Getwd()
	defer os.Chdir(wd)
	os.Chdir(dir)
	os.MkdirAll(libDir, 0o755)
	os.MkdirAll("assets/mixamo_todo", 0o755)
	os.WriteFile(filepath.Join(libDir, "a.fbx"), []byte("A"), 0o644)
	os.WriteFile(filepath.Join(libDir, "b.fbx"), []byte("B"), 0o644)
	os.WriteFile("assets/mixamo_todo/Crouch_Idle.fbx", []byte("C"), 0o644)
	os.WriteFile(chainsFile, []byte(`{"chains":{"c":{"start":"s","states":{"s":{"clip":"a"}}}}}`), 0o644)
	rows := []row{
		// a -> b's name and b -> a new name: the swap must not overwrite anything
		{name: "stand_unarmed_one", action: "rename", source: libDir + "/a.fbx"},
		{name: "stand_unarmed_two", action: "rename", source: libDir + "/b.fbx"},
		{name: "crouch_unarmed_idle", action: "copy", source: "assets/mixamo_todo/Crouch_Idle.fbx"},
	}
	if err := check(rows, false); err != nil {
		t.Fatal(err)
	}
	if err := run(rows, false); err != nil {
		t.Fatal(err)
	}
	for name, want := range map[string]string{"stand_unarmed_one": "A", "stand_unarmed_two": "B", "crouch_unarmed_idle": "C"} {
		if got, _ := os.ReadFile(filepath.Join(libDir, name+".fbx")); string(got) != want {
			t.Errorf("%s: %q, want %q", name, got, want)
		}
	}
	if got, _ := os.ReadFile(chainsFile); !strings.Contains(string(got), `"clip":"stand_unarmed_one"`) {
		t.Errorf("chains not rewritten: %s", got)
	}
	if err := run(rows, false); err != nil { // again: everything already done
		t.Fatal(err)
	}
	// archive the dataset, then undo: the copy must survive
	os.Remove("assets/mixamo_todo/Crouch_Idle.fbx")
	if err := runUndo(rows, false); err != nil {
		t.Fatal(err)
	}
	if !exists(filepath.Join(libDir, "a.fbx")) || !exists(filepath.Join(libDir, "b.fbx")) {
		t.Error("renames not undone")
	}
	if !exists(filepath.Join(libDir, "crouch_unarmed_idle.fbx")) {
		t.Error("undo deleted a copy whose source is archived")
	}
	if got, _ := os.ReadFile(chainsFile); !strings.Contains(string(got), `"clip":"a"`) {
		t.Errorf("chains not restored: %s", got)
	}
}

func TestCheckRejectsBadRows(t *testing.T) {
	bad := []row{
		{line: 2, name: "Stand Idle", action: "copy", source: "x.fbx"},
		{line: 3, name: "stand_unarmed_idle", action: "copy", source: "y.fbx"},
		{line: 4, name: "stand_unarmed_idle", action: "copy", source: "z.fbx"},
		{line: 5, name: "stand_unarmed_walk", action: "move", source: "w.fbx"},
		{line: 6, name: "stand_unarmed_run", action: "copy", source: "y.fbx"},
		{line: 7, name: "stand_unarmed_jog", action: "rename", source: "assets/CMU/x.fbx"},
	}
	err := check(bad, false)
	if err == nil {
		t.Fatal("bad rows accepted")
	}
	for _, want := range []string{"line 2", "line 4", "line 5", "line 6", "line 7"} {
		if !strings.Contains(err.Error(), want) {
			t.Errorf("no complaint about %s:\n%v", want, err)
		}
	}
}
