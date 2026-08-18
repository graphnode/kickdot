## Face pose / face cycle library: parses the Unity .anim files shipped with the
## Sidekick tool (Animations/FacePoses + FaceCycles, imported to
## <asset root>/animations/) and bakes them to a JSON cache, then builds a Godot
## AnimationLibrary whose value tracks drive SidekickFacialController sliders -
## character-independent, so the same animations work for any Sidekick character,
## separate or combined meshes, and the controller keeps the eye bones in sync.
##
## The .anim files contain only blendShape float curves (poses are static, cycles
## are keyframed); Unity weights are 0..100 and are stored normalized to 0..1.
class_name SKFacePoses

const CACHE_FILE := "face_poses.json"
const LIBRARY_FILE := "face_animations.res"
const SETTING_ASSET_ROOT := "kickdot/paths/asset_scan_root"
const DEFAULT_ASSET_ROOT := "res://synty_assets"
## Node name build_animation_library targets by default: a SidekickFacialController
## named "FacialController" next to the AnimationPlayer under the character root.
const DEFAULT_CONTROLLER_PATH := "FacialController"

static var _cached := {}
static var _cache_loaded := false


static func _animations_dir() -> String:
	var root: String = ProjectSettings.get_setting(SETTING_ASSET_ROOT, DEFAULT_ASSET_ROOT)
	return root.path_join("animations")


## Parses every pose/cycle .anim under the asset root and writes the JSON cache +
## the baked AnimationLibrary (called by the dock on refresh; no-op when the
## animations folder is absent). Returns true when anything was baked.
static func bake() -> bool:
	var data := { "poses": {}, "cycles": {} }
	var poses_dir := _animations_dir().path_join("face_poses")
	for file in _list_files(poses_dir, "anim"):
		var parsed := _parse_anim(poses_dir.path_join(file))
		if parsed.is_empty():
			continue
		var pose := {}
		for suffix: String in parsed:
			pose[suffix] = parsed[suffix][0][1]  # static pose: first key's value
		data.poses[_display_name(file)] = pose
	var cycles_dir := _animations_dir().path_join("face_cycles")
	for file in _list_files(cycles_dir, "anim"):
		var parsed := _parse_anim(cycles_dir.path_join(file))
		if parsed.is_empty():
			continue
		var length := 0.0
		for suffix: String in parsed:
			var keys: Array = parsed[suffix]
			length = maxf(length, keys[keys.size() - 1][0])
		data.cycles[_display_name(file)] = { "length": length, "tracks": parsed }
	if data.poses.is_empty() and data.cycles.is_empty():
		return false

	var directory := SKResourceCache.cache_dir()
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(directory))
	var file_access := FileAccess.open(directory.path_join(CACHE_FILE), FileAccess.WRITE)
	if file_access != null:
		file_access.store_string(JSON.stringify(data))
		file_access.close()
	_cached = data
	_cache_loaded = true
	ResourceSaver.save(build_animation_library(), directory.path_join(LIBRARY_FILE))
	return true


## The baked data: { poses: {name: {suffix: 0..1}}, cycles: {name: {length,
## tracks: {suffix: [[time, 0..1], ...]}}} }. Loads the JSON cache on first use.
static func load_data() -> Dictionary:
	if _cache_loaded:
		return _cached
	_cache_loaded = true
	var path := SKResourceCache.cache_dir().path_join(CACHE_FILE)
	if FileAccess.file_exists(path):
		var parsed = JSON.parse_string(FileAccess.get_file_as_string(path))
		if parsed is Dictionary:
			_cached = parsed
	return _cached


static func pose_names() -> Array:
	return load_data().get("poses", {}).keys()


static func get_pose(pose_name: String) -> Dictionary:
	return load_data().get("poses", {}).get(pose_name, {})


## Builds an AnimationLibrary with one animation per pose (single-key) and per
## cycle (looping, keyframed), plus RESET. Value tracks target the slider
## properties of a SidekickFacialController at controller_path, resolved relative
## to the AnimationPlayer's root node (default: sibling named "FacialController").
static func build_animation_library(controller_path: String = DEFAULT_CONTROLLER_PATH) -> AnimationLibrary:
	var data := load_data()
	var library := AnimationLibrary.new()
	var sliders: Array = SidekickFacialController.slider_names()

	var reset := Animation.new()
	reset.length = 0.05
	for slider: String in sliders:
		_add_slider_track(reset, controller_path, slider, [[0.0, 0.0]])
	library.add_animation("RESET", reset)

	var poses: Dictionary = data.get("poses", {})
	for pose_name: String in poses:
		var values := _pose_to_sliders(poses[pose_name])
		var animation := Animation.new()
		animation.length = 0.05
		for slider: String in sliders:
			_add_slider_track(animation, controller_path, slider, [[0.0, values.get(slider, 0.0)]])
		library.add_animation(pose_name, animation)

	var cycles: Dictionary = data.get("cycles", {})
	for cycle_name: String in cycles:
		# "Cycle" suffix keeps cycles distinct from same-named poses (e.g. Neutral).
		library.add_animation(cycle_name + "Cycle",
			_build_cycle(cycles[cycle_name], controller_path, sliders))
	return library


