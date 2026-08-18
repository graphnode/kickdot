## Persists generated mesh/skin resources to binary .res files so generated nodes can
## be owned (visible in the Scene dock, saved in the scene) while the scene file only
## stores external references instead of megabytes of embedded vertex data.
## Cache entries are content-keyed and shared: every character using the same part
## references the same .res file, written once.
class_name SKResourceCache

const SETTING_CACHE_DIR := "kickdot/paths/generated_cache"
const DEFAULT_CACHE_DIR := "res://addons/kickdot/cache"


static func cache_dir() -> String:
	return ProjectSettings.get_setting(SETTING_CACHE_DIR, DEFAULT_CACHE_DIR)


## Gives every generated resource on the mesh instance a file-backed path (saving it
## into the cache when missing), so scene serialization writes ExtResource references.
## Returns false when any resource could not be file-backed - the caller must NOT
## own the node then, or the scene save would embed megabytes of vertex data.
static func persist_mesh_instance(mesh_instance: MeshInstance3D) -> bool:
	var persisted := true
	var mesh := mesh_instance.mesh
	if mesh != null and not _has_file_path(mesh):
		# The name alone is not a safe key: two imported parts may share a mesh name, and a
		# reimported part keeps its name while changing geometry. Both cases would make
		# the cache hand the saved scene the *other* mesh, so hash the content.
		var mesh_label := (
			"combined" if mesh.resource_name == "CombinedMesh" or mesh.resource_name.is_empty()
			else mesh.resource_name.validate_filename())
		var canonical: Resource = _ensure_saved(mesh, "mesh_%s_%s" % [mesh_label, _content_hash(mesh)])
		if canonical != null:
			mesh_instance.mesh = canonical
		else:
			persisted = false
	var skin := mesh_instance.skin
	if skin != null and not _has_file_path(skin):
		var node_name := String(mesh_instance.name)
		var skin_label := "combined" if node_name.begins_with("CombinedMesh") else node_name.validate_filename()
		var canonical: Resource = _ensure_saved(skin, "skin_%s_%s" % [skin_label, _skin_hash(skin)])
		if canonical != null:
			mesh_instance.skin = canonical
		else:
			persisted = false
	return persisted


## True when the resource already lives in its own loadable file (imported-scene
## subresource paths containing "::" cannot be referenced externally).
static func _has_file_path(resource: Resource) -> bool:
	return not resource.resource_path.is_empty() and not resource.resource_path.contains("::")


## Returns the canonical file-backed resource for this content, or null on failure.
static func _ensure_saved(resource: Resource, key: String) -> Resource:
	var directory := cache_dir()
	var path := directory.path_join("%s.res" % key)
	if not FileAccess.file_exists(path):
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(directory))
		var error := ResourceSaver.save(resource, path, ResourceSaver.FLAG_COMPRESS)
		if error != OK:
			push_warning("Kickdot: could not cache resource to '%s' (%s)." % [path, error_string(error)])
			return null
	# When another live resource already owns this path (same content, e.g. the same
	# character in another open scene), reuse it - take_over_path would steal the path
	# from it, leaving that scene to embed the mesh on its next save.
	if ResourceLoader.has_cached(path):
		return ResourceLoader.load(path)
	resource.take_over_path(path)
	return resource


## Content hash for a mesh (same geometry + shapes => same cache entry, shared by every
## character that uses it; different geometry can never land on the same entry).
## Every surface's complete arrays (vertices, indices, normals, UVs, bone weights, ...)
## and the blend-shape deltas participate, so a reimported part that only changed UVs,
## skinning, or shape deltas can never reuse a stale cache entry.
static func _content_hash(mesh: Mesh) -> String:
	var array_mesh := mesh as ArrayMesh
	if array_mesh == null or array_mesh.get_surface_count() == 0:
		# No arrays to hash; fall back to the source path (object hashes are per-run).
		return "%x" % hash(mesh.resource_path if not mesh.resource_path.is_empty() else str(mesh))
	var accumulated := 0
	for surface in array_mesh.get_surface_count():
		accumulated = hash([accumulated, var_to_bytes(array_mesh.surface_get_arrays(surface))])
		accumulated = hash([accumulated, var_to_bytes(array_mesh.surface_get_blend_shape_arrays(surface))])
	var shape_names := PackedStringArray()
	for b in array_mesh.get_blend_shape_count():
		shape_names.append(String(array_mesh.get_blend_shape_name(b)))
	return "%x_%x" % [accumulated, hash("\n".join(shape_names))]


