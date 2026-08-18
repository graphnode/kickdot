@tool
@icon("res://addons/kickdot/icons/sidekick_facial_controller.svg")
## Drives the Sidekick facial blend shapes and eye bones from 48 semantic sliders,
## matching the official tool's facial controller.
##
## Add as a child of a SidekickCharacter (or any node whose subtree contains the
## built Skeleton3D); the face meshes and eye bones are found automatically, and
## both separate and combined character meshes work (shapes are matched by suffix).
## Every slider is a regular property, so animations can target them directly -
## SKFacePoses.build_animation_library() produces pose/cycle animations that do.
class_name SidekickFacialController
extends Node

## Bipolar sliders (-1..1): negative drives the first shape, positive the second.
const BIPOLAR := {
	"ebrl_frown": ["browFrownLeft", "browRaiseLeft"],
	"ebrl_inner": ["browInnerDownLeft", "browInnerUpLeft"],
	"ebrl_outer": ["browOuterDownLeft", "browOuterUpLeft"],
	"ebrr_frown": ["browFrownRight", "browRaiseRight"],
	"ebrr_inner": ["browInnerDownRight", "browInnerUpRight"],
	"ebrr_outer": ["browOuterDownRight", "browOuterUpRight"],
	"eyel_up_down": ["eyeLookDownLeft", "eyeLookUpLeft"],
	"eyel_left_right": ["eyeLookOutLeft", "eyeLookInLeft"],
	"eyer_up_down": ["eyeLookDownRight", "eyeLookUpRight"],
	"eyer_left_right": ["eyeLookInRight", "eyeLookOutRight"],
	"chkl_hollow_puff": ["cheekHollowLeft", "cheekPuffLeft"],
	"chkr_hollow_puff": ["cheekHollowRight", "cheekPuffRight"],
	"jaw_open_close": ["jawClose", "jawOpen"],
	"jaw_left_right": ["jawLeft", "jawRight"],
	"jaw_back_forward": ["jawBackward", "jawForward"],
	"mth_left_right": ["mouthLeft", "mouthRight"],
	"mthl_frown_smile": ["mouthFrownLeft", "mouthSmileLeft"],
	"mthr_frown_smile": ["mouthFrownRight", "mouthSmileRight"],
	"mthl_press_stretch": ["mouthPressLeft", "mouthStretchLeft"],
	"mthr_press_stretch": ["mouthPressRight", "mouthStretchRight"],
	"tong_down_up": ["tongueDown", "tongueUp"],
	"tong_in_out": ["tongueIn", "tongueOut"],
	"tong_lower_raise": ["tongueLower", "tongueRaise"],
	"tong_twist_left_right": ["tongueTwistLeft", "tongueTwistRight"],
	"tong_curl_down_up": ["tongueCurlDown", "tongueCurlUp"],
	"tong_curl_left_right": ["tongueCurlLeft", "tongueCurlRight"],
	"tong_curl_side_down_up": ["tongueSideCurlDown", "tongueSideCurlUp"],
}

## Unipolar sliders (0..1): every listed shape is driven at the slider value.
const UNIPOLAR := {
	"eyel_blink": ["eyeBlinkUpperLeft", "eyeBlinkLowerLeft"],
	"eyel_squint": ["eyeSquintLeft", "cheekSquintLeft"],
	"eyel_wide": ["eyeWideUpperLeft", "eyeWideLowerLeft"],
	"eyer_blink": ["eyeBlinkUpperRight", "eyeBlinkLowerRight"],
	"eyer_squint": ["eyeSquintRight", "cheekSquintRight"],
	"eyer_wide": ["eyeWideUpperRight", "eyeWideLowerRight"],
	"nosl_sneer": ["noseSneerLeft"],
	"nosr_sneer": ["noseSneerRight"],
	"mth_funnel": ["mouthFunnel"],
	"mth_pucker": ["mouthPucker"],
	"mth_shrug_upper": ["mouthShrugUpper"],
	"mth_shrug_lower": ["mouthShrugLower"],
	"mth_roll_upper": ["mouthRollUpper"],
	"mth_roll_out_upper": ["mouthRollOutUpper"],
	"mth_roll_lower": ["mouthRollLower"],
	"mth_roll_out_lower": ["mouthRollOutLower"],
	"mth_close": ["mouthClose"],
	"mthl_upper_up": ["mouthUpperUpLeft"],
	"mthr_upper_up": ["mouthUpperUpRight"],
	"mthl_lower_down": ["mouthLowerDownLeft"],
	"mthr_lower_down": ["mouthLowerDownRight"],
}

