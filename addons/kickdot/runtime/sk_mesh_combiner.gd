## Combines the per-part skinned meshes of a character into a single MeshInstance3D
## with one surface, one unified Skin, and merged blend shapes. All parts must share
## one material
## (they do: the Sidekick palette material).
class_name SKMeshCombiner

const _OPTIONAL_ARRAYS: Array[int] = [
	Mesh.ARRAY_NORMAL, Mesh.ARRAY_TANGENT, Mesh.ARRAY_TEX_UV, Mesh.ARRAY_TEX_UV2,
	Mesh.ARRAY_COLOR, Mesh.ARRAY_BONES, Mesh.ARRAY_WEIGHTS,
]


## Strips the per-part prefix from a blend shape name ("HEADBlends.defaultBuff" ->
## "defaultBuff"). Parts prefix their shapes, but the tool drives them by substring
## match, so shapes with the same suffix are one logical shape across parts. Merging
## by suffix also keeps the combined shape count sane (265 -> 88 on a full character).
static func blend_shape_suffix(shape_name: String) -> String:
	return shape_name.get_slice(".", shape_name.get_slice_count(".") - 1)


## Returns a new combined MeshInstance3D (not yet parented), or null when the parts
## cannot be combined (no meshes, or mismatched blend shape modes).
## keep_body_shapes / keep_facial_shapes filter which merged blend shapes survive
## (Unity's "Combine Body/Facial Blend Shapes" options). Dropped shapes are baked
## into the vertices at their current weights first (bake_weights: name substring ->
## 0..1 weight, e.g. {"masculineFeminine": 0.5}).
static func combine(
	mesh_instances: Array,
	material: Material,
	keep_body_shapes := true,
	keep_facial_shapes := true,
	bake_weights: Dictionary = {}
) -> MeshInstance3D:
	# Deterministic order: sort by name before combining.
	var sorted := mesh_instances.duplicate()
	sorted.sort_custom(func(a: Node, b: Node) -> bool: return String(a.name) < String(b.name))

	# Flatten into per-surface chunks. Shape names are suffix-merged.
	var chunks: Array[Dictionary] = []
	var blend_mode := -1
	for instance: MeshInstance3D in sorted:
		var mesh := instance.mesh as ArrayMesh
		if mesh == null:
			continue
		var shape_names := PackedStringArray()
		for b in mesh.get_blend_shape_count():
			shape_names.append(blend_shape_suffix(String(mesh.get_blend_shape_name(b))))
		if mesh.get_blend_shape_count() > 0:
			if blend_mode == -1:
				blend_mode = mesh.blend_shape_mode
			elif blend_mode != mesh.blend_shape_mode:
				push_warning("Kickdot: mixed blend shape modes; cannot combine meshes.")
				return null
		for surface in mesh.get_surface_count():
			chunks.append({
				"arrays": mesh.surface_get_arrays(surface),
				"blends": mesh.surface_get_blend_shape_arrays(surface),
				"shape_names": shape_names,
				"skin": instance.skin,
			})
	if chunks.is_empty():
		return null
	if blend_mode == -1:
		blend_mode = Mesh.BLEND_SHAPE_MODE_RELATIVE

	# Union of merged shape names (order of first appearance), filtered by kind.
	var blend_names: Array[String] = []
	for chunk in chunks:
		for shape_name: String in chunk.shape_names:
			if blend_names.has(shape_name):
				continue
			var is_body := SKEnums.is_body_blend_shape(shape_name)
			if (is_body and keep_body_shapes) or (not is_body and keep_facial_shapes):
				blend_names.append(shape_name)

	# Unified skin: one named bind per unique bone; remap table per chunk.
	var combined_skin := Skin.new()
	var bind_index_by_name := {}
	for chunk in chunks:
		var skin: Skin = chunk.skin
		var remap := PackedInt32Array()
		if skin != null:
			remap.resize(skin.get_bind_count())
			for i in skin.get_bind_count():
				var bone_name := String(skin.get_bind_name(i))
				if not bind_index_by_name.has(bone_name):
					bind_index_by_name[bone_name] = combined_skin.get_bind_count()
					combined_skin.add_named_bind(bone_name, skin.get_bind_pose(i))
				remap[i] = bind_index_by_name[bone_name]
		chunk["remap"] = remap

	# Decide the combined vertex format: an optional array is included when any chunk
	# has it; bone influence count is the maximum used (4 or 8).
	var present := {}
	var influences := 4
	for chunk in chunks:
		var arrays: Array = chunk.arrays
		var vertex_count: int = (arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()
		chunk["vertex_count"] = vertex_count
		for key: int in _OPTIONAL_ARRAYS:
			if arrays[key] != null:
				present[key] = true
		var bones = arrays[Mesh.ARRAY_BONES]
		if bones != null and vertex_count > 0 and int(bones.size() / float(vertex_count)) == 8:
			influences = 8

	# Concatenate.
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var tangents := PackedFloat32Array()
	var uvs := PackedVector2Array()
	var uv2s := PackedVector2Array()
	var colors := PackedColorArray()
	var bones_out := PackedInt32Array()
	var weights_out := PackedFloat32Array()
	var indices := PackedInt32Array()
	# blend shape name -> {vertex: PackedVector3Array, normal: PackedVector3Array, tangent: PackedFloat32Array}
	var blend_data := {}
	for shape_name in blend_names:
		blend_data[shape_name] = {
			"vertex": PackedVector3Array(), "normal": PackedVector3Array(), "tangent": PackedFloat32Array(),
		}

	for chunk in chunks:
		var arrays: Array = chunk.arrays
		var vertex_count: int = chunk.vertex_count
		var vertex_base := vertices.size()
		_bake_dropped_shapes(chunk, blend_names, blend_mode, bake_weights)
		vertices.append_array(arrays[Mesh.ARRAY_VERTEX])

		if present.has(Mesh.ARRAY_NORMAL):
			normals.append_array(_vec3_or_filler(arrays[Mesh.ARRAY_NORMAL], vertex_count, Vector3.UP))
		if present.has(Mesh.ARRAY_TANGENT):
			tangents.append_array(_tangents_or_filler(arrays[Mesh.ARRAY_TANGENT], vertex_count))
		if present.has(Mesh.ARRAY_TEX_UV):
			uvs.append_array(_vec2_or_filler(arrays[Mesh.ARRAY_TEX_UV], vertex_count))
		if present.has(Mesh.ARRAY_TEX_UV2):
			uv2s.append_array(_vec2_or_filler(arrays[Mesh.ARRAY_TEX_UV2], vertex_count))
		if present.has(Mesh.ARRAY_COLOR):
			colors.append_array(_colors_or_filler(arrays[Mesh.ARRAY_COLOR], vertex_count))
		if present.has(Mesh.ARRAY_BONES):
			bones_out.append_array(_remap_bones(arrays[Mesh.ARRAY_BONES], chunk.remap, vertex_count, influences))
		if present.has(Mesh.ARRAY_WEIGHTS):
			weights_out.append_array(_expand_weights(arrays[Mesh.ARRAY_WEIGHTS], vertex_count, influences))

		var chunk_indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX] if arrays[Mesh.ARRAY_INDEX] != null else PackedInt32Array()
		for index in chunk_indices:
			indices.append(index + vertex_base)

		# Blend shapes: chunk's own data where it has the shape, filler otherwise
		# (zero deltas in RELATIVE mode, the base arrays in NORMALIZED mode).
		var base_vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var base_normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL] if arrays[Mesh.ARRAY_NORMAL] != null else PackedVector3Array()
		var base_tangents: PackedFloat32Array = arrays[Mesh.ARRAY_TANGENT] if arrays[Mesh.ARRAY_TANGENT] != null else PackedFloat32Array()
		for shape_name in blend_names:
			var target: Dictionary = blend_data[shape_name]
			var local_index: int = (chunk.shape_names as PackedStringArray).find(shape_name)
			var shape_vertices := PackedVector3Array()
			var shape_normals := PackedVector3Array()
			var shape_tangents := PackedFloat32Array()
			if local_index >= 0 and local_index < (chunk.blends as Array).size():
				var shape_arrays: Array = chunk.blends[local_index]
				# Sub-arrays can come back empty (not null) - validate by size.
				if shape_arrays[Mesh.ARRAY_VERTEX] is PackedVector3Array:
					shape_vertices = shape_arrays[Mesh.ARRAY_VERTEX]
				if shape_arrays[Mesh.ARRAY_NORMAL] is PackedVector3Array:
					shape_normals = shape_arrays[Mesh.ARRAY_NORMAL]
				if shape_arrays[Mesh.ARRAY_TANGENT] is PackedFloat32Array:
					shape_tangents = shape_arrays[Mesh.ARRAY_TANGENT]
			if shape_vertices.size() != vertex_count:
				shape_vertices = _blend_filler_vec3(base_vertices, vertex_count, blend_mode)
			if shape_normals.size() != vertex_count:
				shape_normals = _blend_filler_vec3(base_normals, vertex_count, blend_mode)
			if shape_tangents.size() != vertex_count * 4:
				shape_tangents = _blend_filler_f32(base_tangents, vertex_count * 4, blend_mode)
			# Packed arrays are copy-on-write: mutate locals, then write back.
			var target_vertices: PackedVector3Array = target.vertex
			target_vertices.append_array(shape_vertices)
			target.vertex = target_vertices
			var target_normals: PackedVector3Array = target.normal
			target_normals.append_array(shape_normals)
			target.normal = target_normals
			var target_tangents: PackedFloat32Array = target.tangent
			target_tangents.append_array(shape_tangents)
			target.tangent = target_tangents

	var combined_arrays: Array = []
	combined_arrays.resize(Mesh.ARRAY_MAX)
	combined_arrays[Mesh.ARRAY_VERTEX] = vertices
	if present.has(Mesh.ARRAY_NORMAL): combined_arrays[Mesh.ARRAY_NORMAL] = normals
	if present.has(Mesh.ARRAY_TANGENT): combined_arrays[Mesh.ARRAY_TANGENT] = tangents
	if present.has(Mesh.ARRAY_TEX_UV): combined_arrays[Mesh.ARRAY_TEX_UV] = uvs
	if present.has(Mesh.ARRAY_TEX_UV2): combined_arrays[Mesh.ARRAY_TEX_UV2] = uv2s
	if present.has(Mesh.ARRAY_COLOR): combined_arrays[Mesh.ARRAY_COLOR] = colors
	if present.has(Mesh.ARRAY_BONES): combined_arrays[Mesh.ARRAY_BONES] = bones_out
	if present.has(Mesh.ARRAY_WEIGHTS): combined_arrays[Mesh.ARRAY_WEIGHTS] = weights_out
	if not indices.is_empty(): combined_arrays[Mesh.ARRAY_INDEX] = indices

	var blend_arrays_list: Array = []
	for shape_name in blend_names:
		var shape: Dictionary = blend_data[shape_name]
		var entry: Array = []
		entry.resize(Mesh.ARRAY_MAX)
		entry[Mesh.ARRAY_VERTEX] = shape.vertex
		if present.has(Mesh.ARRAY_NORMAL): entry[Mesh.ARRAY_NORMAL] = shape.normal
		if present.has(Mesh.ARRAY_TANGENT): entry[Mesh.ARRAY_TANGENT] = shape.tangent
		blend_arrays_list.append(entry)

	# Validate sizes before surface creation; a mismatch anywhere makes the engine
	# reject the whole surface with an unhelpful error.
	var total := vertices.size()
	var expected := {
		Mesh.ARRAY_NORMAL: [normals, total], Mesh.ARRAY_TANGENT: [tangents, total * 4],
		Mesh.ARRAY_TEX_UV: [uvs, total], Mesh.ARRAY_TEX_UV2: [uv2s, total],
		Mesh.ARRAY_COLOR: [colors, total],
		Mesh.ARRAY_BONES: [bones_out, total * influences],
		Mesh.ARRAY_WEIGHTS: [weights_out, total * influences],
	}
	for key: int in expected:
		if present.has(key) and (expected[key][0] as Variant).size() != expected[key][1]:
			push_error("Kickdot combine: array %d size %d != expected %d" % [key, (expected[key][0] as Variant).size(), expected[key][1]])
			return null
	for shape_name in blend_names:
		var shape: Dictionary = blend_data[shape_name]
		if (shape.vertex as PackedVector3Array).size() != total \
				or (present.has(Mesh.ARRAY_NORMAL) and (shape.normal as PackedVector3Array).size() != total) \
				or (present.has(Mesh.ARRAY_TANGENT) and (shape.tangent as PackedFloat32Array).size() != total * 4):
			push_error("Kickdot combine: blend shape '%s' sizes v=%d n=%d t=%d, expected %d/%d/%d" % [
				shape_name, (shape.vertex as PackedVector3Array).size(), (shape.normal as PackedVector3Array).size(),
				(shape.tangent as PackedFloat32Array).size(), total, total, total * 4])
			return null

	var combined_mesh := ArrayMesh.new()
	combined_mesh.resource_name = "CombinedMesh"
	combined_mesh.blend_shape_mode = blend_mode as Mesh.BlendShapeMode
	for shape_name in blend_names:
		combined_mesh.add_blend_shape(shape_name)
	var flags := Mesh.ARRAY_FLAG_USE_8_BONE_WEIGHTS if influences == 8 else 0
	combined_mesh.add_surface_from_arrays(
		Mesh.PRIMITIVE_TRIANGLES, combined_arrays, blend_arrays_list, {}, flags)

	var result := MeshInstance3D.new()
	result.name = "CombinedMesh"
	result.mesh = combined_mesh
	result.skin = combined_skin
	if material != null:
		result.material_override = material
	return result


