extends SceneTree
func _init() -> void:
	call_deferred("_run")
func _run() -> void:
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	var err := doc.append_from_file(ProjectSettings.globalize_path("user://debug_export.glb"), state)
	print("read: %s meshes=%d materials=%d textures=%d" % [error_string(err), state.meshes.size(), state.materials.size(), state.textures.size()])
	quit(0)
