# Shot list: what the library still lacks

Worked out from the library itself (`library.tsv`): a slot counts as covered when a clip in
`assets/game_ready` is named after it (`slot`, `slot_2`, `slot_<detail>`).

| | core | all |
| --- | ---: | ---: |
| in the library | 105 | 159 |
| re-download from Mixamo with root motion | 6 | 25 |
| something close in the datasets: cut or check | 17 | 37 |
| missing everywhere | 33 | 137 |
| dog: needs a quadruped skeleton | 6 | 17 |

Try Meshy with the search phrase first; what it doesn't have goes to the studio. *(extra)* marks a
slot beyond the Commandos 2 core. One peek, cover-sneak, strafe or wall-climb clip serves both sides:
the other is its mirror (`Tune.mirror`), so record one side only.

Studio rules: start every take in a T-pose (the converter cuts it), record three or more takes of each
move (they become pools the game picks from), start and end facing the same wall unless the move is a
turn, and end a loop in the pose it started in.


## A. Floor work (alone, on mats, rifle-length prop)

16 slots, 5 core.

- `crouch_unarmed_to_prone` — search: "crouch to prone"
  - closest: `mixamo_todo/Crouching_To_Laying_Prone_Transition (1.8s, low>floor; starts low)`
- `prone_rifle_crawl_fwd` — search: "prone rifle crawl forward"
- `prone_sniper_aim_idle` — search: "prone sniper aim idle"
- `prone_unarmed_crawl_fwd` — search: "prone crawl forward"
  - closest: `game_ready/crouch_unarmed_crawl_fwd (1.8s, crouch>crouch, loop; starts crouch, outside the connected core)`
- `prone_unarmed_idle` — search: "prone idle"
- `lie_unarmed_wounded_crawl` *(extra)* — search: "lie wounded crawl"
- `prone_knife_stab` *(extra)* — search: "prone knife stab"
- `prone_rifle_crawl_left` *(extra)* — search: "prone rifle crawl left"
- `prone_rifle_crawl_right` *(extra)* — search: "prone rifle crawl right"
- `prone_sniper_bipod_in` *(extra)* — search: "prone sniper bipod in"
- `prone_sniper_hold_breath` *(extra)* — search: "prone sniper hold breath"
- `prone_sniper_scope_in` *(extra)* — search: "prone sniper scope in"
  - closest: `game_ready/stand_unarmed_read_files (14.4s, stand>stand, loop; starts stand, 14 s: cut)`
- `prone_unarmed_hit` *(extra)* — search: "prone hit"
  - closest: `mixamo_todo/Receiving_A_Big_Hit_In_The_Stomach (1.4s, stand>stand, loop; starts stand)`
- `prone_unarmed_plant_charge` *(extra)* — search: "prone plant charge"
- `prone_unarmed_throw_rock` *(extra)* — search: "prone throw rock"
- `stand_unarmed_dive_prone` *(extra)* — search: "stand dive prone"

## B. Ladders, windows and getting through things (a ladder or a frame)

6 slots, 3 core.

- `ladder_unarmed_climb_down` — search: "ladder climb down"
  - closest: `CMU/climb/climb_ladder_up_down (4.6s, stand>stand; one-shot, faces -70 deg)`
- `ladder_unarmed_to_stand_bottom` — search: "ladder to stand bottom"
- `stand_unarmed_window_in` — search: "stand window in"
  - closest: `CMU/sequence/mix_vignette_punch_skip_leap (56.5s, stand>stand; 56 s: cut)`
- `climb_unarmed_rope_down` *(extra)* — search: "climb rope down"
  - closest: `mixamo_todo/Falling_Over_A_Rope_Down_To_The_Floor (11.4s, stand>stand; one-shot, outside the connected core)`
- `climb_unarmed_wall_sideways` *(extra)* — search: "climb wall sideways"
- `crouch_unarmed_squeeze` *(extra)* — search: "crouch squeeze"

## C. Pistol and weapon handling (pistol and rifle props)

60 slots, 10 core.

