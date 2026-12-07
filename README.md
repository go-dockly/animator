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

## Layout

| Path | What |
| --- | --- |
| `tools/fbx2anim/` | FBX → `.anim` converter (uses ufbx) |
| `anim/clip.odin` | `.anim` loading |
| `anim/retarget.odin` | retargeting onto a raylib model |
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
