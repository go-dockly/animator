package model

// A character out of a .glb or .gltf file, without a window or a GPU: its skeleton
// for anim, its mesh for skin/ (or a game's own renderer) to draw.
//
//   soldier, err := model.load("assets/glb/player.glb")
//   rig, ok := anim.rig_make(soldier.skeleton, clips, units_per_metre = 100)
//
// The mesh is one skin's: a part of the file that hangs on no bone is left out and
// said. Of a material only the base colour is read, its factor and its image.

import "core:encoding/base64"
import "core:fmt"
import "core:math/linalg"
import "core:os"
import "core:strings"

import "vendor:cgltf"
import stbi "vendor:stb/image"

import "../anim"

Mat4 :: matrix[4, 4]f32

Vertex :: struct {
	pos:     [3]f32, // as it was bound to the bones
	uv:      [2]f32,
	joints:  [4]u16, // into the skeleton's bones
	weights: [4]f32, // of those; they add up to 1
}

// Triangles of one material.
Part :: struct {
	vertices: []Vertex,
	indices:  []u32,
	material: int,
}

Material :: struct {
	colour: [4]f32, // times the image's, if there is one
	image:  int,    // into images; -1: none
}

Image :: struct {
	w, h:   int,
	texels: [][4]u8, // rows from the top, straight alpha
}

Model :: struct {
	skeleton:  anim.Skeleton,
	unbind:    []Mat4, // per bone: the mesh as bound -> the bone's own space
	parts:     []Part,
	materials: []Material, // the first is for parts without one
	images:    []Image,
}

// err is "" if it loaded; it is temp allocated.
load :: proc(path: string) -> (m: Model, err: string) {
	cpath := strings.clone_to_cstring(path, context.temp_allocator)
	data, res := cgltf.parse_file({}, cpath)
	if res != .success do return {}, fmt.tprintf("not a glTF file that can be read (%v)", res)
	defer cgltf.free(data)
	if res = cgltf.load_buffers({}, data, cpath); res != .success do return {}, fmt.tprintf("its buffers cannot be read (%v)", res)
	if res = cgltf.validate(data); res != .success do return {}, fmt.tprintf("damaged (%v)", res)
	if len(data.skins) == 0 do return {}, "it has no skeleton"

	skin := &data.skins[0]
	load_skeleton(&m, skin)

	m.images = make([]Image, len(data.images))
	for &im, i in data.images {
		read: bool
		m.images[i], read = load_image(&im, os.dir(path))
		if !read do fmt.eprintfln("%s: image %d cannot be read, drawn without it", path, i)
	}
	m.materials = make([]Material, len(data.materials) + 1)
	m.materials[0] = {1, -1}
	for &mat, i in data.materials {
		out := Material{1, -1}
		if mat.has_pbr_metallic_roughness {
			out.colour = mat.pbr_metallic_roughness.base_color_factor
			if t := mat.pbr_metallic_roughness.base_color_texture.texture; t != nil && t.image_ != nil {
				k := int(cgltf.image_index(data, t.image_))
				if len(m.images[k].texels) > 0 do out.image = k
			}
		}
		m.materials[i + 1] = out
	}

	parts := make([dynamic]Part)
	for &node in data.nodes {
		if node.mesh == nil do continue
		if node.skin != skin {
			fmt.eprintfln("%s: %s is not on the skeleton, left out", path, node.name)
			continue
		}
		for &prim in node.mesh.primitives {
			if prim.type != .triangles do continue
			material, uv_set := 0, 0
			if prim.material != nil {
				material = int(cgltf.material_index(data, prim.material)) + 1
				uv_set = int(prim.material.pbr_metallic_roughness.base_color_texture.texcoord)
			}
			if p, ok := load_part(&prim, material, uv_set, len(m.skeleton.bones)); ok do append(&parts, p)
		}
	}
	m.parts = parts[:]
	return m, ""
}

destroy :: proc(m: ^Model) {
	for b in m.skeleton.bones do delete(b.name)
	delete(m.skeleton.bones)
	delete(m.skeleton.rest)
	delete(m.unbind)
	for p in m.parts {
		delete(p.vertices)
		delete(p.indices)
	}
	for im in m.images do delete(im.texels)
	delete(m.parts)
	delete(m.materials)
	delete(m.images)
	m^ = {}
}

// The matrices that move the mesh from how it was bound to a pose, one a bone, into out.
skin_matrices :: proc(m: ^Model, pose: []anim.Transform, out: []Mat4) {
	for t, i in pose do out[i] = anim.transform_matrix(t) * m.unbind[i]
}

