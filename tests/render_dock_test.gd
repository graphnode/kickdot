## Visual test: instantiate the Sidekick dock UI and screenshot it.
## Run with:  godot -s res://tests/render_dock_test.gd --path . --resolution 340x900
extends SceneTree

const OUT_PATH := "user://render_dock.png"


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	var dock: Control = load("res://addons/kickdot/editor/sidekick_dock.gd").new()
	dock.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.add_child(dock)

	for i in 10:
		await process_frame

	var image := root.get_viewport().get_texture().get_image()
	image.save_png(OUT_PATH)
	print("RENDER DOCK: saved %s" % ProjectSettings.globalize_path(OUT_PATH))
	quit(0)
