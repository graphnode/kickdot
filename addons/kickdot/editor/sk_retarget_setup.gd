@tool
## Builds the two resources Godot's built-in animation retargeting needs, so they don't
## have to be produced by hand (steps 1 and 2 of demos/animations/README.md):
##
##   * a SkeletonProfile whose bone names ARE Synty's - the same thing the Skeleton3D
##     menu's "Export Skeleton Profile" produces from SK_BaseModel. It has to speak
##     Synty's names because the profile is what a clip's bones get renamed TO, and
##     renaming the CHARACTER instead is impossible: part meshes bind their skins by
##     bone name.
##   * a BoneMap pairing a source rig's bones with that profile, filled in by matching.
##
## The clip's own import options (step 3) stay in the Advanced Import Settings dialog.
extends RefCounted

## Alternative names other humanoid rigs use for each joint of the Sidekick (Unreal
## mannequin) skeleton, most specific first. Side and finger index are added separately,
## so one entry covers both sides and every joint of a finger. Matching is best-effort
## and rig-agnostic - anything left unmatched is simply set by hand in the BoneMap
## inspector, and bones with no counterpart at all (twists, attachment sockets, IK,
## eyes, jaw) are meant to stay unmapped.
const JOINT_SYNONYMS := {
	"root": ["root"],
	"pelvis": ["hips", "pelvis", "hip"],
	"spine_01": ["spine", "spine1", "spine01", "abdomen"],
	"spine_02": ["spine1", "spine2", "spine02", "chest"],
	"spine_03": ["spine2", "spine3", "spine03", "upperchest", "chestupper"],
	"neck_01": ["neck", "neck1", "neck01"],
	"head": ["head"],
	# "clavicle" before "shoulder": Synty's own POLYGON/animation-pack rig has BOTH,
	# and there "Shoulder" is the upper arm ("Clavicle > Shoulder > Elbow > Hand"), so
	# "shoulder" is also the upper arm's last resort - the clavicle claims first.
	"clavicle": ["clavicle", "shoulder", "collar"],
	"upperarm": ["arm", "upperarm", "armupper", "shoulder"],
	"lowerarm": ["forearm", "lowerarm", "armlower", "elbow"],
	"hand": ["hand", "wrist"],
	"thigh": ["upleg", "upperleg", "thigh", "legupper"],
	"calf": ["leg", "lowerleg", "shin", "calf", "leglower", "knee"],
	"foot": ["foot", "ankle"],
	# "ball" before "toes": rigs with both use "Toes" for the tip past the ball joint.
	"ball": ["toebase", "ball", "toes", "toe"],
	"thumb": ["handthumb", "thumb"],
	"index": ["handindex", "index", "indexfinger"],
	# Synty rigs merge middle/ring/pinky into one "Finger" chain; it drives the middle
	# finger here and ring/pinky stay at rest.
	"middle": ["handmiddle", "middle", "middlefinger", "finger"],
	"ring": ["handring", "ring", "ringfinger"],
	"pinky": ["handpinky", "pinky", "little", "littlefinger"],
	"prop": ["prop"],
}

const _FINGERS := ["thumb", "index", "middle", "ring", "pinky"]
const _SIDES := { "l": "left", "r": "right" }


## Profile matching what the Skeleton3D menu exports: every bone, parents intact, each
## bone's rest as its (local) reference pose.
static func build_profile(skeleton: Skeleton3D) -> SkeletonProfile:
	var profile := SkeletonProfile.new()
	profile.group_size = 1
	profile.set_group_name(0, &"Body")
	profile.bone_size = skeleton.get_bone_count()
	for bone in skeleton.get_bone_count():
		profile.set_bone_name(bone, StringName(skeleton.get_bone_name(bone)))
		var parent := skeleton.get_bone_parent(bone)
		profile.set_bone_parent(bone,
			StringName(skeleton.get_bone_name(parent)) if parent >= 0 else &"")
		profile.set_reference_pose(bone, skeleton.get_bone_rest(bone))
		profile.set_group(bone, &"Body")
	if skeleton.find_bone("root") >= 0:
		profile.root_bone = &"root"
	if skeleton.find_bone("pelvis") >= 0:
		profile.scale_base_bone = &"pelvis"
	return profile