## Eye bone rotation limits in degrees (the official tool's ranges): down +13.476,
## up -9.524 about
## the vertical-look axis; look-left -22 / look-right +15 about the horizontal axis.
## Negative up_down slider = down; negative left_right slider = look left (both eyes).
const _EYE_DOWN_DEG := 13.476
const _EYE_UP_DEG := 9.524
const _EYE_LOOK_LEFT_DEG := 22.0
const _EYE_LOOK_RIGHT_DEG := 15.0

const _INSPECTOR_GROUPS := {
	"ebrl_frown": "Brows", "eyel_up_down": "Eyes", "nosl_sneer": "Nose",
	"chkl_hollow_puff": "Cheeks", "jaw_open_close": "Jaw", "mth_left_right": "Mouth",
	"tong_down_up": "Tongue",
}

var _values := {}
## Name of the baked pose currently shown by the inspector's Expression dropdown;
## flips back to "Custom" as soon as any slider is edited. Not serialized - the
## sliders carry the actual state.
var _expression := "Custom"
## Scale applied when the Expression dropdown (or apply_pose) sets a pose.
var _expression_strength := 1.0
var _apply_queued := false
var _skeleton: Skeleton3D = null
## mesh -> {suffix: blend shape index}; only suffixes the controller drives.
var _mesh_shapes := {}
var _eye_bones := {}  # bone name -> index


static func slider_names() -> Array:
	return BIPOLAR.keys() + UNIPOLAR.keys()


## suffix -> [slider name, sign] for converting shape weights back to slider values.
static func shape_to_slider_map() -> Dictionary:
	var map := {}
	for slider: String in BIPOLAR:
		map[BIPOLAR[slider][0]] = [slider, -1.0]
		map[BIPOLAR[slider][1]] = [slider, 1.0]
	for slider: String in UNIPOLAR:
		for suffix: String in UNIPOLAR[slider]:
			map[suffix] = [slider, 1.0]
	return map


func _get_property_list() -> Array[Dictionary]:
	var properties: Array[Dictionary] = []
	# Expression picker: one of the baked face poses, or "Custom" once sliders are
	# hand-edited. Editor-only (derived state; the sliders below are what's saved).
	var expressions := PackedStringArray(["Custom"])
	for pose_name in SKFacePoses.pose_names():
		expressions.append(pose_name)
	properties.append({
		"name": "expression", "type": TYPE_STRING,
		"hint": PROPERTY_HINT_ENUM, "hint_string": ",".join(expressions),
		"usage": PROPERTY_USAGE_EDITOR,
	})
	# How strongly the picked expression is applied (some Synty poses are authored at
	# full extremes - Enraged etc. - and read better dialed down).
	properties.append({
		"name": "expression_strength", "type": TYPE_FLOAT,
		"hint": PROPERTY_HINT_RANGE, "hint_string": "0,1,0.01",
		"usage": PROPERTY_USAGE_EDITOR,
	})
	# One-click AnimationPlayer setup, so the face animations are playable from the
	# editor's Animation panel without any code.
	properties.append({
		"name": "setup_player", "type": TYPE_CALLABLE,
		"hint": PROPERTY_HINT_TOOL_BUTTON,
		"hint_string": "Create Face AnimationPlayer,AnimationPlayer",
		"usage": PROPERTY_USAGE_EDITOR,
	})
	# All 48 sliders fold into one section, with a subgroup per face region, so the
	# inspector leads with just Expression + Strength.
	properties.append({ "name": "Sliders", "type": TYPE_NIL, "usage": PROPERTY_USAGE_GROUP })
	for slider in slider_names():
		if _INSPECTOR_GROUPS.has(slider):
			properties.append({ "name": _INSPECTOR_GROUPS[slider], "type": TYPE_NIL,
				"usage": PROPERTY_USAGE_SUBGROUP })
		var range_hint := "-1,1,0.001" if BIPOLAR.has(slider) else "0,1,0.001"
		properties.append({
			"name": slider, "type": TYPE_FLOAT,
			"hint": PROPERTY_HINT_RANGE, "hint_string": range_hint,
			"usage": PROPERTY_USAGE_DEFAULT,
		})
	return properties


