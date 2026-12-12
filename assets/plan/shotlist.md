# Shot list: what's still missing

Matched against all 375 slots in `slots.tsv` (167 core), using every clip in
`game_ready`, `mixamo_todo`, `meshy_todo`, CMU and Rokoko as measured by `tools/libgraph`.

| | core | all |
| --- | ---: | ---: |
| missing everywhere | 21 | 69 |
| something close, but cut from a long take or check it first | 19 | 41 |
| found in Mixamo but downloaded in place: re-download with root motion | 7 | 29 |
| dog: needs a quadruped skeleton | 6 | 17 |

Try Meshy with the search phrase first; what it doesn't have goes to the studio. A slot marked *(extra)*
is beyond the Commandos 2 core. One peek, cover-sneak or strafe clip serves both sides: the other is
its mirror (`Tune.mirror`), so record one side only.

Studio rules: start every take in a T-pose (the converter cuts it), record three or more takes of each
move (they become pools the game picks from), and start and end facing the same wall unless the move
is a turn. Loops: end in the pose you started in.


## A. Floor work (alone, on mats, rifle-length prop)

12 slots, 4 core.

- `crouch_unarmed_to_prone` — search: "crouch to prone"
  - best so far: `mixamo_todo/Crouching_To_Laying_Prone_Transition` (1.8s, low>floor; starts low)
- `prone_rifle_crawl_fwd` — search: "prone rifle crawl forward"
- `prone_unarmed_crawl_fwd` — search: "prone crawl forward"
  - best so far: `game_ready/crawl_forward` (1.8s, crouch>crouch, loop; starts crouch, outside the connected core)
- `prone_unarmed_idle` — search: "prone idle"
- `prone_knife_stab` *(extra)* — search: "prone knife stab"
- `prone_rifle_crawl_left` *(extra)* — search: "prone rifle crawl left"
- `prone_rifle_crawl_right` *(extra)* — search: "prone rifle crawl right"
- `prone_sniper_bipod_in` *(extra)* — search: "prone sniper bipod in"
- `prone_sniper_scope_in` *(extra)* — search: "prone sniper scope in"
  - best so far: `game_ready/look_through_files` (14.4s, stand>stand, loop; starts stand, 14 s: cut)
- `prone_unarmed_hit` *(extra)* — search: "prone hit"
  - best so far: `mixamo_todo/Receiving_A_Big_Hit_In_The_Stomach` (1.4s, stand>stand, loop; starts stand)
- `prone_unarmed_plant_charge` *(extra)* — search: "prone plant charge"
- `prone_unarmed_throw_rock` *(extra)* — search: "prone throw rock"

## B. Ladders and getting through things (needs a ladder or a frame)

6 slots, 4 core.

- `ladder_unarmed_climb_down` — search: "ladder climb down"
  - best so far: `CMU/climb/climb_ladder_up_down` (4.6s, stand>stand; one-shot, faces -70 deg)
- `ladder_unarmed_to_stand_bottom` — search: "ladder to stand bottom"
- `ladder_unarmed_to_stand_top` — search: "ladder to stand top"
  - best so far: `game_ready/climb_top` (4.0s, stand>stand; outside the connected core; spins 180 deg at the seam: a ledge pull-up, not a ladder exit)
- `stand_unarmed_window_in` — search: "stand window in"
  - best so far: `CMU/sequence/mix_vignette_punch_skip_leap` (56.5s, stand>stand; 56 s: cut)
- `climb_unarmed_rope_down` *(extra)* — search: "climb rope down"
  - best so far: `mixamo_todo/Falling_Over_A_Rope_Down_To_The_Floor` (11.4s, stand>stand; one-shot, outside the connected core)
- `crouch_unarmed_squeeze` *(extra)* — search: "crouch squeeze"

## C. Pistol and crouched weapon work (alone, pistol and rifle props)

30 slots, 6 core.

