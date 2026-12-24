# Library plan

What a Commandos-style game needs, what the library holds, and what to capture.

| File | What it is |
| --- | --- |
| `library.tsv` | every clip of the game library: its name, and where it comes from (a `game_ready` clip to rename, or a dataset clip to copy in) |
| `names.tsv` | every original `game_ready` clip: its old name, its new one, and what libgraph measured |
| `slots.tsv` | the slots the game needs, which library clips fill each one, and leads for the rest |
| `shotlist.md` | what the library still lacks, as Meshy searches and studio sessions |

## Building the library

`tools/libsort` applies `library.tsv`: it renames the 205 `game_ready` clips to the grammar,
copies 299 dataset clips in under their slot names (218 from `mixamo_todo`,
75 from `meshy_todo`, 6 from CMU), and rewrites the clip references in `chains.json`.
Mixamo's "Rifle 8-Way Locomotion Pack" (`assets/packs`) came later, 49 more. With `stand_rifle_walk_left`, added by hand, that made 554.
Then the whole Mixamo collection went by (`assets/mixamo`, 1,755 clips): 219 were here already, frame for frame, and
141 more came in, picked by looking at them. That makes 695 clips in `assets/game_ready`. The collection is in place throughout;
48 of the clips that should go somewhere have `"travel"` in `chains.json` (`docs/04-in-place-clips.md`).

```sh
go run ./tools/libsort -n        # what would change
go run ./tools/libsort           # do it (copies only read the datasets)
rm -rf assets/anims && odin run tools/fbx2anim -- assets/game_ready assets/anims
go run ./tools/libsort -undo     # put it back, if needed
```

Then archive the dataset folders (`CMU`, `rokoko`, `mixamo_todo`, `meshy_todo`): everything the game uses
is in `game_ready` now. `-undo` never deletes a copy whose source is gone, so it is safe after archiving.

How the clips were chosen: every clip in all five sources was measured with `tools/libgraph`
(4,700 clips) and matched to the slots by name, then ranked on the measurements (stance at the
start, loops as the slot needs, length, facing, connectivity). Every dataset pick was then read by
hand: wrong matches were dropped (a cartwheel for "push a cart"), misfiled ones renamed (rifle
clips in shotgun slots), re-exports of `game_ready` clips skipped, and Mixamo clips downloaded in
place left out (they came later, with their travel worked out). The Meshy clips were assigned by hand. Up to three
takes fill a slot, so the game has a pool to pick from.

## Where we stand

`slots.tsv` holds 375 slots (167 core) in 15 buckets: locomotion, transitions, firearms, sniper, throws,
melee, stealth, traversal, world use, vehicles, reactions, guards, civilians, gestures and the dog. They
follow the buckets of a ~700-clip Commandos-style list, without its 8-way walk and crawl sets (a top-down
character turns to face where it goes; a soldier behind his rifle doesn't, and has the pack's: "ways") and without second takes (a take is a pool entry, not a slot).

| Status | Core | All | Meaning |
| --- | ---: | ---: | --- |
| in library | 133 | 219 | a clip named after the slot is in the library |
| cut or check | 10 | 25 | something close in the datasets: a long take, facing away, or a weak match |
| missing | 18 | 114 | nothing anywhere: see `shotlist.md` |
| needs a dog rig | 6 | 17 | the dog's clips need a quadruped skeleton |

## Naming grammar

```
<stance>_<weapon>_<action>[_<detail>...][_<direction>][_<take>]
```

Every name has a stance and a weapon, so the first two words always split the same way:

- **stance:** `stand`, `crouch`, `kneel`, `prone`, `sit`, `lie`, `ladder`, `hang`, `air`, `swim`.
  The stance the clip *starts* in. A transition says where it goes: `stand_unarmed_to_prone`.
- **weapon:** `unarmed`, `rifle`, `pistol`, `knife`, and in slots still to fill `smg`, `shotgun`, `sniper`.
- **action:** a verb first (`walk`, `run`, `sneak`, `crawl`, `turn`, `fire`, `death`, `hit`, `to`, `cover` ...),
  then details (`door_open_check_close`, `run_stop_out_of_breath`).
- **direction:** `fwd`, `back`, `left`, `right`; turns add degrees: `turn_left_90`.
- **take:** a trailing number. Takes of the same motion are a pool the game picks from
  (`stand_unarmed_death_back_1` .. `_5`), so variation comes for free.

Sorted by name, the stances group together and the gaps are obvious: there are 23 `prone_` clips,
against hundreds of `stand_` ones.

Sequences (door enter + close) and two-actor scenes (shoulder throw attacker + victim) keep
these names for now; they become chain folders later.
