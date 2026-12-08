# animator

Sandbox for sharing one animation library across many characters in raylib + Odin.

Mixamo and Meshy hand out animations as FBX, one file per clip, each baked onto
their own sample character. Instead of re-rigging every clip onto every
character in Blender, clips are converted once into a small `.anim` format and
**retargeted at load time** onto whichever character plays them. A character
only needs a humanoid skeleton with Mixamo bone names (`Hips`, `Spine`,
`LeftUpLeg`, ...; any `mixamorig:` style prefix is ignored).

```
fbx/*.fbx  --(tools/fbx2anim, once)-->  anims/*.anim  --(anim.retarget, at load)-->  any character .glb
```

## Run

```sh
odin run tools/fbx2anim -- fbx anims   # convert every clip in fbx/ (re-run when you add clips)
odin run .                             # sandbox: all clips on glb/player.glb
```

Sandbox keys: `LEFT/RIGHT` clip, `SPACE` pause, `UP/DOWN` speed, `M` root motion
(travel / in place), `L` loop / play once, `B` mesh / mesh + bones / bones, mouse
drag to orbit, wheel to zoom.

## Using it in a game

```odin
import "anim"

clips := anim.clip_load_folder("anims")               // once
rt, ok := anim.retarget(soldier_model, clips[i])     // once per (character, clip)

// every frame
rl.UpdateModelAnimation(soldier_model, rt.animation, anim.frame_at(rt, t, loop = true))
soldier_model.transform = rl.QuaternionToMatrix(1 / rt.correction)   // stand the model up, facing +Z
```

`rt.animation` is a plain `rl.ModelAnimation` in the model's own bone order, so
`rl.UpdateModelAnimationEx` blending works as usual.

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
every clip plays in place. `anim.root_motion_at(rt, t, loop)` returns the travel
in model space; `rt.root_motion[last] / rt.duration` is the speed the clip was
animated for. Driving your movement at that speed (or picking the playback rate
from your movement speed) keeps the feet from sliding. Turn clips (`turn_left`,
`turn_right`) rotate the hips 90° and leave rotating the character to the game.

## Chains

Moves made of several clips (`climb_ladder_start → climb_ladder → climb_top`,
`jump_up → fall_idle → fall_land | fall_roll`) are described in `chains.json` and
played by `anim.Chain_Player`. The file holds the graph; the game owns the
conditions. JSON only names flags (`"on": "at_top"`), and the game sets them.

```json5
"ladder_up": {
  "start": "enter",
  "interrupts": [ { "on": "hit", "to": "@fall.falling", "blend": 0.2 } ],
  "states": {
    "enter": { "clip": "climb_ladder_start", "next": [ { "to": "climb", "on": "end", "align": "full", "blend": 0.15 } ] },
    "climb": { "clip": "climb_ladder", "loop": true, "interruptible": true,
               "next": [ { "to": "top", "on": "at_top", "at": "cycle_end", "align": "full", "blend": 0.3 } ] },
    "top":   { "clip": "climb_top", "next": [ { "to": "done", "on": "end" } ] }
  }
}
```

- `"on": "end"` switches when the clip finishes; any other value is a flag.
- `"at": "cycle_end"` latches the flag and switches at the end of the current
  loop cycle, so hands and feet are where the next clip expects them.
- `"align"` keeps the hips where they are at the seam and moves the root
  instead. Clips from different sources start at different heights (the ladder
  loop starts 33 cm above where the ladder start ends), so use `"full"` there;
  keep `"none"` or `"horizontal"` for ground locomotion so height doesn't drift.
- `"blend"` crossfades (smoothstep). The outgoing clip keeps playing, and root
  motion is blended by the same weight, so speed eases from one clip to the next.
- `"to"` is a state, `"done"` (the game takes over) or `"@chain"` / `"@chain.state"`.
- Under `"clips"`, `"vertical_root_motion": true` moves a clip's net rise into
  root motion (ladders, climbing, stairs) so it loops in place. Don't use it
  on clips that only bend the legs (`crouch_stand`); the feet must stay down.

Typos fail the whole file with a message naming each one (unknown clip, state,
flag if you pass `known_flags`, bad `at`/`align`). The file may use comments.

```odin
clips := anim.clip_load_folder("anims")
chains, ok := anim.chain_load("chains.json", clips[:])   // before retargeting
rts := ...                                               // anim.retarget per clip, same order

p: anim.Chain_Player
anim.chain_start(&p, chains, anim.chain_find(chains, "ladder_up"))

// every frame
anim.chain_set_flag(&p, "at_top", soldier_at_top_of_ladder)
root += anim.chain_update(&p, rts, dt)       // model space, like root_motion_at
anim.chain_apply(&p, model, rts)
if p.done { /* back to locomotion */ }
```

`odin run tools/chaincheck` loads the file, runs every chain on
`glb/player.glb` and prints where each state starts, the travel per loop cycle
and the largest sudden change in the hips' movement (a pop at a seam). Use the
numbers to place anchors. On `player.glb` the ladder rises 0.46 m per cycle
plus about 2.26 m for start and top.

In the sandbox, `C` switches to chains: `LEFT/RIGHT` pick a chain, `1-9`/`ENTER`
fire the flags the current state listens to, `R` restarts.

## Layout

| Path | What |
| --- | --- |
| `tools/fbx2anim/` | FBX → `.anim` converter (uses ufbx) |
| `anim/clip.odin` | `.anim` loading |
| `anim/retarget.odin` | retargeting onto a raylib model |
| `anim/chain.odin` | chains: JSON loading, validation, player |
| `chains.json` | ladder, fall and run-stop chains |
| `tools/chaincheck/` | runs every chain and reports seams |
| `main.odin` | sandbox viewer |
| `ufbx/` | ufbx Odin bindings and prebuilt macOS `ufbx.dylib` |
| `deps/` | ufbx C source, to rebuild the library |

## Adding characters and clips

- **Clips:** drop FBX files into `fbx/` and re-run the converter. From Mixamo,
  "Without Skin" downloads are enough (only the skeleton is used).
- **Characters:** export as `.glb` with a Mixamo-named skeleton. Mixamo's
  auto-rigger produces one; in Meshy pick the **Mixamo** skeleton template
  (its default 24-bone `meshyrig` uses different names). Bones the clips don't
  know (extra props, face bones) are fine; they keep their rest pose.

## Building ufbx on other platforms

```sh
# macOS (prebuilt in ufbx/)
clang -c deps/ufbx.c -o deps/ufbx.o -O3 && clang -dynamiclib -o ufbx/ufbx.dylib deps/ufbx.o && rm deps/ufbx.o
# Linux
clang -c deps/ufbx.c -o deps/ufbx.o -O3 -fPIC && ar rcs ufbx/ufbx.a deps/ufbx.o && rm deps/ufbx.o
# Windows
clang -c deps/ufbx.c -o deps/ufbx.obj -target x86_64-pc-windows-msvc -O3 && lib /OUT:ufbx/ufbx.lib deps/ufbx.obj
```

The previous README linked this tutorial series on state machines and animation in raylib:
https://www.youtube.com/watch?v=Esc4OQwPThE&list=PLM8OyNBEqlLXWOC85N0nWEHI8ujnjXttJ
