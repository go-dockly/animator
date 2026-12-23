# Two-person mocap: how to film it, and how to get it into the game

For takedowns, dragging, tying up, chatting: any scene where two people touch or have to stand
right to each other. Written for [RGB MoCap](https://github.com/toyxyz/toyxyz_RGBMocap) (toyxyz,
free, Windows + NVIDIA), but the filming half holds for any tool.

What it says about the app was read out of its guides and source (commit `02d07f1`, 23 December 2026),
**not tried**: nobody here has run it yet. It changes daily. That is why step 4 below is a test. The
filming advice is ours.

**The short version**

1. Read the licence section first if the game is going to be sold.
2. Two or more fixed cameras, started in sync, MAMMA mode. One camera: PromptHMR.
3. Both people visible, dressed differently, a step apart at the start and the end, standing still.
4. Film one ten-second test and bring it all the way into the sandbox before filming the rest.
5. Export both people in one go: FBX, **"Place at origin" off**, no T-pose before the motion.

## What the game needs from a pair

- **One recording, one clock.** Both clips have the same length and frame rate. `chain_load`
  refuses a scene whose clips differ by more than 0.05 s.
- **One space.** Each clip keeps where its actor stood. That is all the engine needs to put the two
  back together: `shoulder_throw` came that way, and its hands meet within 16 cm for two seconds
  without a single number in `chains.json`. A pair that was centred one by one (most of Mixamo's)
  has lost that, and the spacing has to be guessed back (`at`), as for `pipe_takedown`.
- **Both feet of both people seen**, or they slide.
- **A calm start and end.** The attacker comes from a crouch or a walk, and the game slips him onto
  his spot in about 0.35 s. That works best standing or stepping. If a take has to start at a run, as
  `chase_uppercut` does, both must come running into it in the game too, or they seem to slide:
  chaincheck prints the speed each comes in at next to the speed his clip starts at.

## Licence: before you film a whole library

The app's own code is MIT, but that covers none of the motion models or body models it runs. What its
notices and guides say:

| part | terms as stated there |
|---|---|
| MAMMA | registered, noncommercial / restricted use |
| PromptHMR | non-commercial scientific research only |
| GVHMR, and ExMR which derives from it | education, research and non-profit only |
| VGGT-Omega (MAMMA's automatic cameras) | noncommercial research licence |
| SMPL / SMPL-X bodies | the provider's restrictions, registration needed |
| **FlowHMR** | the model's weights are for non-commercial use, **but the motion it makes may be used commercially**, with the settings below |

So the two modes that are good at contact are the two with the strictest terms. Whether those reach the
animation you export is not spelled out, and we are not lawyers. If the game is or may be sold, ask the
authors of MAMMA (and of SMPL-X) in writing before this footage becomes part of it. Until then, note in
`library.tsv` which mode each clip came from, so it can be swapped out.

**For solo clips of a game that is sold**, the app's README names FlowHMR settings meant for that: Body Model
*SOMA-X*, Static Camera, HaMeR Finger Refinement off. That rig has 77 bones under other names (its `LeftLeg`
is the thigh), which our converter would get wrong: import a Mixamo character (X Bot) in the app, *Retarget*
the person onto it, and use *Export Character...*. Fine for scenes without contact too, if you place the two with
`at`.

## Which mode

| | MAMMA | PromptHMR | ExMR, FlowHMR, GVHMR |
|---|---|---|---|
| cameras | two or more, fixed, in sync | one, best fixed | one |
| two people | matched across the views | solved together | each on his own |
| for | grappling, throws, dragging | when there is only one camera | two people who don't touch; everything solo |
| fingers | yes | no | yes (GVHMR: optional) |
| longest clip | 60 s, untested that long | 60 s at 30 fps | - |

- The one-person modes process each person independently, and people who overlap can be swapped.
  Don't use them for contact.
- PromptHMR places two people better than separate runs, but its motion is rougher than ExMR's by the
  app's own comparison.
- Both MAMMA and PromptHMR need a setup of their own (`Setup_MAMMA.cmd`, `Setup_PromptHMR.cmd`): Visual
  Studio 2022 C++ build tools, CUDA Toolkit 12.8, about 18 GiB free while installing, and for some
  files an account and accepted terms. Do this days before filming, and run the app on any clip.

## The place

- An area of at least 4 x 4 m, flat, not slippery. Mats for anything that ends on the floor; plain
  ones, so the feet stay visible against them.
- Even light, no sun patches, nobody else in the picture (also not in mirrors).
- A background with clear uprights: door frames, shelves, corners. MAMMA finds out which way is up
  from it, and stops if it can't.
- **Tape on the floor:** a cross for the middle and an arrow for "forward". Mark each actor's starting
  spot with tape too, so every take starts the same.

## The cameras

- **Two at least, three is better.** Two about 90 degrees apart; a third opposite, so that whoever is
  hidden from one is seen by another. The app's own tests used two to four.
- Chest to head height, 3 - 5 m away, tilted slightly down. Everybody in the frame, head to feet, for the
  whole move, including the fall. Leave a margin.
- **Fixed:** tripods, no zoom, no stabilisation, no auto-framing. Lock focus and exposure.
- Same settings everywhere: 1080p is enough (MAMMA scales down to that) and 30 fps too (it works at 30).
  What matters is a fast shutter, 1/250 s or shorter, or fast hands smear.
- Name the files `camera_01.mp4`, `camera_02.mp4`. **Everyone has to be visible in the first one**: it
  decides who is who.

**Sync.** The app doesn't align anything: the videos have to start at the same moment. Start all
cameras, then clap once where all of them see it. Afterwards cut each video to start on the frame where
the hands meet:

    ffmpeg -ss 00:00:07.433 -i raw_01.mp4 -an -c:v libx264 -crf 16 camera_01.mp4

Use the clap you see, not the one you hear: sound arrives late, and differently at each camera.

## The two of you

- **Different clothes:** one light, one dark, both plain and close-fitting. No long coats, skirts or loose
  sleeves; shoes that stand out from the floor. Hair out of the face.
- **Similar height, if you can choose.** Each person is fitted to the same game character on his own, and
  steps are scaled by leg length. Ten centimetres of difference is fine; with a child and an adult the
  hands won't meet.
- Props: a rolled magazine for the pipe, a marker pen for the knife. **Never a real blade, and nothing
  hard near a head.** Real contact only for holds, at half force; blows stop a hand's breadth short, and
  the engine closes the gap (`contacts`).
- Agree on a word that stops everything. Rehearse slowly three times, then film at about 80 % speed: it
  is safer, tracks better, and `speed` in `chains.json` brings it back.

## A take

1. All cameras run. Someone says the name and the take: "strangle, take two".
2. Clap.
3. Both on their marks, a step or more apart, **not touching, standing upright and still for two seconds**.
   The app takes the scale of everything from how tall somebody stands at the start.
4. The move, once.
5. Hold the last pose for two seconds. The victim stays down.
6. Three good takes of each move. They become a pool, and leave you a choice.

No T-pose in pairs, unlike solo clips. The converter cuts one off the start; cut from only one of the two,
the clips no longer match.

Keep each take under about 15 s. Memory and time grow with length, and fitting takes minutes even for
short ones: the app's authors needed 12 minutes for 14 s with three cameras on an RTX 5090.

## What to film

In this order. Names are what the files should be called: `<stance>_<weapon>_<move>_attacker` and
`_victim`, then `_2`, `_3` for more takes.

| # | scene | names | watch for |
|---|---|---|---|
| 0 | **Test:** walk up, hand on the shoulder, he turns round | `test_shoulder_tap_*` | take this one all the way into the sandbox first |
| 1 | Knife from behind: hand over the mouth, stab to the kidney, lower him down | `stand_knife_takedown_*` | the hand on the mouth has to stay seen by one camera |
| 2 | Strangle from behind, down to the knees | `stand_unarmed_strangle_*` | arms hide each other: three cameras |
| 3 | Drag a body: grab under the arms, | `crouch_unarmed_drag_start_*` | three separate takes, each starting in the pose the last one ended in |
| | walk backwards a few even steps, | `crouch_unarmed_drag_walk_*` | end in the pose it began in: it loops |
| | let go | `crouch_unarmed_drag_stop_*` | |
| 4 | Tie up someone lying on his belly | `kneel_unarmed_tie_up_*` | camera high enough to see the hands |
| 5 | Surrender: hands up, turn, hands on the back | `stand_rifle_arrest_*` | |
| 6 | Two guards chatting, 30 s, small gestures | `stand_unarmed_chat_*` | loops: end as you began. No contact, so any mode will do |
| 7 | One gives the other a light | `stand_unarmed_give_light_*` | hands stay 10 cm apart, that is fine |

The one who starts it is the attacker, also when they only chat.

## In the app

**MAMMA (several cameras)**

1. Choose **MAMMA** first, then open all the synced videos together.
2. Drag the ends of the timeline's **Video** track to the move, from half a second before it, with both
   standing upright: one trim applies to all views.
3. **Reference Height:** head to sole, in metres; measure it, with shoes. There is one number for the whole
   scene, and its guide doesn't say whose, one more reason for two people of the same height.
4. **People: 2.** Leave the cameras on automatic. If it says it can't find the vertical, film with a
   clearer background, or give it calibrated cameras.
5. Reconstruct, then look at it from the side and from above: do the feet stand on the floor, do the hands
   meet, is anyone swapped after the contact?
6. Leave foot correction on. Hand correction is off by default.

**PromptHMR (one camera)**

1. Fixed Camera, **People: 2**, **Interaction Prompt** on: the defaults. Try the prompt off as well.
2. The camera stands to the side, so neither hides the other. Depth, towards and away from the camera, is
   what it gets wrong first; let the move go across the picture.

**Export, both modes: File > Export...**

| option | set to | because |
|---|---|---|
| Format, profile | FBX, Generic / Blender | its bones are named like Mixamo's; no retargeting needed |
| Export scope | All takes for checked people, both checked | one file each, in the space they shared |
| **Place at origin** | **off** | it centres each person on his own and throws the spacing away |
| Add T-pose / A-pose before motion | off | one frame more, and the converter cuts it again |
| Symmetrical rest pose | off | moves hands and feet a little, away from their contacts |

- The window **remembers your last choices**. If you exported solo clips centred, that box is still ticked.
- One file per person is what you want. If somebody has **two** files, the app lost him on the way and split him
  into takes: use another recording, or trim to the part where both are there throughout.
- **File > Save Project As** too. It keeps the videos, so a better model next year can be run on them.

## Into the game

Rename the files and put them in the library:

    assets/game_ready/stand_unarmed_strangle_attacker.fbx
    assets/game_ready/stand_unarmed_strangle_victim.fbx

    odin run tools/fbx2anim -- assets/game_ready assets/anims

Add the scene to `assets/chains.json`:

```json5
"scenes": {
  "strangle": {
    "attacker": { "clip": "stand_unarmed_strangle_attacker", "from": "@commando_crouch.idle", "then": "@hit.ready" },
    "victim":   { "clip": "stand_unarmed_strangle_victim", "from": "@guard_idle" },
    "start": 0.4, "end": 6.0,                       // seconds of the recording
    "contacts": [ { "hold": "attacker.right_hand", "on": "victim.Neck", "from": 1.2, "to": 4.8 } ],
    "events": { "grab": 1.2, "limp": 4.1 }          // for sounds and damage
  }
}
```

Look at it, and let chaincheck measure it:

    odin run . -- -scene=strangle
    odin run tools/chaincheck

chaincheck says how far apart hand and bone are *as recorded*, before IK. That number tells you how good the
capture is:

| as recorded | |
|---|---|
| up to 10 cm | excellent |
| 10 - 20 cm | fine, IK closes it |
| 20 - 35 cm | IK will visibly pull the arm; shorten the contact, or film again |
| more | it fails: wrong times, or the clips don't share a space |

In the game:

```odin
play: anim.Scene_Play // kept between frames, one per scene that is running
strangle := anim.scene_find(chains, "strangle")
d, turn := anim.scene_distance(chains, strangle, &commando, &guard)
if d < 0.6 && abs(turn) < 0.8 do anim.scene_start(&play, chains, strangle, &commando, &guard)

// every frame, instead of animator_update for these two, for as long as it returns true
if anim.scene_update(&play, dt) {
    if anim.scene_event(&play, "grab") do play_sound(...)
}
```

## When something is off

| what you see | why | what to do |
|---|---|---|
| Both stand in the same spot | "Place at origin" was on, or each came from a project of his own | export again from one project, with it off; else `"at": [x, z]` on the victim, fitted at the moment of contact |
| The victim faces the wrong way | the same | `"facing": 180` on him |
| "not one recording?" | a person split into takes, or a T-pose cut from one | another recording or a shorter trim; no T-pose |
| They swap bodies after the hold | similar clothes, or both hidden | clothes, a third camera, `People: 2` |
| One floats or sinks | the scale or the vertical was guessed wrong | measure the reference height; clearer background |
| Hands miss by the same distance all the way through | different heights | a contact with `gap`, or move him with `at` |
| Feet slide | feet out of the picture or hidden | camera further back, foot correction on |
| He jerks at the start | the take starts in the middle of a run | start earlier, or a longer `settle` |

Fitting `at` by hand: find in the sandbox the second where the attacker touches (his clip) and the second
where the victim reacts (his). They should be the same. Then the spacing is where his hand or foot is at
that moment, less where the victim's body is.

## Sources

- [RGB MoCap](https://github.com/toyxyz/toyxyz_RGBMocap),
  [user guide](https://github.com/toyxyz/toyxyz_RGBMocap/blob/main/docs/USER_GUIDE.md),
  [MAMMA](https://github.com/toyxyz/toyxyz_RGBMocap/blob/main/docs/MAMMA.md),
  [PromptHMR](https://github.com/toyxyz/toyxyz_RGBMocap/blob/main/docs/models/PROMPTHMR.md),
  [third-party notices](https://github.com/toyxyz/toyxyz_RGBMocap/blob/main/THIRD_PARTY_NOTICES.md)
- `anim/scene.odin` for everything a scene can say; `shotlist.md` for the solo moves still missing.
