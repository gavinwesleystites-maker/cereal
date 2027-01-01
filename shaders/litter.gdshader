shader_type spatial;
render_mode cull_disabled, diffuse_burley, specular_schlick_ggx;

// Leaf and needle litter lying on the forest floor.
//
// One material covers both kinds: the instance carries which it is in the
// second custom component and its random variant in the first, so a broadleaf
// wood gets scattered leaves and a conifer stand gets needles without a second
// material.
//
// A patch is a card lying flat, so its edge is cut with a ragged noise mask and
// discarded rather than drawn as a square. Discarding keeps the litter in the
// opaque pass, which means it never sorts against the thousands of grass tufts
// standing in it at the same height.

uniform vec4 leaf_color : source_color = vec4(0.34, 0.24, 0.10, 1.0);
uniform vec4 leaf_color_b : source_color = vec4(0.47, 0.31, 0.09, 1.0);
uniform vec4 needle_color : source_color = vec4(0.26, 0.19, 0.08, 1.0);
uniform vec4 needle_color_b : source_color = vec4(0.17, 0.14, 0.07, 1.0);

// Radius, in the patch's own units, at which the litter stops. The card it is
// drawn on is wider, so the mask is what shapes the patch.
uniform float litter_radius = 0.4;
uniform float litter_raggedness = 0.26;

varying vec3 v_local;
varying float v_variant;
varying float v_needles;

void vertex() {
	// VERTEX is in the mesh's own space here and in view space in the fragment
	// shader, so the shape has to be carried across.
	v_local = VERTEX;
	v_variant = INSTANCE_CUSTOM.x;
	v_needles = INSTANCE_CUSTOM.y;
}

float hash(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

void fragment() {
	// The edge wanders with the angle, so no two patches are the same shape.
	float angle = atan(v_local.z, v_local.x);
	float wobble = hash(floor(vec2(angle * 2.6 + v_variant * 47.0, v_variant * 91.0)));
	if (length(v_local.xz) > litter_radius + wobble * litter_raggedness) {
		discard;
	}

	vec3 broadleaf = mix(leaf_color.rgb, leaf_color_b.rgb, v_variant);
	vec3 conifer = mix(needle_color.rgb, needle_color_b.rgb, v_variant);
	ALBEDO = mix(broadleaf, conifer, v_needles);
	ROUGHNESS = 0.95;
	SPECULAR = 0.08;
}
