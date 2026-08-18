## Visual test: Colors tab with a bound character - rows filtered to used palette
## cells (show-all off), scoped by the part filter dropdown.
extends SceneTree

func _init() -> void:
	call_deferred("_run")

func _run() -> void:
	ProjectSettings.set_setting("kickdot/options/show_all_color_properties", false)
	var dock: Control = load("res://addons/kickdot/editor/sidekick_dock.gd").new()
	dock.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.add_child(dock)
	await process_frame

	var character := SidekickCharacter.new()
	character.recipe_text = FileAccess.get_file_as_string("res://synty_assets/characters/Starter_01.sk")
	character.build_on_load = false
	root.add_child(character)
	character.rebuild()
	dock._bind(character)

	dock._tabs.current_tab = 3
	for i in 8:
		await process_frame
	root.get_viewport().get_texture().get_image().save_png("user://render_colors_bound.png")
	print("saved")
	quit(0)