## Bakes shapes that are being dropped (not in kept_names) into the chunk's base
## vertex/normal arrays at their current weights, so removing them keeps the shape.
static func _bake_dropped_shapes(chunk: Dictionary, kept_names: Array, blend_mode: int, bake_weights: Dictionary) -> void:
	if bake_weights.is_empty():
		return
	var shape_names: PackedStringArray = chunk.shape_names
	if shape_names.is_empty():
		return
	var arrays: Array = chunk.arrays
	var base_vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var has_normals: bool = arrays[Mesh.ARRAY_NORMAL] is PackedVector3Array
	var base_normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL] if has_normals else PackedVector3Array()
	var original_vertices := base_vertices.duplicate()
	var original_normals := base_normals.duplicate()
	var changed := false

	for local_index in shape_names.size():
		var suffix := shape_names[local_index]
		if kept_names.has(suffix) or local_index >= (chunk.blends as Array).size():
			continue
		var weight := 0.0
		for key: String in bake_weights:
			if suffix.contains(key):
				weight = clampf(float(bake_weights[key]), 0.0, 1.0)
				break
		if weight <= 0.0:
			continue
		var shape_arrays: Array = chunk.blends[local_index]
		var shape_vertices = shape_arrays[Mesh.ARRAY_VERTEX]
		if shape_vertices is PackedVector3Array and shape_vertices.size() == original_vertices.size():
			for i in original_vertices.size():
				if blend_mode == Mesh.BLEND_SHAPE_MODE_NORMALIZED:
					base_vertices[i] += (shape_vertices[i] - original_vertices[i]) * weight
				else:
					base_vertices[i] += shape_vertices[i] * weight
			changed = true
		var shape_normals = shape_arrays[Mesh.ARRAY_NORMAL]
		if has_normals and shape_normals is PackedVector3Array and shape_normals.size() == original_normals.size():
			for i in original_normals.size():
				if blend_mode == Mesh.BLEND_SHAPE_MODE_NORMALIZED:
					base_normals[i] += (shape_normals[i] - original_normals[i]) * weight
				else:
					base_normals[i] += shape_normals[i] * weight

	if changed:
		arrays[Mesh.ARRAY_VERTEX] = base_vertices
		if has_normals:
			for i in base_normals.size():
				base_normals[i] = base_normals[i].normalized()
			arrays[Mesh.ARRAY_NORMAL] = base_normals


