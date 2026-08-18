## Assembles a Sidekick character: instantiates the base model's skeleton and binds
## the chosen part meshes to it. In Godot, multiple skinned MeshInstance3Ds sharing
## one Skeleton3D is the native pattern, so no vertex-level merge is required.
class_name SKCharacterBuilder
extends RefCounted

const SETTING_BASE_MODEL := "kickdot/paths/base_model"
const DEFAULT_BASE_MODEL := "res://synty_assets/meshes/SK_BaseModel.fbx"

## Meta tag on generated nodes; rebuilds only ever remove nodes carrying it, so
## user-added children (BoneAttachment3D, custom meshes, players) survive.
const GENERATED_META := &"kickdot_generated"

var library: SKPartLibrary
var color_engine: SKColorEngine
var base_model_path := ""
## When set, used instead of the color engine's generated Sidekick palette material.
var material_override: Material = null
## When set, built characters get an AnimationPlayer with this library.
var animation_library: AnimationLibrary = null
## Simulate the parts' dynamic bone chains (capes, plumes, tails) with spring physics.
const SETTING_SIMULATE_DYNAMIC_BONES := "kickdot/build/simulate_dynamic_bones"
## Bones Synty rigs for loose geometry are named "<part>_dyn_NN".
const DYNAMIC_BONE_MARKER := "_dyn"

## Spring tuning, mirroring SpringBoneSimulator3D: how eagerly a chain returns to its
## animated pose, how quickly it stops ringing, and how far it sags.
var dynamic_bone_stiffness := 0.5
var dynamic_bone_drag := 0.4
var dynamic_bone_gravity := 0.2
## Merge all part meshes into a single mesh with one unified skin (Unity's
## "Combine Character Meshes"). Defaults from the project setting.
var combine_meshes: bool = ProjectSettings.get_setting("kickdot/build/combine_meshes", false)
## When combining, keep body / facial blend shapes on the combined mesh.
var combine_body_blend_shapes: bool = ProjectSettings.get_setting("kickdot/build/combine_body_blend_shapes", true)
var combine_facial_blend_shapes: bool = ProjectSettings.get_setting("kickdot/build/combine_facial_blend_shapes", true)


func _init(part_library: SKPartLibrary, colors: SKColorEngine = null) -> void:
	library = part_library
	color_engine = colors
	base_model_path = ProjectSettings.get_setting(SETTING_BASE_MODEL, DEFAULT_BASE_MODEL)


## Builds a character from a recipe. Returns the character root (a Node3D owning a
## Skeleton3D with one MeshInstance3D per part), or null on failure.
func build(recipe: SKRecipe) -> Node3D:
	var root := Node3D.new()
	root.name = recipe.name.validate_node_name() if not recipe.name.is_empty() else "SidekickCharacter"
	if not rebuild_into(root, recipe):
		root.free()
		return null
	return root


## (Re)builds a character in place. The Skeleton3D persists across rebuilds - it is
## created once and reused, so it can be saved in the scene, animated, and carry
## user-added children (BoneAttachment3D etc.). Only generated part meshes and the
## generated AnimationPlayer are replaced. Returns false when the build fails.
func rebuild_into(character: Node3D, recipe: SKRecipe) -> bool:
	# Resolve every part up front: the existing meshes are only torn down once we know
	# replacements exist, so a stale recipe or a part that failed to import can never
	# leave a working character stripped down to an empty skeleton.
	var resolved: Array[Dictionary] = []
	for entry in recipe.parts:
		var part_name: String = entry.name
		var path := library.get_part_path(part_name)
		if path.is_empty():
			push_warning("Kickdot: part '%s' not found in project; skipping." % part_name)
			continue
		var part_scene: PackedScene = load(path)
		if part_scene == null:
			push_warning("Kickdot: failed to load part scene '%s'." % path)
			continue
		resolved.append({ "name": part_name, "scene": part_scene })
	if resolved.is_empty() and not recipe.parts.is_empty():
		push_error("Kickdot: none of the %d parts in the recipe could be loaded; keeping the existing character." \
			% recipe.parts.size())
		return false

	var skeleton: Skeleton3D = null
	for child in character.get_children():
		if child is Skeleton3D:
			skeleton = child
			break
	if skeleton == null:
		skeleton = Skeleton3D.new()
		skeleton.name = "Skeleton3D"
		skeleton.set_meta(GENERATED_META, true)
		character.add_child(skeleton)

	# Remove generated part meshes (tagged, or legacy "SK_*"-named ones from scenes
	# saved before tagging existed); user-added children stay.
	for child in skeleton.get_children():
		if child.has_meta(GENERATED_META) \
				or (child is MeshInstance3D and String(child.name).begins_with("SK_")):
			skeleton.remove_child(child)
			child.free()

	# Reset the bone list to the base rig before the parts re-add their own extras.
	# The skeleton persists across rebuilds, and _merge_missing_bones only ever appends,
	# so without this a dynamic bone from a part that has since been swapped out (a
	# shoulder pet, a cape) would linger forever and the bone list would drift apart
	# between characters built from the same recipe.
	if not _populate_bones(skeleton):
		return false

	var material := material_override
	if material == null and color_engine != null:
		material = color_engine.material

	for part: Dictionary in resolved:
		_add_part(skeleton, part.name, part.scene, material)

	if combine_meshes:
		_combine_generated_meshes(skeleton, material, recipe)

	_apply_body_blend_shapes(skeleton, recipe)
	SKRigMovement.apply(skeleton, recipe.body_type_value, recipe.body_size_value, recipe.muscle_value)
	setup_dynamic_bones(skeleton, dynamic_bone_stiffness, dynamic_bone_drag, dynamic_bone_gravity)

	for child in character.get_children():
		if child is AnimationPlayer and child.has_meta(GENERATED_META):
			character.remove_child(child)
			child.free()
	if animation_library != null:
		var player := AnimationPlayer.new()
		player.name = "AnimationPlayer"
		player.set_meta(GENERATED_META, true)
		character.add_child(player)
		player.add_animation_library("", animation_library)

	return true


