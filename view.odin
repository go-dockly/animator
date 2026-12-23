package main

// What the sandbox draws with, on ../owgpu, and the camera it looks through. A frame:
//
//   scene    the characters (skin/), then the ground, ladder, trail and contacts
//   overlay  bones and pin handles, over the scene whatever is in front of them
//   canvas   the panels

import "core:math"
import "core:math/linalg"

import "vendor:wgpu"

import "../owgpu/draw"
import "../owgpu/gpu"
import "../owgpu/window"

import "model"
import "skin"

View :: struct {
	g:       ^gpu.Device,
	skins:   skin.Skins,
	man:     skin.Mesh,
	victim:  skin.Mesh, // the same man in grey, so that a tint shows as it is
	grey:    model.Model,
	solid:   draw.Solid,
	overlay: draw.Solid,
	ball:    draw.Solid_Mesh, // radius 1
	canvas:  draw.Canvas,
	depth:   draw.Depth,
	camera:  Camera,
}

BACKGROUND :: [4]f64{30, 32, 38, 255}

view_init :: proc(v: ^View, g: ^gpu.Device, m: ^model.Model) -> (ok: bool) {
	v.g = g
	v.skins = skin.init(g) or_return
	v.solid = draw.solid_init(g) or_return
	v.overlay = draw.solid_init(g) or_return
	v.canvas = draw.canvas_init(g) or_return
	v.man = skin.mesh_make(g, &v.skins, m)
	v.grey = in_grey(m^)
	v.victim = skin.mesh_make(g, &v.skins, &v.grey)
	ball: draw.Shapes
	defer draw.shapes_destroy(&ball)
	draw.shape_sphere(&ball, 0, 1, 255)
	v.ball = draw.solid_mesh(g, ball.opaque[:])
	return gpu.errors == 0 // a shader that does not compile is one, and printed
}

view_destroy :: proc(v: ^View) {
	draw.depth_destroy(&v.depth)
	draw.solid_mesh_free(&v.ball)
	skin.mesh_free(&v.victim)
	skin.mesh_free(&v.man)
	for im in v.grey.images do delete(im.texels)
	delete(v.grey.images)
	delete(v.grey.materials)
	draw.canvas_destroy(&v.canvas)
	draw.solid_destroy(&v.overlay)
	draw.solid_destroy(&v.solid)
	skin.destroy(&v.skins)
	v^ = {}
}

// The model with its colours and images in light grey; everything else is shared.
@(private = "file")
in_grey :: proc(m: model.Model) -> model.Model {
	grey :: proc(c: [4]u8) -> [4]u8 {
		v := u8(min(0.299 * f32(c.r) + 0.587 * f32(c.g) + 0.114 * f32(c.b) + 90, 255))
		return {v, v, v, c.a}
	}
	out := m
	out.images = make([]model.Image, len(m.images))
	out.materials = make([]model.Material, len(m.materials))
	for im, i in m.images {
		out.images[i] = im
		out.images[i].texels = make([][4]u8, len(im.texels))
		for t, k in im.texels do out.images[i].texels[k] = grey(t)
	}
	for mat, i in m.materials {
		out.materials[i] = mat
		if mat.image >= 0 do continue
		c: [4]u8
		for ch in 0 ..< 4 do c[ch] = u8(clamp(mat.colour[ch], 0, 1) * 255)
		c = grey(c)
		for ch in 0 ..< 4 do out.materials[i].colour[ch] = f32(c[ch]) / 255
	}
	return out
}

// A small sphere in the scene.
view_ball :: proc(v: ^View, at: [3]f32, radius: f32, col: [4]u8) {
	world := linalg.matrix4_from_trs(at, quaternion128(1), [3]f32{radius, radius, radius})
	tint := [4]f32{f32(col.r), f32(col.g), f32(col.b), f32(col.a)} / 255
	draw.solid_add(&v.solid, v.ball, v.camera.view_proj, world, .Opaque if col.a == 255 else .Blend, tint = tint)
}