@(private)
load_skeleton :: proc(m: ^Model, skin: ^cgltf.skin) {
	n := len(skin.joints)
	m.skeleton.bones = make([]anim.Bone, n)
	m.skeleton.rest = make([]anim.Transform, n)
	m.unbind = make([]Mat4, n)
	for joint, i in skin.joints {
		b := &m.skeleton.bones[i]
		b.name = strings.clone_from_cstring(joint.name)
		b.parent = -1
		for other, k in skin.joints do if other == joint.parent do b.parent = k

		world: Mat4
		cgltf.node_transform_world(joint, raw_data(&world))
		scale := [3]f32{linalg.length(world[0].xyz), linalg.length(world[1].xyz), linalg.length(world[2].xyz)}
		turn := matrix[3, 3]f32{
			world[0].x / scale.x, world[1].x / scale.y, world[2].x / scale.z,
			world[0].y / scale.x, world[1].y / scale.y, world[2].y / scale.z,
			world[0].z / scale.x, world[1].z / scale.y, world[2].z / scale.z,
		}
		m.skeleton.rest[i] = {world[3].xyz, linalg.normalize(linalg.quaternion_from_matrix3(turn)), scale}
		m.unbind[i] = 1
		if skin.inverse_bind_matrices != nil do _ = cgltf.accessor_read_float(skin.inverse_bind_matrices, uint(i), raw_data(&m.unbind[i]), 16)
	}
}

@(private)
load_part :: proc(prim: ^cgltf.primitive, material, uv_set, bones: int) -> (p: Part, ok: bool) {
	pos := cgltf.find_accessor(prim, .position, 0)
	joints := cgltf.find_accessor(prim, .joints, 0)
	weights := cgltf.find_accessor(prim, .weights, 0)
	if pos == nil || pos.count == 0 || joints == nil || weights == nil do return
	uv := cgltf.find_accessor(prim, .texcoord, i32(uv_set))

	p.material = material
	p.vertices = make([]Vertex, pos.count)
	for &v, i in p.vertices {
		_ = cgltf.accessor_read_float(pos, uint(i), raw_data(&v.pos), 3)
		if uv != nil do _ = cgltf.accessor_read_float(uv, uint(i), raw_data(&v.uv), 2)
		on: [4]u32
		_ = cgltf.accessor_read_uint(joints, uint(i), raw_data(&on), 4)
		_ = cgltf.accessor_read_float(weights, uint(i), raw_data(&v.weights), 4)
		sum: f32
		for k in 0 ..< 4 {
			if int(on[k]) >= bones do on[k], v.weights[k] = 0, 0
			v.joints[k] = u16(on[k])
			sum += v.weights[k]
		}
		v.weights = v.weights / sum if sum > 0 else {1, 0, 0, 0}
	}
	if prim.indices != nil {
		p.indices = make([]u32, prim.indices.count)
		for &k, i in p.indices do k = u32(cgltf.accessor_read_index(prim.indices, uint(i)))
	} else {
		p.indices = make([]u32, pos.count)
		for &k, i in p.indices do k = u32(i)
	}
	ok = len(p.indices) >= 3
	for k in p.indices do if int(k) >= len(p.vertices) do ok = false
	if !ok {
		delete(p.vertices)
		delete(p.indices)
		return {}, false
	}
	return p, true
}

// From inside the file, a data: address or a file beside it.
@(private)
load_image :: proc(im: ^cgltf.image, dir: string) -> (out: Image, ok: bool) {
	bytes: []u8
	uri := string(im.uri)
	switch {
	case im.buffer_view != nil:
		bytes = cgltf.buffer_view_data(im.buffer_view)[:im.buffer_view.size]
	case strings.has_prefix(uri, "data:"):
		comma := strings.index(uri, ";base64,")
		if comma < 0 do return
		derr: base64.Error
		bytes, derr = base64.decode(uri[comma + len(";base64,"):], allocator = context.temp_allocator)
		if derr != nil do return
	case len(uri) > 0:
		name := strings.clone_to_cstring(uri, context.temp_allocator)
		n := cgltf.decode_uri(([^]u8)(name))
		rerr: os.Error
		bytes, rerr = os.read_entire_file(fmt.tprintf("%s/%s", dir, string(([^]u8)(name)[:n])), context.temp_allocator)
		if rerr != nil do return
	case:
		return
	}
	w, h, channels: i32
	px := stbi.load_from_memory(raw_data(bytes), i32(len(bytes)), &w, &h, &channels, 4)
	if px == nil do return
	defer stbi.image_free(px)
	out.w, out.h = int(w), int(h)
	out.texels = make([][4]u8, out.w * out.h)
	copy(out.texels, ([^][4]u8)(px)[:len(out.texels)])
	return out, true
}