## Hangs Godot's spring-bone simulation off the parts' dynamic bone chains - the loose
## bits Synty rigs but never simulates: capes, helmet plumes, hip straps, tails. Their
## bones are named "<part>_dyn_NN" and chain off an attachment socket, so a chain is a
## bone whose name carries _dyn and whose parent's does not.
##
## Built rather than placed by hand because the skeleton is regenerated on every rebuild
## (bones are reset, so any hand-placed simulator would be pointing at stale chains) and
## because the skeleton is a generated node that scenes do not save.
##
## Note the simulator writes to the pose used for skinning, not to the authored bone
## pose, so get_bone_pose_*() keeps reporting the animation's values; get_bone_global_pose()
## shows the simulated result.
static func setup_dynamic_bones(skeleton: Skeleton3D, stiffness := 0.5, drag := 0.4,
		gravity := 0.2) -> int:
	for child in skeleton.get_children():
		if child is SpringBoneSimulator3D and child.has_meta(GENERATED_META):
			skeleton.remove_child(child)
			child.free()
	if not ProjectSettings.get_setting(SETTING_SIMULATE_DYNAMIC_BONES, false):
		return 0

	var chains: Array[Dictionary] = []
	for bone in skeleton.get_bone_count():
		if not skeleton.get_bone_name(bone).contains(DYNAMIC_BONE_MARKER):
			continue
		var parent := skeleton.get_bone_parent(bone)
		if parent >= 0 and skeleton.get_bone_name(parent).contains(DYNAMIC_BONE_MARKER):
			continue  # not the start of a chain
		chains.append({ "root": skeleton.get_bone_name(bone), "end": _chain_end(skeleton, bone) })
	if chains.is_empty():
		return 0

	var simulator := SpringBoneSimulator3D.new()
	simulator.name = "DynamicBones"
	simulator.set_meta(GENERATED_META, true)
	skeleton.add_child(simulator)
	simulator.setting_count = chains.size()
	for i in chains.size():
		simulator.set_root_bone_name(i, StringName(chains[i].root))
		simulator.set_end_bone_name(i, StringName(chains[i].end))
		# The end bone needs a tip beyond it or it could never rotate.
		simulator.set_extend_end_bone(i, true)
		simulator.set_stiffness(i, stiffness)
		simulator.set_drag(i, drag)
		simulator.set_gravity(i, gravity)
		simulator.set_radius(i, 0.02)
	return chains.size()


## Deepest bone still in the chain, following the first dynamic child at each step. A
## branching attachment (some sci-fi backpacks fork) simulates its longest run; the other
## branches ride along rigidly.
static func _chain_end(skeleton: Skeleton3D, root: int) -> String:
	var current := root
	while true:
		var next := -1
		for bone in skeleton.get_bone_count():
			if skeleton.get_bone_parent(bone) == current 					and skeleton.get_bone_name(bone).contains(DYNAMIC_BONE_MARKER):
				next = bone
				break
		if next < 0:
			return skeleton.get_bone_name(current)
		current = next
	return skeleton.get_bone_name(current)


