# assets

| Folder | What it holds |
| --- | --- |
| `game_ready/` | The game library: every clip the game and the sandbox use, named by the grammar in `plan/README.md` (`stance_weapon_action...`). `odin run tools/fbx2anim -- assets/game_ready assets/anims` converts them into `anims/`. |
| `takes/` | Long takes from which clips are cut: `cuts.tsv` says which seconds of which take make which clip, `sources.tsv` where a take is from. The converter reads them with `game_ready/`. |
| `anims/` | Generated `.anim` files. Not committed: re-run the converter after a pull or a change in `game_ready/` or `takes/`. |
| `chains.json` | Chains (multi-clip moves) and their clip options; see the main README. |
| `glb/player.glb` | The character every clip is retargeted onto (Mixamo skeleton, centimetres). |
| `CMU/` | Dataset, archived once `tools/libsort` has copied what the game uses into `game_ready/`: the CMU Graphics Lab motion-capture database as FBX, sorted into category folders by `tools/cmurename` (`plan.tsv` maps each file back to its CMU trial). Licence: `CMU/README.txt`. |
| `rokoko/` | Dataset, archived like `CMU/`: Rokoko's free motion library, Mixamo-skeleton exports only (`legacy/` and `studio/`). |
| `mixamo_todo/`, `meshy_todo/` | Inboxes for Mixamo (`tools/mixamograb`) and Meshy downloads. Keepers go into `game_ready/` through a row in `plan/library.tsv`; the rest is archived with the datasets. |
| `plan/` | The library plan: the naming grammar, `library.tsv` (what `tools/libsort` builds `game_ready/` from), the slots a Commandos-style game needs and which clips fill them, and the shot list. |

Browse any folder of FBX files in the sandbox without converting: `odin run . -- -source=assets/CMU`.
