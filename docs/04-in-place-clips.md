# Clips downloaded in place

Mixamo offers many clips "in place": the man walks on the spot, and how far he should have gone is lost. The
`assets/mixamo` collection the library was filled from in December 2026 is in place throughout, as `mixamograb`
downloads it unless told `-inplace=false`.

It isn't lost for good. A foot that stands on the ground doesn't move in the world, so in a clip on the spot it slides
back under the body exactly as fast as the body should go forward. `anim/travel.odin` measures that.

```json5
"clips": {
  "stand_unarmed_carry_body_walk": { "travel": "feet" },
  "hang_unarmed_shimmy_left":      { "travel": "hands" }   // the hands on the ledge do the same
}
```

The travel is worked out when the file loads, before every other option; the .anim file stays as it was. A clip made from
it (`"from"`) starts from the file on disk, so it needs a `"travel"` of its own. The loader refuses the option on a
clip that travels already.

## How

- A foot or toe stands while it is within 3.5 cm of its lowest and neither rises nor sinks. A hand holds on while it is
  at the height it is at most of the time.
- A loop gets one steady speed, the one most of the standing agrees on, as loops with travel of their own do.
- If the feet would still slide by more than a quarter of that speed, the pace varies: a limp, a drunk, a heavy load dragged,
  a crawl. Then the speed is taken from moment to moment, always from the foot that slides back fastest. The other one
  is on its way forward, however low it swings.
- Clips that play once get it from moment to moment too.

## How well

34 clips came both ways, in the collection and in a pack or an earlier download with travel. Scaled to the same
character the distance is out by 2.2 % on average, 4.9 % at worst, and always in the right direction. IK foot locking
takes up what is left.

## When not to

- A walk that turns or goes in a circle: the feet give a straight way (`stand_unarmed_walk_circle`,
  `stand_rifle_walk_turn_left_90` and `stand_unarmed_walk_turn_right_90` are still in place).
- Stairs: the feet stand at different heights.
- Anything off the ground: a leap keeps the speed it had on either side of it.

With the clip to be had with its travel, download that: `go run ./tools/mixamograb -inplace=false -query="<title>"`.