- `crouch_pistol_aim_idle` — search: "crouch pistol aim idle"
- `crouch_pistol_aim_walk_fwd` — search: "crouch pistol aim walk forward"
- `crouch_pistol_fire` — search: "crouch pistol fire"
- `crouch_pistol_reload` — search: "crouch pistol reload"
- `crouch_rifle_aim_idle` — search: "crouch rifle aim idle"
  - closest: `mixamo_todo/Rifle_Crouched_Idle (2.1s, low>low, loop; starts low)`
- `crouch_rifle_reload` — search: "crouch rifle reload"
  - closest: `game_ready/kneel_rifle_reload (6.9s, low>low, loop; starts low)`
- `stand_pistol_aim_idle` — search: "stand pistol aim idle"
- `stand_pistol_reload` — search: "stand pistol reload"
- `stand_rifle_draw` — search: "stand rifle draw"
- `stand_rifle_mounted_gun_fire` — search: "stand rifle mounted gun fire"
- `crouch_pistol_aim_walk_back` *(extra)* — search: "crouch pistol aim walk back"
- `crouch_pistol_aim_walk_left` *(extra)* — search: "crouch pistol aim walk left"
  - closest: `meshy_todo/Crouch_Walk_Left_with_Gun (1.3s, stand>stand, loop; starts stand)`
- `crouch_pistol_aim_walk_right` *(extra)* — search: "crouch pistol aim walk right"
- `crouch_pistol_bash` *(extra)* — search: "crouch pistol melee strike"
- `crouch_pistol_draw` *(extra)* — search: "crouch pistol draw"
  - closest: `mixamo_todo/Drawing_Gun_From_Lower_Back (2.0s, stand>stand; starts stand)`
- `crouch_pistol_holster` *(extra)* — search: "crouch pistol holster"
- `crouch_rifle_aim_walk_back` *(extra)* — search: "crouch rifle aim walk back"
- `crouch_rifle_aim_walk_right` *(extra)* — search: "crouch rifle aim walk right"
- `crouch_rifle_bash` *(extra)* — search: "crouch rifle melee strike"
- `crouch_rifle_draw` *(extra)* — search: "crouch rifle draw"
  - closest: `mixamo_todo/Drawing_Gun_From_Lower_Back (2.0s, stand>stand; starts stand)`
- `crouch_rifle_fire_burst` *(extra)* — search: "crouch rifle fire burst"
- `crouch_rifle_holster` *(extra)* — search: "crouch rifle holster"
- `crouch_shotgun_aim_idle` *(extra)* — search: "crouch shotgun aim idle"
  - closest: `mixamo_todo/Rifle_Crouched_Idle (2.1s, low>low, loop; starts low)`
- `crouch_shotgun_aim_walk_back` *(extra)* — search: "crouch shotgun aim walk back"
- `crouch_shotgun_aim_walk_left` *(extra)* — search: "crouch shotgun aim walk left"
- `crouch_shotgun_aim_walk_right` *(extra)* — search: "crouch shotgun aim walk right"
- `crouch_shotgun_bash` *(extra)* — search: "crouch shotgun melee strike"
- `crouch_shotgun_draw` *(extra)* — search: "crouch shotgun draw"
- `crouch_shotgun_fire` *(extra)* — search: "crouch shotgun fire"
- `crouch_shotgun_holster` *(extra)* — search: "crouch shotgun holster"
- `crouch_shotgun_reload` *(extra)* — search: "crouch shotgun reload"
  - closest: `game_ready/kneel_rifle_reload (6.9s, low>low, loop; starts low)`
- `crouch_smg_aim_idle` *(extra)* — search: "crouch SMG aim idle"
  - closest: `mixamo_todo/Rifle_Crouched_Idle (2.1s, low>low, loop; starts low)`
- `crouch_smg_aim_walk_back` *(extra)* — search: "crouch SMG aim walk back"
- `crouch_smg_aim_walk_left` *(extra)* — search: "crouch SMG aim walk left"
- `crouch_smg_aim_walk_right` *(extra)* — search: "crouch SMG aim walk right"
- `crouch_smg_bash` *(extra)* — search: "crouch SMG melee strike"
- `crouch_smg_draw` *(extra)* — search: "crouch SMG draw"
- `crouch_smg_fire` *(extra)* — search: "crouch SMG fire"
- `crouch_smg_fire_burst` *(extra)* — search: "crouch SMG fire burst"
- `crouch_smg_holster` *(extra)* — search: "crouch SMG holster"
- `crouch_smg_reload` *(extra)* — search: "crouch SMG reload"
  - closest: `game_ready/kneel_rifle_reload (6.9s, low>low, loop; starts low)`