- `crouch_pistol_aim_walk_fwd` — search: "crouch pistol aim walk forward"
- `crouch_pistol_fire` — search: "crouch pistol fire"
- `crouch_pistol_reload` — search: "crouch pistol reload"
- `crouch_rifle_aim_idle` — search: "crouch rifle aim idle"
  - best so far: `mixamo_todo/Rifle_Crouched_Idle` (2.1s, low>low, loop; starts low)
- `crouch_rifle_reload` — search: "crouch rifle reload"
  - best so far: `game_ready/rifle_reload_kneel` (6.9s, low>low, loop; starts low)
- `stand_pistol_reload` — search: "stand pistol reload"
- `crouch_pistol_aim_walk_back` *(extra)* — search: "crouch pistol aim walk back"
- `crouch_pistol_aim_walk_left` *(extra)* — search: "crouch pistol aim walk left"
- `crouch_pistol_aim_walk_right` *(extra)* — search: "crouch pistol aim walk right"
- `crouch_pistol_bash` *(extra)* — search: "crouch pistol melee strike"
- `crouch_pistol_draw` *(extra)* — search: "crouch pistol draw"
  - best so far: `mixamo_todo/Drawing_Gun_From_Lower_Back` (2.0s, stand>stand; starts stand)
- `crouch_pistol_holster` *(extra)* — search: "crouch pistol holster"
- `crouch_rifle_bash` *(extra)* — search: "crouch rifle melee strike"
- `crouch_rifle_draw` *(extra)* — search: "crouch rifle draw"
  - best so far: `mixamo_todo/Drawing_Gun_From_Lower_Back` (2.0s, stand>stand; starts stand)
- `crouch_rifle_holster` *(extra)* — search: "crouch rifle holster"
- `crouch_shotgun_aim_idle` *(extra)* — search: "crouch shotgun aim idle"
  - best so far: `mixamo_todo/Rifle_Crouched_Idle` (2.1s, low>low, loop; starts low)
- `crouch_shotgun_bash` *(extra)* — search: "crouch shotgun melee strike"
- `crouch_shotgun_draw` *(extra)* — search: "crouch shotgun draw"
- `crouch_shotgun_holster` *(extra)* — search: "crouch shotgun holster"
- `crouch_shotgun_reload` *(extra)* — search: "crouch shotgun reload"
  - best so far: `game_ready/rifle_reload_kneel` (6.9s, low>low, loop; starts low)
- `crouch_smg_aim_idle` *(extra)* — search: "crouch SMG aim idle"
  - best so far: `mixamo_todo/Rifle_Crouched_Idle` (2.1s, low>low, loop; starts low)
- `crouch_smg_bash` *(extra)* — search: "crouch SMG melee strike"
- `crouch_smg_draw` *(extra)* — search: "crouch SMG draw"
- `crouch_smg_holster` *(extra)* — search: "crouch SMG holster"
- `crouch_smg_reload` *(extra)* — search: "crouch SMG reload"
  - best so far: `game_ready/rifle_reload_kneel` (6.9s, low>low, loop; starts low)
- `stand_pistol_aim_walk_back` *(extra)* — search: "stand pistol aim walk back"
  - best so far: `mixamo_todo/Walk_Backward_Arc_Left_With_An_Aimed_Pistol` (0.6s, stand>stand; one-shot, outside the connected core)
- `stand_pistol_aim_walk_left` *(extra)* — search: "stand pistol aim walk left"
  - best so far: `mixamo_todo/Walk_Arc_Left_With_An_Aimed_Pistol` (0.8s, stand>stand; one-shot, outside the connected core)
- `stand_pistol_flare_fire` *(extra)* — search: "stand pistol flare fire"
- `stand_shotgun_draw` *(extra)* — search: "stand shotgun draw"
- `stand_smg_draw` *(extra)* — search: "stand SMG draw"

## D. Bodies and prisoners (two people)

14 slots, 10 core.

- `kneel_unarmed_search_body` — search: "kneel search body"
  - best so far: `mixamo_todo/Searching_Front_And_Back_Pockets` (5.0s, stand>stand, loop; starts stand)
