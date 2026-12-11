# assets

| Folder | What it holds |
| --- | --- |
| `game_ready/` | The clips the game and the sandbox use. `odin run tools/fbx2anim -- assets/game_ready assets/anims` converts them into `anims/`. |
| `anims/` | Generated `.anim` files. Not committed: re-run the converter after a pull or a change in `game_ready/`. |
| `chains.json` | Chains (multi-clip moves) and their clip options; see the main README. |
| `glb/player.glb` | The character every clip is retargeted onto (Mixamo skeleton, centimetres). |
| `CMU/` | The CMU Graphics Lab motion-capture database, as FBX, sorted into category folders by `tools/cmurename` (`plan.tsv` maps each file back to its CMU trial). Licence: `CMU/README.txt`. |
| `rokoko/` | Rokoko's free motion library, Mixamo-skeleton exports only: `legacy/` and `studio/`, in Rokoko's own categories. |
| `mixamo_todo/` | Inbox for `tools/mixamograb` downloads, to look through before moving keepers into `game_ready/`. |
| `plan/` | Draft library plan: the naming grammar, proposed names for `game_ready`, the slots a Commandos-style game needs with the best clip for each, and the shot list. Nothing is renamed yet. |
| `fonts/` | JetBrains Mono (OFL) for the sandbox UI. |

Browse any of these in the sandbox without converting: `odin run . -- -source=assets/CMU`.