func _set(property: StringName, value: Variant) -> bool:
	var slider := String(property)
	if slider == "expression":
		var pose_name := String(value)
		if pose_name != "Custom":
			apply_pose(SKFacePoses.get_pose(pose_name), _expression_strength)
		_expression = pose_name
		return true
	if slider == "expression_strength":
		_expression_strength = clampf(float(value), 0.0, 1.0)
		if _expression != "Custom":
			var current := _expression
			apply_pose(SKFacePoses.get_pose(current), _expression_strength)
			_expression = current
		return true
	if not (BIPOLAR.has(slider) or UNIPOLAR.has(slider)):
		return false
	var low := -1.0 if BIPOLAR.has(slider) else 0.0
	_values[slider] = clampf(float(value), low, 1.0)
	_expression = "Custom"
	_queue_apply()
	return true


func _get(property: StringName) -> Variant:
	var slider := String(property)
	if slider == "expression":
		return _expression
	if slider == "expression_strength":
		return _expression_strength
	if slider == "setup_player":
		return setup_animation_player
	if BIPOLAR.has(slider) or UNIPOLAR.has(slider):
		return float(_values.get(slider, 0.0))
	return null


func _ready() -> void:
	refresh()
	_queue_apply()


## Re-scans the character for face meshes and eye bones. Call after a rebuild
## changes the generated meshes (SidekickCharacter.rebuild does this for you).
func refresh() -> void:
	_skeleton = null
	_mesh_shapes.clear()
	_eye_bones.clear()
	var parent := get_parent()
	if parent == null:
		return
	for node in parent.find_children("*", "Skeleton3D", true, false):
		_skeleton = node
		break
	if _skeleton == null:
		return
	var driven := {}
	for slider: String in BIPOLAR:
		for suffix: String in BIPOLAR[slider]:
			driven[suffix] = true
	for slider: String in UNIPOLAR:
		for suffix: String in UNIPOLAR[slider]:
			driven[suffix] = true
	for child in _skeleton.get_children():
		var mesh_instance := child as MeshInstance3D
		if mesh_instance == null or mesh_instance.mesh == null:
			continue
		var shapes := {}
		for i in mesh_instance.mesh.get_blend_shape_count():
			var suffix := SKMeshCombiner.blend_shape_suffix(
				String(mesh_instance.mesh.get_blend_shape_name(i)))
			if driven.has(suffix):
				shapes[suffix] = i
		if not shapes.is_empty():
			_mesh_shapes[mesh_instance] = shapes
	for bone_name in ["eye_l", "eye_r"]:
		var bone := _skeleton.find_bone(bone_name)
		if bone >= 0:
			_eye_bones[bone_name] = bone


func _queue_apply() -> void:
	if _apply_queued or not is_inside_tree():
		return
	_apply_queued = true
	_apply_deferred.call_deferred()


func _apply_deferred() -> void:
	_apply_queued = false
	apply()


## Computes every driven shape weight from the sliders and applies them, plus the
## eye bone rotations. Called automatically (deferred) whenever a slider changes.
func apply() -> void:
	if _skeleton == null or not is_instance_valid(_skeleton):
		refresh()
		if _skeleton == null:
			return
	var weights := {}
	for slider: String in BIPOLAR:
		var value := float(_values.get(slider, 0.0))
		weights[BIPOLAR[slider][0]] = maxf(0.0, -value)
		weights[BIPOLAR[slider][1]] = maxf(0.0, value)
	for slider: String in UNIPOLAR:
		var value := float(_values.get(slider, 0.0))
		for suffix: String in UNIPOLAR[slider]:
			weights[suffix] = value
	for mesh: MeshInstance3D in _mesh_shapes:
		if not is_instance_valid(mesh):
			continue
		var shapes: Dictionary = _mesh_shapes[mesh]
		for suffix: String in shapes:
			mesh.set_blend_shape_value(shapes[suffix], weights[suffix])
	_apply_eyes()


func _apply_eyes() -> void:
	var sliders := {
		"eye_l": ["eyel_up_down", "eyel_left_right"],
		"eye_r": ["eyer_up_down", "eyer_left_right"],
	}
	for bone_name: String in _eye_bones:
		var bone: int = _eye_bones[bone_name]
		var vertical := float(_values.get(sliders[bone_name][0], 0.0))
		var horizontal := float(_values.get(sliders[bone_name][1], 0.0))
		var pitch_down_deg := -_EYE_DOWN_DEG * vertical if vertical < 0.0 \
			else -_EYE_UP_DEG * vertical
		var yaw_left_deg := -_EYE_LOOK_LEFT_DEG * horizontal if horizontal < 0.0 \
			else -_EYE_LOOK_RIGHT_DEG * horizontal
		var rest := _skeleton.get_bone_rest(bone).basis.get_rotation_quaternion()
		_skeleton.set_bone_pose_rotation(bone, rest * _eye_delta(pitch_down_deg, yaw_left_deg))


