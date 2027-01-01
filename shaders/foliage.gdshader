shader_type spatial;
render_mode cull_disabled, diffuse_burley, specular_schlick_ggx;

// Trees and bushes, drawn as GPU instances.
//
// Albedo comes from the vertex colours baked out of the Blender models, so one
// material serves every species. INSTANCE_CUSTOM.x adds a per-tree variation,
// which is what stops a forest looking like one tree stamped two thousand
// times.
//
// The sway is driven by the instance's world position, so a gust travels
// across the whole forest instead of every tree wobbling in isolation.

uniform vec3 albedo_tint = vec3(1.0);
uniform float wind_strength : hint_range(0.0, 1.0) = 0.2;
uniform float wind_speed = 1.2;
// How much of the model's height sways; 0 pins the trunk to the ground.
uniform float sway_scale : hint_range(0.0, 1.5) = 0.42;
// Distance at which foliage shrinks away. The chunk is culled beyond this, so
// the fade is what hides the pop.
uniform float draw_distance = 260.0;

varying vec3 v_color;
varying float v_variant;

void vertex() {
	v_variant = INSTANCE_CUSTOM.x;
	vec3 instance_pos = (MODEL_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
	v_color = COLOR.rgb * albedo_tint;

	// The top of the model moves, the base stays planted.
	float height_factor = clamp(VERTEX.y * sway_scale, 0.0, 1.0);
	float phase = instance_pos.x * 0.06 + instance_pos.z * 0.055;
	float gust = sin(TIME * wind_speed + phase) * 0.7
		+ sin(TIME * wind_speed * 2.7 + phase * 1.9) * 0.3;
	vec3 offset = vec3(gust, 0.0, gust * 0.55) * wind_strength * height_factor;
	VERTEX += (inverse(MODEL_MATRIX) * vec4(offset, 0.0)).xyz;

	float dist = distance(instance_pos.xz, CAMERA_POSITION_WORLD.xz);
	float fade = 1.0 - smoothstep(draw_distance * 0.78, draw_distance, dist);
	VERTEX *= fade;
}

void fragment() {
	// Per-tree lightness and a drift towards autumn colours.
	vec3 col = v_color * (0.74 + 0.54 * v_variant);
	col = mix(col, col * vec3(1.22, 0.92, 0.6), (v_variant - 0.5) * 0.8);
	ALBEDO = col;
	ROUGHNESS = 0.92;
	SPECULAR = 0.15;
}
