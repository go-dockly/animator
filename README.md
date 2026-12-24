# sandbox

For sharing one animation library across many characters in Odin, drawn with WebGPU
([owgpu](https://github.com/go-dockly/owgpu), checked out beside this repo).

Mixamo and Meshy hand out animations as FBX, one file per clip, each baked onto
their own sample character. Instead of re-rigging every clip onto every
character in Blender, clips are converted once into a small `.anim` format and
**retargeted at load time** onto whichever character plays them. A character
only needs a humanoid skeleton with Mixamo bone names (`Hips`, `Spine`,
`LeftUpLeg`, ...; any `mixamorig:` style prefix is ignored).

```sh
assets/game_ready/*.fbx  --(tools/fbx2anim, once)-->  assets/anims/*.anim  --(anim.retarget, at load)-->  any character .glb
```

## Run

Odin (at its pinned commit), wgpu-native and GLFW as
[owgpu's README](https://github.com/go-dockly/owgpu#toolchain) says, owgpu itself beside
this repo, and Odin's glTF reader, which does not come built:

```sh
sh "$(odin root)/vendor/cgltf/src/build_cgltf.sh"
```

```sh
odin run tools/fbx2anim -- assets/game_ready assets/anims   # convert every clip in assets/game_ready/ (re-run when you add clips)
odin run .                                           # sandbox: all clips on assets/glb/player.glb
odin run . -- -source=$HOME/Downloads/cmu                # sandbox: browse any folder of FBX files
```

The sandbox has three microui panels (the adapter comes from
[sandtable](https://github.com/go-dockly/sandtable)):

- **Library** (left): the chains, then every clip grouped by name prefix
  (`climb`, `death`, `walk`, ...), then every FBX file in the source folder
  (`assets/game_ready/`, or `-source=DIR`) by subfolder, with a filter.
- **Inspector** (right): the selected clip's or file's facts, or the selected chain's
  states, run settings, seams and ladder holds; playback and view settings.
- **Timeline** (bottom): play / pause, step a frame, jump to the next seam, and
  a bar to scrub. For a chain it shows each state as a segment, shades the
  crossfades, ticks each seam green / orange / red by how much the hips pop,
  and marks hand (yellow) and foot (blue) holds underneath, red when they miss
  the ladder.

A chain is played through once from start to finish, with its flags fired by
the run settings (how many cycles a loop plays, which exit it takes). Every frame
of that run is kept, so scrubbing and stepping are exact and replay is identical.

Keys: `SPACE` play / pause, `LEFT/RIGHT` step a frame, `[` / `]` previous / next
seam, `HOME` start, `UP/DOWN` previous / next clip or chain, `F` follow the hips,
`B` bones, `F1` hide the panels; drag to orbit, wheel to zoom.

### Browsing FBX files

The **Files** section plays FBX files straight from a folder, without converting
them: point `-source=` at a downloaded dataset and step through it with `UP/DOWN`.
A file is only read when it is selected, so folders of thousands of files open at
once. Files with several takes get one row per take. The Inspector shows how many of
the 22 core Mixamo bones the file has, how many were renamed to get there and which
are missing.

Other skeletons are renamed to Mixamo's on load (`anim/bones.odin`), by the converter
too: Unreal / Quaternius UAL (`pelvis`, `spine_01`, `upperarm_l`, ...), CMU's two BVH
namings (`LowerBack`, `Spine1`, ... and `hip`, `abdomen`, `lShldr`, ...), 3ds Max Biped
(`Bip01 L UpperArm`), HumanIK (`Character1_Hips`) and Rokoko. Limbs are matched by
side and part name; the spine is whatever lies between the hips and the head, spread
over `Spine`, `Spine1`, `Spine2` and `Neck`.

### Sorting a dataset

With a file selected, the Inspector's **name** box renames it (`R` puts the keyboard
there, `ENTER` applies, `ESC` cancels). A name with `/` is a path from the source
folder, so `ladder_up/10_enter_1` moves the file into a chain folder, creating it.
**trash** (`DEL`) moves the file to `_trash/` in the source folder, which the listing
skips; the next file is selected, so `DEL` / `DOWN` work through a folder quickly.
**undo** (`U`) reverts the last rename or trash, as many steps back as you like.
Every change is appended to `_changes.log` in the source folder (`rename`, `trash`,
`undo`, old path, new path), a record of where each kept clip came from. Rename and
trash act on the whole file, every take.

The name box selects its whole text on a double click, `SHIFT+A` or `CMD/CTRL+A`
(and when `R` opens it), so typing replaces the old name.

### Tuning a clip

The **Tune** section (clips and files) has Mixamo's sliders that work on any clip:
**overdrive** (speed: 50 is as recorded, x0.5 at 0, x2 at 100), **arm space** (swings
both arms up to 30 degrees away from or towards the body, around the body's own
forward axis, so a broad character's arms clear its sides), **arm height** (swings
both arms up to 30 degrees forward and up, or back and down: a carry held higher, a
wave raised), **intensity** (every bone's movement around its average pose, scaled:
0 holds the average pose, 100 doubles every swing; the body's heading is kept),
**height** (the whole body up to 30 cm lower or higher, the feet kept on their
recorded paths by leg IK: a deeper crouch, a lower sit), **elbows** (each elbow
swivelled around the shoulder-to-hand line, the hand staying put: 0 or 100 flips
them, like Mixamo's Flip Elbow), **keep feet** (the feet stay on their recorded paths
whatever else is tuned, so intensity doesn't lift or slide them), **lock feet** (each
plant of a foot held on one spot, where it stood on average: also takes out slides
that were in the recording), **trim** (one slider with two
handles for the first and last frame; root motion restarts at zero) and **mirror** (left and right swapped). Each
change shows at once. Mixamo's per-animation sliders (Height, Extension, Wave Over) come from its own
motion synthesis and have nothing to drive them in a recorded clip.

**Pins.** In clip and file mode each hand (yellow) and foot (blue) has a handle:
drag one to move that limb at the current frame (playback pauses). That makes a
pin, listed under Tune: over its frame range the limb is moved by the drag, easing
in and out over a quarter second, and the arm or leg bends to follow by two-bone IK.
**fixed** holds it on one point in space instead (a hand on a table, a foot on a
step), even while the body travels. Dragging the handle again at the pin's frame
changes it; the button with the limb's name jumps to that frame, **x** deletes it,
**reset** clears every pin with the sliders.

A tuning lasts until something else is selected. **save .anim** writes the tuned
clip to `assets/anims/<name>.anim` (an existing file only on a second save), which
is also how an FBX file from a dataset becomes a clip of the game's.

For screenshots without anyone at the keyboard:

```sh
odin run . -- -chain=ladder_up -at=5.1 -cam=side -shot=ladder.png   # or -clip=NAME, or -file=PART
```

## Using it in a game

A game needs two things from `anim`, which knows nothing of windows or graphics: one **Rig** per character model (every clip
retargeted onto it once, shared by all soldiers on that model) and one
**Animator** per character. An Animator plays a chain or a plain clip, moves the
character by the root motion, and reports everything in world metres with Y up;
the model's own units and axes stay inside the Rig.

```odin
import "../sandbox/anim"
import "../sandbox/model"
import "../sandbox/skin"

soldier, _ := model.load("assets/soldier.glb")                       // once
clips := anim.clip_load_folder("assets/anims")
chains, _ := anim.chain_load("assets/chains.json", &clips)          // before rig_make
rig, _ := anim.rig_make(soldier.skeleton, clips[:], units_per_metre = 100)
skins, _ := skin.init(g)                                             // g: owgpu's device
mesh := skin.mesh_make(g, &skins, &soldier)
at_top := anim.chain_flag_id(chains, "at_top")                      // look flags up once
idle := anim.rig_clip(&rig, "idle")

a := anim.Animator{rig = &rig, chains = chains, position = {4, 0, 2}, yaw = 0}
anim.animator_play_chain(&a, anim.chain_find(chains, "ladder_up"))

// every frame
anim.animator_set_flag(&a, at_top, soldier_reached_top)
anim.animator_update(&a, dt)                 // moves a.position by the root motion, turns a.yaw
if anim.animator_finished(&a) do anim.animator_play_clip(&a, idle)
skin.add(&skins, &mesh, anim.animator_pose(&a), anim.animator_place(&a))

// once, inside the frame's pass (with depth)
skin.draw_all(g, &skins, pass, view_proj)
```

`animator_pose` is a transform per bone in the model's space and `animator_place` the
matrix from there to the world, so a game with a renderer of its own can do without
`skin`: `model.skin_matrices` makes the matrices for the vertices.

`yaw` turns the character about Y (0 faces +Z). `animator_hips` gives the hips in
world metres, for cameras, picking or line of sight. Underneath, `anim.retarget`
gives one clip on one model as plain poses in the model's own bone order
(`anim.sample_pose` blends between two of them).

### What retargeting does

- Bones are matched by name. Rotations transfer as a change from the rest pose,
  measured in world space, so the two skeletons can differ in bone roll and rest
  pose.
- The model's axes are worked out from its rest pose (legs and hips), so Z-up,
  centimetre, or Blender-rotated exports need no manual fix. `rt.correction` is
  that rotation.
- Bone lengths stay the character's own. The hips' movement and the root motion
  are scaled by the ratio of hip heights (`rt.scale`), so a shorter character
  takes shorter steps instead of sliding its feet.
- Model bones that aren't in the clip keep their rest pose.

### Root motion

Many Mixamo clips move the character (run: 3.3 m per cycle, walk: 1.9 m,
sidestep: 1.35 m). The converter moves that travel into a separate track, so
every clip plays in place. How the track gets from start to end depends on the
clip:

- **Loops** (the last pose matches the first: run, walk, strafe) travel in a
  straight line at constant speed, so a character driven by them keeps an even
  pace; the stride's bob and sway stay in the pose.
- **One-shots** (stand_unarmed_run_stop, stand_unarmed_walk_start_1, stand_unarmed_jump_down_1, air_unarmed_land_roll) follow the hips along
  the line of travel, smoothed over 0.15 s, so the root brakes and speeds up with
  the body. Crossfades into and out of them then don't show a speed jump.

Clips downloaded "in place" have no travel to separate. `"travel": "feet"` in `chains.json` works it out
from the feet, within a few per cent (`docs/04-in-place-clips.md`).

Either way pose + root motion is exactly the original clip. `anim.root_motion_at(rt, t, loop)` returns the travel
in model space; `rt.root_motion[last] / rt.duration` is the speed the clip was
animated for. Driving your movement at that speed (or picking the playback rate
from your movement speed) keeps the feet from sliding.

### Turns

A clip that turns the body (`stand_unarmed_turn_left_90`) can turn the character
instead: with `"turn_root_motion": true` on the clip in chains.json (or
`anim.clip_extract_turn` before retargeting), the body's turn moves into a yaw track
the way travel moves into root motion. The Animator adds it to `yaw` as the clip
plays, so whatever plays next carries on facing the new way: a turn left 90 and
then a walk walks off to the left. The track follows the body's facing (hip and
shoulder lines, smoothed over 0.3 s), so `yaw` stays close to where the character
looks during the turn, which matters for a guard's view cone.

It's per clip rather than for every clip because some sets only fit together in the
file's own frame: `stand_unarmed_to_ladder` turns 175° to face the ladder, and the
ladder clips after it are recorded facing it, so carrying that turn would spin the
climb round (ladder_up now turns that clip round with `"turn": 180` instead, to match
the Meshy exit). chaincheck prints the facing jump at every seam to catch both kinds of
mismatch. `anim.chain_step` returns the turn with the movement; `chain_update`
gives the movement only.

## Chains

Moves made of several clips (`stand_unarmed_to_ladder → ladder_unarmed_climb_up → ladder_unarmed_to_stand_top`,
`stand_unarmed_jump_up → air_unarmed_fall → air_unarmed_land | air_unarmed_land_roll`) are described in `chains.json` and
played by `anim.Chain_Player`. The file holds the graph; the game owns the
conditions. JSON only names flags (`"on": "at_top"`), and the game sets them.

```json5
"ladder_up": {
  "start": "enter",
  "interrupts": [ { "on": "hit", "to": "@fall.falling", "blend": 0.2 } ],
  "states": {
    "enter": { "clip": "stand_unarmed_to_ladder", "next": [ { "to": "climb", "on": "end", "align": "full", "blend": 0.15 } ] },
    "climb": { "clip": "ladder_unarmed_climb_up", "loop": true, "interruptible": true,
               "next": [ { "to": "top", "on": "at_top", "at": "cycle_end", "align": "full", "blend": 0.3 } ] },
    "top":   { "clip": "ladder_unarmed_to_stand_top", "next": [ { "to": "done", "on": "end" } ] }
  }
}
```

- `"on": "end"` switches when the clip finishes, `"random"` leaves the choice to the
  player (below); any other value is a flag.
- `"on": "random"` exits are picked by `"weight"` (default 1) when the clip ends. A
  looping state also needs a `"chance"`, rolled once at every cycle end:

  ```json5
  "idle": { "clip": "stand_unarmed_idle_4", "chance": 0.3,          // 30 % a cycle
            "next": [ { "to": "done", "on": "stop", "at": "cycle_end" },
                      { "to": "look", "on": "random", "weight": 4, "align": "horizontal", "blend": 0.3 },
                      { "to": "smoke", "on": "random", "align": "horizontal", "blend": 0.3 } ] }
  ```

  A state with three or more random exits never takes the same one twice in a row, so a
  guard doesn't smoke two cigarettes back to back; `"repeat": true` on an exit allows it.
  A pool of three or more clips likewise skips the clip from its last visit. (With two,
  the rule would only make them alternate, whatever they weigh.) It evens the odds out a
  little: chaincheck and the sandbox show how often each exit really comes up.

  Flags win over random exits, wherever they are listed, so the game's intent is never
  lost to a roll. Rolls come from the same seed as pool picks: same seed, same flags,
  same run. A state can't mix `"random"` with `"end"`; give that exit a weight too.
  chaincheck walks every way out of every state (random, `"end"`, flags, interrupts, the
  latter fired at different moments) and judges each seam.
- Flags are conditions the game keeps current with `chain_set_flag`, or events it reports
  once with `chain_fire`: a fired flag drops by itself when a transition on it is taken,
  and waits if the state can't react yet, but not into another chain. Use it for `hit`, `heard_noise`, `turn_back`.

`guard_patrol` and `guard_alert` are a guard's behaviour in two chains. The game only
reports events; what he does about them, and all the variation, is in the file:

| fire | what he does |
|---|---|
| `turn_back` | turns round and walks the other way (at the end of the cycle) |
| `heard_noise` | on patrol: starts, listens, draws his pistol and searches until told otherwise |
| `all_clear` | once he stands still: shrugs and goes back to his round |
| `saw_body` | at once: shouts; the chain is done and the game takes over |
| `stop` | patrol only: done, the game takes over |

Try it in the sandbox with the Events section (fires a flag where the timeline stands), or
`odin run . -- -chain=guard_patrol -seed=16 -fire=heard_noise@7,all_clear@32,turn_back@49,saw_body@54`.
From `search` on he holds a pistol, and he smokes and drinks: attach the props per state.

The commando is steered the same way, by `chain_fire`:

| chain | flags |
|---|---|
| `commando_crouch` | `move` (sneak), `fast`, `back`, `halt`, `prone`, `aim` (draws his pistol), `stand` (ends the chain) |
| `commando_pistol` | `move`, `back`, `move_left`, `move_right`, `halt`, `fire`, `reload`, `lower` (puts it away). On the move he plants his feet first: the shot goes off when the state `fire` begins |
| `commando_prone` | `move`, `back`, `halt`, `turn_left`, `turn_right`, `throw`, `crouch` |
| `commando_cover` | `move_left`, `move_right`, `halt`, `peek_left`, `peek_right`, `leave` (ends the chain) |

Everyone, guards too, reacts to `hit_front`, `hit_back`, `hit_left`, `hit_right` (chain `hit`:
he reels, then stands ready until `alert`, `crouch` or `recovered`) and to `kill_front`,
`kill_back`, `kill_left`, `kill_right` (chain `death`), named after the side it comes from as
he stands: `animator_side(&guard, muzzle)` tells which. In cover and prone there are only deaths, no
hits. A guard who runs for it (`guard_flee`) looks back over his shoulder with his whole body; his
hits and deaths have `"heading": "body"`, which plays them the way he is turned at that moment.

**Every guard his own man.** Call `animator_individual(&guard, seed)` with another seed for each before
he plays anything: his own picks and random exits, and a pace up to 6% faster or slower than recorded, so a squad
drifts out of step. `animator_scatter(&guard)` after `animator_play_chain` puts him somewhere in the
middle of his loop. Rare surprises are ordinary random exits with a small weight (`trip`, `jump`, `butt` in
`guard_patrol`). To see one without waiting for it, start the chain there: `-chain=guard_patrol.trip`;
`-squad` shows five men at once, `-cam=high` looks down as a game would.

**Any way without turning.** A state with `"ways": "stand_rifle_ready_walk_*"` instead of a clip plays eight clips
of one gait, one for each direction, blended two at a time: a soldier keeps his rifle on you while he steps
aside or backs off. `animator_go(&soldier, direction)` every frame says where to, in the world;
`animator_look(&soldier, target, dt)` turns him to face something. `"phase": "keep"` on a transition carries on
at the same part of the step, from walk to run or into a crouch. A `*` in the name of a clip option stands for all
eight as well: that is how `soldier` aims on the move, the aiming idle's upper body on the walking legs. See
`anim/ways.odin`; in the sandbox `-chain=soldier.aim_walk -circle=8 -fire=fire@99`.

**Two characters.** `"scenes"` holds clips recorded together: `pipe_takedown`, `shoulder_throw`,
`chase_uppercut` (running), `sneak_uppercut` (walking) and `knife_takedown`. `scene_start` puts both on one clock, the stage laid around the victim, and slips the
attacker onto his spot; `scene_update` keeps them to each other as the actors were, with hands held on by
IK, until each goes on to his next chain. See `anim/scene.odin`, and `docs/03-two-person-mocap.md` for filming your
own. In the sandbox: `-scene=pipe_takedown`.

**Moving a dead man.** He doesn't play a clip: he goes limp in whatever pose he died in (`anim/limp.odin`, a
small ragdoll, about 40 microseconds a frame while he moves, nothing once he lies still). Who moves him decides how
(`"hauls"` in `chains.json`, `anim/haul.odin`): `shoulder_body` throws him over the shoulder, for the strong one;
`drag_body` drags him by the wrists, for everybody else.

```odin
h: anim.Haul
at, yaw := anim.haul_spot(chains, way, &commando, &guard)  // where to walk to first
anim.haul_start(&h, chains, way, &commando, &guard)
if !anim.haul_update(&h, dt) { ... }                       // every frame, instead of animator_update for the two;
                                                           // false once he lies still again
anim.chain_fire(&commando.player, "walk")                  // "halt", "drop"; turn commando.yaw to steer
```

If the carrier is shot, or anything else takes him out of his chain, the body falls. On its own a limp body is
`limp_start` and `limp_update`: for a shot man on a slope, or one who falls off a roof. In the sandbox:
`-scene=shoulder_body`, `-scene=drag_body`, with `-victim=death.back` for another way to have died and
`-fire=walk@7,left@9,straight@11,drop@13` to script it.

He lifts the way a weightlifter does: up to the hips, under it, and up with the weight on him. A man on his face is
rolled on to his back before he is dragged. Going limp never moves a body by itself: whatever bend the clip left him
in, he keeps, and his waist only turns so far, so he can't be wrung round like a towel.

**Carrying a wounded comrade.** The scene `lift_wounded` picks up a man who lies there hurt (the chain `wounded`),
`lay_wounded_down` sets him down where somebody can see to him; in between he lies in the other's arms, one arm round his
neck, whatever the chain `carry` has them do (`anim/carry.odin`):

```odin
if lifting && !anim.scene_update(&play, dt) {      // the scene lift_wounded is over: he has him
    lifting = false
    anim.carry_start(&carry, &commando, &comrade)
}
if carrying do anim.carry_update(&carry, dt)       // instead of animator_update for the two
// fire "walk", "run", "halt", "turn_left", "turn_right" at the commando; to lay him down:
anim.scene_start(&play, chains, lay_wounded_down, &commando, &comrade) // and no carry_update from here on
```

Both scenes are one recording, played backwards to lift (`"reverse"`). In the sandbox `-scene=lift_wounded` walks, runs
and turns with him and lays him down; `-fire=walk@8,lay_wounded_down@12` scripts it.

**First aid.** `first_aid` binds up the leg of a man in the chain `wounded` (which is where `lay_wounded_down` leaves
him), `revive` brings back one who doesn't move any more: chest and breath. Either way he gets up into the chain
`patched` and favours the leg: `"walk"`, `"halt"`, and `"recovered"` to end it. In the sandbox
`-scene=first_aid -fire=victim.walk@14` has him limp off (`victim.` fires at the other one). The hands that bind the
leg once milked a cow; `kneel_unarmed_bandage` is on the list to film.

**Two people who were recorded together.** `lead_prisoner` walks a man off by the elbow, `haul_prisoner` drags him along
by the arm while he digs his heels in; `guards_chat`, `guards_bottle` and `guards_quarrel` are two guards who aren't
watching. All are ordinary scenes: `-scene=guards_bottle`. For one man, the chain `surrender` puts his hands up and
keeps them there until `"down"` (on the floor) or `"run"`; `guard_meal` eats until `"alert"`.

**A hostage.** `take_hostage` grabs a guard from behind, an arm round his neck and the pistol at his head. From then on
he stands on his own feet, but keeps his place before the commando and turns with him:

```odin
if taking && !anim.scene_update(&play, dt) {
    taking = false
    anim.carry_start(&carry, &commando, &guard, held = true)
}
if carrying do carrying = anim.carry_update(&carry, dt)   // false once he isn't held any more
anim.carry_fire(&carry, "back")                           // at both: "back" and "halt" to back away, "release"
```

Released he is shoved off, falls on his face, scrambles up and runs (`shoved`, then `guard_flee`). If either is shot,
`carry_update` returns false and the two are on their own; fire `"release"` at a guard who is still in `held` then.

More on the file:

- `"legs": "stand_unarmed_idle_4"` on a clip puts its upper body on another clip's hips and legs: for a gesture
  whose legs the capture lost (the cap), or one to be made while walking. chaincheck fails on a clip with
  a joint that never leaves the rest pose while the rest of him moves.
- `"travel": "feet"` on a clip downloaded in place gives it back the way it goes, worked out from the feet that
  stand; `"hands"` from the hands on a ledge. See `docs/04-in-place-clips.md`.
- `"hands_down": 0.35` brings a clip's hands down by so many metres, the arms stretched and the back bent for it.
- `"lean": 25` bends him forward from the hips by so many degrees, his eyes staying level: with `"legs"`, what was done
  standing is done crouched, without his head coming up over the wall (`crouch_pistol_draw`).
- Leave a gait on `"loop": true` when the state only lasts one round of it (`"on": "end"` fires at the end of a cycle
  too): a clip that has ended stands still during the crossfade, one that loops keeps walking (`hit_run`, `stumble`).
- `"at": "cycle_end"` latches the flag and switches at the end of the current
  loop cycle, so hands and feet are where the next clip expects them.
- `"align"` keeps the hips where they are at the seam and moves the root
  instead. Clips from different sources start at different heights (the ladder
  loop starts 33 cm above where the ladder start ends), so use `"full"` there;
  keep `"none"` or `"horizontal"` for ground locomotion so height doesn't drift.
- A flag that comes while an earlier crossfade still runs waits for it, and the crossfade
  runs three times as fast: tapping move, halt, move never makes the pose jump.
- `"blend"` crossfades (smoothstep). The outgoing clip keeps playing, and root
  motion is blended by the same weight, so speed eases from one clip to the next.
- `"to"` is a state, `"done"` (the game takes over) or `"@chain"` / `"@chain.state"`.
- `"clip"` can be a pool for variation: `["stand_unarmed_run_fwd_1", "stand_unarmed_run_fwd_2"]` or
  `[{ "name": "stand_unarmed_idle_1", "weight": 3 }, "stand_unarmed_idle_2"]`. A take is picked each time the
  state is entered. With `"reroll": true` a looping pool also picks a new take at
  every cycle end (crossfade `"reroll_blend"`, default 0.2 s; `"reroll_align"`,
  default `"horizontal"`), never the same take twice in a row. Picks come from
  the seed passed to `chain_start` (`Animator.seed` per character), so a run
  replays exactly. chaincheck prints every take pair's seam so you can see
  whether a pool is safe to reroll.
- `"loop"` can be left out: fbx2anim stores whether each clip loops in the
  `.anim` header, and every clip in a pool must agree. Writing `"loop"` overrides
  it; chaincheck notes where the two disagree (often a bad rename).
- Under `"clips"`, `"vertical_root_motion": true` moves a clip's net rise into
  root motion (ladders, climbing, stairs) so it loops in place. Don't use it
  on clips that only bend the legs (`kneel_unarmed_to_stand_1`); the feet must stay down.
  `"turn_root_motion": true` moves its turn into the character's heading (see
  Turns above).
  `"turn": 180` faces a whole clip round (degrees, about the hips' start) for clips
  recorded facing another way than the clips around them.

  An entry with `"from"` makes a new clip out of another: `"reverse": true` plays it
  backwards, `"mirror": true` swaps left and right, `"trim": [1.2, 0]` keeps a part
  (seconds). The crawl forward is the crawl back reversed, the peek to the right a mirrored
  one. chain_load adds these to the clips, so it takes `&clips`.

  Ladder clips have to share a ladder as well as a facing: hands and feet on one
  upright plane. `ladder_unarmed_climb_up_2` and `_slow` climb a leaning ladder (their
  feet trail the hands by 26 - 30 cm), so between upright clips they put the body
  through the rungs. chaincheck fails a chain whose body does that.

Typos fail the whole file with a message naming each one (unknown clip, state,
flag if you pass `known_flags`, bad `at`/`align`). The file may use comments.

```odin
clips := anim.clip_load_folder("assets/anims")
chains, ok := anim.chain_load("assets/chains.json", &clips)     // before retargeting
rts := ...                                               // anim.retarget per clip, same order

p: anim.Chain_Player
anim.chain_start(&p, chains, anim.chain_find(chains, "ladder_up"))

// every frame
anim.chain_set_flag(&p, "at_top", soldier_at_top_of_ladder)
root += anim.chain_update(&p, rts, dt)       // model space, like root_motion_at
anim.chain_sample(&p, rts, pose)              // a transform per bone
if p.done { /* back to locomotion */ }
```

`odin run tools/chaincheck` loads the file and plays every chain through on
`assets/glb/player.glb`, the same way the sandbox does (`anim.run_record`). It
prints where each state starts, the travel per loop cycle, how much each seam
pops (the largest sudden change in the hips' movement), and for ladder chains how
many holds land on the ladder and whether IK can put each of them on its rung. It
exits 1 if the file doesn't load, a chain doesn't finish or a seam pops more than
5 cm; with `-strict`, holds that miss the ladder or that IK can't reach fail too. Use the numbers to place anchors: on `player.glb` the ladder
rises 0.46 m per cycle plus about 2.26 m for start and top.

## Tests

```sh
odin test anim                                   # synthetic clips: no files, window or GPU
odin test model                                  # the character loader, on player.glb
odin run tools/chaincheck                        # every chain on the real clips, no window either
```

The tests build one-bone clips whose motion they know exactly, and check the
chain file's validation, transition timing (clip end, cycle-end latching,
interrupts), root motion across cycle ends, seam alignment with and without
crossfades, the Rig's units and axes, the Animator, and `run_record`. CI
(`.github/workflows/tests.yml`) runs vet on every package, the tests, chaincheck and
the sandbox (one picture) on every push to main and every pull request.

### Checking a ladder

A chain with a `"ladder"` hint gets a ladder in the sandbox, fitted to its
climbing loop: the rung spacing is the loop's rise per cycle over its rungs per
cycle, and the rung heights and the ladder's plane come from where the loop's
feet and hands hold still. Every hold of the whole chain is then measured
against it, in the Inspector's **Ladder holds** table and as dots in the scene.
On `player.glb`:

| part | holds vs the fitted ladder |
| --- | --- |
| `climb` (`ladder_unarmed_climb_up`) | on the rungs (0 cm); the feet drift 2.5 cm per cycle towards the ladder |
| `enter` (`stand_unarmed_to_ladder`) | last foothold 3.5 cm high and 7 cm off the plane |
| `top` (`ladder_unarmed_pull_up_ledge`) | 0.65 to 2 m in front of the ladder: a ledge pull-up, not a ladder exit |

**Snapping the holds.** With **snap holds onto the rungs** (on by default, in the
Ladder holds section) the sandbox moves every rung hold exactly onto its rung and
the ladder's plane by two-bone IK (`anim/limbs.odin`): arm or leg bends to reach,
the correction eases in over a sixth of a second before the hold and out after it.
Only holds within 15 cm of the ladder's plane are rung holds (not a foot standing on
the platform at the top), and a hand still from the first frame is the starting
stance, not a grip. On `player.glb` that is 9 holds, moved by up to 13 cm
(`enter`'s first foothold), all within reach.

**Locking the feet.** With **lock feet while they stand** (on by default, in the
Run section) every foot contact of a chain run is held on one spot by leg IK,
easing in and out like the rung holds, so feet don't drift within a clip or across
the blend between two clips. chaincheck reports it per chain ("feet: N plants
locked by IK"); on `player.glb` the slides it takes out are about a centimetre.

**In a game**, `anim.animator_hold(&animator, .Left_Hand, rung_world_point, weight)`
does the same with the game's own ladders, ledges or steps: the limb bends to put
the hand or foot on the point when the character is posed; ease `weight` from 0 to
1 and back, and 0 releases it.

**Uneven ground.** Clips are recorded on a flat floor. Set `animator.ground` to a
function returning the ground's height at a world x, z (and `ground_user` for its
data) and the character fits the ground when posed (`anim.limb_ground`), by how much
it is lying (from its hips' height over the floor):

- standing or crouching: each foot is raised or lowered by how far the ground under
  it is from the floor at the character's position and tilted to the slope, and the
  body comes down by the lower foot's difference so that foot can reach; the body
  stays upright
- lying or sitting: the whole body is tilted onto a plane fitted to the ground
  under its hips, head, hands and feet, then each hand and foot on the floor is
  raised or lowered by how far the ground under it is from that plane (a step edge)

Arms and legs follow by IK, and the changes ease over time, so a foot crossing a
step edge mid-stride doesn't pop. Keep `position.y` on the ground under the
character. In the sandbox, View's **ground** (or `G`) puts any clip or chain on a
sideways slope or on steps; playing eases as a game would, paused or scrubbing shows
the exact fit.

## Layout

| Path | What |
| --- | --- |
| `tools/fbx2anim/` | FBX → `.anim` converter: `fbxclip` to read, `anim.clip_save` to write |
| `fbxclip/` | one FBX take → `anim.Clip` (uses ufbx; tools and sandbox only, not the game); `cut.odin` cuts clips out of a long take |
| `anim/clip.odin` | `.anim` loading and saving |
| `anim/bones.odin` | other skeletons' bone names → Mixamo's, left ↔ right names |
| `anim/tune.odin` | overdrive, arm space / height, intensity, height, elbows, trim, mirror: a tuned copy of a clip |
| `anim/limp.odin` | a limp body: a small ragdoll that takes over from any pose |
| `anim/haul.odin` | a dead man dragged by the wrists or thrown over a shoulder |
| `anim/carry.odin` | a wounded man in someone's arms, hung on the hands; a hostage held in front |
| `anim/travel.odin` | travel for clips downloaded in place, from the feet or the hands |
| `anim/ik.odin` | two-bone IK (thigh-shin-foot, upper arm-forearm-hand) on world poses |
| `anim/limbs.odin` | the model's hands and feet on targets: pose sampling, limb IK |
| `anim/skeleton.odin` | a character's bones and poses, as plain data |
| `anim/retarget.odin` | retargeting onto a skeleton |
| `anim/chain.odin` | chains: JSON loading, validation, player |
| `anim/animator.odin` | Rig (per model) and Animator (per character): the game's API |
| `anim/inspect.odin` | playing a chain through: per-frame snapshots, seams, holds, fitted ladder |
| `anim/*_test.odin` | tests (`odin test anim`) |
| `assets/chains.json` | ladder, fall and run-stop chains |
| `tools/chaincheck/` | plays every chain, reports seams and holds, fails on pops |
| `tools/libgraph/` | which clips can follow which across whole libraries: stances, the connected core, dead ends, clips to fix |
| `model/` | a character's `.glb`: skeleton, mesh, materials; no window or GPU |
| `skin/` | draws characters with WebGPU, bent to their poses on the GPU |
| `main.odin` | sandbox: loading, playback, what is in the scene |
| `view.odin` | sandbox: the camera and the passes of a frame |
| `panels.odin` | sandbox panels: library, inspector, timeline |
| `sources.odin` | sandbox Files: listing a folder of FBX files, loading the selected one, rename / trash / undo |
| `tune.odin` | sandbox Tune: tuning the selection, saving it as .anim |
| `gui/` | microui on owgpu's canvas (from sandtable) |
| `ufbx/` | ufbx Odin bindings and prebuilt macOS `ufbx.dylib`; `ufbx/c/` is the C source, to rebuild it |
| `assets/takes/` | long takes and `cuts.tsv`, the clips cut out of them by the same converter |
| `assets/game_ready/` | the clips the game uses, converted into `assets/anims/` (generated, not committed) |
| `assets/CMU/`, `assets/rokoko/` | mocap datasets, archived once `tools/libsort` has built the library (see `assets/README.md`) |
| `assets/mixamo_todo/`, `assets/meshy_todo/` | inboxes for new downloads; keepers enter `game_ready` through `assets/plan/library.tsv` |
| `assets/plan/` | the library plan: naming grammar, `library.tsv`, slots, shot list |
| `tools/libsort/` | builds `game_ready` from `library.tsv`: renames, copies, and rewrites `chains.json` (Go) |
| `docs/` | hand-overs for new sessions: game chains, the motion-model track, filming two people |
| `tools/cmurename/` | sorts the numbered CMU files into named category folders (Go; `plan.tsv` is the mapping) |
| `tools/mixamograb/` | bulk Mixamo download (Go) |

## Adding characters and clips

- **Clips:** drop FBX files into `assets/game_ready/` and re-run the converter. A stretch of a long take is a
  line in `assets/takes/cuts.tsv` instead: `loop` closes it, and it faces forward however he stood. From Mixamo,
  "Without Skin" downloads are enough (only the skeleton is used). A file with
  several takes becomes one `<name>_<take>.anim` per take; an empty take beside a
  real one (some Mixamo files carry a still "Take 001") is skipped. Clips from other
  sources (Unreal, CMU, Biped, HumanIK, Rokoko skeletons) convert too; check them in
  the sandbox's Files first. CMU and Rokoko exports start with a calibration T-pose
  frame; the converter cuts leading T-pose frames off (`fbxclip.tpose_lead`) and says so.
- **Characters:** export as `.glb` with a Mixamo-named skeleton. Mixamo's
  auto-rigger produces one; in Meshy pick the **Mixamo** skeleton template
  (its default 24-bone `meshyrig` uses different names). Bones the clips don't
  know (extra props, face bones) are fine; they keep their rest pose.

## Building ufbx on other platforms

The sandbox and the converter link ufbx. CI builds the Linux library the same way.

```sh
# macOS (prebuilt in ufbx/)
clang -c ufbx/c/ufbx.c -o ufbx/c/ufbx.o -O3 && clang -dynamiclib -o ufbx/ufbx.dylib ufbx/c/ufbx.o && rm ufbx/c/ufbx.o
# Linux
clang -c ufbx/c/ufbx.c -o ufbx/c/ufbx.o -O3 -fPIC && ar rcs ufbx/ufbx.a ufbx/c/ufbx.o && rm ufbx/c/ufbx.o
# Windows
clang -c ufbx/c/ufbx.c -o ufbx/c/ufbx.obj -target x86_64-pc-windows-msvc -O3 && lib /OUT:ufbx/ufbx.lib ufbx/c/ufbx.obj
```

A tutorial series on state machines and animation (its code is raylib, the ideas are not):
https://www.youtube.com/watch?v=Esc4OQwPThE&list=PLM8OyNBEqlLXWOC85N0nWEHI8ujnjXttJ
