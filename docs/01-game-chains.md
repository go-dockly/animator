# Hand-over 1: entertaining, semi-scripted chain animation for the Commandos game

Paste this into a new session, together with access to `github.com/go-dockly/sandbox`
and `github.com/go-dockly/owgpu`, which it needs beside it (Odin; the game itself lives in
`go-dockly/commandos`).

## Goal

Characters that feel alive and a little surprising, without hand-scripting every frame:
the designer writes the *intent* (a guard patrols, hears a noise, investigates), the
library supplies the *variation* (which walk, which glance, which fidget), and every
result is deterministic from a seed so it can be replayed and tested. Commandos 2 was
loved for readable, characterful animation seen from far above; honour that.

## Where things stand (12 December 2026)

**Library.** `assets/game_ready` holds 714 FBX clips, and 36 more are cut out of `assets/takes`, all named by a grammar,
`<stance>_<weapon>_<action>[_detail][_dir][_take]` (see `assets/plan/README.md`), e.g.
`stand_unarmed_death_back_1` .. `_5`, `prone_unarmed_crawl_back`. Takes with a trailing
number form pools. `assets/plan/slots.tsv` maps 375 gameplay slots (167 core) to clips:
133 core slots are covered. `assets/plan/shotlist.md` lists what is missing, grouped into
studio capture sessions; `docs/05-missing-clips.md` is what of it really has to be filmed. The raw datasets (CMU, Rokoko, Mixamo/Meshy inboxes) are archived
off-repo; `assets/plan/library.tsv` records where every clip came from.

**Engine (package `anim`).**
- Chains (`assets/chains.json`, `anim/chain.odin`): states with a clip or a weighted
  *pool* of clips, transitions on flags or clip end, `at: cycle_end`, `align`
  (none / horizontal / vertical / full), crossfade `blend`, interrupts, `reroll` (a looping
  pool picks a new take every cycle), and a per-player seed (`Animator.seed`).
- The `.anim` header records whether a clip loops; the converter cuts the calibration
  T-pose off CMU/Rokoko exports.
- Three chains exist: `ladder_up`, `fall`, `run_stop`.

**Tools.** `tools/chaincheck` plays every chain and fails on seam pops (also across 16
seeds, and for every take pair of a rerolling pool). `tools/libgraph` measures any set of
clips (stance, loop, facing, travel, a pose-distance cost between any end and any start)
and finds the connected core. `tools/libsort` builds `game_ready` from `library.tsv`. The
sandbox (`odin run .`) shows the library grouped by stance and weapon, the chains, a
timeline, and the pool seed.

**Known gaps (fix these first).**
1. ~~*Turns don't carry over.*~~ Done (step 1): `"turn_root_motion": true` per clip moves its
   turn into the heading; the standing turn clips have it, `turn_left_walk` shows it. It is
   per clip because the ladder set relies on the file's frame (`stand_unarmed_to_ladder`
   turns 175°).
2. ~~*The ladder chain spins 180° at the top.*~~ Done (step 3). `ladder_unarmed_climb_up` faces the ladder (-Z in
   the file), `ladder_unarmed_pull_up_ledge` faces +Z. Meshy's set
   (`ladder_unarmed_climb_up_2`, `ladder_unarmed_to_stand_top`) faces +Z throughout but has
   no entry clip. chaincheck doesn't catch it: it measures the hips, not facing.
3. ~~*No random branches.*~~ Done (step 4).
4. ~~*Two-actor scenes*~~ Done (step 7).
5. ~~*Clips downloaded in place.*~~ Done (step 9): their travel is worked out from the feet. 21 clips in `library.tsv` carry a
   "check" note (weapon or content unclear from the name): look at them in the sandbox, rename
   where needed.

## Plan, in order

Each step: a patch with tests, CI green, chaincheck passing, a short sandbox recording.

1. **Turns carry over.** Extract each clip's net yaw like root motion (converter or a load-time
   option) and add it to the player's heading at a seam. Acceptance: turn-left-90 followed by a
   walk walks off to the left; a chaincheck test of turn → walk has no facing pop.
   *Done:* `anim/turn.odin`, test `turn_then_walk_walks_off_the_new_way`. chaincheck already
   prints the facing jump at every seam and warns on the ladder top (-180°), which is most of
   step 2; it warns rather than fails until step 3 fixes the ladder.
2. **Facing in the seam check.** Move libgraph's descriptor and cost into `anim` (next to
   `seam_pop`) and make chaincheck report a facing jump at every seam. It must flag the current
   ladder top.
   *Done:* `anim/describe.odin` (descriptor, stance, join cost; libgraph's output is unchanged,
   every edge cost byte-identical). chaincheck prints the facing jump and the join cost at every
   seam, sampled at the real switch time, and flags the ladder top (-180°, join 68 cm). Facing
   jumps past `anim.TURN_BAD` warn; make them fail once step 3 lands.
