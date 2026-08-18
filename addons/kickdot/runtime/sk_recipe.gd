## A character recipe: which parts, body sliders, and colors make up a character.
## Loads/saves the Unity tool's .sk file format (a fixed-shape YAML subset) so
## characters are interchangeable with the Unity Sidekick tool.
class_name SKRecipe
extends RefCounted

var name := "Sidekick Character"
var species_id := 1
## Array of { "name": String, "part_type": int }
var parts: Array[Dictionary] = []
## Unity slider values as stored in .sk: all three are -100..100.
## body_type: -100 masculine .. 100 feminine; body_size: -100 skinny .. 100 heavy;
## muscle: -100 none .. 100 buff. 0 is neutral.
var body_type_value := 0.0
var body_size_value := 0.0
var muscle_value := 0.0
## Array of { "property_id": int, "colors": { SKEnums.ColorType: Color } }
var color_rows: Array[Dictionary] = []


func set_part(part_name: String) -> void:
	var type := SKEnums.extract_part_type(part_name)
	if type == 0:
		push_warning("Kickdot: '%s' does not follow the Sidekick naming convention." % part_name)
		return
	for entry in parts:
		if entry.part_type == type:
			entry.name = part_name
			return
	parts.append({ "name": part_name, "part_type": type })


func clear_part(part_type: int) -> void:
	parts = parts.filter(func(e: Dictionary) -> bool: return e.part_type != part_type)


func get_part(part_type: int) -> String:
	for entry in parts:
		if entry.part_type == part_type:
			return entry.name
	return ""


static func load_from_file(path: String) -> SKRecipe:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		push_error("Kickdot: cannot open recipe '%s'." % path)
		return null
	var text := file.get_as_text()
	file.close()
	return from_text(text)


## Parses the .sk YAML-subset format from a string.
static func from_text(text: String) -> SKRecipe:
	var recipe := SKRecipe.new()
	recipe.parts.clear()
	recipe.color_rows.clear()

	var section := ""
	var current: Dictionary = {}
	for raw in text.split("\n"):
		var line := raw.strip_edges()
		if line.is_empty():
			continue
		if not raw.begins_with(" ") and not raw.begins_with("-") and line.ends_with(":"):
			section = line.trim_suffix(":")
			current = {}
			continue
		var key := line.get_slice(":", 0).trim_prefix("- ").strip_edges()
		var value := line.substr(line.find(":") + 1).strip_edges()
		if raw.begins_with("- ") or line.begins_with("- "):
			current = {}
			match section:
				"Parts": recipe.parts.append(current)
				"ColorRows": recipe.color_rows.append(current)
		match section:
			"":
				if key == "Name": recipe.name = value
				elif key == "Species": recipe.species_id = value.to_int()
			"Parts":
				if key == "Name": current["name"] = value
				elif key == "PartType": current["part_type"] = SKEnums.part_type_from_name(value)
			"ColorRows":
				if key == "ColorProperty": current["property_id"] = value.to_int()
				else:
					var color_type := _color_type_from_sk_key(key)
					if color_type >= 0:
						if not current.has("colors"):
							current["colors"] = {}
						current.colors[color_type] = SKColorEngine.parse_hex(value)
			"BlendShapes":
				if key == "BodyTypeValue": recipe.body_type_value = value.to_float()
				elif key == "BodySizeValue": recipe.body_size_value = value.to_float()
				elif key == "MuscleValue": recipe.muscle_value = value.to_float()
			"ColorSet":
				pass  # source texture paths are Unity-specific; palette maps come from project settings

	# Top-level keys Name/Species arrive before any section header; a "Name:" line inside
	# section "" was handled above. Reset for safety.
	recipe.parts = recipe.parts.filter(func(e: Dictionary) -> bool: return e.has("name"))
	return recipe


## .sk channel keys in the order Unity writes them; also the reverse of
## _color_type_from_sk_key, so loading and saving stay symmetrical.
const _SK_COLOR_KEYS: Dictionary = {
	SKEnums.ColorType.MAIN_COLOR: "MainColor",
	SKEnums.ColorType.METALLIC: "Metallic",
	SKEnums.ColorType.SMOOTHNESS: "Smoothness",
	SKEnums.ColorType.REFLECTION: "Reflection",
	SKEnums.ColorType.EMISSION: "Emission",
	SKEnums.ColorType.OPACITY: "Opacity",
}


static func _color_type_from_sk_key(key: String) -> int:
	for color_type: int in _SK_COLOR_KEYS:
		if _SK_COLOR_KEYS[color_type] == key:
			return color_type
	return -1