## Content hash for a skin: the bone names it binds plus their bind poses.
static func _skin_hash(skin: Skin) -> String:
	var binds := PackedStringArray()
	for i in skin.get_bind_count():
		binds.append("%s|%s" % [skin.get_bind_name(i), skin.get_bind_pose(i)])
	return "%x" % hash("\n".join(binds))


## Deletes cached meshes and skins that nothing references any more. Entries are named
## by content hash, so every part change writes a new one and abandons the previous -
## without a sweep the cache grows without bound (gigabytes in practice).
##
## An entry is kept when a saved scene mentions its path, or when a node in one of
## `live_roots` (scenes open in the editor, whose characters may not be saved yet) uses
## it. Derived data that is not a character mesh - the rig-movement, face-pose and face
## animation bakes - is always kept. Deleting an entry that is still wanted is not
## destructive in any case: SidekickCharacter treats a mesh that fails to load as a
## reason to rebuild.
static func sweep_unused(live_roots: Array[Node] = []) -> Dictionary:
	var directory := cache_dir()
	var dir := DirAccess.open(directory)
	if dir == null:
		return { "removed": 0, "bytes": 0 }

	var referenced := {}
	_collect_scene_references("res://", referenced)
	for root: Node in live_roots:
		if root != null:
			_collect_live_references(root, referenced)

	var removed := 0
	var bytes := 0
	for file in dir.get_files():
		# Only character meshes/skins are swept; other bakes have no scene references.
		if not (file.begins_with("mesh_") or file.begins_with("skin_")):
			continue
		var path := directory.path_join(file)
		if referenced.has(path):
			continue
		var access := FileAccess.open(path, FileAccess.READ)
		var size := access.get_length() if access != null else 0
		if access != null:
			access.close()
		if DirAccess.remove_absolute(ProjectSettings.globalize_path(path)) == OK:
			removed += 1
			bytes += size
	return { "removed": removed, "bytes": bytes }


## Records every cache path mentioned by a scene file under `path`. Scenes are read as
## bytes so the binary .scn format is searched the same way as text .tscn.
static func _collect_scene_references(path: String, referenced: Dictionary) -> void:
	var dir := DirAccess.open(path)
	if dir == null:
		return
	for sub in dir.get_directories():
		if sub.begins_with("."):
			continue
		_collect_scene_references(path.path_join(sub), referenced)
	var directory := cache_dir()
	for file in dir.get_files():
		var extension := file.get_extension().to_lower()
		if extension != "tscn" and extension != "scn" and extension != "res":
			continue
		var access := FileAccess.open(path.path_join(file), FileAccess.READ)
		if access == null:
			continue
		var text := access.get_buffer(access.get_length()).get_string_from_ascii()
		access.close()
		var from := text.find(directory)
		while from >= 0:
			var end := from
			while end < text.length() and not '"\'\n\r'.contains(text[end]):
				end += 1
			referenced[text.substr(from, end - from)] = true
			from = text.find(directory, end)


## Records cache paths used by resources on nodes currently in memory.
static func _collect_live_references(node: Node, referenced: Dictionary) -> void:
	if node is MeshInstance3D:
		var mesh_instance := node as MeshInstance3D
		for resource: Resource in [mesh_instance.mesh, mesh_instance.skin]:
			if resource != null and resource.resource_path.begins_with(cache_dir()):
				referenced[resource.resource_path] = true
	for child in node.get_children():
		_collect_live_references(child, referenced)
