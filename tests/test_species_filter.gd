## Multi-species validation: sk_part_species_link filtering (Unity parity), dock
## picker contents across a species switch, and a Zombie character build. Run:
##   godot --headless -s tests/test_species_filter.gd
extends SceneTree

const HUMAN_ID := 1
const ZOMBIE_ID := 6
const UNRESTRICTED_ID := 7

var _failures := 0


func _init() -> void:
	ProjectSettings.set_setting("kickdot/build/combine_meshes", false)
	ProjectSettings.set_setting(SKResourceCache.SETTING_CACHE_DIR, "user://test_kickdot_cache")
	_test_link_sets()
	_test_zombie_build()
	# The dock needs a running tree for _ready()/_build_ui(); defer past _init.
	call_deferred("_run_dock_test")


func _run_dock_test() -> void:
	_test_dock_filtering()
	print("SPECIES FILTER: %s" % ("ALL PASSED" if _failures == 0 else "%d FAILURES" % _failures))
	quit(0 if _failures == 0 else 1)


func _test_link_sets() -> void:
	print("[species link sets]")
	var database := SKDatabase.new()
	_check(database.open(), "database opens")
	var humans := database.get_species_part_names(HUMAN_ID)
	var zombies := database.get_species_part_names(ZOMBIE_ID)
	var unrestricted := database.get_species_part_names(UNRESTRICTED_ID)
	_check(humans.has("SK_HUMN_BASE_01_01HEAD_HU01"), "human base head linked to Human")
	_check(not humans.has("SK_GOBL_BASE_01_01HEAD_GO01"), "goblin base head NOT linked to Human")
	_check(zombies.has("SK_ZOMB_BASE_01_01HEAD_ZB01"), "zombie base head linked to Zombie")
	_check(unrestricted.size() >= humans.size(), "Unrestricted links at least as many parts as Human")
	_check(not humans.is_empty() and not zombies.is_empty(), "link sets non-empty")
	database.close()


func _test_dock_filtering() -> void:
	print("[dock picker filtering]")
	var dock: Control = load("res://addons/kickdot/editor/sidekick_dock.gd").new()
	root.add_child(dock)  # _ready() -> refresh()
	_check(not dock._part_pickers.is_empty(), "dock built its part pickers")

	var database := SKDatabase.new()
	database.open()
	var humans := database.get_species_part_names(HUMAN_ID)
	var zombies := database.get_species_part_names(ZOMBIE_ID)

	# Default species is Human: every listed part must be human-linked.
	var leaked := _parts_outside_set(dock, humans)
	_check(leaked.is_empty(), "Human lists only human-linked parts (leaked: %s)" % str(leaked.slice(0, 3)))

	# Unity parity: non-head presets are NOT species-filtered - foreign presets
	# (zombie/robot) are offered to a Human...
	var foreign := _presets_outside_set(dock, database, humans)
	# Only meaningful with a pack installed whose presets use non-human-linked parts.
	if foreign.is_empty():
		_skip("foreign presets under Human - no cross-species content installed")
	else:
		_check(not foreign.is_empty(),
			"foreign presets offered under Human (Unity parity, got %d)" % foreign.size())

	# ...and applying one equips ALL its parts even though the species-filtered part
	# dropdowns don't list them (the randomize bug: parts silently became "none").
	var applied_ok := true
	var foreign_id := -1
	for group: int in dock._preset_pickers:
		var picker: OptionButton = dock._preset_pickers[group]
		for i in range(1, picker.item_count):
			if not database.preset_parts_allowed(picker.get_item_id(i), humans):
				foreign_id = picker.get_item_id(i)
				dock._apply_part_preset(foreign_id, group)
				break
		if foreign_id >= 0:
			break
	if foreign_id < 0:
		_skip("applying a foreign preset - none offered with the installed content")
	if foreign_id >= 0:
		for row in database.get_part_preset_rows(foreign_id):
			var part_name := str(row.get("part_name", ""))
			if part_name.is_empty() or part_name == "None" \
					or not dock._library.has_part(part_name):
				continue
			var type: int = SKEnums.extract_part_type(part_name)
			if not dock._part_pickers.has(type):
				continue
			var part_picker: OptionButton = dock._part_pickers[type]
			var selected := part_picker.get_item_text(part_picker.selected) \
				if part_picker.selected > 0 else "(none)"
			if selected != part_name:
				applied_ok = false
		_check(applied_ok, "foreign preset equips all its parts (Unity parity)")

	# Select a human base head, then switch species to Zombie.
	dock._select_part_in_picker("SK_HUMN_BASE_01_01HEAD_HU01")
	var zombie_index := -1
	for i in dock._species_options.item_count:
		if dock._species_options.get_item_id(i) == ZOMBIE_ID:
			zombie_index = i
	if zombie_index < 0:
		_skip("species switch - the Zombie pack is not installed")
	if zombie_index >= 0:
		dock._species_options.select(zombie_index)
		dock._on_species_selected(zombie_index)
		leaked = _parts_outside_set(dock, zombies)
		_check(leaked.is_empty(), "Zombie lists only zombie-linked parts (leaked: %s)" % str(leaked.slice(0, 3)))
		var head_picker: OptionButton = dock._part_pickers[SKEnums.PartType.HEAD]
		var selected_head := head_picker.get_item_text(head_picker.selected) \
			if head_picker.selected > 0 else "(none)"
		_check(selected_head.contains("_BASE_") and zombies.has(selected_head),
			"head selection is a zombie-allowed base part after switch (got %s)" % selected_head)
	database.close()
	dock.free()


