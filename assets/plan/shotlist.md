# Shot list: what the library still lacks

Worked out from the library itself (`library.tsv`): a slot counts as covered when a clip in
`assets/game_ready` is named after it (`slot`, `slot_2`, `slot_<detail>`).

| | core | all |
| --- | ---: | ---: |
| in the library | 133 | 219 |
| something close in the datasets: cut or check | 10 | 25 |
| missing everywhere | 18 | 114 |
| dog: needs a quadruped skeleton | 6 | 17 |

To film, work from `docs/05-missing-clips.md`: shorter, by props, without what can be made from other clips.

Try Meshy with the search phrase first; what it doesn't have goes to the studio. *(extra)* marks a
slot beyond the Commandos 2 core. One peek, cover-sneak, strafe or wall-climb clip serves both sides:
the other is its mirror (`Tune.mirror`), so record one side only.

Studio rules: start every take in a T-pose (the converter cuts it), record three or more takes of each
move (they become pools the game picks from), start and end facing the same wall unless the move is a
turn, and end a loop in the pose it started in.


## A. Floor work (alone, on mats, rifle-length prop)

11 slots, 1 core.

- `crouch_unarmed_to_prone` — search: "crouch to prone"
  - closest: `mixamo_todo/Crouching_To_Laying_Prone_Transition (1.8s, low>floor; starts low)`
- `lie_unarmed_wounded_crawl` *(extra)* — search: "lie wounded crawl"
- `prone_knife_stab` *(extra)* — search: "prone knife stab"
- `prone_rifle_crawl_left` *(extra)* — search: "prone rifle crawl left"
- `prone_rifle_crawl_right` *(extra)* — search: "prone rifle crawl right"
- `prone_sniper_bipod_in` *(extra)* — search: "prone sniper bipod in"
- `prone_sniper_hold_breath` *(extra)* — search: "prone sniper hold breath"
- `prone_sniper_scope_in` *(extra)* — search: "prone sniper scope in"
  - closest: `game_ready/stand_unarmed_read_files (14.4s, stand>stand, loop; starts stand, 14 s: cut)`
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

51 slots, 5 core.

- `crouch_pistol_aim_walk_fwd` — search: "crouch pistol aim walk forward"
- `crouch_pistol_fire` — search: "crouch pistol fire"
- `crouch_pistol_reload` — search: "crouch pistol reload"
- `crouch_rifle_reload` — search: "crouch rifle reload"
  - closest: `game_ready/kneel_rifle_reload (6.9s, low>low, loop; starts low)`
- `stand_rifle_mounted_gun_fire` — search: "stand rifle mounted gun fire"
- `crouch_pistol_aim_walk_back` *(extra)* — search: "crouch pistol aim walk back"
- `crouch_pistol_aim_walk_left` *(extra)* — search: "crouch pistol aim walk left"
  - closest: `meshy_todo/Crouch_Walk_Left_with_Gun (1.3s, stand>stand, loop; starts stand)`
- `crouch_pistol_aim_walk_right` *(extra)* — search: "crouch pistol aim walk right"
- `crouch_pistol_bash` *(extra)* — search: "crouch pistol melee strike"
- `crouch_pistol_draw` *(extra)* — search: "crouch pistol draw"
  - closest: `mixamo_todo/Drawing_Gun_From_Lower_Back (2.0s, stand>stand; starts stand)`
- `crouch_pistol_holster` *(extra)* — search: "crouch pistol holster"
- `crouch_rifle_bash` *(extra)* — search: "crouch rifle melee strike"
- `crouch_rifle_draw` *(extra)* — search: "crouch rifle draw"
  - closest: `mixamo_todo/Drawing_Gun_From_Lower_Back (2.0s, stand>stand; starts stand)`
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

9 slots, 4 core.

- `kneel_unarmed_tie_up` — search: "kneel tie up"
- `kneel_unarmed_tied_idle` — search: "kneel tied idle"
  - closest: `mixamo_todo/Armed_Villain_Holding_A_Hostage_From_Behind (5.0s, stand>stand, loop; starts stand)`
- `stand_unarmed_hands_up` — search: "stand hands up"
  - closest: `rokoko/legacy/Combat/Robbery_BeingHeldUp_HUMANIK_769 (40.6s, stand>stand; one-shot, 41 s: cut)`
- `stand_unarmed_surrender_enter` — search: "stand surrender enter"
- `crouch_unarmed_kill_knife` *(extra)* — search: "crouch kill knife"
- `kneel_unarmed_gag` *(extra)* — search: "kneel gag"
- `stand_unarmed_hands_bound_walk` *(extra)* — search: "stand hands bound walk"
  - closest: `mixamo_todo/Receiver_Catch_On_Boundary_Line (3.5s, stand>floor; one-shot, outside the connected core)`
- `stand_unarmed_spy_inject` *(extra)* — search: "stand spy inject"
- `stand_unarmed_spy_pickpocket` *(extra)* — search: "stand spy pickpocket"

## E. Sabotage and stealth (small props: pliers, lockpick, a box as a charge)