- `crouch_sniper_fire` *(extra)* — search: "crouch sniper fire"
- `stand_pistol_aim_walk_back` *(extra)* — search: "stand pistol aim walk back"
- `stand_pistol_aim_walk_left` *(extra)* — search: "stand pistol aim walk left"
  - closest: `mixamo_todo/Walk_Arc_Left_With_An_Aimed_Pistol (0.8s, stand>stand; one-shot, outside the connected core)`
- `stand_pistol_flare_fire` *(extra)* — search: "stand pistol flare fire"
- `stand_rifle_fire_burst` *(extra)* — search: "stand rifle fire burst"
- `stand_shotgun_aim_idle` *(extra)* — search: "stand shotgun aim idle"
- `stand_shotgun_bash` *(extra)* — search: "stand shotgun melee strike"
- `stand_shotgun_draw` *(extra)* — search: "stand shotgun draw"
- `stand_shotgun_holster` *(extra)* — search: "stand shotgun holster"
- `stand_shotgun_reload` *(extra)* — search: "stand shotgun reload"
- `stand_smg_aim_idle` *(extra)* — search: "stand SMG aim idle"
- `stand_smg_bash` *(extra)* — search: "stand SMG melee strike"
- `stand_smg_draw` *(extra)* — search: "stand SMG draw"
- `stand_smg_fire` *(extra)* — search: "stand SMG fire"
- `stand_smg_fire_burst` *(extra)* — search: "stand SMG fire burst"
- `stand_smg_holster` *(extra)* — search: "stand SMG holster"
- `stand_smg_reload` *(extra)* — search: "stand SMG reload"
- `stand_sniper_aim_idle` *(extra)* — search: "stand sniper aim idle"
- `stand_sniper_fire` *(extra)* — search: "stand sniper fire"

## D. Bodies and prisoners (two people)

How to film and process pairs: `docs/03-two-person-mocap.md`.

15 slots, 10 core.

- `kneel_unarmed_search_body` — search: "kneel search body"
  - closest: `mixamo_todo/Searching_Front_And_Back_Pockets (5.0s, stand>stand, loop; starts stand)`
- `kneel_unarmed_tie_up` — search: "kneel tie up"
- `kneel_unarmed_tied_idle` — search: "kneel tied idle"
  - closest: `mixamo_todo/Armed_Villain_Holding_A_Hostage_From_Behind (5.0s, stand>stand, loop; starts stand)`
- `stand_unarmed_carry_body_drop` — search: "stand carry body drop"
- `stand_unarmed_drag_body_start` — search: "stand drag body start"
- `stand_unarmed_drag_body_stop` — search: "stand drag body stop"
- `stand_unarmed_drag_body_walk` — search: "stand drag body walk"
  - closest: `CMU/objects/drag_heavy_2 (11.6s, stand>stand; one-shot, faces -92 deg)`
- `stand_unarmed_hands_up` — search: "stand hands up"
  - closest: `rokoko/legacy/Combat/Robbery_BeingHeldUp_HUMANIK_769 (40.6s, stand>stand; one-shot, 41 s: cut)`
- `stand_unarmed_kill_strangle` — search: "stand kill strangle"
  - closest: `mixamo_todo/Sneaking_Up_From_Behind_And_Strangling (17.6s, stand>stand, loop; 18 s: cut)`
- `stand_unarmed_surrender_enter` — search: "stand surrender enter"
- `crouch_unarmed_kill_knife` *(extra)* — search: "crouch kill knife"
- `kneel_unarmed_gag` *(extra)* — search: "kneel gag"
- `stand_unarmed_hands_bound_walk` *(extra)* — search: "stand hands bound walk"
  - closest: `mixamo_todo/Receiver_Catch_On_Boundary_Line (3.5s, stand>floor; one-shot, outside the connected core)`
- `stand_unarmed_spy_inject` *(extra)* — search: "stand spy inject"
- `stand_unarmed_spy_pickpocket` *(extra)* — search: "stand spy pickpocket"

## E. Sabotage and stealth (small props: pliers, lockpick, a box as a charge)

