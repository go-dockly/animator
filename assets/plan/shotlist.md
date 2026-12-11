# Shot list

What no library has yet (16 slots), and what is only buried in long takes (10).

## 1. Try Mixamo first (`tools/mixamograb -query=...`)

Standard game moves Mixamo is likely to have; download into `assets/mixamo_todo` and check:

| Slot | Search for |
| --- | --- |
| `stand_rifle_run_fwd` | `rifle run` |
| `crouch_rifle_sneak_fwd` | `crouch walk rifle` |
| `crouch_rifle_shoot` | `kneeling fire`, `crouch fire rifle` |
| `stand_unarmed_to_crouch` | `stand to crouch` |
| `stand_unarmed_hit_back` | `hit reaction back` |
| `stand_unarmed_carry_body_walk` | `fireman carry` |
| `prone_unarmed_idle`, `prone_rifle_crawl_fwd` | `prone`, `crawl` |

## 2. Studio sessions

Whatever Mixamo doesn't have. Start each take in a T-pose (the converter cuts it); record
three or more takes of every move (they become pools). Facing: start and end facing the same
wall unless the move is a turn.

### A. Floor work (alone) — the biggest gap
- prone idle, unarmed and with a rifle (loop: end where you started)
- army crawl forward, unarmed and with a rifle (loop: one full cycle, same limb forward at start and end)
- stand to prone and back; crouch to prone and back (four transitions)
- dive to prone from a run
- roll left and right while prone
- shot while prone (death), shot while crouched
- lying dead (a still pose, front and back)

### B. Crouch and rifle (alone, with a rifle-length prop)
- crouched walk with the rifle (loop), crouched fire, crouched reload
- run with the rifle (loop), standing to crouched

### C. Reactions (alone, on mats)
- hit from behind, staggering forward; more deaths falling forward and backward (each adds to a pool)

### D. Two people
- knife takedown from behind (attacker and victim)
- carrying a body over the shoulder (walk loop), dragging a body by the arms (walk loop)
- hands up / surrender, escorting a prisoner
- tying someone up (kneeling)

### E. Props
- binoculars: raise, look (loop), lower
- plant an explosive (kneel, work, stand)

## Buried in long takes (cut before capturing them again)

- `stand_pistol_idle` (closest so far: `rokoko/studio/Guns/Pistol_Heavy_mixamo`, 67.1s, stand>stand; one-shot, 67 s: cut)
- `prone_unarmed_roll_left` (closest so far: `CMU/locomotion/run/run_roll_under`, 1.4s, stand>floor; starts stand, outside core)
- `stand_unarmed_to_prone` (closest so far: `rokoko/legacy/Movement/Dive_HUMANIK_TF1`, 22.0s, stand>stand; 22 s: cut)
- `stand_unarmed_dive_prone` (closest so far: `rokoko/legacy/Combat/Diving and Shooting 01_HUMANIK_WHS`, 14.9s, stand>stand; 15 s: cut)
- `ladder_unarmed_climb_down` (closest so far: `CMU/climb/climb_ladder_up_down`, 4.6s, stand>stand; one-shot, faces -70 deg)
- `stand_unarmed_vault` (closest so far: `CMU/climb/stool_climb_jump_around_1`, 62.8s, stand>stand; 63 s: cut)
- `stand_unarmed_drag_body` (closest so far: `CMU/objects/drag_heavy_2`, 11.6s, stand>stand; one-shot, faces -92 deg)
- `stand_unarmed_binoculars` (closest so far: `rokoko/studio/Superhero/WatchOverCity_mixamo`, 25.8s, stand>stand; one-shot, 26 s: cut)
- `stand_unarmed_hands_up` (closest so far: `rokoko/legacy/Combat/PrayingforMercy_HUMANIK_769`, 37.1s, stand>stand; one-shot, 37 s: cut)
- `stand_unarmed_escort_prisoner` (closest so far: `CMU/pair/pair_pull_resist_1_b`, 4.9s, stand>stand; one-shot)

## Missing everywhere

- `stand_rifle_run_fwd`
- `crouch_rifle_sneak_fwd`
- `prone_unarmed_idle`
- `prone_unarmed_crawl_fwd` (leads to look at: `rokoko/legacy/Movement/Crawling Treadmill Mode_HUMANIK_WHS`, `CMU/locomotion/walk_style/walk_crawl_1`, `CMU/locomotion/walk_style/walk_crawl_2`)
- `prone_rifle_crawl_fwd`
- `stand_unarmed_to_crouch`
- `crouch_unarmed_to_prone`
- `prone_unarmed_to_crouch`
- `crouch_unarmed_cover_idle`
- `stand_unarmed_carry_body_walk`
- `kneel_unarmed_tie_up` (leads to look at: `rokoko/legacy/Dancing/BalletTyingShoe_02_HUMANIK_769`, `rokoko/legacy/Dancing/BalletTyingShoe_HUMANIK_769`)
- `crouch_rifle_shoot`
- `prone_rifle_shoot` (leads to look at: `rokoko/legacy/Destiny/Destiny_DropDownandShoot_HUMANIK_769`)
- `stand_unarmed_hit_back`
- `prone_unarmed_death`
- `lie_unarmed_dead` (leads to look at: `rokoko/legacy/Combat/DyingonBattlefield_HUMANIK_769`)