## Applies the body sliders to an already-built character without rebuilding
## (used for live slider feedback). Values use the .sk conventions.
static func apply_body_blend_shapes_to(character: Node3D, body_type_value: float, body_size_value: float, muscle_value: float) -> void:
	var recipe := SKRecipe.new()
	recipe.body_type_value = body_type_value
	recipe.body_size_value = body_size_value
	recipe.muscle_value = muscle_value
	for child in character.get_children():
		if child is Skeleton3D:
			_apply_body_blend_shapes(child, recipe)
			SKRigMovement.apply(child, body_type_value, body_size_value, muscle_value)


## Replaces the freshly generated part meshes under the skeleton with one combined
## MeshInstance3D (single surface, unified skin, merged blend shapes).
func _combine_generated_meshes(skeleton: Skeleton3D, material: Material, recipe: SKRecipe) -> void:
	var parts: Array = []
	for child in skeleton.get_children():
		if child is MeshInstance3D and child.has_meta(GENERATED_META):
			parts.append(child)
	if parts.is_empty():
		return
	# Current weights for shapes being dropped, so they bake into the vertices.
	var weights := SKEnums.body_blend_weights(
		recipe.body_type_value, recipe.body_size_value, recipe.muscle_value)
	var bake_weights := {
		SKEnums.BLEND_GENDER: weights[SKEnums.BlendShapeType.FEMININE],
		SKEnums.BLEND_SKINNY: weights[SKEnums.BlendShapeType.SKINNY],
		SKEnums.BLEND_HEAVY: weights[SKEnums.BlendShapeType.HEAVY],
		SKEnums.BLEND_MUSCLE: weights[SKEnums.BlendShapeType.BULK],
	}
	var combined := SKMeshCombiner.combine(
		parts, material, combine_body_blend_shapes, combine_facial_blend_shapes, bake_weights)
	if combined == null:
		push_warning("Kickdot: mesh combine failed; keeping separate part meshes.")
		return
	for part: Node in parts:
		skeleton.remove_child(part)
		part.free()
	combined.set_meta(GENERATED_META, true)
	skeleton.add_child(combined)
	combined.skeleton = NodePath("..")  # see _add_part: required for the skin to bind


## Instantiates the base model and extracts a clean skeleton (no meshes) to serve as
## the shared rig.
## Resets `skeleton` to exactly the base model's rig, discarding any bones a previous
## build's parts contributed. Bone order matches the base model, so the indices of its
## bones stay stable across rebuilds and only part-contributed extras ever shift.
func _populate_bones(skeleton: Skeleton3D) -> bool:
	if not ResourceLoader.exists(base_model_path):
		push_error("Kickdot: base model not found at '%s'." % base_model_path)
		return false
	var scene: PackedScene = load(base_model_path)
	var instance := scene.instantiate()
	var source := find_skeleton(instance)
	if source == null:
		push_error("Kickdot: no Skeleton3D found in base model '%s'." % base_model_path)
		instance.free()
		return false

	skeleton.clear_bones()
	for i in source.get_bone_count():
		skeleton.add_bone(source.get_bone_name(i))
	for i in source.get_bone_count():
		skeleton.set_bone_parent(i, source.get_bone_parent(i))
		skeleton.set_bone_rest(i, source.get_bone_rest(i))
		skeleton.set_bone_pose_position(i, source.get_bone_rest(i).origin)
		skeleton.set_bone_pose_rotation(i, source.get_bone_rest(i).basis.get_rotation_quaternion())
		skeleton.set_bone_pose_scale(i, source.get_bone_rest(i).basis.get_scale())
	skeleton.transform = _skeleton_global_transform(instance, source)
	instance.free()
	return true


## First Skeleton3D in the subtree (also used by the humanoid retargeter).
static func find_skeleton(node: Node) -> Skeleton3D:
	if node is Skeleton3D:
		return node
	for child in node.get_children():
		var found := find_skeleton(child)
		if found != null:
			return found
	return null


static func _skeleton_global_transform(scene_root: Node, skeleton: Skeleton3D) -> Transform3D:
	var transform := Transform3D.IDENTITY
	var node: Node3D = skeleton
	while node != null and node != scene_root:
		transform = node.transform * transform
		node = node.get_parent() as Node3D
	return transform


