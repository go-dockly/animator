# Library plan (draft)

What a Commandos-style game needs, what we already have, and what to capture.
Nothing here moves or renames a file yet: edit these tables, then a tool applies them.

| File | What it is |
| --- | --- |
| `names.tsv` | every `game_ready` clip: its current name, the proposed one, and what libgraph measured |
| `slots.tsv` | the slots the game needs, the best clip for each, and up to four alternatives |
| `shotlist.md` | what no library has yet, as Meshy searches and studio sessions, plus Mixamo clips to re-download with root motion |

## Where we stand

`slots.tsv` holds 375 slots (167 core) in 15 buckets: locomotion, transitions, firearms, sniper, throws,
melee, stealth, traversal, world use, vehicles, reactions, guards, civilians, gestures and the dog. They
follow the buckets of a ~700-clip Commandos-style list, without its 8-way walk and crawl sets (a top-down
character turns to face where it goes) and without second takes (a take is a pool entry, not a slot).

| Status | Core | All | Meaning |
| --- | ---: | ---: | --- |
| have | 63 | 109 | a `game_ready` clip fits: right stance, plays as the slot needs, usable length |
| found in mixamo_todo / meshy_todo / CMU | 51 | 110 | a clip not yet in `game_ready` fits as it is |
| found, in place | 7 | 29 | a Mixamo clip fits, but was downloaded without root motion |
| cut or check | 18 | 40 | something close: inside a long take, facing away, or a weak name match |
| replace | 1 | 1 | we have it, but it's broken (`climb_top`) |
| missing | 21 | 69 | nothing anywhere: see `shotlist.md` |
| needs a dog rig | 6 | 17 | the dog's clips need a quadruped skeleton |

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