- `kneel_unarmed_tie_up` — search: "kneel tie up"
- `kneel_unarmed_tied_idle` — search: "kneel tied idle"
  - best so far: `mixamo_todo/Armed_Villain_Holding_A_Hostage_From_Behind` (5.0s, stand>stand, loop; starts stand)
- `stand_unarmed_carry_body_drop` — search: "stand carry body drop"
- `stand_unarmed_drag_body_start` — search: "stand drag body start"
- `stand_unarmed_drag_body_stop` — search: "stand drag body stop"
- `stand_unarmed_drag_body_walk` — search: "stand drag body walk"
  - best so far: `CMU/objects/drag_heavy_2` (11.6s, stand>stand; one-shot, faces -92 deg)
- `stand_unarmed_hands_up` — search: "stand hands up"
  - best so far: `rokoko/legacy/Combat/Robbery_BeingHeldUp_HUMANIK_769` (40.6s, stand>stand; one-shot, 41 s: cut)
- `stand_unarmed_kill_strangle` — search: "stand kill strangle"
  - best so far: `mixamo_todo/Sneaking_Up_From_Behind_And_Strangling` (17.6s, stand>stand, loop; 18 s: cut)
- `stand_unarmed_surrender_enter` — search: "stand surrender enter"
- `crouch_unarmed_kill_knife` *(extra)* — search: "crouch kill knife"
- `kneel_unarmed_gag` *(extra)* — search: "kneel gag"
- `stand_unarmed_hands_bound_walk` *(extra)* — search: "stand hands bound walk"
  - best so far: `mixamo_todo/Receiver_Catch_On_Boundary_Line` (3.5s, stand>floor; one-shot, outside the connected core)
- `stand_unarmed_spy_inject` *(extra)* — search: "stand spy inject"

## E. Guards, sabotage and gestures (alone, small props: torch, binoculars, pliers)

26 slots, 11 core.

- `crouch_unarmed_cut_wire` — search: "crouch cut wire"
- `crouch_unarmed_lockpick` — search: "crouch lockpick"
- `stand_unarmed_binoculars` — search: "stand binoculars"
- `stand_unarmed_flashlight_walk` — search: "stand flashlight walk"
- `stand_unarmed_gesture_come` — search: "stand gesture come"
- `stand_unarmed_gesture_halt` — search: "stand gesture halt"
  - best so far: `CMU/sequence/mix_vignette_yawn_walk_run` (78.5s, stand>stand; 78 s: cut, faces -61 deg)
- `stand_unarmed_gesture_quiet` — search: "stand gesture quiet"
- `stand_unarmed_guard_smoke` — search: "stand guard smoke"
  - best so far: `game_ready/stand_smoke` (17.9s, stand>stand, loop; 18 s: cut)
- `stand_unarmed_guard_watch` — search: "stand guard watch"
  - best so far: `rokoko/legacy/Movement/Idle_WatchingSomething_Loop_HUMANIK_769_segment` (27.1s, stand>stand, loop; outside the connected core, 27 s: cut)
- `stand_unarmed_guard_yawn` — search: "stand guard yawn"
  - best so far: `CMU/sequence/mix_vignette_punch_skip_leap` (56.5s, stand>stand; one-shot, 56 s: cut)
- `stand_unarmed_whistle` — search: "stand whistle"
  - best so far: `CMU/locomotion/walk_style/walk_jaunty_1` (51.6s, stand>stand; 52 s: cut, faces 167 deg)
- `crouch_unarmed_throw_rock` *(extra)* — search: "crouch throw rock"
- `kneel_unarmed_defuse` *(extra)* — search: "kneel defuse"
- `stand_knife_idle` *(extra)* — search: "stand knife idle"
- `stand_knife_walk_fwd` *(extra)* — search: "stand knife walk forward"
- `stand_unarmed_attention` *(extra)* — search: "stand attention"
- `stand_unarmed_detonator` *(extra)* — search: "stand detonator"
- `stand_unarmed_gesture_cover` *(extra)* — search: "stand gesture cover"
- `stand_unarmed_gesture_point_map` *(extra)* — search: "stand gesture point map"
- `stand_unarmed_gesture_thumbs_down` *(extra)* — search: "stand gesture thumbs down"
- `stand_unarmed_gesture_wait` *(extra)* — search: "stand gesture wait"
- `stand_unarmed_guard_warm_hands` *(extra)* — search: "stand guard warm hands"
- `stand_unarmed_idle_cold` *(extra)* — search: "stand idle cold"
  - best so far: `CMU/gesture/emote_cold_1` (9.8s, stand>stand; one-shot)