14 slots, 7 core.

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
- `stand_unarmed_detonator` *(extra)* — search: "stand detonator"
- `stand_unarmed_distract_knock` *(extra)* — search: "stand distract knock"
- `stand_unarmed_gesture_cover` *(extra)* — search: "stand gesture cover"
- `stand_unarmed_stash_uniform` *(extra)* — search: "stand stash uniform"
- `stand_unarmed_throw_smoke` *(extra)* — search: "stand throw smoke"

## F. Guards and gestures (torch, binoculars)

17 slots, 5 core.

- `stand_unarmed_binoculars` — search: "stand binoculars"
- `stand_unarmed_gesture_halt` — search: "stand gesture halt"
  - closest: `CMU/sequence/mix_vignette_yawn_walk_run (78.5s, stand>stand; 78 s: cut, faces -61 deg)`
- `stand_unarmed_gesture_quiet` — search: "stand gesture quiet"
- `stand_unarmed_guard_smoke` — search: "stand guard smoke"
  - closest: `game_ready/stand_unarmed_smoke (17.9s, stand>stand, loop; 18 s: cut)`
- `stand_unarmed_guard_yawn` — search: "stand guard yawn"
  - closest: `CMU/sequence/mix_vignette_punch_skip_leap (56.5s, stand>stand; one-shot, 56 s: cut)`
- `stand_unarmed_attention` *(extra)* — search: "stand attention"
- `stand_unarmed_checkpoint_halt` *(extra)* — search: "stand checkpoint halt"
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

12 slots, 2 core.

- `crouch_unarmed_death` — search: "crouch death"
- `stand_unarmed_carry_box_walk` — search: "stand carry box walk"
- `kneel_unarmed_bandage` *(extra)* — search: "kneel bandage"
  - closest: `mixamo_todo/Casting_A_Healing_Spell_With_One_Hand (2.7s, stand>stand, loop; starts stand)`
- `sit_unarmed_read_paper` *(extra)* — search: "sit read paper"
- `sit_unarmed_rowboat` *(extra)* — search: "sit rowboat"
- `stand_unarmed_bike_ride` *(extra)* — search: "stand bike ride"
- `stand_unarmed_death_run` *(extra)* — search: "stand death run"
- `stand_unarmed_door_close` *(extra)* — search: "stand door close"
- `stand_unarmed_give` *(extra)* — search: "stand give"
- `stand_unarmed_grenade_pull_pin` *(extra)* — search: "stand grenade pull pin"
- `stand_unarmed_read_map` *(extra)* — search: "stand read map"
- `stand_unarmed_roll_barrel` *(extra)* — search: "stand roll barrel"

## H. Reactions and deaths (alone, on mats)

4 slots, 0 core.

- `stand_unarmed_on_fire_run` *(extra)* — search: "stand on fire run"
- `stand_unarmed_blinded` *(extra)* — search: "stand blinded"
- `stand_unarmed_cough_gas` *(extra)* — search: "stand cough gas"
  - closest: `meshy_todo/Cough_While_Sleeping (1.7s, floor>floor, loop; starts floor)`
- `swim_unarmed_drown` *(extra)* — search: "swim drown"

## I. Everything else

15 slots, 1 core.

- `swim_unarmed_under_fwd` — search: "swim under forward"
- `crouch_knife_stab` *(extra)* — search: "crouch knife stab"
- `crouch_unarmed_turn_left_90` *(extra)* — search: "crouch turn left 90"
- `crouch_unarmed_turn_right_90` *(extra)* — search: "crouch turn right 90"
- `stand_knife_block` *(extra)* — search: "stand knife block"
- `stand_knife_idle` *(extra)* — search: "stand knife idle"
- `stand_knife_walk_fwd` *(extra)* — search: "stand knife walk forward"
- `stand_unarmed_bartender` *(extra)* — search: "stand bartender"
- `stand_unarmed_carry_tray_walk` *(extra)* — search: "stand carry tray walk"
- `stand_unarmed_shove` *(extra)* — search: "stand shove"
- `stand_unarmed_spy_show_papers` *(extra)* — search: "stand spy show papers"
- `stand_unarmed_sweep_floor` *(extra)* — search: "stand sweep floor"
- `stand_unarmed_to_swim` *(extra)* — search: "stand to swim"
  - closest: `CMU/sequence/mix_vignette_walk_drink_run (61.3s, stand>stand; 61 s: cut)`
- `swim_unarmed_surface` *(extra)* — search: "swim surface"
- `swim_unarmed_to_stand` *(extra)* — search: "swim to stand"

## Dog

Nothing on a human skeleton fills these: they need the shepherd's own rig and clips.

`dog_idle`, `dog_walk`, `dog_trot`, `dog_run`, `dog_sniff`, `dog_track`, `dog_bark`, `dog_growl`, `dog_alert`, `dog_attack`, `dog_bite_hold`, `dog_hit`, `dog_death`, `dog_sit`, `dog_sleep`, `dog_turn_left`, `dog_turn_right`
