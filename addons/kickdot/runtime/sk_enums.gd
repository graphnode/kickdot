## Enum definitions and naming-convention helpers for Sidekick part names and .sk files.
## Part FBX names follow: SK_<PACK>_<OUTFIT>_<VARIANT>_<NN><CODE>_<RIG>  e.g. SK_HUMN_BASE_01_01HEAD_HU01
class_name SKEnums

## Matches Synty's CharacterPartType (values are server-side ids, start at 1).
enum PartType {
	HEAD = 1, HAIR, EYEBROW_LEFT, EYEBROW_RIGHT, EYE_LEFT, EYE_RIGHT,
	EAR_LEFT, EAR_RIGHT, FACIAL_HAIR, TORSO,
	ARM_UPPER_LEFT, ARM_UPPER_RIGHT, ARM_LOWER_LEFT, ARM_LOWER_RIGHT,
	HAND_LEFT, HAND_RIGHT, HIPS, LEG_LEFT, LEG_RIGHT, FOOT_LEFT, FOOT_RIGHT,
	ATTACHMENT_HEAD, ATTACHMENT_FACE, ATTACHMENT_BACK,
	ATTACHMENT_HIPS_FRONT, ATTACHMENT_HIPS_BACK, ATTACHMENT_HIPS_LEFT, ATTACHMENT_HIPS_RIGHT,
	ATTACHMENT_SHOULDER_LEFT, ATTACHMENT_SHOULDER_RIGHT,
	ATTACHMENT_ELBOW_LEFT, ATTACHMENT_ELBOW_RIGHT,
	ATTACHMENT_KNEE_LEFT, ATTACHMENT_KNEE_RIGHT,
	NOSE, TEETH, TONGUE, WRAP,
}

enum PartGroup { HEAD = 1, UPPER_BODY, LOWER_BODY }

enum ColorGroup { SPECIES = 1, OUTFITS, ATTACHMENTS, MATERIALS, ELEMENTS }

## Scopes for the Colors tab part filter: fixed
## entries 0..8, then every individual part as PartType value + PART_SCOPE_OFFSET.
enum ColorScope {
	ALL_PARTS, SPECIES, OUTFIT, ATTACHMENTS, MATERIALS, ELEMENTS,
	CHARACTER_HEAD, CHARACTER_UPPER_BODY, CHARACTER_LOWER_BODY,
}
const PART_SCOPE_OFFSET := 8

const COLOR_SCOPE_NAMES: Dictionary = {
	ColorScope.ALL_PARTS: "All Parts",
	ColorScope.SPECIES: "Species",
	ColorScope.OUTFIT: "Outfit",
	ColorScope.ATTACHMENTS: "Attachments",
	ColorScope.MATERIALS: "Materials",
	ColorScope.ELEMENTS: "Elements",
	ColorScope.CHARACTER_HEAD: "Character Head",
	ColorScope.CHARACTER_UPPER_BODY: "Character Upper Body",
	ColorScope.CHARACTER_LOWER_BODY: "Character Lower Body",
}


## "EyebrowLeft" -> "Eyebrow Left" for display.
static func spaced_name(identifier: String) -> String:
	var out := ""
	for i in identifier.length():
		var character := identifier[i]
		if i > 0 and character == character.to_upper() and character != character.to_lower():
			out += " "
		out += character
	return out

enum ColorType { MAIN_COLOR, METALLIC, SMOOTHNESS, REFLECTION, EMISSION, OPACITY }

enum BlendShapeType { FEMININE, HEAVY, SKINNY, BULK }

