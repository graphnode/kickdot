extends SceneTree
func _init() -> void:
	call_deferred("_run")
func _run() -> void:
	# Simulate the editor theme: ancestor theme gives TabContainer a BLUE panel.
	var theme := Theme.new()
	var blue := StyleBoxFlat.new()
	blue.bg_color = Color.BLUE
	blue.set_corner_radius_all(7)
	theme.set_stylebox("panel", "TabContainer", blue)
	var host := Control.new()
	host.theme = theme
	root.add_child(host)
	var dock: Control = load("res://addons/kickdot/editor/sidekick_dock.gd").new()
	host.add_child(dock)
	await process_frame
	var tabs: TabContainer = dock._tabs
	var style := tabs.get_theme_stylebox("panel") as StyleBoxFlat
	print("panel bg=%s corner=%d (want blue, corner 0)" % [style.bg_color, style.corner_radius_top_left])
	quit(0)