static func _build_cycle(cycle: Dictionary, controller_path: String, sliders: Array) -> Animation:
	var tracks: Dictionary = cycle.get("tracks", {})
	var animation := Animation.new()
	animation.length = float(cycle.get("length", 0.0))
	animation.loop_mode = Animation.LOOP_LINEAR
	var map := SidekickFacialController.shape_to_slider_map()
	# Group the shape curves by the slider they map to.
	var by_slider := {}
	for suffix: String in tracks:
		if map.has(suffix):
			var slider: String = map[suffix][0]
			if not by_slider.has(slider):
				by_slider[slider] = []
			by_slider[slider].append([tracks[suffix], float(map[suffix][1])])
	for slider: String in sliders:
		var curves: Array = by_slider.get(slider, [])
		if curves.is_empty():
			_add_slider_track(animation, controller_path, slider, [[0.0, 0.0]])
			continue
		# Key the slider at the union of its source curves' key times. Same-side shapes
		# sharing a slider (upper + lower eyelid blink) each carry the full slider
		# motion, so summing would push past the slider's range and clip the curve -
		# keep the strongest contribution per side instead (the rule _pose_to_sliders
		# uses); bipolar pairs still oppose through their signs.
		var times := {}
		for curve: Array in curves:
			for key: Array in curve[0]:
				times[snappedf(float(key[0]), 0.0001)] = true
		var sorted_times := times.keys()
		sorted_times.sort()
		var keys: Array = []
		for time: float in sorted_times:
			var positive := 0.0
			var negative := 0.0
			for curve: Array in curves:
				var value := _sample_curve(curve[0], time) * float(curve[1])
				positive = maxf(positive, value)
				negative = minf(negative, value)
			keys.append([time, positive + negative])
		_add_slider_track(animation, controller_path, slider, keys)
	return animation


static func _add_slider_track(animation: Animation, controller_path: String, slider: String, keys: Array) -> void:
	var track := animation.add_track(Animation.TYPE_VALUE)
	animation.track_set_path(track, NodePath("%s:%s" % [controller_path, slider]))
	animation.value_track_set_update_mode(track, Animation.UPDATE_CONTINUOUS)
	for key: Array in keys:
		animation.track_insert_key(track, float(key[0]), float(key[1]))


static func _sample_curve(keys: Array, time: float) -> float:
	if keys.is_empty():
		return 0.0
	var previous: Array = keys[0]
	if time <= float(previous[0]):
		return float(previous[1])
	for key: Array in keys:
		if float(key[0]) >= time:
			var span := float(key[0]) - float(previous[0])
			if span <= 0.0001:
				return float(key[1])
			var alpha := (time - float(previous[0])) / span
			return lerpf(float(previous[1]), float(key[1]), alpha)
		previous = key
	return float(previous[1])


## Converts a pose ({suffix: weight}) to slider values, keeping the strongest side
## of shapes that share a slider (blink upper/lower, bipolar pairs).
static func _pose_to_sliders(pose: Dictionary) -> Dictionary:
	var map := SidekickFacialController.shape_to_slider_map()
	var values := {}
	for suffix: String in pose:
		if not map.has(suffix):
			continue
		var slider: String = map[suffix][0]
		var value := float(pose[suffix]) * float(map[suffix][1])
		if not values.has(slider) or absf(value) > absf(float(values[slider])):
			values[slider] = value
	return values


## "A_FacePose_Angry.anim" -> "Angry"; "A_Face_Anger.anim" -> "Anger".
static func _display_name(file: String) -> String:
	var name := file.get_basename()
	for prefix in ["A_FacePose_", "A_Face_", "A_"]:
		if name.begins_with(prefix):
			return name.trim_prefix(prefix)
	return name


static func _list_files(directory: String, extension: String) -> Array:
	var result: Array = []
	var dir := DirAccess.open(directory)
	if dir == null:
		return result
	for file in dir.get_files():
		# Only curated "A_" clips: Synty's folders also hold dev leftovers (eyeL.anim,
		# a scratch capture with raw bone rotation curves).
		if file.get_extension().to_lower() == extension and file.begins_with("A_"):
			result.append(file)
	result.sort()
	return result


## Minimal parser for Unity AnimationClip YAML: collects the m_FloatCurves whose
## attribute is "blendShape.<name>". Returns {shape suffix: [[time, weight 0..1],
## ...]}. Key lines precede their attribute line in the format, so keys accumulate
## until an attribute line claims (or discards) them.
static func _parse_anim(path: String) -> Dictionary:
	var text := FileAccess.get_file_as_string(path)
	if text.is_empty():
		return {}
	var curves := {}
	var keys: Array = []
	var pending_time := 0.0
	for raw_line in text.split("\n"):
		var line := raw_line.strip_edges()
		if line.begins_with("time:"):
			pending_time = float(line.substr(5))
		elif line.begins_with("value:"):
			var scalar := line.substr(6).strip_edges()
			if scalar.begins_with("{"):
				keys = []  # vector/quaternion curve (bone rotation etc.) - not ours
				continue
			keys.append([pending_time, float(scalar) / 100.0])
		elif line.begins_with("attribute:"):
			var attribute := line.substr(10).strip_edges()
			if attribute.begins_with("blendShape."):
				var suffix := attribute.get_slice(".", attribute.get_slice_count(".") - 1)
				if not curves.has(suffix) and not keys.is_empty():
					curves[suffix] = keys
			keys = []
		elif line.begins_with("m_ClipBindingConstant"):
			break  # binding table: only hashed ids from here on
	return curves
