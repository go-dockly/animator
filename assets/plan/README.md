# Library plan (draft)

What a Commandos-style game needs, what we already have, and what to capture.
Nothing here moves or renames a file yet: edit these tables, then a tool applies them.

| File | What it is |
| --- | --- |
| `names.tsv` | every `game_ready` clip: its current name, the proposed one, and what libgraph measured |
| `slots.tsv` | the 100 slots the game needs, the best clip for each, and up to five alternatives |
| `shotlist.md` | what no library has: Mixamo searches to try first, then studio sessions |

## Where we stand

Of the 83 core slots:

| Status | Slots | Meaning |
| --- | ---: | --- |
| have | 47 | a `game_ready` clip fits: right stance, plays as the slot needs, usable length, faces forward |
| have, check | 13 | a `game_ready` clip is the best we have but something is off (facing, stance, outside the connected core): look at it in the sandbox |
| in datasets | 2 | a clean CMU or Rokoko clip fits as it is |
| in long takes: cut | 6 | the motion is in CMU or Rokoko, but inside a longer take: needs cutting (and usually turning to face forward) |
| missing | 15 | nothing found anywhere: Mixamo first, then the studio (`shotlist.md`) |

## Naming grammar

```
<stance>_<weapon>_<action>[_<detail>...][_<direction>][_<take>]
```

Every name has a stance and a weapon, so the first two words always split the same way:

- **stance:** `stand`, `crouch`, `kneel`, `prone`, `sit`, `lie`, `ladder`, `hang`, `air`, `swim`.
  The stance the clip *starts* in. A transition says where it goes: `stand_unarmed_to_prone`.
- **weapon:** `unarmed`, `rifle`, `pistol`, `knife`.
- **action:** a verb first (`walk`, `run`, `sneak`, `crawl`, `turn`, `shoot`, `death`, `hit`, `to`, `cover` ...),
  then details (`door_open_check_close`, `run_stop_out_of_breath`).
- **direction:** `fwd`, `back`, `left`, `right`; turns add degrees: `turn_left_90`.
- **take:** a trailing number. Takes of the same motion are a pool the game picks from
  (`stand_unarmed_death_back_1` .. `_5`), so variation comes for free.

Sorted by name, the stances group together and the gaps are obvious: there is one `prone_` clip.

Sequences (door enter + close) and two-actor scenes (shoulder throw attacker + victim) keep
these names for now; they become chain folders later.

## How the slots were filled

`tools/libgraph` measured every clip (after cutting the calibration T-pose): stance at start and
end from the hips' height, whether it loops, length, which way it faces at the start, and whether
it belongs to the connected core. Each slot takes `game_ready` clips by their proposed name first,
then searches CMU names and descriptions (`tools/cmurename/plan.tsv`) and Rokoko file names,
and ranks candidates (a dataset clip under 50 points is listed as a `[lead]` only): right stance at the start (30), plays as the slot needs (20), in the core
(15), up to 12 s long (15), faces forward (10), Rokoko studio / CMU (10 / 5).
Matching by name is a first pass: an alternative can be the better pick.