## Adds all skinned meshes of a part scene to the shared skeleton. Skins bind by bone
## name (Godot resolves named skin binds against the target skeleton).
func _add_part(skeleton: Skeleton3D, part_name: String, scene: PackedScene, material: Material) -> void:
	var instance := scene.instantiate()
	var meshes: Array[MeshInstance3D] = []
	_collect_meshes(instance, meshes)
	if meshes.is_empty():
		push_warning("Kickdot: no meshes found in part '%s'." % part_name)
	var part_skeleton := find_skeleton(instance)
	if part_skeleton != null:
		_merge_missing_bones(skeleton, part_skeleton)
	var index := 0
	for source in meshes:
		var mesh_instance := MeshInstance3D.new()
		mesh_instance.name = part_name if index == 0 else "%s_%d" % [part_name, index]
		mesh_instance.mesh = source.mesh
		mesh_instance.skin = _named_skin(source)
		mesh_instance.set_meta(GENERATED_META, true)
		if material != null:
			mesh_instance.material_override = material
		skeleton.add_child(mesh_instance)
		# MeshInstance3D.skeleton defaults to an empty path, so being a child of the
		# Skeleton3D is not enough to skin: without this the mesh renders at rest and
		# ignores every bone pose (animation, rig movement). Set after add_child so the
		# relative path resolves.
		mesh_instance.skeleton = NodePath("..")
		index += 1
	instance.free()


## Synty rigs some parts (capes, skirts, tassels) with extra "dynamic" bones - e.g.
## abac_dyn_01 on a back attachment - that the base model's 88-bone rig doesn't have.
## Their skins bind those bones by name, so without them the mesh fails to bind and
## collapses. Bones are only ever appended, so the indices of
## existing bones - and therefore already-attached skins - stay valid.
static func _merge_missing_bones(skeleton: Skeleton3D, source: Skeleton3D) -> void:
	for bone in source.get_bone_count():
		var bone_name := source.get_bone_name(bone)
		if skeleton.find_bone(bone_name) >= 0:
			continue
		var rest := source.get_bone_rest(bone)
		skeleton.add_bone(bone_name)
		var added := skeleton.get_bone_count() - 1
		# Skeleton bone order is topological, so a parent added here already exists.
		var source_parent := source.get_bone_parent(bone)
		if source_parent >= 0:
			var parent := skeleton.find_bone(source.get_bone_name(source_parent))
			if parent >= 0:
				skeleton.set_bone_parent(added, parent)
		skeleton.set_bone_rest(added, rest)
		skeleton.set_bone_pose_position(added, rest.origin)
		skeleton.set_bone_pose_rotation(added, rest.basis.get_rotation_quaternion())
		skeleton.set_bone_pose_scale(added, rest.basis.get_scale())


static func _collect_meshes(node: Node, result: Array[MeshInstance3D]) -> void:
	if node is MeshInstance3D and (node as MeshInstance3D).mesh != null:
		result.append(node)
	for child in node.get_children():
		_collect_meshes(child, result)


## Ensures every skin bind carries a bone name so it can bind to the shared skeleton
## by name rather than by bone index (indices differ between part rigs).
static func _named_skin(source: MeshInstance3D) -> Skin:
	var skin := source.skin
	if skin == null:
		return null
	var source_skeleton := source.get_node_or_null(source.skeleton) as Skeleton3D
	skin = skin.duplicate()
	if source_skeleton != null:
		for i in skin.get_bind_count():
			if skin.get_bind_name(i) == &"":
				var bone := skin.get_bind_bone(i)
				if bone >= 0 and bone < source_skeleton.get_bone_count():
					skin.set_bind_name(i, source_skeleton.get_bone_name(bone))
	return skin


## Applies the four body sliders to every part mesh. .sk stores Unity's -100..100
## slider values; Godot blend shape values are 0..1 (see SKEnums.body_blend_weights).
static func _apply_body_blend_shapes(skeleton: Skeleton3D, recipe: SKRecipe) -> void:
	var weights := SKEnums.body_blend_weights(
		recipe.body_type_value, recipe.body_size_value, recipe.muscle_value)
	var gender_weight: float = weights[SKEnums.BlendShapeType.FEMININE]
	var muscle_weight: float = weights[SKEnums.BlendShapeType.BULK]
	var skinny_weight: float = weights[SKEnums.BlendShapeType.SKINNY]
	var heavy_weight: float = weights[SKEnums.BlendShapeType.HEAVY]

	for child in skeleton.get_children():
		var mesh_instance := child as MeshInstance3D
		if mesh_instance == null or mesh_instance.mesh == null:
			continue
		for i in mesh_instance.mesh.get_blend_shape_count():
			var shape_name := String(mesh_instance.mesh.get_blend_shape_name(i))
			if shape_name.contains(SKEnums.BLEND_GENDER):
				mesh_instance.set_blend_shape_value(i, gender_weight)
			elif shape_name.contains(SKEnums.BLEND_SKINNY):
				mesh_instance.set_blend_shape_value(i, skinny_weight)
			elif shape_name.contains(SKEnums.BLEND_HEAVY):
				mesh_instance.set_blend_shape_value(i, heavy_weight)
			elif shape_name.contains(SKEnums.BLEND_MUSCLE):
				mesh_instance.set_blend_shape_value(i, muscle_weight)