## Delta rotation in the eye bone's rest frame. The SK_BaseModel eye bones import
## with local X = forward, local Y = character-left, local Z = up (verified against
## the world axes of the built skeleton), so pitching down rotates about local Y
## and yawing toward the character's left rotates about local Z.
static func _eye_delta(pitch_down_deg: float, yaw_left_deg: float) -> Quaternion:
	return Quaternion(Vector3(0, 1, 0), deg_to_rad(pitch_down_deg)) \
		* Quaternion(Vector3(0, 0, 1), deg_to_rad(yaw_left_deg))


## Sets every slider to 0 (and reapplies).
func reset_all() -> void:
	_values.clear()
	_queue_apply()


## Applies a face pose: {shape suffix: 0..1 weight} (as parsed by SKFacePoses).
## Shapes are converted back to slider values so the eye bones follow eye poses too.
## strength scales the whole pose (some Synty poses are authored at full extremes).
func apply_pose(pose: Dictionary, strength: float = 1.0) -> void:
	_expression = "Custom"  # the expression setter overwrites this with the pose name
	var map := shape_to_slider_map()
	var new_values := {}
	for suffix: String in pose:
		if not map.has(suffix):
			continue
		var slider: String = map[suffix][0]
		var value: float = float(pose[suffix]) * float(map[suffix][1]) * strength
		# Paired shapes (blink upper/lower) share a slider; keep the strongest side.
		if not new_values.has(slider) or absf(value) > absf(float(new_values[slider])):
			new_values[slider] = value
	_values = new_values
	_queue_apply()


## Creates (or reuses) a sibling AnimationPlayer wired to play the baked face
## animations through this controller: root_node points at the character, and the
## pose/cycle library is added as "face" (play "face/Happy" etc.). Idempotent -
## pressing the inspector button again just refreshes the library. Prefers the
## baked resource on disk so scenes reference it instead of embedding a copy.
func setup_animation_player() -> AnimationPlayer:
	var parent := get_parent()
	if parent == null:
		push_warning("Kickdot: the facial controller needs a parent character first.")
		return null
	var player: AnimationPlayer = null
	for child in parent.get_children():
		if child is AnimationPlayer:
			player = child
			break
	if player == null:
		player = AnimationPlayer.new()
		player.name = "AnimationPlayer"
		parent.add_child(player)
		player.owner = owner if owner != null else parent
	player.root_node = player.get_path_to(parent)
	var library: AnimationLibrary = null
	var resource_path := SKResourceCache.cache_dir().path_join(SKFacePoses.LIBRARY_FILE)
	if String(name) == SKFacePoses.DEFAULT_CONTROLLER_PATH and ResourceLoader.exists(resource_path):
		library = load(resource_path)
	if library == null:
		# Non-default node name (or no bake yet): build a library targeting this node.
		library = SKFacePoses.build_animation_library(String(name))
	if player.has_animation_library("face"):
		player.remove_animation_library("face")
	player.add_animation_library("face", library)
	return player


## Saves the sliders in Unity's .fcp preset format (interchangeable with the
## Unity tool's facial controller presets).
func save_preset(path: String) -> Error:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return FileAccess.get_open_error()
	for slider in slider_names():
		file.store_line("%s:%s" % [_unity_field_name(slider), float(_values.get(slider, 0.0))])
	file.close()
	return OK


## Loads a Unity .fcp preset file.
func load_preset(path: String) -> Error:
	if not FileAccess.file_exists(path):
		return ERR_FILE_NOT_FOUND
	var by_field := {}
	for slider in slider_names():
		by_field[_unity_field_name(slider)] = slider
	_values.clear()
	for line in FileAccess.get_file_as_string(path).split("\n"):
		var separator := line.find(":")
		if separator < 0:
			continue
		var field := line.substr(0, separator).strip_edges()
		if by_field.has(field):
			_values[by_field[field]] = float(line.substr(separator + 1).strip_edges())
	_queue_apply()
	return OK


## "ebrl_frown" -> "ebrlFrownBlendValue" (Unity's field naming).
static func _unity_field_name(slider: String) -> String:
	var parts := slider.split("_")
	var name := parts[0]
	for i in range(1, parts.size()):
		name += parts[i].capitalize()
	return name + "BlendValue"