## Fills a BoneMap by matching each profile bone against the source rig: exact name
## first (rigs already using Unreal-mannequin names map outright), then the joint
## synonyms above. A source bone is never used twice, so ordered candidates resolve
## families that overlap between conventions - "Spine/Spine1/Spine2" against
## "spine_01/02/03", or "UpLeg" vs "Leg" for thigh vs calf.
## `matched` is filled with the profile bones that resolved.
static func build_bone_map(profile: SkeletonProfile, source: Skeleton3D,
		matched: Array[String] = []) -> BoneMap:
	var by_exact := {}
	var by_normal := {}
	for bone in source.get_bone_count():
		var name := source.get_bone_name(bone)
		by_exact[name] = name
		# First writer wins, so an exact-form bone is not shadowed by a later oddity.
		if not by_normal.has(_normalize(name)):
			by_normal[_normalize(name)] = name

	var bone_map := BoneMap.new()
	bone_map.profile = profile
	var used := {}
	# Two passes: every exact hit is claimed before synonyms get a chance at anything.
	for pass_index in 2:
		for i in profile.bone_size:
			var profile_bone := String(profile.get_bone_name(i))
			if matched.has(profile_bone):
				continue
			var source_bone := ""
			if pass_index == 0:
				source_bone = by_exact.get(profile_bone, "")
			else:
				for candidate: String in _candidates(profile_bone):
					source_bone = by_normal.get(candidate, "")
					if not source_bone.is_empty() and not used.has(source_bone):
						break
					source_bone = ""
			if source_bone.is_empty() or used.has(source_bone):
				continue
			used[source_bone] = true
			matched.append(profile_bone)
			bone_map.set_skeleton_bone_name(StringName(profile_bone), StringName(source_bone))
	return bone_map


## Normalized names a source rig might use for this Sidekick bone, best first.
static func _candidates(bone_name: String) -> PackedStringArray:
	var candidates := PackedStringArray()
	var side := ""
	var stem := bone_name
	for suffix: String in _SIDES:
		if stem.ends_with("_" + suffix):
			side = _SIDES[suffix]
			stem = stem.trim_suffix("_" + suffix)
			break
	# Fingers carry a joint index: "index_02" -> stem "index", index "2".
	var index := ""
	for finger: String in _FINGERS:
		if stem.begins_with(finger + "_"):
			index = str(stem.trim_prefix(finger + "_").to_int())
			stem = finger
			break
	for synonym: String in JOINT_SYNONYMS.get(stem, []):
		# Joint indices come zero-padded or not ("Thumb1" vs "Thumb_01").
		var cores := PackedStringArray([synonym + index])
		if not index.is_empty():
			cores.append(synonym + "0" + index)
		for core: String in cores:
			if side.is_empty():
				candidates.append(_normalize(core))
				continue
			# left/right appears as a prefix or a suffix depending on the convention.
			candidates.append(_normalize(side + core))
			candidates.append(_normalize(core + side))
			candidates.append(_normalize(core + side.substr(0, 1)))
			if index.is_empty():
				continue
			# Synty rigs name finger bones identically on both hands, with no side
			# marker; the import dedups the second (right) hand with a "_1" suffix.
			candidates.append(_normalize(core if side == "left" else core + "1"))
	return candidates


## Name form used for matching: lowercase, no separators, no rig-specific prefix.
static func _normalize(name: String) -> String:
	var normalized := name.to_lower().replace(":", "_")
	for prefix in ["mixamorig", "bip01", "bip"]:
		if normalized.begins_with(prefix):
			normalized = normalized.substr(prefix.length())
			break
	return normalized.replace("_", "").replace(".", "").replace(" ", "").replace("-", "")


## The Skeleton3D inside an imported scene, detached so it outlives the wrapper.
static func skeleton_of(scene: PackedScene) -> Skeleton3D:
	var instance := scene.instantiate()
	var skeleton := SKCharacterBuilder.find_skeleton(instance)
	if skeleton == null:
		instance.free()
		return null
	skeleton.get_parent().remove_child(skeleton)
	instance.free()
	return skeleton
