package main

import "strings"

// Folders under FBX/, one per kind of motion, so a chain's clips sit together
// (the sandbox lists files folder by folder) and no folder holds thousands of
// files. Rules look at the base name, before any repeat number. The first
// matching rule wins; a prefix matches the whole name or the name followed by
// "_", and "=name" matches only the whole name.
var folderRules = []struct{ folder, prefixes string }{
	{"_review/calib", "calib"},
	{"_review/bad", "bad"},
	{"_review/unknown", "unknown"},

	{"locomotion/walk_turn", "walk_turn walk_turns_90 walk_veer walk_figure8 walk_zigzag walk_frequent_turns walk_navigate walk_left walk_right walk_stretch_turn"},
	{"locomotion/walk_back_side", "walk_back walk_sideways"},
	{"locomotion/walk_terrain", "walk_stairs walk_uneven walk_slope walk_obstacles walk_up_over walk_step_over walk_balance_arms_out walk_carry"},
	{"locomotion/walk", "=walk walk_around walk_forward walk_straight walk_slow walk_fast walk_brisk walk_quick walk_casual walk_stride walk_wander walk_pace walk_neutral walk_pause walk_stop_walk walk_to_run walk_start_casual walk_slow_down walk_slow_stop walk_slow_stride"},
	{"locomotion/walk_style", "walk march"},
	{"locomotion/run", "run"},
	{"locomotion/sneak", "sneak"},
	{"locomotion/step", "step"},
	{"locomotion/turn", "turn"},

	{"jump", "jump hop hopscotch"},
	{"climb", "climb playground stool"},
	{"sit_lie", "sit lie stand_up crawl"},
	{"idle", "idle pose look peek peekaboo search"},
	{"combat", "fight karate sword gun bow_shoot dodge duck swat"},
	{"acrobatics", "acro breakdance ball roll fall balance"},
	{"dance", "dance"},
	{"sports/basketball", "bball"},
	{"sports/golf", "golf"},
	{"sports/swim", "swim"},
	{"sports/skate", "skate"},
	{"sports/ball", "soccer football baseball softball throw catch"},
	{"fitness", "exercise stretch yoga tai_chi"},
	{"pair", "pair"},
	{"gesture", "gesture emote talk rhyme mime play_airplane"},
	{"animal", "animal"},
	{"objects", "pick_up carry push pull_heavy drag reach box umbrella glass bang"},
	{"work", "sweep mop vacuum rake wash_window clean_up dig plant paint hang_picture write sew fish chop hammer saw screw unscrew wrench bolt pull_nail rope inspect"},
	{"daily", "eat drink cook dress groom wash_self phone tv drive type use film pay play"},
	{"sequence", "mix"},
}

// Styled takes go together, one folder per style, so a character's walk, idle,
// pick-up and drink in that style form a set: subject 137's ten styles,
// subject 131 (Michael Jackson) and subject 120's cartoon takes.
func styleFolder(subject int, name string) string {
	switch subject {
	case 137:
		for _, s := range styles137 {
			s = strings.ReplaceAll(s, " ", "_")
			if strings.HasSuffix(name, "_"+s) {
				return "styled/" + s
			}
		}
	case 131:
		return "styled/mj"
	case 120:
		if strings.HasSuffix(name, "_cartoon") {
			return "styled/cartoon"
		}
	}
	return ""
}

func folderFor(subject int, name string) string {
	if f := styleFolder(subject, name); f != "" {
		return f
	}
	for _, r := range folderRules {
		for _, p := range strings.Fields(r.prefixes) {
			if exact, ok := strings.CutPrefix(p, "="); ok {
				if name == exact {
					return r.folder
				}
			} else if name == p || strings.HasPrefix(name, p+"_") {
				return r.folder
			}
		}
	}
	return ""
}
