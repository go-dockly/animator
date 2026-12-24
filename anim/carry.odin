package anim

// One character carried by another in his arms: a wounded man brought to safety. He holds on, an
// arm round the other's neck. The dead don't: they are hauled, limp (haul.odin).
//
// The body hangs on the carrier's hands, not on his root: it lies over the middle of the two
// and turns with the line between them, so it goes along with every step and turn of whatever
// he plays (the chain "carry"). The carried one plays a chain of his own meanwhile ("carried").
//
//   scene "lift_wounded"  ->  carry_start  ->  carry_update every frame  ->  scene "lay_wounded_down"
//
//   carry: anim.Carry
//   if !anim.scene_update(&play, dt) do anim.carry_start(&carry, &commando, &comrade) // he has him
//   // every frame, instead of animator_update for these two:
//   anim.carry_update(&carry, dt)
//   // and to lay him down, instead of carry_update from then on:
//   anim.scene_start(&play, chains, lay_wounded_down, &commando, &comrade)
//
// Nothing here looks at walls: the body sticks out about a metre to each side.

import "core:math"
import "core:math/linalg"

Carry :: struct {
	carrier, carried: ^Animator,
	at:               [3]f32, // the carried one's hips from the middle of the hands, metres, across and along them
	turn:             f32,    // his heading from theirs, radians
}

// From here on he is carried, lying as he does now.
carry_start :: proc(c: ^Carry, carrier, carried: ^Animator) {
	c.carrier, c.carried = carrier, carried
	mid, yaw := carry_hands(carrier)
	c.at = linalg.mul(yaw_rotation(-yaw), animator_hips(carried) - mid)
	c.turn = wrap_angle(carried.yaw - yaw)
}

// The same, lying as he does at the start of a scene that begins with him carried
// ("carried": "before"), wherever he is now: for a game that begins there.
carry_start_as_in :: proc(c: ^Carry, set: ^Chain_Set, scene: int, carrier, carried: ^Animator) {
	c.carrier, c.carried = carrier, carried
	s := &set.scenes[scene]
	l := scene_role_bone(s, carrier.rig, .Attacker, 0, model_bone(carrier.rig.skel, LIMB_END_BONES[.Left_Hand]))
	r := scene_role_bone(s, carrier.rig, .Attacker, 0, model_bone(carrier.rig.skel, LIMB_END_BONES[.Right_Hand]))
	yaw := math.atan2(l.x - r.x, l.z - r.z)
	hips, heading := scene_role_at(s, carried.rig, .Victim, 0)
	c.at = linalg.mul(yaw_rotation(-yaw), hips - (l + r) * 0.5)
	c.turn = wrap_angle(heading - yaw)
	carry_place(c)
}

// Advance both.
carry_update :: proc(c: ^Carry, dt: f32) {
	if c.carrier == nil do return
	animator_update(c.carrier, dt)
	animator_update(c.carried, dt)
	carry_place(c)
}

// Put the carried one where the hands are.
carry_place :: proc(c: ^Carry) {
	mid, yaw := carry_hands(c.carrier)
	a := c.carried
	a.yaw = wrap_angle(yaw + c.turn)
	a.position += mid + linalg.mul(yaw_rotation(yaw), c.at) - animator_hips(a)
}

// The middle of the hands in the world, and the way from the right one to the left.
@(private)
carry_hands :: proc(a: ^Animator) -> (mid: [3]f32, yaw: f32) {
	l := animator_bone(a, model_bone(a.rig.skel, LIMB_END_BONES[.Left_Hand]))
	r := animator_bone(a, model_bone(a.rig.skel, LIMB_END_BONES[.Right_Hand]))
	return (l + r) * 0.5, math.atan2(l.x - r.x, l.z - r.z)
}