15 slots, 7 core.

- `crouch_unarmed_cover_idle` — search: "crouch cover idle"
- `crouch_unarmed_cut_wire` — search: "crouch cut wire"
- `crouch_unarmed_lockpick` — search: "crouch lockpick"
- `crouch_unarmed_peek_right` — search: "crouch peek right"
- `crouch_unarmed_pick_up_weapon` — search: "crouch pick up weapon"
- `stand_unarmed_peek_right` — search: "stand peek right"
- `stand_unarmed_whistle` — search: "stand whistle"
  - closest: `CMU/locomotion/walk_style/walk_jaunty_1 (51.6s, stand>stand; 52 s: cut, faces 167 deg)`
- `crouch_unarmed_hide_bush` *(extra)* — search: "crouch hide bush"
- `crouch_unarmed_throw_rock` *(extra)* — search: "crouch throw rock"
- `kneel_unarmed_defuse` *(extra)* — search: "kneel defuse"
- `stand_unarmed_detonator` *(extra)* — search: "stand detonator"
- `stand_unarmed_distract_knock` *(extra)* — search: "stand distract knock"
- `stand_unarmed_gesture_cover` *(extra)* — search: "stand gesture cover"
- `stand_unarmed_stash_uniform` *(extra)* — search: "stand stash uniform"
- `stand_unarmed_throw_smoke` *(extra)* — search: "stand throw smoke"

## F. Guards and gestures (torch, binoculars)

21 slots, 8 core.

- `stand_unarmed_binoculars` — search: "stand binoculars"
- `stand_unarmed_flashlight_walk` — search: "stand flashlight walk"
- `stand_unarmed_gesture_come` — search: "stand gesture come"
- `stand_unarmed_gesture_halt` — search: "stand gesture halt"
  - closest: `CMU/sequence/mix_vignette_yawn_walk_run (78.5s, stand>stand; 78 s: cut, faces -61 deg)`
- `stand_unarmed_gesture_quiet` — search: "stand gesture quiet"
- `stand_unarmed_guard_smoke` — search: "stand guard smoke"
  - closest: `game_ready/stand_unarmed_smoke (17.9s, stand>stand, loop; 18 s: cut)`
- `stand_unarmed_guard_watch` — search: "stand guard watch"
  - closest: `rokoko/legacy/Movement/Idle_WatchingSomething_Loop_HUMANIK_769_segment (27.1s, stand>stand, loop; outside the connected core, 27 s: cut)`
- `stand_unarmed_guard_yawn` — search: "stand guard yawn"
  - closest: `CMU/sequence/mix_vignette_punch_skip_leap (56.5s, stand>stand; one-shot, 56 s: cut)`
- `stand_unarmed_attention` *(extra)* — search: "stand attention"
- `stand_unarmed_checkpoint_halt` *(extra)* — search: "stand checkpoint halt"
- `stand_unarmed_flashlight_sweep` *(extra)* — search: "stand flashlight sweep"
- `stand_unarmed_gesture_point_map` *(extra)* — search: "stand gesture point map"
- `stand_unarmed_gesture_thumbs_down` *(extra)* — search: "stand gesture thumbs down"
- `stand_unarmed_gesture_wait` *(extra)* — search: "stand gesture wait"
- `stand_unarmed_guard_listen` *(extra)* — search: "stand guard listen"
- `stand_unarmed_guard_pee` *(extra)* — search: "stand guard pee"
- `stand_unarmed_guard_warm_hands` *(extra)* — search: "stand guard warm hands"
- `stand_unarmed_idle_cold` *(extra)* — search: "stand idle cold"
  - closest: `CMU/gesture/emote_cold_1 (9.8s, stand>stand; one-shot)`
- `stand_unarmed_officer_binoculars` *(extra)* — search: "stand officer binoculars"
- `stand_unarmed_officer_yell` *(extra)* — search: "stand officer yell"
- `stand_unarmed_searchlight` *(extra)* — search: "stand searchlight"
  - closest: `CMU/idle/look_around_flashlight (4.2s, stand>stand; one-shot, faces -100 deg)`

## G. World, doors and vehicles (a door frame, a chair)

17 slots, 4 core.

