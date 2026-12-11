The gist is pure browser DOM automation (clicks, modals, localStorage). A faithful 1:1 port to Go isn’t practical without a full headless browser.  

The practical equivalent — and what fits this repo — is a **Go CLI that uses Mixamo’s internal API** with the same export preferences the gist targets:

- **Without Skin** (`skin: "false"`)
- **30 FPS**
- **No keyframe reduction** (`reducekf: "0"`)
- Prefer **In Place** when the motion supports it

The repo already has Go under `tools/cmurename` and a `go.mod`, so this slots in cleanly as `tools/mixamo-download`.

### How to use it

```bash
# from the animator repo root
export MIXAMO_TOKEN='eyJ...'          # from browser Network → Authorization
export MIXAMO_CHARACTER='ef7eb018-...' # your character UUID

go run ./tools/mixamo-download \
  -out=assets/fbx \
  -fps=30 \
  -skin=false \
  -reducekf=0 \
  -inplace \
  -skip-packs
```

Useful flags:

| Flag | Default | Meaning |
|------|---------|---------|
| `-token` / `MIXAMO_TOKEN` | — | Bearer token |
| `-character` / `MIXAMO_CHARACTER` | — | Character UUID |
| `-out` | `assets/fbx` | Where FBX files land |
| `-skin` | `false` | Without skin (matches gist) |
| `-fps` | `30` | 24 / 30 / 60 |
| `-reducekf` | `0` | none / uniform / non-uniform |
| `-inplace` | `true` | Prefer in-place |
| `-query` | `""` | Search filter |
| `-start` / `-end` | 1 / all | Page range |
| `-dry-run` | false | Just list |
| `-skip-packs` | true | Skip MotionPacks |

Existing files are skipped, so you can re-run safely (resume).  

After download:

```bash
odin run tools/fbx2anim -- assets/fbx assets/anims
```

### Notes / limitations

- Token expires; grab a fresh one from the browser when you get 401.
- Character ID must match the skeleton you want the animations baked onto (the same one you use in the Mixamo UI).
- MotionPacks are skipped by default (the classic scripts did the same; packs need different handling).
- This is unofficial reverse-engineering of Mixamo’s API — it can break if Adobe changes endpoints.

Want me to also add a tiny `tools/mixamo-download/README.md` and wire a `go.mod` replace or a Makefile target?