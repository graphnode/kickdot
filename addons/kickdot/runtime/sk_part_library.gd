## Scans the project for Sidekick part meshes (SK_*_*_*_*_*.fbx) and indexes them.
## The database provides metadata;
## the filesystem scan decides which parts are actually available.
class_name SKPartLibrary
extends RefCounted

const SETTING_SCAN_ROOT := "kickdot/paths/asset_scan_root"
const DEFAULT_SCAN_ROOT := "res://synty_assets"

## part name (no extension) -> res:// path of the .fbx
var part_paths: Dictionary = {}
## PartType (int) -> Array[String] of part names
var parts_by_type: Dictionary = {}
## outfit name ("HUMN_BASE") -> Array[String] of part names
var outfit_map: Dictionary = {}

var _name_regex := RegEx.create_from_string("^SK(_[^_]+){4,}$")


func scan(root: String = "") -> void:
	if root.is_empty():
		root = ProjectSettings.get_setting(SETTING_SCAN_ROOT, DEFAULT_SCAN_ROOT)
	part_paths.clear()
	parts_by_type.clear()
	outfit_map.clear()
	for type: int in SKEnums.PART_TYPE_NAMES:
		parts_by_type[type] = []
	_scan_dir(root)
	for type: int in parts_by_type:
		(parts_by_type[type] as Array).sort()


func _scan_dir(path: String) -> void:
	var dir := DirAccess.open(path)
	if dir == null:
		return
	dir.list_dir_begin()
	var entry := dir.get_next()
	while not entry.is_empty():
		var full := path.path_join(entry)
		if dir.current_is_dir():
			if not entry.begins_with(".") and entry != "addons":
				_scan_dir(full)
		elif entry.get_extension().to_lower() == "fbx":
			_register_part(entry.get_basename(), full)
		entry = dir.get_next()
	dir.list_dir_end()


func _register_part(part_name: String, path: String) -> void:
	if _name_regex.search(part_name) == null:
		return
	var type := SKEnums.extract_part_type(part_name)
	if type == 0 or part_paths.has(part_name):
		return
	part_paths[part_name] = path
	(parts_by_type[type] as Array).append(part_name)
	var outfit := SKEnums.outfit_name_from_part_name(part_name)
	if not outfit_map.has(outfit):
		outfit_map[outfit] = []
	(outfit_map[outfit] as Array).append(part_name)


func part_count() -> int:
	return part_paths.size()


func has_part(part_name: String) -> bool:
	return part_paths.has(part_name)


func get_part_path(part_name: String) -> String:
	return part_paths.get(part_name, "")


## Part names of a given type, e.g. all Torso parts found in the project.
func get_parts_of_type(type: int) -> Array:
	return parts_by_type.get(type, [])


## Base (species body) parts of a type: name contains "_BASE_".
func get_base_parts_of_type(type: int) -> Array:
	return get_parts_of_type(type).filter(func(n: String) -> bool: return n.contains("_BASE_"))