## Texture paths written into the ColorSet block. The Unity tool tolerates paths that
## don't exist in its project (its own Starter files reference missing paths); the real
## colors travel in ColorRows. These are the defaults Unity's files use.
const _UNITY_TEXTURE_DIR := "Assets/Synty/Tools/SidekickCharacters/Resources/Textures"

## Saves a Unity-compatible .sk file. The official tool requires the ColorSet and
## ColorRows sections to be present even when empty, so both are
## always emitted. Pass a database (and optionally a color engine) to emit a complete
## color snapshot: one row per color property, MainColor sampled from the current
## palette map for properties the recipe doesn't override.
func save_to_file(path: String, database: SKDatabase = null, color_engine: SKColorEngine = null) -> Error:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return FileAccess.get_open_error()
	file.store_string(to_text(database, color_engine))
	file.close()
	return OK


## Serializes to the .sk format (see save_to_file for the Unity-compat requirements).
func to_text(database: SKDatabase = null, color_engine: SKColorEngine = null) -> String:
	var lines: PackedStringArray = []
	lines.append("Name: %s" % name)
	lines.append("Species: %d" % species_id)

	if parts.is_empty():
		lines.append("Parts: []")
	else:
		lines.append("Parts:")
		for entry in parts:
			lines.append("- Name: %s" % entry.name)
			lines.append("  PartType: %s" % SKEnums.part_type_name(entry.part_type))
			lines.append("  PartVersion: 1")

	lines.append("ColorSet:")
	lines.append("  Species: %d" % species_id)
	lines.append("  Name: Custom")
	lines.append("  SourceColorPath: %s/T_ColorMap.png" % _UNITY_TEXTURE_DIR)
	lines.append("  SourceMetallicPath: %s/T_MetallicMap.png" % _UNITY_TEXTURE_DIR)
	lines.append("  SourceSmoothnessPath: %s/T_SmoothnessMap.png" % _UNITY_TEXTURE_DIR)
	lines.append("  SourceReflectionPath: %s/T_ReflectionMap.png" % _UNITY_TEXTURE_DIR)
	lines.append("  SourceEmissionPath: %s/T_EmissionMap.png" % _UNITY_TEXTURE_DIR)
	lines.append("  SourceOpacityPath: %s/T_OpacityMap.png" % _UNITY_TEXTURE_DIR)

	var rows := _build_full_color_rows(database, color_engine)
	if rows.is_empty():
		lines.append("ColorRows: []")
	else:
		lines.append("ColorRows:")
		for row: Dictionary in rows:
			lines.append("- ColorProperty: %d" % row.property_id)
			var channels: Dictionary = row.channels
			for color_type: int in _SK_COLOR_KEYS:
				# FF0000 is Unity's placeholder for channels the row doesn't override.
				lines.append("  %s: %s" % [_SK_COLOR_KEYS[color_type], channels.get(color_type, "FF0000")])

	lines.append("BlendShapes:")
	lines.append("  BodyTypeValue: %s" % body_type_value)
	lines.append("  BodySizeValue: %s" % body_size_value)
	lines.append("  MuscleValue: %s" % muscle_value)

	return "\n".join(lines) + "\n"


## One row per color property (Unity's files snapshot all of them), each carrying every
## channel the recipe knows ({ property_id, channels: { ColorType: hex } }) so loading
## and re-saving a file keeps its metallic/smoothness/reflection/emission/opacity
## values. Recipe rows win; missing MainColors are sampled from the color engine's
## current map; without a database only the recipe's own rows are written.
func _build_full_color_rows(database: SKDatabase, color_engine: SKColorEngine) -> Array[Dictionary]:
	var recipe_channels: Dictionary = {}
	for row in color_rows:
		var colors: Dictionary = row.get("colors", {})
		var channels: Dictionary = {}
		for color_type in colors:
			channels[int(color_type)] = (colors[color_type] as Color).to_html(false).to_upper()
		if not channels.is_empty():
			recipe_channels[int(row.property_id)] = channels

	var rows: Array[Dictionary] = []
	if database == null or not database.is_open():
		for property_id: int in recipe_channels:
			rows.append({ "property_id": property_id, "channels": recipe_channels[property_id] })
		return rows

	var color_image: Image = color_engine.images.get(SKEnums.ColorType.MAIN_COLOR) if color_engine != null else null
	for prop in database.get_color_properties():
		var property_id := int(prop.id)
		var channels: Dictionary = recipe_channels.get(property_id, {}).duplicate()
		if not channels.has(SKEnums.ColorType.MAIN_COLOR) and color_image != null:
			var x := int(prop.u) * 2
			var y := color_image.get_height() - 2 - int(prop.v) * 2
			channels[SKEnums.ColorType.MAIN_COLOR] = color_image.get_pixel(x, y).to_html(false).to_upper()
		rows.append({ "property_id": property_id, "channels": channels })
	return rows
