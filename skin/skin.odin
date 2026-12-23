package skin

// Characters on the screen: a model's mesh, bent to a pose on the GPU, in its own
// colours without light. Any number of them a frame, on one mesh or several.
//
//   skins, ok := skin.init(g)
//   mesh := skin.mesh_make(g, &skins, &soldier)          // once a model
//
//   // every frame
//   skin.add(&skins, &mesh, anim.animator_pose(&a), anim.animator_place(&a))
//   skin.draw_all(g, &skins, pass, view_proj)            // into a pass with depth
//
// The pose is read by add, so the rig's one pose can serve the next character at once.
// One draw a submit, as its buffers are written once.

import "core:fmt"

import "vendor:wgpu"

import "../../owgpu/draw"
import "../../owgpu/gpu"
import "../anim"
import "../model"

WGSL :: `
struct Item {
	view_proj: mat4x4<f32>,
	place: mat4x4<f32>, // the model's space -> the world
	colour: vec4<f32>,
	first: u32,         // of this character's matrices
}
@group(0) @binding(0) var<uniform> D: Item;
@group(0) @binding(1) var<storage, read> bones: array<mat4x4<f32>>;
@group(1) @binding(0) var image: texture_2d<f32>;
@group(1) @binding(1) var samp: sampler;

struct V { @builtin(position) pos: vec4<f32>, @location(0) uv: vec2<f32> }

@vertex
fn vs_main(@location(0) pos: vec3<f32>, @location(1) uv: vec2<f32>, @location(2) joints: vec4<u32>, @location(3) weights: vec4<f32>) -> V {
	let p = vec4<f32>(pos, 1.0);
	let at = weights.x * (bones[D.first + joints.x] * p) + weights.y * (bones[D.first + joints.y] * p)
		+ weights.z * (bones[D.first + joints.z] * p) + weights.w * (bones[D.first + joints.w] * p);
	return V(D.view_proj * (D.place * vec4<f32>(at.xyz, 1.0)), uv);
}

@fragment
fn fs_main(v: V) -> @location(0) vec4<f32> {
	let c = textureSample(image, samp, v.uv) * D.colour;
	if (c.a < 0.5) { discard; } // cut out: hair, fringes
	return vec4<f32>(c.rgb, 1.0);
}
`

@(private)
Params :: struct {
	view_proj: draw.Mat4,
	place:     draw.Mat4,
	colour:    [4]f32,
	first:     u32,
	_:         [3]u32,
}

@(private)
STRIDE :: 256 // WebGPU's largest minUniformBufferOffsetAlignment
#assert(size_of(Params) <= STRIDE)

@(private)
Mesh_Part :: struct {
	vertices, indices: wgpu.Buffer,
	count:             u32,
	colour:            [4]f32,
	image:             int, // into textures; -1: none
}

@(private)
Texture :: struct {
	texture: wgpu.Texture,
	view:    wgpu.TextureView,
	group:   wgpu.BindGroup,
}

// A model on the GPU. The model has to stay.
Mesh :: struct {
	model:    ^model.Model,
	parts:    []Mesh_Part,
	textures: []Texture,
}

@(private)
Item :: struct {
	mesh:   ^Mesh,
	place:  draw.Mat4,
	tint:   [4]f32,
	first:  u32,
}

Skins :: struct {
	module:     wgpu.ShaderModule,
	bgl:        [2]wgpu.BindGroupLayout,
	layout:     wgpu.PipelineLayout,
	pipeline:   wgpu.RenderPipeline,
	sampler:    wgpu.Sampler,
	white:      Texture,
	items:      [dynamic]Item,
	bones:      [dynamic]draw.Mat4,
	params:     [dynamic][STRIDE]u8, // one a part of an item
	uniforms:   wgpu.Buffer,
	matrices:   wgpu.Buffer,
	room:       [2]int, // params and matrices those hold
	group:      wgpu.BindGroup,
}