- `stand_unarmed_officer_binoculars` *(extra)* — search: "stand officer binoculars"
- `stand_unarmed_searchlight` *(extra)* — search: "stand searchlight"
  - best so far: `CMU/idle/look_around_flashlight` (4.2s, stand>stand; one-shot, faces -100 deg)
- `stand_unarmed_throw_smoke` *(extra)* — search: "stand throw smoke"

## F. Doors, vehicles, mounted guns (a door frame, a chair as a seat)

6 slots, 2 core.

- `stand_rifle_mounted_gun_fire` — search: "stand rifle mounted gun fire"
- `stand_unarmed_vehicle_exit` — search: "stand vehicle exit"
- `stand_unarmed_door_close` *(extra)* — search: "stand door close"
- `stand_unarmed_door_kick` *(extra)* — search: "stand door kick"
- `stand_unarmed_roll_barrel` *(extra)* — search: "stand roll barrel"
- `stand_unarmed_use_machine` *(extra)* — search: "stand use machine"
  - best so far: `game_ready/stand_use_machine` (16.3s, stand>stand, loop; 16 s: cut)

## G. Reactions and deaths (alone, on mats)

6 slots, 2 core.

- `crouch_unarmed_death` — search: "crouch death"
- `stand_unarmed_civil_run_fear` — search: "stand civil run fear"
  - best so far: `mixamo_todo/Turn_To_Silly_Run_Away` (1.6s, stand>stand; one-shot, outside the connected core, style: silly)
- `crouch_unarmed_hit` *(extra)* — search: "crouch hit"
  - best so far: `mixamo_todo/Swing_In_Hit_Wall_To_Crouched_Land` (3.0s, stand>stand; starts stand, outside the connected core)
- `stand_unarmed_cough_gas` *(extra)* — search: "stand cough gas"
  - best so far: `rokoko/legacy/Combat/Homelander_Getting Choked_HUMANIK_WHS` (20.5s, stand>stand; one-shot, 21 s: cut)
- `stand_unarmed_death_run` *(extra)* — search: "stand death run"
- `swim_unarmed_drown` *(extra)* — search: "swim drown"

## H. Water and civilians (pool, or skip until needed)

10 slots, 1 core.

- `lie_unarmed_sleep` — search: "lie sleep"
  - best so far: `game_ready/sleep_idle` (6.9s, floor>floor, loop; outside the connected core, faces -62 deg)
- `crouch_unarmed_run_fwd` *(extra)* — search: "crouch run forward"
  - best so far: `mixamo_todo/Crouch_To_Run_Backwards` (1.1s, low>stand; starts low, one-shot)
- `crouch_unarmed_walk_back` *(extra)* — search: "crouch walk back"
  - best so far: `CMU/locomotion/walk_back_side/walk_back_crouch_1` (11.9s, crouch>stand; one-shot, faces 94 deg)
- `kneel_unarmed_bandage` *(extra)* — search: "kneel bandage"
  - best so far: `mixamo_todo/Casting_A_Healing_Spell_With_One_Hand` (2.7s, stand>stand, loop; starts stand)
- `sit_unarmed_floor_idle` *(extra)* — search: "sit floor idle"
  - best so far: `mixamo_todo/Kicking_While_Sitting_On_Ground` (1.6s, floor>floor, loop; starts floor)
- `stand_unarmed_bartender` *(extra)* — search: "stand bartender"
- `stand_unarmed_carry_tray_walk` *(extra)* — search: "stand carry tray walk"
- `stand_unarmed_to_swim` *(extra)* — search: "stand to swim"
  - best so far: `CMU/sequence/mix_vignette_walk_drink_run` (61.3s, stand>stand; 61 s: cut)