// A line in the scene, cut to what the camera sees: drivers differ in what they make of
// one that ends behind it or far outside the picture.
view_line :: proc(v: ^View, a, b: [3]f32, col: [4]u8) {
	ca, cb := v.camera.view_proj * [4]f32{a.x, a.y, a.z, 1}, v.camera.view_proj * [4]f32{b.x, b.y, b.z, 1}
	from, to: f32 = 0, 1
	for side in ([5][4]f32{{0, 0, 1, 0}, {1, 0, 0, 1}, {-1, 0, 0, 1}, {0, 1, 0, 1}, {0, -1, 0, 1}}) { // near, left, right, bottom, top
		da, db := linalg.dot(side, ca), linalg.dot(side, cb) // inside: positive
		if da < 0 && db < 0 do return
		if da < 0 do from = max(from, da / (da - db))
		if db < 0 do to = min(to, da / (da - db))
	}
	if from < to do draw.shape_line(&v.solid, a + (b - a) * from, a + (b - a) * to, col)
}

// Everything collected for this frame, onto the window.
view_draw :: proc(v: ^View, f: window.Frame) {
	begin :: proc(v: ^View, f: window.Frame, label: string, load: wgpu.LoadOp) -> wgpu.RenderPassEncoder {
		b := BACKGROUND / 255
		return wgpu.CommandEncoderBeginRenderPass(f.enc, &{
			label = label,
			colorAttachmentCount = 1,
			colorAttachments = &wgpu.RenderPassColorAttachment{view = f.view, loadOp = load, storeOp = .Store, depthSlice = wgpu.DEPTH_SLICE_UNDEFINED, clearValue = {b.r, b.g, b.b, b.a}},
			depthStencilAttachment = &wgpu.RenderPassDepthStencilAttachment{view = v.depth.view, depthLoadOp = .Clear, depthStoreOp = .Discard, depthClearValue = 1},
		})
	}
	draw.depth_ensure(v.g, &v.depth, f.w, f.h)
	pass := begin(v, f, "scene", .Clear)
	skin.draw_all(v.g, &v.skins, pass, v.camera.view_proj)
	draw.solid_draw(v.g, &v.solid, pass, v.camera.view_proj)
	wgpu.RenderPassEncoderEnd(pass)
	wgpu.RenderPassEncoderRelease(pass)
	pass = begin(v, f, "overlay", .Load)
	draw.solid_draw(v.g, &v.overlay, pass, v.camera.view_proj)
	wgpu.RenderPassEncoderEnd(pass)
	wgpu.RenderPassEncoderRelease(pass)
	draw.canvas_draw(&v.canvas, f.enc, f.view, f.w, f.h)
}

// ---- the camera ----

Camera :: struct {
	position, target: [3]f32,
	size:             [2]f32, // the window's, points
	view_proj:        draw.Mat4,
}

CAMERA_FOV :: 45 // degrees, vertical

camera_make :: proc(position, target: [3]f32, size: [2]f32) -> Camera {
	view := draw.look_at(position, target, {0, 1, 0})
	return {position, target, size, draw.perspective(CAMERA_FOV, size.x / max(size.y, 1), 0.05, 4000) * view}
}

// Where a point of the world is in the window, points; false: behind the camera.
camera_screen :: proc(c: Camera, p: [3]f32) -> (at: [2]f32, ok: bool) {
	q := c.view_proj * [4]f32{p.x, p.y, p.z, 1}
	if q.w <= 0 do return
	return {(q.x / q.w + 1) * 0.5 * c.size.x, (1 - q.y / q.w) * 0.5 * c.size.y}, true
}

// The line of sight through a point of the window.
camera_ray :: proc(c: Camera, at: [2]f32) -> (from, along: [3]f32) {
	ahead := linalg.normalize(c.target - c.position)
	right := linalg.normalize(linalg.cross(ahead, [3]f32{0, 1, 0}))
	up := linalg.cross(right, ahead)
	h := math.tan(math.to_radians(f32(CAMERA_FOV)) * 0.5)
	x := (2 * at.x / c.size.x - 1) * h * c.size.x / c.size.y
	y := (1 - 2 * at.y / c.size.y) * h
	return c.position, linalg.normalize(ahead + right * x + up * y)
}