3. **Clip option `turn` in `chains.json`** (`"clips": { "x": { "turn": 180 } }`): rotate a clip at
   load. Rebuild `ladder_up` on the Meshy set with the old entry clip turned to match. Acceptance:
   no spin; IK holds still land on the rungs.
   *Done:* `turn` clip option (`clip_turn_by`). ladder_up = `stand_unarmed_to_ladder` (turn
   180) → `ladder_unarmed_climb_up` (turn 180) → `ladder_unarmed_to_stand_top`. Facing +2° and
   0° at the seams, joins 18 and 16 cm. Not the whole Meshy set as planned: its climbs
   `_2` and `_slow` are on a leaning ladder, which put the body through the rungs between the
   two upright clips; `_fast` is upright but doesn't loop (57 cm end to start). chaincheck now
   fails on facing jumps past `anim.TURN_BAD` and on a body more than `anim.THROUGH_BAD` past
   the rungs.
4. **Random exits.** `"on": "random"` with `weight`, and for loops a `chance` per cycle. Seeded,
   so replays stay identical. chaincheck walks every branch across seeds.
   *Done:* a state's `chance` is rolled once per cycle end, then `weight` picks the exit; flags
   win over random exits; with three or more, the same exit never comes twice in a row
   (`"repeat": true` allows it) and pools don't replay their last visit's clip; `random` can't mix with `end` or be an interrupt. The chain
   `guard_idle` (idle pool, look / stretch / smoke / drink) shows it. chaincheck counts every
   branch over 16 seeds and plays the ones they missed from their own state; it judges facing
   under every seed now, not only seed 1. Sandbox: `-seed=N` replays a seed chaincheck names.
5. **Guard behaviour chains.** `guard_patrol`: walk pool with reroll, then at random a look-around,
   a stop, a fidget (smoke, drink, stretch, yawn, chat) and back. `guard_alert`: alarmed →
   suspicious → crouch investigate → search → return, or raise the alarm (game flags:
   `heard_noise`, `saw_body`, `all_clear`). Variation comes from pools and random exits, intent
   from flags.
   *Done:* `guard_patrol` (walk pool, stands about and fidgets at random, `turn_back`, `stop`)
   and `guard_alert` (startled → listen → search → approach / crouch / rise, `all_clear` →
   relax → patrol, `saw_body` → alarm). New: `chain_fire` for one-off events, scripted runs
   (`-fire=flag@seconds`, Events in the sandbox), and chaincheck walks every exit and
   interrupt. Retargeting takes a clip's up from clip space, not from its rest pose's legs:
   99 Meshy clips were tilted 0.8° and their loops sank or climbed. Missing clips: an unarmed
   walk stop (the patrol blends from walk to idle in 0.4 s), a yawn, a chat needs two actors
   (step 7), and `search_area` is a file cabinet, `gesture_look` a pointing hand (renames).
6. **Commando chains.** Prone: stand → prone → crawl (pool) → turn → arise. Crouch sneak with
   pools. Cover: to cover, sneak, peek (one clip, mirrored with `Tune.mirror` for the other side).
   Reactions and deaths keyed by hit direction (`hit_front/back/left/right` flags), each a pool.
   *Done:* `commando_crouch`, `commando_prone`, `commando_cover` (low cover), `hit`, `death`; the
   guard chains react to hits and kills. New: derived clips (`"from"` with `reverse`, `mirror`,
   `trim`) for moves nobody recorded: the prone crawl forward, lying down, crouching down, the
   right-hand peek, dying from the knees. A switch waits for the running crossfade. Not there:
   standing cover (no idle with the back to the wall), a hit while prone, a way down to prone
   from standing (`to_prone` is a tumble; go through the crouch), a crouched strafe outside
   cover. Names to fix: `prone_unarmed_turn_*_90_2` turn 41 and 45 degrees,
   `kneel_unarmed_fall_down` is a free fall in mid-air.
7. **Paired scenes.** Start two players from one call with a relative offset and the same clock
   (attacker + victim). First the knife takedown from behind and the pipe takedown.
   *Done:* `anim/scene.odin`, `"scenes"` in `chains.json`, `-scene=` in the sandbox, contacts measured by
   chaincheck. Scenes: `pipe_takedown` (its victim is the clip called `stand_unarmed_victim_strangled`),
   `shoulder_throw`, `chase_uppercut` and `sneak_uppercut` (one recording, entered running or walking). The knife waits for its victim: Mixamo's "Stealth Assassination From
   Behind", the other half, or the studio (`docs/03-two-person-mocap.md`). Clips keep where the actors stood,
   so a pair captured in one space needs no spacing.
8. **The surprise layer.** Rare, weighted variants (a 3% stumble on patrol, a dropped cigarette,
   a guard who startles at nothing), seeded per character so a squad never moves in step. Try a
   per-clip exaggeration tune for readability from the top-down camera.
   *Done:* on patrol a guard trips (3% of the times he stops walking of his own accord, some five minutes of
   walking apart), falls flat, scrambles up, puts his cap back on and looks round for witnesses; standing about
   he starts at nothing, straightens his cap, drops his cigarette and stoops for it. `animator_individual`
   gives each man his own picks and pace, `animator_scatter` his own place in the loop. `"intensity"` is a
   clip option: only the startle uses it, as looking round gained nothing from it and the cap came off his
   hands. In the sandbox: `-chain=guard_patrol.trip`, `-squad`, `-cam=high`.