static func _vec3_or_filler(array, count: int, fill: Vector3) -> PackedVector3Array:
	if array != null:
		return array
	var filler := PackedVector3Array()
	filler.resize(count)
	filler.fill(fill)
	return filler


static func _vec2_or_filler(array, count: int) -> PackedVector2Array:
	if array != null:
		return array
	var filler := PackedVector2Array()
	filler.resize(count)
	return filler


static func _colors_or_filler(array, count: int) -> PackedColorArray:
	if array != null:
		return array
	var filler := PackedColorArray()
	filler.resize(count)
	filler.fill(Color.WHITE)
	return filler


static func _tangents_or_filler(array, count: int) -> PackedFloat32Array:
	if array != null:
		return array
	var filler := PackedFloat32Array()
	filler.resize(count * 4)
	for i in count:
		filler[i * 4] = 1.0
		filler[i * 4 + 3] = 1.0
	return filler


## Blend shape filler for a chunk that lacks a shape: zero deltas (RELATIVE mode) or
## a copy of the base arrays (NORMALIZED mode stores absolute positions).
static func _blend_filler_vec3(base: PackedVector3Array, count: int, mode: int) -> PackedVector3Array:
	if mode == Mesh.BLEND_SHAPE_MODE_NORMALIZED and base.size() == count:
		return base
	var filler := PackedVector3Array()
	filler.resize(count)
	return filler


