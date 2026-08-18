@tool
extends EditorPlugin

const SidekickDock := preload("res://addons/kickdot/editor/sidekick_dock.gd")

var _dock: Control


func _enter_tree() -> void:
	_register_setting(SKDatabase.SETTING_DB_PATH, SKDatabase.DEFAULT_DB_PATH)
	_register_setting(SKPartLibrary.SETTING_SCAN_ROOT, SKPartLibrary.DEFAULT_SCAN_ROOT)
	_register_setting(SKColorEngine.SETTING_TEXTURES_DIR, SKColorEngine.DEFAULT_TEXTURES_DIR)
	_register_setting(SKCharacterBuilder.SETTING_BASE_MODEL, SKCharacterBuilder.DEFAULT_BASE_MODEL)
	_register_setting(SKCharacterBuilder.SETTING_SIMULATE_DYNAMIC_BONES, false)
	_register_setting("kickdot/build/combine_meshes", false)
	_register_setting("kickdot/build/own_generated_meshes", true)
	_register_setting(SKResourceCache.SETTING_CACHE_DIR, SKResourceCache.DEFAULT_CACHE_DIR)
	_register_setting("kickdot/build/combine_body_blend_shapes", true)
	_register_setting("kickdot/build/combine_facial_blend_shapes", true)
	_register_setting("kickdot/build/material_override", "")
	_register_setting("kickdot/build/animation_library", "")
	_register_setting("kickdot/options/show_all_color_properties", false)
	_register_setting("kickdot/options/show_missing_parts_warning", true)

	_dock = SidekickDock.new()
	_dock.name = "Sidekick"
	add_control_to_dock(DOCK_SLOT_RIGHT_UL, _dock)


func _exit_tree() -> void:
	if _dock != null:
		remove_control_from_docks(_dock)
		_dock.free()
		_dock = null


func _register_setting(setting_name: String, default_value: Variant) -> void:
	if not ProjectSettings.has_setting(setting_name):
		ProjectSettings.set_setting(setting_name, default_value)
	ProjectSettings.set_initial_value(setting_name, default_value)
	var info := { "name": setting_name, "type": typeof(default_value) }
	if default_value is String and not (default_value as String).is_empty():
		info["hint"] = PROPERTY_HINT_FILE if (default_value as String).get_extension() != "" else PROPERTY_HINT_DIR
	ProjectSettings.add_property_info(info)