- `swim_unarmed_surface` *(extra)* — search: "swim surface"
- `swim_unarmed_to_stand` *(extra)* — search: "swim to stand"

## Re-download from Mixamo with root motion

These exist, but `mixamograb` stripped their travel (`-inplace` defaults to true). Fetch them again with
`go run ./tools/mixamograb -inplace=false -query="<title>"`:

- `swim_unarmed_under_fwd`: `Swimming_Underwater`
- `stand_pistol_aim_walk_fwd`: `Walking_With_An_Aimed_Pistol`
- `stand_pistol_aim_walk_right` *(extra)*: `Strafe_Right_With_An_Aimed_Pistol`
- `stand_pistol_run_fwd`: `Running_With_A_Pistol`
- `stand_smg_aim_walk_fwd` *(extra)*: `Firing_While_Walking_With_Rifle`
- `stand_smg_aim_walk_left` *(extra)*: `Rifle_Walk_Backward_Left`
- `stand_smg_aim_walk_right` *(extra)*: `Rifle_Walk_Strafe_Right`
- `crouch_smg_aim_walk_back` *(extra)*: `Rifle_Crouched_Walk_Backward_Right`
- `crouch_smg_aim_walk_left` *(extra)*: `Rifle_Crouched_Walk_Left`
- `crouch_smg_aim_walk_right` *(extra)*: `Rifle_Crouched_Walk_Backward_Right`
- `stand_smg_run_fwd` *(extra)*: `Rifle_Run_Forward`
- `stand_rifle_aim_walk_fwd`: `Firing_While_Walking_With_Rifle`
- `stand_rifle_aim_walk_left` *(extra)*: `Rifle_Walk_Backward_Left`
- `stand_rifle_aim_walk_right` *(extra)*: `Rifle_Walk_Strafe_Right`
- `crouch_rifle_aim_walk_back` *(extra)*: `Rifle_Crouched_Walk_Backward_Right`
- `crouch_rifle_aim_walk_left` *(extra)*: `Rifle_Crouched_Walk_Left`
- `crouch_rifle_aim_walk_right` *(extra)*: `Rifle_Crouched_Walk_Backward_Right`
- `stand_rifle_run_fwd`: `Rifle_Run_Forward`
- `stand_shotgun_aim_walk_fwd` *(extra)*: `Firing_While_Walking_With_Rifle`
- `stand_shotgun_aim_walk_left` *(extra)*: `Rifle_Walk_Backward_Left`
- `stand_shotgun_aim_walk_right` *(extra)*: `Rifle_Walk_Strafe_Right`
- `crouch_shotgun_aim_walk_back` *(extra)*: `Rifle_Crouched_Walk_Backward_Right`
- `crouch_shotgun_aim_walk_left` *(extra)*: `Rifle_Crouched_Walk_Left`
- `crouch_shotgun_aim_walk_right` *(extra)*: `Rifle_Crouched_Walk_Backward_Right`
- `stand_shotgun_run_fwd` *(extra)*: `Rifle_Run_Forward`
- `stand_unarmed_carry_body_walk`: `Walking_While_Carrying_Someone`
- `stand_unarmed_carry_body_run` *(extra)*: `Running_While_Carrying_Someone`
- `hang_unarmed_shimmy_right`: `Braced_Hang_Hop_Right_To_Another_Braced_Hang`
- `stand_unarmed_on_fire_run` *(extra)*: `Standing_Shooting_Rapid_Fire`

## Dog

Nothing on a human skeleton can fill these; they need a quadruped rig and its own clips (Meshy, or an asset store):

`dog_idle`, `dog_walk`, `dog_trot`, `dog_run`, `dog_sniff`, `dog_track`, `dog_bark`, `dog_growl`, `dog_alert`, `dog_attack`, `dog_bite_hold`, `dog_hit`, `dog_death`, `dog_sit`, `dog_sleep`, `dog_turn_left`, `dog_turn_right`