static func _blend_filler_f32(base: PackedFloat32Array, size: int, mode: int) -> PackedFloat32Array:
	if mode == Mesh.BLEND_SHAPE_MODE_NORMALIZED and base.size() == size:
		return base
	var filler := PackedFloat32Array()
	filler.resize(size)
	return filler


static func _remap_bones(bones, remap: PackedInt32Array, vertex_count: int, influences: int) -> PackedInt32Array:
	var source: PackedInt32Array = bones if bones != null else PackedInt32Array()
	var source_influences := int(source.size() / float(vertex_count)) if vertex_count > 0 else 4
	var out := PackedInt32Array()
	out.resize(vertex_count * influences)
	for v in vertex_count:
		for i in influences:
			if i < source_influences:
				var bone := source[v * source_influences + i]
				out[v * influences + i] = remap[bone] if bone < remap.size() else 0
			else:
				out[v * influences + i] = 0
	return out


static func _expand_weights(weights, vertex_count: int, influences: int) -> PackedFloat32Array:
	var source: PackedFloat32Array = weights if weights != null else PackedFloat32Array()
	var source_influences := int(source.size() / float(vertex_count)) if vertex_count > 0 else 4
	if source_influences == influences:
		return source
	var out := PackedFloat32Array()
	out.resize(vertex_count * influences)
	for v in vertex_count:
		for i in influences:
			out[v * influences + i] = source[v * source_influences + i] if i < source_influences else 0.0
	return out
