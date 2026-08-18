// Sidekick character shader — Godot port of the essentials of Synty's Sidekick_ShaderGraph.
// The character's UVs address a 16x16 grid of color cells on 32x32 palette maps
// (each logical cell is 2x2 texels). Nearest filtering keeps cells flat.
shader_type spatial;

uniform sampler2D color_map: source_color, filter_nearest;
uniform sampler2D metallic_map: filter_nearest;
uniform sampler2D smoothness_map: filter_nearest;
uniform sampler2D reflection_map: filter_nearest;
uniform sampler2D emission_map: source_color, filter_nearest;
uniform float emission_energy: hint_range(0.0, 16.0) = 1.0;

// No opacity input on purpose: Sidekick_ShaderGraph is an opaque shader with no Alpha
// block and no opacity sampler, so T_OpacityMap is authored data the character shader
// never consumes (its only non-white cells are Glass 01/02, which Synty renders solid).
// SKColorEngine still keeps that map loaded for .sk round-tripping. Wiring it to ALPHA
// here would push every character onto the transparent pipeline and make glass cells
// vanish outright (their opacity is 0, not partial), diverging from the Unity tool.

void fragment() {
	ALBEDO = texture(color_map, UV).rgb;
	METALLIC = texture(metallic_map, UV).r;
	ROUGHNESS = 1.0 - texture(smoothness_map, UV).r;
	SPECULAR = texture(reflection_map, UV).r * 0.5;
	EMISSION = texture(emission_map, UV).rgb * emission_energy;
}