init :: proc(g: ^gpu.Device) -> (s: Skins, ok: bool) {
	s.module = wgpu.DeviceCreateShaderModule(g.device, &{label = "skin.wgsl", nextInChain = &wgpu.ShaderSourceWGSL{sType = .ShaderSourceWGSL, code = WGSL}})
	frame := [2]wgpu.BindGroupLayoutEntry{
		{binding = 0, visibility = {.Vertex, .Fragment}, buffer = {type = .Uniform, hasDynamicOffset = true, minBindingSize = size_of(Params)}},
		{binding = 1, visibility = {.Vertex}, buffer = {type = .ReadOnlyStorage, minBindingSize = size_of(draw.Mat4)}},
	}
	texture := [2]wgpu.BindGroupLayoutEntry{
		{binding = 0, visibility = {.Fragment}, texture = {sampleType = .Float, viewDimension = ._2D}},
		{binding = 1, visibility = {.Fragment}, sampler = {type = .Filtering}},
	}
	s.bgl[0] = wgpu.DeviceCreateBindGroupLayout(g.device, &{label = "skin", entryCount = len(frame), entries = &frame[0]})
	s.bgl[1] = wgpu.DeviceCreateBindGroupLayout(g.device, &{label = "skin texture", entryCount = len(texture), entries = &texture[0]})
	s.layout = wgpu.DeviceCreatePipelineLayout(g.device, &{label = "skin", bindGroupLayoutCount = len(s.bgl), bindGroupLayouts = &s.bgl[0]})
	attributes := [?]wgpu.VertexAttribute{
		{format = .Float32x3, offset = u64(offset_of(model.Vertex, pos)), shaderLocation = 0},
		{format = .Float32x2, offset = u64(offset_of(model.Vertex, uv)), shaderLocation = 1},
		{format = .Uint16x4, offset = u64(offset_of(model.Vertex, joints)), shaderLocation = 2},
		{format = .Float32x4, offset = u64(offset_of(model.Vertex, weights)), shaderLocation = 3},
	}
	s.pipeline = wgpu.DeviceCreateRenderPipeline(g.device, &{
		label = "skin", layout = s.layout,
		vertex = {
			module = s.module, entryPoint = "vs_main", bufferCount = 1,
			buffers = &wgpu.VertexBufferLayout{stepMode = .Vertex, arrayStride = size_of(model.Vertex), attributeCount = len(attributes), attributes = &attributes[0]},
		},
		fragment = &{
			module = s.module, entryPoint = "fs_main", targetCount = 1,
			targets = &wgpu.ColorTargetState{format = g.config.format, writeMask = wgpu.ColorWriteMaskFlags_All},
		},
		primitive = {topology = .TriangleList, frontFace = .CCW, cullMode = .Back},
		depthStencil = &{
			format = draw.DEPTH_FORMAT, depthWriteEnabled = .True, depthCompare = .LessEqual,
			stencilFront = {compare = .Always}, stencilBack = {compare = .Always},
		},
		multisample = {count = 1, mask = 0xFFFFFFFF},
	})
	if s.pipeline == nil {
		fmt.eprintln("skin: no pipeline (the error is printed above)")
		return s, false
	}
	s.sampler = wgpu.DeviceCreateSampler(g.device, &{label = "skin", addressModeU = .Repeat, addressModeV = .Repeat, magFilter = .Linear, minFilter = .Linear, maxAnisotropy = 1})
	s.white = texture_make(g, &s, 1, 1, {{255, 255, 255, 255}})
	return s, true
}

destroy :: proc(s: ^Skins) {
	delete(s.items)
	delete(s.bones)
	delete(s.params)
	texture_free(&s.white)
	if s.group != nil do wgpu.BindGroupRelease(s.group)
	gpu.release_buffer(s.uniforms)
	gpu.release_buffer(s.matrices)
	if s.sampler != nil do wgpu.SamplerRelease(s.sampler)
	if s.pipeline != nil do wgpu.RenderPipelineRelease(s.pipeline)
	if s.layout != nil do wgpu.PipelineLayoutRelease(s.layout)
	for l in s.bgl do if l != nil do wgpu.BindGroupLayoutRelease(l)
	if s.module != nil do wgpu.ShaderModuleRelease(s.module)
	s^ = {}
}

mesh_make :: proc(g: ^gpu.Device, s: ^Skins, m: ^model.Model) -> (mesh: Mesh) {
	upload :: proc(g: ^gpu.Device, usage: wgpu.BufferUsageFlags, data: rawptr, bytes: int) -> wgpu.Buffer {
		b := wgpu.DeviceCreateBuffer(g.device, &{label = "skin mesh", usage = usage, size = u64(bytes)})
		wgpu.QueueWriteBuffer(g.queue, b, 0, data, uint(bytes))
		return b
	}
	mesh.model = m
	mesh.textures = make([]Texture, len(m.images))
	for im, i in m.images do if len(im.texels) > 0 do mesh.textures[i] = texture_make(g, s, u32(im.w), u32(im.h), im.texels)
	mesh.parts = make([]Mesh_Part, len(m.parts))
	for p, i in m.parts {
		material := m.materials[p.material]
		mesh.parts[i] = {
			vertices = upload(g, {.Vertex, .CopyDst}, raw_data(p.vertices), len(p.vertices) * size_of(model.Vertex)),
			indices  = upload(g, {.Index, .CopyDst}, raw_data(p.indices), len(p.indices) * size_of(u32)),
			count    = u32(len(p.indices)),
			colour   = material.colour,
			image    = material.image,
		}
	}
	return
}

mesh_free :: proc(mesh: ^Mesh) {
	for p in mesh.parts {
		gpu.release_buffer(p.vertices)
		gpu.release_buffer(p.indices)
	}
	for &t in mesh.textures do texture_free(&t)
	delete(mesh.parts)
	delete(mesh.textures)
	mesh^ = {}
}

