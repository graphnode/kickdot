extends SceneTree
func _init() -> void:
	call_deferred("_run")
func _run() -> void:
	var dock: Control = load("res://addons/kickdot/editor/sidekick_dock.gd").new()
	dock.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.add_child(dock)
	await process_frame
	(dock.get_node_or_null("TabContainer") if false else dock)._tabs.current_tab = 4
	for i in 10:
		await process_frame
	root.get_viewport().get_texture().get_image().save_png("user://render_dock_options.png")
	print("saved")
	quit(0)
