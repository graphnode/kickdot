## Read-only access layer over the Synty Sidekick SQLite database (via the godot-sqlite GDExtension).
class_name SKDatabase
extends RefCounted

const SETTING_DB_PATH := "kickdot/paths/database"
const DEFAULT_DB_PATH := "res://synty_assets/db/side_kick_data.db"

# Untyped and instantiated via ClassDB: a hard SQLite reference would fail to compile
# when the godot-sqlite extension is absent, breaking the whole addon before the
# setup panel could offer to install it.
var _db = null


## True when the godot-sqlite GDExtension is loaded.
static func extension_available() -> bool:
	return ClassDB.class_exists("SQLite")


func open(db_path: String = "") -> bool:
	if db_path.is_empty():
		db_path = ProjectSettings.get_setting(SETTING_DB_PATH, DEFAULT_DB_PATH)
	if not FileAccess.file_exists(db_path):
		push_error("Kickdot: Sidekick database not found at '%s'." % db_path)
		return false
	if not extension_available():
		push_error("Kickdot: the godot-sqlite extension is not installed.")
		return false
	_db = ClassDB.instantiate("SQLite")
	_db.path = ProjectSettings.globalize_path(db_path)
	_db.read_only = true
	if not _db.open_db():
		push_error("Kickdot: failed to open Sidekick database: %s" % _db.error_message)
		_db = null
		return false
	return true


func is_open() -> bool:
	return _db != null


func close() -> void:
	if _db != null:
		_db.close_db()
		_db = null


func _select(query: String, bindings: Array = []) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	if _db == null:
		push_error("Kickdot: database not open.")
		return result
	if not _db.query_with_bindings(query, bindings):
		push_error("Kickdot: query failed (%s): %s" % [_db.error_message, query])
		return result
	for row: Dictionary in _db.query_result:
		result.append(row)
	return result


func get_version() -> String:
	var rows := _select("SELECT semantic_version FROM sk_vdata ORDER BY id DESC LIMIT 1")
	return rows[0]["semantic_version"] if not rows.is_empty() else ""


func get_species(include_unrestricted: bool = true) -> Array[Dictionary]:
	if include_unrestricted:
		return _select("SELECT * FROM sk_species ORDER BY id")
	return _select("SELECT * FROM sk_species WHERE name != 'Unrestricted' ORDER BY id")


## Species that have at least one part present in the project, plus "Unrestricted".
## Availability is decided by intersecting with the part library's disk scan rather
## than trusting the database's file_exists column, so the database stays read-only.
func get_available_species(library: SKPartLibrary) -> Array[Dictionary]:
	var available: Array[Dictionary] = []
	for species in get_species(true):
		if String(species.name) == "Unrestricted":
			available.append(species)
			continue
		var parts := _select("SELECT name FROM sk_part WHERE ptr_species = ?", [species.id])
		for part in parts:
			if library.has_part(str(part.name)):
				available.append(species)
				break
	return available


## Names of parts usable by the given species per sk_part_species_link - the official
## tool filters its part dropdowns the same way; the "Unrestricted" species is linked
## to every part, so no special-casing is needed.
## Returned as a set-like Dictionary (part name -> true).
func get_species_part_names(species_id: int) -> Dictionary:
	var names := {}
	for row in _select(
			"SELECT p.name AS name FROM sk_part p " +
			"JOIN sk_part_species_link l ON l.ptr_part = p.id WHERE l.ptr_species = ?",
			[species_id]):
		names[String(row.name)] = true
	return names


## Part presets for a species + part group whose parts are all present in the project.
## Head presets are the only group the official tool filters by species; pass
## species_id = -1 to skip the species filter.
func get_available_part_presets(library: SKPartLibrary, part_group: int, species_id: int = -1) -> Array[Dictionary]:
	var presets: Array[Dictionary]
	if species_id < 0:
		presets = _select("SELECT * FROM sk_part_preset WHERE part_group = ? ORDER BY name", [part_group])
	else:
		presets = _select(
			"SELECT * FROM sk_part_preset WHERE part_group = ? AND ptr_species = ? ORDER BY name",
			[part_group, species_id]
		)
	return filter_available_presets(presets, library)