## Part type identifiers as written in .sk files and shown in the UI. Index = PartType value.
const PART_TYPE_NAMES: Dictionary = {
	PartType.HEAD: "Head", PartType.HAIR: "Hair",
	PartType.EYEBROW_LEFT: "EyebrowLeft", PartType.EYEBROW_RIGHT: "EyebrowRight",
	PartType.EYE_LEFT: "EyeLeft", PartType.EYE_RIGHT: "EyeRight",
	PartType.EAR_LEFT: "EarLeft", PartType.EAR_RIGHT: "EarRight",
	PartType.FACIAL_HAIR: "FacialHair", PartType.TORSO: "Torso",
	PartType.ARM_UPPER_LEFT: "ArmUpperLeft", PartType.ARM_UPPER_RIGHT: "ArmUpperRight",
	PartType.ARM_LOWER_LEFT: "ArmLowerLeft", PartType.ARM_LOWER_RIGHT: "ArmLowerRight",
	PartType.HAND_LEFT: "HandLeft", PartType.HAND_RIGHT: "HandRight",
	PartType.HIPS: "Hips", PartType.LEG_LEFT: "LegLeft", PartType.LEG_RIGHT: "LegRight",
	PartType.FOOT_LEFT: "FootLeft", PartType.FOOT_RIGHT: "FootRight",
	PartType.ATTACHMENT_HEAD: "AttachmentHead", PartType.ATTACHMENT_FACE: "AttachmentFace",
	PartType.ATTACHMENT_BACK: "AttachmentBack",
	PartType.ATTACHMENT_HIPS_FRONT: "AttachmentHipsFront", PartType.ATTACHMENT_HIPS_BACK: "AttachmentHipsBack",
	PartType.ATTACHMENT_HIPS_LEFT: "AttachmentHipsLeft", PartType.ATTACHMENT_HIPS_RIGHT: "AttachmentHipsRight",
	PartType.ATTACHMENT_SHOULDER_LEFT: "AttachmentShoulderLeft", PartType.ATTACHMENT_SHOULDER_RIGHT: "AttachmentShoulderRight",
	PartType.ATTACHMENT_ELBOW_LEFT: "AttachmentElbowLeft", PartType.ATTACHMENT_ELBOW_RIGHT: "AttachmentElbowRight",
	PartType.ATTACHMENT_KNEE_LEFT: "AttachmentKneeLeft", PartType.ATTACHMENT_KNEE_RIGHT: "AttachmentKneeRight",
	PartType.NOSE: "Nose", PartType.TEETH: "Teeth", PartType.TONGUE: "Tongue", PartType.WRAP: "Wrap",
}

## Which part types belong to each PartGroup.
const PART_GROUP_TYPES: Dictionary = {
	PartGroup.HEAD: [
		PartType.HEAD, PartType.HAIR, PartType.EYEBROW_LEFT, PartType.EYEBROW_RIGHT,
		PartType.EYE_LEFT, PartType.EYE_RIGHT, PartType.EAR_LEFT, PartType.EAR_RIGHT,
		PartType.FACIAL_HAIR, PartType.ATTACHMENT_HEAD, PartType.ATTACHMENT_FACE,
		PartType.NOSE, PartType.TEETH, PartType.TONGUE,
	],
	PartGroup.UPPER_BODY: [
		PartType.TORSO, PartType.ARM_UPPER_LEFT, PartType.ARM_UPPER_RIGHT,
		PartType.ARM_LOWER_LEFT, PartType.ARM_LOWER_RIGHT, PartType.HAND_LEFT, PartType.HAND_RIGHT,
		PartType.ATTACHMENT_BACK, PartType.ATTACHMENT_SHOULDER_LEFT, PartType.ATTACHMENT_SHOULDER_RIGHT,
		PartType.ATTACHMENT_ELBOW_LEFT, PartType.ATTACHMENT_ELBOW_RIGHT, PartType.WRAP,
	],
	PartGroup.LOWER_BODY: [
		PartType.HIPS, PartType.LEG_LEFT, PartType.LEG_RIGHT, PartType.FOOT_LEFT, PartType.FOOT_RIGHT,
		PartType.ATTACHMENT_HIPS_FRONT, PartType.ATTACHMENT_HIPS_BACK,
		PartType.ATTACHMENT_HIPS_LEFT, PartType.ATTACHMENT_HIPS_RIGHT,
		PartType.ATTACHMENT_KNEE_LEFT, PartType.ATTACHMENT_KNEE_RIGHT,
	],
}

const PART_GROUP_NAMES: Dictionary = {
	PartGroup.HEAD: "Head",
	PartGroup.UPPER_BODY: "Upper Body",
	PartGroup.LOWER_BODY: "Lower Body",
}