9. **Fill gaps** as studio captures arrive (`shotlist.md`), re-download the 25 in-place clips.
   *Done, as far as Mixamo goes:* the re-downloads came in place again, so `"travel": "feet"` works the way out from the
   feet (`docs/04-in-place-clips.md`), and 141 clips came in from the whole collection. New: scene
   `knife_takedown` (step 7's victim turned up); `soldier` flinches standing, crouched and on the move in all
   eight directions (`hit_*`), goes down on a knee and on his belly (`soldier_down`: `kneel`, `prone`, `stand`), and
   shields his face from a blast or is thrown by it (`blast`, `blast_near`); `carry`, a man over his arms; a
   guard who flees stumbles and catches himself. Next in line, with their clips here already: the man who is
   carried (`stand_unarmed_carry_body_drop` with `air_unarmed_victim_put_down`, one recording), the hostage
   (`stand_pistol_hostage_take`, `_hold`, `_release` with `stand_unarmed_victim_hostage`), and dragging
   (`stand_unarmed_pull_heavy`, `_walk`, `_stop`). Not in Mixamo at all: cutting wire, tying up, binoculars,
   a yawn, the dog: `docs/05-missing-clips.md` is the list to film from.
10. **Men who can't walk.** The wounded carried, the dead moved out of sight.
   *Done, the wounded:* scenes `lift_wounded` and `lay_wounded_down`, chains `wounded`, `carry` and `carried`, `anim/carry.odin`.
   The recording has him put an arm round the other's neck, so it is for a comrade who is brought to where he can be
   bandaged. New for scenes: `"reverse"` (one recording, both ways), `"lies"` (he stays as he lay until he is
   touched, the stage laid along his body), `"to_ground"` (it was filmed on a bed; the carrier's back and arms reach the
   20 cm lower), `"carried"`, `"speed"`.
   *Done, the dead:* as in the real game the strong one has a body over his shoulder and the others drag it. No clip for
   the body: `anim/limp.odin` makes it limp from any pose, `anim/haul.odin` holds it by the wrists or lays it over the
   shoulder, chains `drag` and `shoulder`. chaincheck moves twelve bodies each way: bones keep their length, nothing goes
   into the ground, each lies there stretched out and still in the end.
   He lifts with a clip made for a weight (`stand_unarmed_lift_to_shoulders`, a clean and jerk), walks bent under it
   and drags in the short steps of `stand_unarmed_walk_injured_back`.
   *Done, first aid:* scenes `first_aid` and `revive`, then the chain `patched`: he gets up and limps.
   Not there yet: bodies run into the ground and the man who carries them, not into walls or each other; a bandage
   that was really wound (`kneel_unarmed_bandage`).
11. **The hostage.** *Done:* scene `take_hostage`, chains `hostage`, `held` and `shoved`. `"held"` on the scene and
   `carry_start(held = true)` keep him in his place on his own feet; both back away in step, as they walk on the same
   legs (`"legs"`). Not there yet: forwards and sideways with him, guards who hold their fire because of him, knocking him
   out. Next: `guard_alert` and `soldier` reacting to a hostage, or the medic's and the diver's own moves.

12. **The datasets.** *Done:* CMU, Rokoko, Meshy and MoCap Online gone through (`docs/06-datasets.md`): 48 clips more, five scenes of
   two people recorded together, `surrender`, `guard_meal`, a body dragged by somebody who drags. New: `assets/takes` with
   `cuts.tsv`, and a limp body's waist no longer turns right round. `commando_pistol`: crouched with the pistol
   up, any of four ways, from MoCap Online's crouched walk. Next: guards who react to a hostage, and a checkpoint out of `stand_rifle_guard_check_papers` and `stand_unarmed_show_papers`.

## How to work in this repo

- Claude has read access but no push access: deliver commits as `git format-patch` files; the
  owner applies them with `git am`. Verify that a patch applies to a fresh clone of `main`.
- Toolchain: Odin and wgpu-native at the versions [owgpu](https://github.com/go-dockly/owgpu#toolchain)
  pins, Odin's cgltf built once (README, Run), ufbx built from `ufbx/c/ufbx.c`
  (`clang -c ... && ar rcs ufbx/ufbx.a`), Go for `tools/libsort`, `tools/mixamograb`,
  `tools/cmurename`. The sandbox needs a display (`xvfb-run -a`), chaincheck does not.
- Convert before running chains: `odin run tools/fbx2anim -- assets/game_ready assets/anims`.
- Checks CI runs: `odin check` with `-vet -strict-style` for every package, `odin test anim`,
  `odin test model`, `odin test fbxclip`, `odin test .`, `go vet/build/test ./tools/...`, chaincheck,
  one picture of the sandbox.
- Name new clips by the grammar; add them through a row in `assets/plan/library.tsv`.
- Measure, don't guess: libgraph and chaincheck settle questions about clips.