// A character into this frame: his pose (a Transform per bone of the mesh's model),
// where he stands, and what his colours are multiplied with.
add :: proc(s: ^Skins, mesh: ^Mesh, pose: []anim.Transform, place: draw.Mat4, tint := [4]f32{1, 1, 1, 1}) {
	first := len(s.bones)
	resize(&s.bones, first + len(mesh.model.unbind))
	model.skin_matrices(mesh.model, pose, s.bones[first:])
	append(&s.items, Item{mesh, place, tint, u32(first)})
}

// Everyone added since the last time, into a pass whose depth target is of
// draw.DEPTH_FORMAT, and forgets them.
draw_all :: proc(g: ^gpu.Device, s: ^Skins, pass: wgpu.RenderPassEncoder, view_proj: draw.Mat4) {
	defer {
		clear(&s.items)
		clear(&s.bones)
		clear(&s.params)
	}
	if len(s.items) == 0 do return
	for item in s.items do for p in item.mesh.parts {
		slot: [STRIDE]u8
		(^Params)(&slot)^ = {view_proj = view_proj, place = item.place, colour = p.colour * item.tint, first = item.first}
		append(&s.params, slot)
	}
	want := [2]int{len(s.params), len(s.bones)}
	if want.x > s.room.x || want.y > s.room.y {
		if s.group != nil do wgpu.BindGroupRelease(s.group)
		gpu.release_buffer(s.uniforms)
		gpu.release_buffer(s.matrices)
		s.room = {max(want.x * 3 / 2, 16), max(want.y * 3 / 2, 256)}
		s.uniforms = wgpu.DeviceCreateBuffer(g.device, &{label = "skin items", usage = {.Uniform, .CopyDst}, size = u64(s.room.x) * STRIDE})
		s.matrices = wgpu.DeviceCreateBuffer(g.device, &{label = "skin bones", usage = {.Storage, .CopyDst}, size = u64(s.room.y) * size_of(draw.Mat4)})
		e := [2]wgpu.BindGroupEntry{
			{binding = 0, buffer = s.uniforms, size = size_of(Params)},
			{binding = 1, buffer = s.matrices, size = u64(s.room.y) * size_of(draw.Mat4)},
		}
		s.group = wgpu.DeviceCreateBindGroup(g.device, &{label = "skin", layout = s.bgl[0], entryCount = len(e), entries = &e[0]})
	}
	wgpu.QueueWriteBuffer(g.queue, s.uniforms, 0, raw_data(s.params), uint(len(s.params) * STRIDE))
	wgpu.QueueWriteBuffer(g.queue, s.matrices, 0, raw_data(s.bones), uint(len(s.bones) * size_of(draw.Mat4)))

	wgpu.RenderPassEncoderSetPipeline(pass, s.pipeline)
	slot: u32 = 0
	for item in s.items do for p in item.mesh.parts {
		wgpu.RenderPassEncoderSetBindGroup(pass, 0, s.group, {slot * STRIDE})
		wgpu.RenderPassEncoderSetBindGroup(pass, 1, item.mesh.textures[p.image].group if p.image >= 0 else s.white.group)
		wgpu.RenderPassEncoderSetVertexBuffer(pass, 0, p.vertices, 0, wgpu.WHOLE_SIZE)
		wgpu.RenderPassEncoderSetIndexBuffer(pass, p.indices, .Uint32, 0, wgpu.WHOLE_SIZE)
		wgpu.RenderPassEncoderDrawIndexed(pass, p.count, 1, 0, 0, 0)
		slot += 1
	}
}

@(private)
texture_make :: proc(g: ^gpu.Device, s: ^Skins, w, h: u32, texels: [][4]u8) -> (t: Texture) {
	t.texture = wgpu.DeviceCreateTexture(g.device, &{
		label = "skin", usage = {.TextureBinding, .CopyDst}, dimension = ._2D,
		size = {w, h, 1}, format = .RGBA8Unorm, mipLevelCount = 1, sampleCount = 1,
	})
	wgpu.QueueWriteTexture(g.queue, &{texture = t.texture}, raw_data(texels), uint(w * h * 4), &{bytesPerRow = w * 4, rowsPerImage = h}, &{w, h, 1})
	t.view = wgpu.TextureCreateView(t.texture, nil)
	e := [2]wgpu.BindGroupEntry{{binding = 0, textureView = t.view}, {binding = 1, sampler = s.sampler}}
	t.group = wgpu.DeviceCreateBindGroup(g.device, &{label = "skin texture", layout = s.bgl[1], entryCount = len(e), entries = &e[0]})
	return
}

@(private)
texture_free :: proc(t: ^Texture) {
	if t.group != nil do wgpu.BindGroupRelease(t.group)
	if t.view != nil do wgpu.TextureViewRelease(t.view)
	if t.texture != nil {
		wgpu.TextureDestroy(t.texture)
		wgpu.TextureRelease(t.texture)
	}
	t^ = {}
}