const COLOR_GROUP_NAMES: Dictionary = {
	ColorGroup.SPECIES: "Species",
	ColorGroup.OUTFITS: "Outfits",
	ColorGroup.ATTACHMENTS: "Attachments",
	ColorGroup.MATERIALS: "Materials",
	ColorGroup.ELEMENTS: "Elements",
}

## Attachment part type -> socket joint name. The body blend shapes deform the mesh,
## but attachment sockets are plain bones that must be moved to follow the deformed
## surface.
const PART_TYPE_JOINT_MAP: Dictionary = {
	PartType.ATTACHMENT_BACK: "backAttach",
	PartType.ATTACHMENT_HIPS_FRONT: "hipAttachFront",
	PartType.ATTACHMENT_HIPS_BACK: "hipAttachBack",
	PartType.ATTACHMENT_HIPS_LEFT: "hipAttach_l",
	PartType.ATTACHMENT_HIPS_RIGHT: "hipAttach_r",
	PartType.ATTACHMENT_SHOULDER_LEFT: "shoulderAttach_l",
	PartType.ATTACHMENT_SHOULDER_RIGHT: "shoulderAttach_r",
	PartType.ATTACHMENT_ELBOW_LEFT: "elbowAttach_l",
	PartType.ATTACHMENT_ELBOW_RIGHT: "elbowAttach_r",
	PartType.ATTACHMENT_KNEE_LEFT: "kneeAttach_l",
	PartType.ATTACHMENT_KNEE_RIGHT: "kneeAttach_r",
}

## Body blend shape names baked into the part meshes.
const BLEND_GENDER := "masculineFeminine"
const BLEND_MUSCLE := "defaultBuff"
const BLEND_HEAVY := "defaultHeavy"
const BLEND_SKINNY := "defaultSkinny"


## Converts the .sk body slider values (Unity's -100..100; gender/muscle map the full
## range, size splits into skinny and heavy) into clamped 0..1 blend weights keyed by
## BlendShapeType - the single conversion shared by mesh blend shapes, mesh combining,
## and attachment-socket rig movement.
static func body_blend_weights(body_type_value: float, body_size_value: float, muscle_value: float) -> Dictionary:
	return {
		BlendShapeType.FEMININE: clampf((body_type_value + 100.0) / 200.0, 0.0, 1.0),
		BlendShapeType.HEAVY: clampf(body_size_value / 100.0, 0.0, 1.0),
		BlendShapeType.SKINNY: clampf(-body_size_value / 100.0, 0.0, 1.0),
		BlendShapeType.BULK: clampf((muscle_value + 100.0) / 200.0, 0.0, 1.0),
	}


## Extracts the "<NN><CODE>" token (second-to-last) from a part name.
static func extract_part_type_string(part_name: String) -> String:
	var tokens := part_name.split("_")
	if tokens.size() < 2:
		return ""
	return tokens[tokens.size() - 2]


## Determines the PartType from a part name; 0 when the name doesn't follow convention.
static func extract_part_type(part_name: String) -> int:
	var type_string := extract_part_type_string(part_name)
	if type_string.length() < 2:
		return 0
	var index_string := type_string.substr(0, 2)
	if not index_string.is_valid_int():
		return 0
	var index := index_string.to_int()
	return index if PART_TYPE_NAMES.has(index) else 0


## "Outfit" grouping from a part name: the two tokens after SK_, e.g. "HUMN_BASE".
static func outfit_name_from_part_name(part_name: String) -> String:
	if part_name.is_empty():
		return "None"
	var tokens := part_name.trim_prefix("SK_").split("_")
	if tokens.size() < 2:
		return "None"
	return "%s_%s" % [tokens[0], tokens[1]]


static func part_type_name(type: int) -> String:
	return PART_TYPE_NAMES.get(type, "Unknown")


static func part_type_from_name(name: String) -> int:
	for key: int in PART_TYPE_NAMES:
		if PART_TYPE_NAMES[key] == name:
			return key
	return 0


static func is_body_blend_shape(shape_name: String) -> bool:
	return shape_name.contains(BLEND_GENDER) or shape_name.contains(BLEND_MUSCLE) \
		or shape_name.contains(BLEND_HEAVY) or shape_name.contains(BLEND_SKINNY)
