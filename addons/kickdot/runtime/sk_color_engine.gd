## Builds and edits the Sidekick palette textures (32x32 PNGs where each color
## property owns a 2x2 texel cell addressed by (u, v) from sk_color_property).
class_name SKColorEngine
extends RefCounted

const SETTING_TEXTURES_DIR := "kickdot/paths/textures_dir"
const DEFAULT_TEXTURES_DIR := "res://synty_assets/textures"
const SHADER_PATH := "res://addons/kickdot/shaders/sidekick.gdshader"

const MAP_FILES := {
	SKEnums.ColorType.MAIN_COLOR: "T_ColorMap.png",
	SKEnums.ColorType.METALLIC: "T_MetallicMap.png",
	SKEnums.ColorType.SMOOTHNESS: "T_SmoothnessMap.png",
	SKEnums.ColorType.REFLECTION: "T_ReflectionMap.png",
	SKEnums.ColorType.EMISSION: "T_EmissionMap.png",
	SKEnums.ColorType.OPACITY: "T_OpacityMap.png",
}

## Palette maps the character shader samples. OPACITY is deliberately absent: like Synty's
## Sidekick_ShaderGraph (opaque, no Alpha block, no opacity sampler), the Godot shader never
## reads it. The map is still loaded and editable above so .sk files round-trip its rows.
const MAP_UNIFORMS := {
	SKEnums.ColorType.MAIN_COLOR: "color_map",
	SKEnums.ColorType.METALLIC: "metallic_map",
	SKEnums.ColorType.SMOOTHNESS: "smoothness_map",
	SKEnums.ColorType.REFLECTION: "reflection_map",
	SKEnums.ColorType.EMISSION: "emission_map",
}

## ColorType -> Image (mutable working copies)
var images: Dictionary = {}
var material: ShaderMaterial = null


## Loads the base palette maps into editable images and creates the character material.
func setup(textures_dir: String = "") -> bool:
	if textures_dir.is_empty():
		textures_dir = ProjectSettings.get_setting(SETTING_TEXTURES_DIR, DEFAULT_TEXTURES_DIR)
	images.clear()
	for type: int in MAP_FILES:
		var path: String = textures_dir.path_join(MAP_FILES[type])
		var image := _load_image(path)
		if image == null:
			push_error("Kickdot: could not load palette texture '%s'." % path)
			return false
		image.convert(Image.FORMAT_RGBA8)
		images[type] = image
	material = ShaderMaterial.new()
	material.shader = load(SHADER_PATH)
	_refresh_all()
	return true


func _load_image(path: String) -> Image:
	# In the editor/game the PNG is imported as a texture; fall back to reading the raw file
	# (works for non-imported files and in headless tests).
	if ResourceLoader.exists(path):
		var texture: Texture2D = load(path)
		if texture != null:
			return texture.get_image()
	if FileAccess.file_exists(path):
		var image := Image.new()
		if image.load(path) == OK:
			return image
	return null


## Paints one color property cell. (u, v) come from sk_color_property; the Unity tool
## writes with a bottom-left origin, Godot images are top-left, hence the Y flip.
func set_cell(color_type: int, u: int, v: int, color: Color) -> void:
	var image: Image = images.get(color_type)
	if image == null:
		return
	var x := u * 2
	var y := image.get_height() - 2 - v * 2
	for dx in 2:
		for dy in 2:
			image.set_pixel(x + dx, y + dy, color)
	_refresh(color_type)


## Applies a full set of color rows. Rows: [{property: {u, v}, colors: {ColorType: Color}}]
## Only MainColor is applied by default: the official tool leaves the other maps at
## their shipped defaults when loading characters (the database's non-color channels
## are placeholder FF0000 values).
func apply_rows(rows: Array, color_types: Array = [SKEnums.ColorType.MAIN_COLOR]) -> void:
	for row: Dictionary in rows:
		var u: int = row.property.u
		var v: int = row.property.v
		var colors: Dictionary = row.colors
		for color_type: int in colors:
			if not color_types.has(color_type):
				continue
			var image: Image = images.get(color_type)
			if image == null:
				continue
			var x := u * 2
			var y := image.get_height() - 2 - v * 2
			for dx in 2:
				for dy in 2:
					image.set_pixel(x + dx, y + dy, colors[color_type])
	_refresh_all()


## Applies baked palette cells ([{u, v, color}], as stored on SidekickCharacter).
func apply_cells(cells: Array) -> void:
	var rows: Array = []
	for cell: Dictionary in cells:
		rows.append({
			"property": { "u": int(cell.u), "v": int(cell.v) },
			"colors": { SKEnums.ColorType.MAIN_COLOR: cell.color },
		})
	apply_rows(rows)


## Bakes the palette maps into a StandardMaterial3D. Used for GLB export: the glTF
## exporter can only convert BaseMaterial3D - a ShaderMaterial exports as a blank
## default, so exported models would lose all their colors.
func bake_standard_material() -> StandardMaterial3D:
	var baked := StandardMaterial3D.new()
	baked.resource_name = "M_Sidekick"
	baked.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	baked.albedo_texture = ImageTexture.create_from_image(images[SKEnums.ColorType.MAIN_COLOR])
	baked.metallic = 1.0
	baked.metallic_texture = ImageTexture.create_from_image(images[SKEnums.ColorType.METALLIC])
	# Godot roughness = 1 - Sidekick smoothness; invert into a roughness map.
	var roughness: Image = (images[SKEnums.ColorType.SMOOTHNESS] as Image).duplicate()
	for y in roughness.get_height():
		for x in roughness.get_width():
			var pixel := roughness.get_pixel(x, y)
			roughness.set_pixel(x, y, Color(1.0 - pixel.r, 1.0 - pixel.g, 1.0 - pixel.b))
	baked.roughness = 1.0
	baked.roughness_texture = ImageTexture.create_from_image(roughness)
	baked.emission_enabled = true
	baked.emission = Color.WHITE
	# The default ADD operator computes emission_color + texture (white + anything =
	# solid white glow); MULTIPLY makes the texture drive emission, and matches how
	# the glTF exporter combines emissiveFactor × emissiveTexture.
	baked.emission_operator = BaseMaterial3D.EMISSION_OP_MULTIPLY
	baked.emission_texture = ImageTexture.create_from_image(images[SKEnums.ColorType.EMISSION])
	return baked


func _refresh(color_type: int) -> void:
	if material == null or not MAP_UNIFORMS.has(color_type):
		return
	material.set_shader_parameter(MAP_UNIFORMS[color_type], ImageTexture.create_from_image(images[color_type]))


func _refresh_all() -> void:
	for type: int in images:
		_refresh(type)


## Reads the current color of a property cell (u, v as in sk_color_property).
func get_cell_color(color_type: int, u: int, v: int) -> Color:
	var image: Image = images.get(color_type)
	if image == null:
		return Color.MAGENTA
	return image.get_pixel(u * 2, image.get_height() - 2 - v * 2)


## Converts a Sidekick hex string ("D5A57B") to a Color; also accepts "#RRGGBB".
static func parse_hex(hex: String) -> Color:
	var cleaned := hex.strip_edges().trim_prefix("#")
	if cleaned.is_empty() or not cleaned.is_valid_html_color():
		return Color.MAGENTA
	return Color.from_string(cleaned, Color.MAGENTA)