## Keeps only presets whose parts are all present in the project.
func filter_available_presets(presets: Array[Dictionary], library: SKPartLibrary) -> Array[Dictionary]:
	var available: Array[Dictionary] = []
	for preset in presets:
		if is_preset_available(int(preset.id), library):
			available.append(preset)
	return available


## True when every part of the preset is in the allowed species set (see
## get_species_part_names); an empty set disables the check.
func preset_parts_allowed(preset_id: int, allowed: Dictionary) -> bool:
	if allowed.is_empty():
		return true
	for row in get_part_preset_rows(preset_id):
		var part_name := str(row.get("part_name", ""))
		if part_name.is_empty() or part_name == "None":
			continue
		if not allowed.has(part_name):
			return false
	return true


func is_preset_available(preset_id: int, library: SKPartLibrary) -> bool:
	var rows := get_part_preset_rows(preset_id)
	if rows.is_empty():
		return false
	for row in rows:
		var part_name := str(row.get("part_name", ""))
		if part_name.is_empty() or part_name == "None":
			continue
		if not library.has_part(part_name):
			return false
	return true


## Presets not referenced by any preset filter whose parts are all base species parts
## - e.g. "Species Humans 09".
func get_base_only_presets(library: SKPartLibrary) -> Array[Dictionary]:
	var presets := _select(
		"SELECT * FROM sk_part_preset WHERE id NOT IN (SELECT ptr_preset FROM sk_preset_filter_row) ORDER BY name")
	var result: Array[Dictionary] = []
	for preset in presets:
		var rows := get_part_preset_rows(int(preset.id))
		if rows.is_empty():
			continue
		var valid := true
		for row in rows:
			var part_name := str(row.get("part_name", ""))
			if part_name.is_empty() or part_name == "None":
				continue
			if not part_name.contains("_BASE_") or not library.has_part(part_name):
				valid = false
				break
		if valid:
			result.append(preset)
	return result


## Body shape presets ("Masculine - Heavy", ...); body_type/body_size/musculature are
## -100..100 like the runtime blend values.
func get_body_shape_presets() -> Array[Dictionary]:
	return _select("SELECT * FROM sk_body_shape_preset ORDER BY id")


func get_all_parts() -> Array[Dictionary]:
	return _select("SELECT * FROM sk_part ORDER BY name")


func get_parts_of_type(part_type: int) -> Array[Dictionary]:
	return _select("SELECT * FROM sk_part WHERE type = ? ORDER BY name", [part_type])


func get_part_by_name(part_name: String) -> Dictionary:
	var rows := _select("SELECT * FROM sk_part WHERE name = ? LIMIT 1", [part_name])
	return rows[0] if not rows.is_empty() else {}


func get_part_species_links(part_id: int) -> Array[Dictionary]:
	return _select("SELECT * FROM sk_part_species_link WHERE ptr_part = ?", [part_id])


func get_part_presets(species_id: int = -1) -> Array[Dictionary]:
	if species_id < 0:
		return _select("SELECT * FROM sk_part_preset ORDER BY name")
	return _select("SELECT * FROM sk_part_preset WHERE ptr_species = ? ORDER BY name", [species_id])


## Database 1.0.4 stores an empty slot as NULL instead of "None". Both come back as "None":
## str(null) is "<null>", which would read as a part that is not installed.
func get_part_preset_rows(preset_id: int) -> Array[Dictionary]:
	var rows := _select("SELECT * FROM sk_part_preset_row WHERE ptr_part_preset = ?", [preset_id])
	for row in rows:
		if row.get("part_name") == null:
			row["part_name"] = "None"
	return rows


