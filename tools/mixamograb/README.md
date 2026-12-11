# mixamograb

Bulk-downloads Mixamo animations through Mixamo's internal web API, with the export
settings the animator expects:

- **Without Skin** (`skin: "false"`): skeleton only
- **30 FPS**
- **No keyframe reduction** (`reducekf: "0"`)
- **In Place** where the motion supports it

## Usage

```bash
# from the animator repo root
export MIXAMO_TOKEN='eyJ...'          # from the browser: Network tab -> Authorization header
export MIXAMO_CHARACTER='ef7eb018-...' # your character's UUID

go run ./tools/mixamograb -dry-run     # list what would be downloaded
go run ./tools/mixamograb              # download into assets/mixamo_todo
```

| Flag | Default | Meaning |
|------|---------|---------|
| `-token` / `MIXAMO_TOKEN` | — | Bearer token |
| `-character` / `MIXAMO_CHARACTER` | — | Character UUID |
| `-out` | `assets/mixamo_todo` | Where FBX files land |
| `-skin` | `false` | Without skin |
| `-fps` | `30` | 24 / 30 / 60 |
| `-reducekf` | `0` | none / uniform / non-uniform |
| `-inplace` | `true` | Prefer in place |
| `-query` | `""` | Search filter |
| `-start` / `-end` | 1 / all | Page range |
| `-dry-run` | false | Only list |
| `-limit` | `96` | Items per page (Mixamo's maximum is about 96) |
| `-retries` | `2` | Retries per animation after a failure |
| `-skip-packs` | true | Skip MotionPacks |

Files that already exist are skipped, so an interrupted run can simply be restarted.

## After downloading

`assets/mixamo_todo` is the inbox. Look through the clips in the sandbox
(`odin run . -- -source=assets/mixamo_todo`), name and move the keepers into
`assets/game_ready`, then convert:

```bash
odin run tools/fbx2anim -- assets/game_ready assets/anims
```

## Limits

- The token expires; take a fresh one from the browser when you get a 401.
- The character must be the one whose skeleton you want the animations baked onto
  (the one selected in the Mixamo UI).
- MotionPacks are skipped by default; they need different handling.
- This uses Mixamo's unofficial internal API, which Adobe can change without notice.
  Check Adobe's terms for Mixamo before relying on it, and before redistributing
  downloaded files.