- `crouch_unarmed_death` — search: "crouch death"
- `sit_unarmed_chair_enter` — search: "sit chair enter"
- `stand_unarmed_carry_box_walk` — search: "stand carry box walk"
- `stand_unarmed_vehicle_exit` — search: "stand vehicle exit"
- `kneel_unarmed_bandage` *(extra)* — search: "kneel bandage"
  - closest: `mixamo_todo/Casting_A_Healing_Spell_With_One_Hand (2.7s, stand>stand, loop; starts stand)`
- `sit_unarmed_floor_idle` *(extra)* — search: "sit floor idle"
  - closest: `mixamo_todo/Kicking_While_Sitting_On_Ground (1.6s, floor>floor, loop; starts floor)`
- `sit_unarmed_read_paper` *(extra)* — search: "sit read paper"
- `sit_unarmed_rowboat` *(extra)* — search: "sit rowboat"
- `stand_unarmed_bike_ride` *(extra)* — search: "stand bike ride"
- `stand_unarmed_death_fall_high` *(extra)* — search: "stand death fall high"
- `stand_unarmed_death_run` *(extra)* — search: "stand death run"
- `stand_unarmed_door_close` *(extra)* — search: "stand door close"
- `stand_unarmed_door_kick` *(extra)* — search: "stand door kick"
- `stand_unarmed_give` *(extra)* — search: "stand give"
- `stand_unarmed_grenade_pull_pin` *(extra)* — search: "stand grenade pull pin"
- `stand_unarmed_read_map` *(extra)* — search: "stand read map"
- `stand_unarmed_roll_barrel` *(extra)* — search: "stand roll barrel"

## H. Reactions and deaths (alone, on mats)

5 slots, 1 core.

- `stand_unarmed_civil_run_fear` — search: "stand civil run fear"
  - closest: `mixamo_todo/Turn_To_Silly_Run_Away (1.6s, stand>stand; one-shot, outside the connected core, style: silly)`
- `crouch_unarmed_hit` *(extra)* — search: "crouch hit"
  - closest: `mixamo_todo/Swing_In_Hit_Wall_To_Crouched_Land (3.0s, stand>stand; starts stand, outside the connected core)`
- `stand_unarmed_blinded` *(extra)* — search: "stand blinded"
- `stand_unarmed_cough_gas` *(extra)* — search: "stand cough gas"
  - closest: `meshy_todo/Cough_While_Sleeping (1.7s, floor>floor, loop; starts floor)`
- `swim_unarmed_drown` *(extra)* — search: "swim drown"

## I. Everything else

19 slots, 2 core.

- `stand_unarmed_run_start` — search: "stand run start"
- `swim_unarmed_under_fwd` — search: "swim under forward"
- `air_unarmed_land_hard` *(extra)* — search: "air land hard"
- `crouch_knife_stab` *(extra)* — search: "crouch knife stab"
- `crouch_unarmed_run_fwd` *(extra)* — search: "crouch run forward"
  - closest: `mixamo_todo/Crouch_To_Run_Backwards (1.1s, low>stand; starts low, one-shot)`
- `crouch_unarmed_turn_left_90` *(extra)* — search: "crouch turn left 90"
- `crouch_unarmed_turn_right_90` *(extra)* — search: "crouch turn right 90"
- `stand_knife_block` *(extra)* — search: "stand knife block"
- `stand_knife_idle` *(extra)* — search: "stand knife idle"
- `stand_knife_walk_fwd` *(extra)* — search: "stand knife walk forward"
- `stand_unarmed_bartender` *(extra)* — search: "stand bartender"
- `stand_unarmed_carry_tray_walk` *(extra)* — search: "stand carry tray walk"
- `stand_unarmed_shove` *(extra)* — search: "stand shove"
- `stand_unarmed_sprint_fwd` *(extra)* — search: "stand sprint forward"
- `stand_unarmed_spy_show_papers` *(extra)* — search: "stand spy show papers"
- `stand_unarmed_sweep_floor` *(extra)* — search: "stand sweep floor"
- `stand_unarmed_to_swim` *(extra)* — search: "stand to swim"
  - closest: `CMU/sequence/mix_vignette_walk_drink_run (61.3s, stand>stand; 61 s: cut)`
