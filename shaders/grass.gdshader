shader_type spatial;
render_mode cull_disabled, diffuse_burley, specular_schlick_ggx;

// Instanced grass.
//
// One material draws both halves of the field:
//
//   card_mode off - a clump of bent blades, as real geometry, up close
//   card_mode on  - a flat card turned to face the camera, further out
//
// UV.y runs 0 at the root to 1 at the tip of a clump. The card's quad is built
// the other way up, because it shares its UVs with the tree billboards, where
// the image's top row has to land at the top of the card.
//
// Per-instance values come from the MultiMesh custom data. INSTANCE_CUSTOM.x
// varies each tuft for lightness and hue, .y carries the local dryness, and .z
// carries a broad regional shade. That third one is what stops a valley being
// one flat green: tufts a few units apart share a shade and neighbouring
// meadows differ, without a second material or a second draw.

uniform vec4 base_color : source_color = vec4(0.19, 0.36, 0.11, 1.0);
uniform vec4 tip_color : source_color = vec4(0.55, 0.74, 0.30, 1.0);
uniform vec4 dry_base_color : source_color = vec4(0.42, 0.35, 0.16, 1.0);
uniform vec4 dry_tip_color : source_color = vec4(0.76, 0.68, 0.34, 1.0);

// The two ends of the regional shade range: cooler and darker at one end,
// warmer and yellower at the other. Wide enough that neighbouring meadows are
// visibly different greens rather than a uniform field.
uniform vec3 shade_cool = vec3(0.7, 1.02, 0.88);
uniform vec3 shade_warm = vec3(1.32, 1.02, 0.6);

uniform float wind_strength : hint_range(0.0, 1.0) = 0.035;
uniform float wind_speed = 1.9;
uniform float wind_direction = 0.6;
// Beyond this the tuft shrinks into the ground and the layer is culled.
uniform float draw_distance = 80.0;
uniform bool card_mode = false;

varying float v_height;
varying float v_variant;
varying float v_dryness;
varying float v_shade;

void vertex() {
	float height = card_mode ? 1.0 - UV.y : UV.y;
	v_height = height;
	v_variant = INSTANCE_CUSTOM.x;
	v_dryness = INSTANCE_CUSTOM.y;
	v_shade = INSTANCE_CUSTOM.z;
	vec3 root = (MODEL_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz;

	if (card_mode) {
		// Turn the card upright about its own root so it faces the camera. Only
		// the far half of the field does this: up close the clump is real
		// geometry, and a card that spun with the player would flatten it.
		//
		// The angle comes from the card's own facing direction rather than from
		// the matrix's components, so it cannot come out mirrored.
		vec3 to_camera = CAMERA_POSITION_WORLD - root;
		float flat_length = length(to_camera.xz);
		if (flat_length > 0.001) {
			vec2 facing = normalize((MODEL_MATRIX * vec4(0.0, 0.0, 1.0, 0.0)).xz);
			vec2 towards = to_camera.xz / flat_length;
			float angle = atan(
				facing.y * towards.x - facing.x * towards.y,
				dot(facing, towards)
			);
			vec3 world_vertex = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
			vec2 offset = world_vertex.xz - root.xz;
			world_vertex.xz = root.xz + mat2(
				vec2(cos(angle), -sin(angle)), vec2(sin(angle), cos(angle))
			) * offset;
			VERTEX = (inverse(MODEL_MATRIX) * vec4(world_vertex, 1.0)).xyz;
		}
	}

	// Quadratic so the root stays planted and the tip does the travelling.
	float bend = height * height;
	float phase = root.x * 0.42 + root.z * 0.37;
	float wave = sin(TIME * wind_speed + phase) + 0.42 * sin(TIME * wind_speed * 2.6 + phase * 1.7);
	vec2 dir = vec2(cos(wind_direction), sin(wind_direction));
	vec3 sway = vec3(dir.x * wave, -abs(wave) * 0.28, dir.y * wave) * wind_strength * bend;
	VERTEX += (inverse(MODEL_MATRIX) * vec4(sway, 0.0)).xyz;

	float dist = distance(root.xz, CAMERA_POSITION_WORLD.xz);
	// Shrinking toward the root is what removes the tuft at the draw distance,
	// so no ring of grass ever pops out of existence.
	float fade = 1.0 - smoothstep(draw_distance * 0.72, draw_distance, dist);
	VERTEX *= fade;
}

void fragment() {
	if (card_mode) {
		// Cut the card into thin pointed blades of uneven height.
		float x = UV.x * 22.0;
		float tall = 0.45 + 0.55 * fract(sin(floor(x) * 91.7 + v_variant * 17.0) * 437.5);
		if (v_height > tall * (1.0 - abs(fract(x) - 0.5) * 1.5)) {
			discard;
		}
	}
	// Dryness parches the whole tuft, root included. Drying only the tip left
	// grass standing in a desert looking lush where it met the sand.
	vec3 root_col = mix(base_color.rgb, dry_base_color.rgb, v_dryness);
	vec3 tip_col = mix(tip_color.rgb, dry_tip_color.rgb, v_dryness);
	vec3 col = mix(root_col, tip_col, v_height);
	// Shift each tuft a little in both lightness and hue, but not so much that
	// some read as a different plant to their neighbours.
	col *= 0.78 + 0.44 * v_variant;
	col = mix(col, col * vec3(1.14, 1.0, 0.76), (v_variant - 0.5) * 0.9);
	// The broad regional shade, so a whole field is not one flat green.
	col *= mix(shade_cool, shade_warm, v_shade);
	// A touch of occlusion at the root makes the field read as dense.
	col *= mix(0.58, 1.0, v_height);
	ALBEDO = col;
	ROUGHNESS = 0.95;
	SPECULAR = 0.1;
}
