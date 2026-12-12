# Hand-over 2: from animator to an open, game-ready motion model

Paste this into a new session, together with access to `github.com/go-dockly/animator`.
This is a research track next to the game, not a replacement for it.

## The ambition

A tool that lets anyone get game-ready motion fast: describe a move in words, or pick
two or three clips and blend between them ("mix and mesh"), get endless variations, and
get them already fit for a game: looping where they should, joining the clips around
them without a pop, root motion right, feet planted. Released openly, so others can
build on it.

## What makes this different from what exists

Text-to-motion is crowded and moving fast, so don't compete on raw generation:

- Cascadeur (2026.x) does AI in-betweening between key poses, motion generation, and
  AutoPhysics (a physically plausible pass over keyframed animation), with an MCP/Python API.
- Rokoko Create generates motion from text with a model trained on Rokoko's own library
  of millions of assets.
- Open models: Tencent's HY-Motion 1.0 (billion-parameter flow-matching text-to-motion,
  released openly, December 2025); OpenT2M (an open dataset of 2,800+ hours with text,
  March 2026); the HumanML3D / KIT-ML benchmarks and their models (MDM, MoMask).

What none of them has is what this repo already does: **measure whether motion is
game-ready.** libgraph scores any end-to-start join, finds which clips connect, detects
loops, stance and facing; chaincheck plays chains and fails on pops; pools and seeds give
variation that replays exactly. So the plan: build on open models, and make the
difference in the *constraints* (generate a clip that starts where this one ends, loops,
stays in this stance) and the *evaluation* (nothing leaves the tool unless it passes).

## The data, and what it may be used for (do this first)

The library holds about 4,700 clips, 14.9 hours, from five sources. They may **not** all be
used for training:

| Source | Hours | Training? |
| --- | ---: | --- |
| Mixamo (game_ready originals and the Mixamo downloads) | ~2 | **No.** Adobe's Mixamo Additional Terms forbid using Mixamo content to create, train, test or improve any ML model. Use in the game only. |
| Rokoko free Motion Library | 3.5 | **Unclear: ask Rokoko.** The free moves are licensed for commercial projects; Rokoko sells a separate dataset for ML. |
| Meshy animations | <0.1 | **Check Meshy's terms.** |
| CMU Graphics Lab mocap | 9.3 | Free to use, and widely used in ML research (it is part of AMASS). Check the bundled licence text for redistribution of derived data. |
| Own studio captures | 0 so far | **Yes, fully yours.** The most valuable data you can add: label it as you record it. |

So today the trainable core is CMU plus your own captures, about 9 hours plus whatever the
studio adds. That is enough to fine-tune open models and to train small task models, not
to train a foundation model from scratch. This is not legal advice: confirm with the
licences, and with Rokoko and Meshy directly, before training or releasing anything.

## Plan, in order

**0. Licence gate.** Add a `trainable` column to `library.tsv` (and to a dataset manifest for
the archived sources), filled from the table above. Every training script refuses rows
that aren't `yes`. Write a dataset card (sources, licences, hours, what was excluded).

**1. Canonical dataset export** (`tools/dataset`). Retarget every trainable clip to one
skeleton (`player.glb`), 30 fps, T-pose already cut, facing normalised to +Z at the start,
root motion separated, foot contacts from the hips/feet heights libgraph already computes.
Split long CMU takes into single actions where stance or travel changes (libgraph sees
both). Export as numpy arrays plus a JSON index. Acceptance: round trip back to `.anim`
plays identically in the sandbox.

**2. Labels.** Captions from what exists: grammar names (`prone_unarmed_crawl_back`), CMU
descriptions (`tools/cmurename/plan.tsv`), slot names. Expand them with an LLM into several
phrasings each; tag stance, loop, contact and facing from the measurements. For studio
captures, write the caption when you record the take.

**3. First models, smallest and most useful first:**
- **Seam in-betweening**: given the end of clip A and the start of clip B, generate the frames
  between. Same problem as Cascadeur's in-betweening, but scored by chaincheck's seam pop.
  Directly fixes chains in the game.
- **Variation generator**: a small VAE over clips: new takes of an existing clip (another
  death, another idle) for pools. Scored by libgraph: stays in the connected core, same
  stance, loops if the source loops.
- **Text-to-motion**: fine-tune an open model (HY-Motion 1.0 or a HumanML3D model; check its
  licence) on the canonical format. Constraint inputs come later: start pose, loop, stance.

**4. Physics pass.** Not necessarily learned: centre of mass over the support feet, momentum
through a jump, feet that don't slide (the IK and foot locking in `anim` are the start).
Report it like chaincheck does: per clip, pass or fail.

**5. The interface** (in the sandbox, later standalone): pick two or three clips, mix them
with weights or a latent slider, step the seed for variations, type a prompt, preview
the result scored live by libgraph and chaincheck, and save it into the library under a
grammar name.

**6. Open release.** Code under an open licence; weights only if trained purely on data whose
licence allows it; the dataset card; an evaluation report on public benchmarks
(HumanML3D) and on our own game-readiness metrics (seam pop, loop error, foot skate,
facing jumps), which could become a small benchmark of its own.

## Practicalities

- Training needs a GPU machine; the session workspace has none. Data export, labelling,
  evaluation and the interface can be built and tested without one.
- Keep the model work in its own repo or folder so the game's CI stays fast; share the
  measurement code (`anim`, libgraph) rather than copying it.
- Claude has no push access: deliver patches (`git format-patch`, applied with `git am`).
- Open decisions for the owner: answers from Rokoko and Meshy; which open base model; where
  training runs; whether the studio captures are released with the model.