- `swim_unarmed_surface` *(extra)* — search: "swim surface"
- `swim_unarmed_to_stand` *(extra)* — search: "swim to stand"

## Re-download from Mixamo with root motion

These exist, but `mixamograb` stripped their travel (`-inplace` defaults to true). Fetch them again with
`go run ./tools/mixamograb -inplace=false -query="<title>"`, then add them to `library.tsv`:

- `hang_unarmed_shimmy_left`: `Free_Hang_Hop_Left_To_Another_Free_Hang`, `Free_Hanging_Shimmy_Left`
- `hang_unarmed_shimmy_right`: `Braced_Hang_Hop_Right_To_Another_Braced_Hang`, `Free_Hang_Hop_Right_To_Another_Free_Hang`
- `stand_pistol_aim_walk_fwd`: `Walking_With_An_Aimed_Pistol`
- `stand_pistol_run_fwd`: `Running_With_A_Pistol`, `Running_With_Aimed_Pistol`
- `stand_rifle_aim_walk_fwd`: `Firing_While_Walking_With_Rifle`, `Hit_Reaction_When_Walking_While_Aiming_Rifle`
- `stand_unarmed_carry_body_walk`: `Walking_While_Carrying_Someone`
- `crouch_shotgun_aim_walk_fwd` *(extra)*: `Crouched_Walk_With_Rifle`
- `crouch_smg_aim_walk_fwd` *(extra)*: `Crouched_Walk_With_Rifle`
- `stand_rifle_aim_walk_left` *(extra)*: `Rifle_Walk_Backward_Left`, `Rifle_Walk_Left`
- `stand_rifle_aim_walk_right` *(extra)*: `Rifle_Walk_Strafe_Right`
- `stand_shotgun_aim_walk_back` *(extra)*: `Rifle_Walk_Backward_Left`, `Walking_Backwards_While_Aiming_Rifle`
- `stand_shotgun_aim_walk_fwd` *(extra)*: `Hit_Reaction_When_Walking_While_Aiming_Rifle`, `Quickly_Walk_Forward_With_Rifle`
- `stand_shotgun_aim_walk_left` *(extra)*: `Rifle_Walk_Backward_Left`, `Rifle_Walk_Left`
- `stand_shotgun_aim_walk_right` *(extra)*: `Rifle_Walk_Strafe_Right`
- `stand_shotgun_run_fwd` *(extra)*: `Rifle_Run_Forward`, `Rifle_Run_Left`
- `stand_shotgun_walk_fwd` *(extra)*: `Quickly_Walk_Forward_With_Rifle`, `Rifle_Walk_Forward`
- `stand_smg_aim_walk_back` *(extra)*: `Rifle_Walk_Backward_Left`, `Walking_Backwards_While_Aiming_Rifle`
- `stand_smg_aim_walk_fwd` *(extra)*: `Hit_Reaction_When_Walking_While_Aiming_Rifle`, `Quickly_Walk_Forward_With_Rifle`
- `stand_smg_aim_walk_left` *(extra)*: `Rifle_Walk_Backward_Left`, `Rifle_Walk_Left`
- `stand_smg_aim_walk_right` *(extra)*: `Rifle_Walk_Strafe_Right`
- `stand_smg_run_fwd` *(extra)*: `Rifle_Run_Forward`, `Rifle_Run_Left`
- `stand_smg_walk_fwd` *(extra)*: `Quickly_Walk_Forward_With_Rifle`, `Rifle_Walk_Forward`
- `stand_unarmed_carry_body_run` *(extra)*: `Running_While_Carrying_Someone`
- `stand_unarmed_on_fire_run` *(extra)*: `Standing_Shooting_Rapid_Fire`
- `stand_unarmed_push_cart` *(extra)*: `Walking_With_A_Full_Wheelbarrow`, `Walking_With_An_Empty_Wheelbarrow`

## Dog

Nothing on a human skeleton fills these: they need the shepherd's own rig and clips.

`dog_idle`, `dog_walk`, `dog_trot`, `dog_run`, `dog_sniff`, `dog_track`, `dog_bark`, `dog_growl`, `dog_alert`, `dog_attack`, `dog_bite_hold`, `dog_hit`, `dog_death`, `dog_sit`, `dog_sleep`, `dog_turn_left`, `dog_turn_right`
