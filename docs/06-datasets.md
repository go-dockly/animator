# What the datasets have for the game

`assets/todo` held four sets in December 2026: 3,061 FBX files, 3 GB. All but three were converted, every name was read,
and about 150 that sounded like something for the game were looked at as strips of stick figures. The dancing, sport,
gestures and children's games were passed over by name.

| set | files | what it is good for | terms |
|---|---|---|---|
| CMU | 2,342 | **real recordings of two people** (`pair`), work, dragging, falls, swimming. Rough hands and feet | free to use, change and pass on; credit in its README |
| Rokoko | 499 | acting: a guard at his meal, a hold-up, a medic, checkpoints. Long takes to cut | free for commercial projects; passing the files on isn't mentioned |
| Meshy | 156 | half was in the library already | see `docs/02-motion-model.md` |
| MoCap Online | 64 | small samples: aiming with a pistol while crouched, the cleanest loops of all | in a game yes, **the files themselves must not be passed on** |

## In the library now

**Two people, recorded together**, so they stand and touch as they did: `lead_prisoner` (by the elbow), `haul_prisoner`
(by the arm, his heels dug in), `guards_chat`, `guards_bottle`, `guards_quarrel`; `stand_unarmed_march_attacker` and
`_victim`, side by side in step, without a scene so far.

**A pistol in both hands, crouched**: `crouch_pistol_aim_walk_fwd`, `crouch_pistol_aim_idle` and `crouch_pistol_fire` in the chain
`commando_pistol`. They are MoCap Online's (`W1_CrouchWalk_Aim_F_Loop`, `W1_Crouch_Aim_Idle`, `W1_Crouch_Fire_Single`): they may be
in a game, but **the FBX files must not be public**, so this repo has to stay private while they are in it. Their rest pose
is whatever the exporter was left in; the converter takes the T-pose from the skin instead and says so.

**Cut out of long takes.** They lie whole in `assets/takes`; `cuts.tsv` says which seconds make which clip, and
fbx2anim cuts them and closes the loops (`fbxclip/cut.odin`). `sources.tsv` says where each take is from. To cut one more:

```
name                        take             from  to    plays
stand_unarmed_hands_up      robbery_held_up 26.6  30.8  loop
```

In chains: `surrender` (hands up, down on the floor, or off he runs), `guard_meal` (eats until something is behind him),
a yawn in `guard_idle`, and the dragging of a body, by a man who really dragged something heavy.

Not in a chain yet: `stand_unarmed_binoculars`, `crouch_unarmed_lockpick`, `kneel_unarmed_tied_idle` and `_shot`,
`stand_knife_idle` and `_lunge`, `crouch_pistol_cover_enter`, `_idle` and `_fire`, `sit_unarmed_play_cards`, `sit_unarmed_rowboat`,
`sit_unarmed_read_paper`, `stand_unarmed_run_blast`, `stand_unarmed_door_close`, `stand_unarmed_officer_yell`,
`stand_unarmed_take_off_helmet`, `stand_unarmed_sweep_floor`, `_chop_wood`, `_idle_cold`, `_blinded`, `_guard_look_far`, `_death_slow`,
`lie_unarmed_wounded_reach`, `kneel_unarmed_treat`, `kneel_unarmed_call_medic`, `stand_rifle_guard_check_papers`,
`stand_unarmed_show_papers`, `stand_rifle_guard_radio`.

## Worth coming back for

| for | file |
|---|---|
| a pistol aimed on the run, a combat roll | `mco_v2/pistol/Root_Motion/W1_Jog_Aim_F_Loop`, `mco_v2/Ninja/Ninja1_Combat_Forward_Roll_v1` |
| ★ `swim_unarmed_under_fwd` | `cmu/sports/swim/swim_breaststroke_1`, 9 - 20 s; the pool is short, the legs are rough |
| ★ `stand_unarmed_carry_box_walk` | `cmu/objects/pick_up_box_walk`, a step or two only |
| dive roll, duck under a barrier | `cmu/locomotion/run/run_dive_roll_run_1`, `run_duck_under_1` |
| step over a trip wire | `cmu/locomotion/step/step_over_careful` |
| down from a ledge, backwards | `cmu/climb/climb_off_ledge_back_1` |
| shield a comrade | `cmu/pair/pair_shelter_2_a`, `_b` |
| the dog's handler | `rokoko/mocap/Put_Dog_Harness_And_Walk`, `Pet_Dog` |
| a brawl | `rokoko/legacy/Combat/FightScene_PersonA`, `_PersonB`, `MuggingScene_*`: one performance, but each file starts on its own clock |

Not found, going by the names: cutting wire, tying up, a whistle, the hand signals, a way in through a window, a mounted gun.
