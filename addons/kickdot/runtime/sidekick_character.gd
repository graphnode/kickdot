@tool
@icon("res://addons/kickdot/icons/sidekick_character.svg")
## A Sidekick character in the scene. Follows the "store the seed, not the output"
## pattern (like CSG or GridMap): only the recipe is saved into the scene; the built
## skeleton and part meshes are generated, unowned children - never serialized - so
## scenes stay small. The node rebuilds itself when the scene loads, in the editor
## and at runtime alike. The Sidekick dock binds to this node to edit it live.
class_name SidekickCharacter
extends Node3D

## The character's recipe in Sidekick .sk format (Unity-compatible).
@export_multiline var recipe_text := ""

## Dock UI state that the recipe alone can't restore: color preset id per color group.
@export var color_preset_ids: Dictionary = {}

## Same, for the Presets tab: part preset id per part group, and the body shape preset.
@export var part_preset_ids: Dictionary = {}
@export var body_shape_preset_id := 0

## Palette cells baked at edit time ([{u, v, color}]), so rebuilding - including at
## runtime - needs no database access.
@export var color_cells: Array[Dictionary] = []

## Rebuild automatically when entering the tree with no built children.
@export var build_on_load := true

## Part library shared by all characters (scanning the project once per session).
static var _shared_library: SKPartLibrary = null


## Built in _enter_tree, not _ready: every node's _enter_tree runs before any _ready in
## the same subtree, so the skeleton exists before a sibling AnimationPlayer's autoplay
## resolves its "Skeleton3D:<bone>" track paths. In _ready this races with child order
## and the player would cache a failed lookup (see _refresh_animation_mixers).
func _enter_tree() -> void:
	if build_on_load and needs_build():
		rebuild()
		return
	# A scene that saved its skeleton skips the rebuild above, but the dynamic-bone
	# simulator is a generated node that was never saved alongside it - set it up from
	# whatever bones the saved skeleton actually has.
	var skeleton := _find_skeleton()
	if skeleton != null:
		SKCharacterBuilder.setup_dynamic_bones(skeleton)


## True when the generated content is missing: no skeleton yet, a saved skeleton
## whose generated part meshes (unowned, so never saved) are gone after a scene load,
## or saved mesh nodes whose external mesh resources failed to load (the binary cache
## directory is typically gitignored, so a shared scene arrives without it).
func needs_build() -> bool:
	var skeleton := _find_skeleton()
	if skeleton == null:
		return not recipe_text.is_empty()
	var has_generated := false
	for child in skeleton.get_children():
		if not child.has_meta(SKCharacterBuilder.GENERATED_META):
			continue
		if child is MeshInstance3D and (child as MeshInstance3D).mesh == null:
			return true
		has_generated = true
	if has_generated:
		return false
	return not get_recipe().parts.is_empty()


func get_recipe() -> SKRecipe:
	if recipe_text.is_empty():
		return SKRecipe.new()
	return SKRecipe.from_text(recipe_text)


static func shared_library() -> SKPartLibrary:
	if _shared_library == null:
		_shared_library = SKPartLibrary.new()
		_shared_library.scan()
	return _shared_library


## Rebuilds the character from its stored recipe and baked colors. Generated children
## are intentionally left without an owner so they are never saved into the scene.
func rebuild(library: SKPartLibrary = null) -> bool:
	if library == null:
		library = shared_library()
	var recipe := get_recipe()

	var colors := SKColorEngine.new()
	if colors.setup():
		colors.apply_cells(color_cells)
	else:
		colors = null

	var builder := SKCharacterBuilder.new(library, colors)
	var material_path: String = ProjectSettings.get_setting("kickdot/build/material_override", "")
	if not material_path.is_empty() and ResourceLoader.exists(material_path):
		builder.material_override = load(material_path)
	var animation_path: String = ProjectSettings.get_setting("kickdot/build/animation_library", "")
	if not animation_path.is_empty() and ResourceLoader.exists(animation_path):
		builder.animation_library = load(animation_path)

	var built := builder.rebuild_into(self, recipe)
	if built:
		# Rebuilds replace the generated meshes, so any facial controller must
		# re-cache its mesh/blend-shape references and reapply its sliders.
		for child in get_children():
			if child is SidekickFacialController:
				child.refresh()
				child.apply()
		_refresh_animation_mixers()
		_restore_cached_resources()
	return built


## Rewrites this character's generated mesh/skin resources into the binary cache when
## they are missing from it. needs_build() already treats a cached mesh that failed to
## load as a reason to rebuild, which repairs the node tree - this repairs the cache
## itself, so a scene that still references those files resolves them again. Cache
## entries are named by content hash, so rebuilding the same recipe restores the very
## same filenames the scene is asking for.
func _restore_cached_resources() -> void:
	# res:// is read-only in an exported game, so only write where the cache actually
	# lives on disk: the editor, or a user:// cache at runtime.
	if SKResourceCache.cache_dir().begins_with("res://") and not Engine.is_editor_hint():
		return
	# Nothing references the cache when generated meshes are not saved with the scene.
	if not ProjectSettings.get_setting("kickdot/build/own_generated_meshes", true):
		return
	for child in get_children():
		if not (child is Skeleton3D):
			continue
		for mesh_instance in child.get_children():
			if mesh_instance is MeshInstance3D \
					and mesh_instance.has_meta(SKCharacterBuilder.GENERATED_META):
				SKResourceCache.persist_mesh_instance(mesh_instance)


## An AnimationPlayer/AnimationTree resolves and caches its track paths the first time
## it runs. Because _ready fires in child order, a sibling player set to autoplay can
## resolve "Skeleton3D:pelvis" BEFORE this node has built its skeleton; it then caches
## the failed lookup and silently animates nothing, even though it reports as playing.
## Re-resolving after every build makes animation independent of node order.
func _refresh_animation_mixers() -> void:
	var scope: Node = owner if owner != null else get_parent()
	if scope == null:
		scope = self
	for node in scope.find_children("*", "AnimationMixer", true, false):
		var mixer := node as AnimationMixer
		var target := mixer.get_node_or_null(mixer.root_node)
		if target == self or (target != null and is_ancestor_of(target)):
			mixer.clear_caches()


## Rebuilds only the character material from the stored palette cells and applies it
## to the generated meshes - much cheaper than a full rebuild, used for live color
## editing. Skipped when a material override is configured (user-managed material).
func repaint_colors() -> void:
	var material_path: String = ProjectSettings.get_setting("kickdot/build/material_override", "")
	if not material_path.is_empty() and ResourceLoader.exists(material_path):
		return
	var colors := SKColorEngine.new()
	if not colors.setup():
		return
	colors.apply_cells(color_cells)
	for child in get_children():
		if child is Skeleton3D:
			for mesh_instance in child.get_children():
				if mesh_instance is MeshInstance3D and mesh_instance.has_meta(SKCharacterBuilder.GENERATED_META):
					mesh_instance.material_override = colors.material


## Applies body slider values to the built meshes without a rebuild.
func update_body_blend_shapes() -> void:
	var recipe := get_recipe()
	SKCharacterBuilder.apply_body_blend_shapes_to(
		self, recipe.body_type_value, recipe.body_size_value, recipe.muscle_value)


func _find_skeleton() -> Skeleton3D:
	for child in get_children():
		if child is Skeleton3D:
			return child
	return null