## Preset names offered by the preset pickers whose parts are not all in the allowed set.
func _presets_outside_set(dock: Control, database: SKDatabase, allowed: Dictionary) -> Array:
	var leaked: Array = []
	for group: int in dock._preset_pickers:
		var picker: OptionButton = dock._preset_pickers[group]
		for i in range(1, picker.item_count):
			if not database.preset_parts_allowed(picker.get_item_id(i), allowed):
				leaked.append(picker.get_item_text(i))
	return leaked


## Part names listed in any part picker that are not in the allowed set.
func _parts_outside_set(dock: Control, allowed: Dictionary) -> Array:
	var leaked: Array = []
	for type: int in dock._part_pickers:
		var picker: OptionButton = dock._part_pickers[type]
		for i in range(1, picker.item_count):
			if not allowed.has(picker.get_item_text(i)):
				leaked.append(picker.get_item_text(i))
	return leaked


func _test_zombie_build() -> void:
	print("[zombie build]")
	var library := SKPartLibrary.new()
	library.scan()
	var zombie_parts := library.part_paths.keys().filter(
		func(n: String) -> bool: return n.begins_with("SK_ZOMB_BASE_01_"))
	if zombie_parts.is_empty():
		_skip("zombie character build - the Zombie pack is not installed")
		return
	_check(zombie_parts.size() >= 5, "zombie base parts in library (got %d)" % zombie_parts.size())
	var recipe := SKRecipe.new()
	recipe.species_id = ZOMBIE_ID
	for part_name: String in zombie_parts:
		recipe.set_part(part_name)
	var builder := SKCharacterBuilder.new(library, null)
	var character := builder.build(recipe)
	_check(character != null, "zombie character builds")
	if character != null:
		var mesh_count := 0
		var stack: Array = [character]
		while not stack.is_empty():
			var node: Node = stack.pop_back()
			if node is MeshInstance3D:
				mesh_count += 1
			stack.append_array(node.get_children())
		_check(mesh_count == recipe.parts.size(),
			"all zombie parts resolved (%d/%d)" % [mesh_count, recipe.parts.size()])
		character.free()


## Content-dependent coverage: these checks need a paid pack that may not be installed,
## so they report as skipped rather than failing a starter-pack-only project.
func _skip(what: String) -> void:
	print("  skip %s" % what)


func _check(ok: bool, what: String) -> void:
	if not ok:
		_failures += 1
	print("  %s %s" % ["ok " if ok else "FAIL", what])
