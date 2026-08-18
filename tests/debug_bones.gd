## Debug: dump the base model skeleton hierarchy (ik/root/attach bones of interest).
extends SceneTree

func _init() -> void:
	var scene: PackedScene = load("res://synty_assets/meshes/SK_BaseModel.fbx")
	var instance := scene.instantiate()
	var skeleton := _find(instance)
	print("bones: %d" % skeleton.get_bone_count())
	for i in skeleton.get_bone_count():
		var bone_name := skeleton.get_bone_name(i)
		if bone_name.begins_with("ik") or bone_name == "root" or skeleton.get_bone_parent(i) < 0:
			var parent := skeleton.get_bone_parent(i)
			var parent_name := skeleton.get_bone_name(parent) if parent >= 0 else "(none)"
			print("  %-16s parent=%-14s rest_origin=%s" % [bone_name, parent_name, skeleton.get_bone_rest(i).origin])
	# Count children of ik roots
	for root_name in ["ik_hand_root", "ik_foot_root"]:
		var idx := skeleton.find_bone(root_name)
		if idx >= 0:
			var children: PackedStringArray = []
			for i in skeleton.get_bone_count():
				if skeleton.get_bone_parent(i) == idx:
					children.append(skeleton.get_bone_name(i))
			print("  %s children: %s" % [root_name, children])
	instance.free()
	quit(0)

func _find(node: Node) -> Skeleton3D:
	if node is Skeleton3D:
		return node
	for child in node.get_children():
		var found := _find(child)
		if found != null:
			return found
	return null
