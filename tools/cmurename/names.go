package main

import (
	"fmt"
	"regexp"
	"strings"
)

type subjectDesc struct {
	subject int
	desc    string
}

type named struct {
	name string
	role string // "a" or "b" for the two halves of a two-person take
}

func set(xs ...string) map[string]bool {
	m := make(map[string]bool, len(xs))
	for _, x := range xs {
		m[x] = true
	}
	return m
}

var (
	reCleaned  = regexp.MustCompile(`\s+clean(ed)?\s*grs$`)
	reSpaces   = regexp.MustCompile(`\s+`)
	rePair     = regexp.MustCompile(`\s*\((?:2 )?subjects - subject ([ab])\)\s*$`)
	reHuman    = regexp.MustCompile(`\s*\(human subject\)$`)
	reTakeTail = regexp.MustCompile(`\d+$`)
)

func clean(desc string) string {
	d := strings.ToLower(strings.TrimSpace(desc))
	d = reCleaned.ReplaceAllString(d, "")
	d = strings.TrimSpace(strings.TrimRight(d, "."))
	return reSpaces.ReplaceAllString(d, " ")
}

// baseName names one trial from its subject and CMU description, without the
// repeat number. An empty name means nothing is known about the trial.
func baseName(subject int, desc string) (named, error) {
	d := clean(desc)
	var n named
	if m := rePair.FindStringSubmatchIndex(d); m != nil {
		n.role = d[m[2]:m[3]]
		d = strings.TrimSpace(d[:m[0]])
	}
	d = reHuman.ReplaceAllString(d, "")

	if v, ok := bySubject[subjectDesc{subject, d}]; ok {
		n.name = v.name
		if v.role != "" {
			n.role = v.role
		}
		return n, nil
	}
	if subject == 137 {
		for _, style := range styles137 {
			if act, ok := actions137[strings.TrimPrefix(d, style+" ")]; ok && strings.HasPrefix(d, style+" ") {
				n.name = act + "_" + strings.ReplaceAll(style, " ", "_")
				return n, nil
			}
		}
	}
	if v, ok := names[d]; ok {
		n.name = v
	} else if v, ok := names[reTakeTail.ReplaceAllString(d, "")]; ok { // "front_kicking001": a second take
		n.name = v
	} else if animals[d] {
		n.name = "animal_" + d
	} else if empty[d] {
		n.name = subjectTopic[subject]
	} else {
		return n, fmt.Errorf("subject %d: no name for %q", subject, desc)
	}
	return n, nil
}
