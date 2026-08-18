## Moves attachment socket bones to follow the body blend shapes.
## The sk_blend_shape_rig_movement rows give a max offset/rotation per attachment
## joint and blend type; slider values lerp toward them. The rows are baked from the
## database to a JSON cache once, so applying them needs no SQLite (runtime included).
class_name SKRigMovement

const CACHE_FILE := "rig_movements.json"

static var _cached: Array = []
static var _cache_loaded := false


## Bakes the database rows into the resource cache (called by the dock on refresh).
static func bake(database: SKDatabase) -> void:
	if not database.is_open():
		return
	var rows: Array = []
	for row in database.get_blend_shape_rig_movements():
		rows.append({
			"part_type": int(row.part_type),
			"blend_type": int(row.blend_type),
			"offset": [float(row.max_offset_x), float(row.max_offset_y), float(row.max_offset_z)],
			"rotation": [float(row.max_rotation_x), float(row.max_rotation_y), float(row.max_rotation_z)],
		})
	var directory := SKResourceCache.cache_dir()
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(directory))
	var file := FileAccess.open(directory.path_join(CACHE_FILE), FileAccess.WRITE)
	if file != null:
		file.store_string(JSON.stringify(rows))
		file.close()
	_cached = rows
	_cache_loaded = true


static func _load_cached() -> Array:
	if _cache_loaded:
		return _cached
	_cache_loaded = true
	var path := SKResourceCache.cache_dir().path_join(CACHE_FILE)
	if FileAccess.file_exists(path):
		var parsed = JSON.parse_string(FileAccess.get_file_as_string(path))
		if parsed is Array:
			_cached = parsed
	return _cached


## Applies the socket bone movement for the given body slider values (.sk conventions:
## all three sliders are in the -100..100 range).
static func apply(skeleton: Skeleton3D, body_type_value: float, body_size_value: float, muscle_value: float) -> void:
	var movements := _load_cached()
	if movements.is_empty():
		return
	# The database's blend_type column stores SKEnums.BlendShapeType values.
	var blend_values := SKEnums.body_blend_weights(body_type_value, body_size_value, muscle_value)

	for part_type: int in SKEnums.PART_TYPE_JOINT_MAP:
		var bone := skeleton.find_bone(SKEnums.PART_TYPE_JOINT_MAP[part_type])
		if bone < 0:
			continue
		var rest := skeleton.get_bone_rest(bone)
		var position := rest.origin
		var rotation := rest.basis.get_rotation_quaternion()
		for movement: Dictionary in movements:
			if int(movement.part_type) != part_type:
				continue
			var value: float = blend_values.get(int(movement.blend_type), 0.0)
			if value <= 0.0:
				continue
			var offset: Array = movement.offset
			position += Vector3(offset[0], offset[1], offset[2]) * value
			var euler: Array = movement.rotation
			if euler[0] != 0.0 or euler[1] != 0.0 or euler[2] != 0.0:
				var max_rotation := Quaternion.from_euler(Vector3(
					deg_to_rad(euler[0]), deg_to_rad(euler[1]), deg_to_rad(euler[2])))
				rotation *= Quaternion.IDENTITY.slerp(max_rotation, value)
		skeleton.set_bone_pose_position(bone, position)
		skeleton.set_bone_pose_rotation(bone, rotation)