func get_color_properties(color_group: int = -1) -> Array[Dictionary]:
	if color_group < 0:
		return _select("SELECT * FROM sk_color_property ORDER BY id")
	return _select("SELECT * FROM sk_color_property WHERE color_group = ? ORDER BY id", [color_group])


func get_color_presets(species_id: int = -1, color_group: int = -1) -> Array[Dictionary]:
	var query := "SELECT * FROM sk_color_preset"
	var conditions: PackedStringArray = []
	var bindings: Array = []
	if species_id >= 0:
		conditions.append("ptr_species = ?")
		bindings.append(species_id)
	if color_group >= 0:
		conditions.append("color_group = ?")
		bindings.append(color_group)
	if not conditions.is_empty():
		query += " WHERE " + " AND ".join(conditions)
	# DB id order matches the Unity tool's dropdown order (its default selection is the first entry).
	return _select(query + " ORDER BY id", bindings)


func get_color_preset_rows(preset_id: int) -> Array[Dictionary]:
	return _select("SELECT * FROM sk_color_preset_row WHERE ptr_color_preset = ?", [preset_id])


func get_preset_filters() -> Array[Dictionary]:
	return _select("SELECT * FROM sk_preset_filter ORDER BY filter_term")


func get_presets_for_filter(filter_id: int) -> Array[Dictionary]:
	return _select(
		"SELECT p.* FROM sk_part_preset p JOIN sk_preset_filter_row r ON r.ptr_preset = p.id WHERE r.ptr_filter = ? ORDER BY p.name",
		[filter_id]
	)


func get_part_filters() -> Array[Dictionary]:
	return _select("SELECT * FROM sk_part_filter ORDER BY filter_term")


## Outfit filters (sk_part_filter type 1) with their linked part names - the source of
## the user-readable outfit names ("Fantasy - Knights"). Parts not linked to any
## outfit filter (the base species parts) are never outfit-filtered.
func get_outfit_filter_links() -> Array[Dictionary]:
	return _select(
		"SELECT f.filter_term AS term, p.name AS part_name
		FROM sk_part_filter f
		JOIN sk_part_filter_row r ON r.ptr_filter = f.id
		JOIN sk_part p ON p.id = r.ptr_part
		WHERE f.filter_type = 1")


## Rig joint offsets/rotations per part type + blend shape type, used to move bones with body sliders.
func get_blend_shape_rig_movements() -> Array[Dictionary]:
	return _select("SELECT * FROM sk_blend_shape_rig_movement ORDER BY id")


## Preset thumbnail (PNG bytes) for a part preset + part group, if present.
func get_part_preset_image(preset_id: int, part_group: int) -> PackedByteArray:
	var rows := _select(
		"SELECT img_data FROM sk_part_preset_image WHERE ptr_part_preset = ? AND part_group = ? LIMIT 1",
		[preset_id, part_group]
	)
	return rows[0]["img_data"] if not rows.is_empty() else PackedByteArray()


func get_body_shape_preset_image(preset_id: int) -> PackedByteArray:
	var rows := _select(
		"SELECT img_data FROM sk_body_shape_preset_image WHERE ptr_body_shape_preset = ? LIMIT 1", [preset_id])
	return rows[0]["img_data"] if not rows.is_empty() else PackedByteArray()


func get_color_preset_image(preset_id: int, color_group: int) -> PackedByteArray:
	var rows := _select(
		"SELECT img_data FROM sk_color_preset_image WHERE ptr_color_preset = ? AND color_group = ? LIMIT 1",
		[preset_id, color_group])
	return rows[0]["img_data"] if not rows.is_empty() else PackedByteArray()


func get_species_image(species_id: int) -> PackedByteArray:
	var rows := _select(
		"SELECT img_data FROM sk_species_image WHERE ptr_species = ? LIMIT 1", [species_id])
	return rows[0]["img_data"] if not rows.is_empty() else PackedByteArray()
