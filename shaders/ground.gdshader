shader_type spatial;
render_mode cull_back, diffuse_burley, specular_schlick_ggx;

// Terrain ground.
//
// The four ground textures are sampled triplanar so cliffs never stretch, and
// the vertex colour chooses between them. The colour channels are packed by
// WorldTerrain.ground_weights() as a partition of one:
//
//   COLOR.r = dirt, COLOR.g = stone, COLOR.b = sand, grass = 1 - r - g - b
//   COLOR.a = dryness, which moves the grass from lush green to parched yellow
//
// Each texture is multiplied by a *normalisation tint* rather than replaced by
// a flat colour, so the art's own grain survives while the world editor's
// colour pickers still choose the absolute colour. The tint is the wanted
// colour divided by the texture's measured average, computed in GDScript.

uniform sampler2D grass_tex : source_color, filter_nearest, repeat_enable;
uniform sampler2D dirt_tex : source_color, filter_nearest, repeat_enable;
uniform sampler2D stone_tex : source_color, filter_nearest, repeat_enable;
uniform sampler2D sand_tex : source_color, filter_nearest, repeat_enable;

// Multiply a texture's average colour up to the wanted colour. Linear space.
uniform vec3 grass_tint = vec3(1.0);
uniform vec3 grass_tint_dry = vec3(1.0);
uniform vec3 dirt_tint = vec3(1.0);
uniform vec3 stone_tint = vec3(1.0);
uniform vec3 sand_tint = vec3(1.0);

uniform vec4 grass_lush : source_color = vec4(0.34, 0.56, 0.21, 1.0);
uniform vec4 grass_dry : source_color = vec4(0.61, 0.58, 0.31, 1.0);
uniform vec4 dirt_color : source_color = vec4(0.35, 0.26, 0.17, 1.0);
uniform vec4 rock_color : source_color = vec4(0.47, 0.46, 0.44, 1.0);
uniform vec4 sand_color : source_color = vec4(0.84, 0.77, 0.54, 1.0);
uniform vec4 snow_color : source_color = vec4(0.93, 0.95, 0.97, 1.0);

uniform float snow_height = 52.0;
uniform float snow_fade = 5.0;
// World units covered by one texture repeat.
uniform float tile = 2.4;
// Distance at which the texture grain starts and finishes fading to flat
// colour. The textures ship without mipmaps, so fading the grain out is what
// keeps distant ground from shimmering.
uniform float detail_begin = 26.0;
uniform float detail_end = 95.0;

// Close-up breakup. The ground textures are small and tiled every few metres,
// which reads as a grid underfoot; a little procedural grain over the top
// breaks that up without another texture fetch. It fades out well before the
// tiling does, so it never turns into noise on the horizon.
uniform float micro_begin = 12.0;
uniform float micro_end = 38.0;
uniform float micro_strength : hint_range(0.0, 1.0) = 0.5;

varying vec3 wpos;
varying vec3 wnormal;

void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	wnormal = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

// Triplanar fetch: blend the three projections by how much the surface faces
// each axis, so a vertical cliff shows an unstretched top-down texture.
vec3 triplanar(sampler2D tex, vec3 weights, float scale, vec3 offset) {
	vec3 p = wpos / scale + offset;
	return texture(tex, p.zy).rgb * weights.x
		+ texture(tex, p.xz).rgb * weights.y
		+ texture(tex, p.xy).rgb * weights.z;
}

void fragment() {
	vec3 n = normalize(wnormal);
	vec3 w = pow(abs(n), vec3(6.0));
	w /= max(w.x + w.y + w.z, 0.0001);

	// Sample each texture twice at different scales and average. This is the
	// cheapest way to hide the repeat of a 32x32 texture.
	vec3 grass_t = triplanar(grass_tex, w, tile, vec3(0.0)) * 0.6
		+ triplanar(grass_tex, w, tile * 3.7, vec3(0.13, 0.41, 0.29)) * 0.4;
	vec3 dirt_t = triplanar(dirt_tex, w, tile, vec3(0.0)) * 0.6
		+ triplanar(dirt_tex, w, tile * 3.7, vec3(0.29, 0.17, 0.53)) * 0.4;
	vec3 stone_t = triplanar(stone_tex, w, tile, vec3(0.0)) * 0.6
		+ triplanar(stone_tex, w, tile * 3.7, vec3(0.47, 0.23, 0.11)) * 0.4;
	vec3 sand_t = triplanar(sand_tex, w, tile, vec3(0.0)) * 0.6
		+ triplanar(sand_tex, w, tile * 3.7, vec3(0.07, 0.61, 0.37)) * 0.4;

	float w_dirt = COLOR.r;
	float w_stone = COLOR.g;
	float w_sand = COLOR.b;
	float w_grass = max(1.0 - w_dirt - w_stone - w_sand, 0.0);

	vec3 grass_here = mix(grass_lush.rgb, grass_dry.rgb, COLOR.a);
	vec3 grass_grain = mix(grass_tint, grass_tint_dry, COLOR.a);

	vec3 blended = grass_t * grass_grain * w_grass
		+ dirt_t * dirt_tint * w_dirt
		+ stone_t * stone_tint * w_stone
		+ sand_t * sand_tint * w_sand;
	vec3 untextured = grass_here * w_grass + dirt_color.rgb * w_dirt
		+ rock_color.rgb * w_stone + sand_color.rgb * w_sand;

	float view_dist = distance(wpos, CAMERA_POSITION_WORLD);
	float detail = 1.0 - smoothstep(detail_begin, detail_end, view_dist);
	ALBEDO = mix(untextured, blended, detail);

	// Snow settles on high ground, but only where it can lie: ledges and
	// plateaus, not the cliff faces it would slide off.
	float drift = sin(wpos.x * 0.21) * 1.6 + cos(wpos.z * 0.19) * 1.6
		+ sin(wpos.x * 0.047 + wpos.z * 0.061) * 4.0;
	float snow = smoothstep(snow_height - snow_fade, snow_height + snow_fade, wpos.y + drift);
	snow *= smoothstep(0.42, 0.72, n.y);
	// Broad, soft shading across the snow so a large field of it is not one flat
	// sheet of white.
	float snow_shade = 0.9 + 0.1 * sin(wpos.x * 0.031 + wpos.z * 0.043);
	ALBEDO = mix(ALBEDO, snow_color.rgb * snow_shade, snow);

	float rough = w_grass * 1.0 + w_dirt * 1.0 + w_stone * 0.92 + w_sand * 0.95;
	// Snow is rough and barely specular. Left shiny it mirrors the sky, and a
	// whole mountainside clips to white.
	ROUGHNESS = mix(rough, 0.82, snow);
	SPECULAR = mix(0.35, 0.14, snow);

	// Grain, close in only. Two cheap waves at unrelated scales so the breakup
	// does not line up with the texels it is hiding; in view space, because
	// NORMAL is in view space by the time a fragment shader sees it.
	float micro = 1.0 - smoothstep(micro_begin, micro_end, view_dist);
	if (micro > 0.002) {
		vec3 grain = vec3(
			sin(wpos.x * 1.63) + sin(wpos.z * 2.31),
			0.0,
			sin(wpos.z * 1.91) + sin(wpos.x * 2.87)
		) * (micro * micro_strength * 0.05);
		NORMAL = normalize(NORMAL + (VIEW_MATRIX * vec4(grain, 0.0)).xyz);
		ROUGHNESS = clamp(
			ROUGHNESS + sin(wpos.x * 3.07 + wpos.z * 2.69) * 0.07 * micro * micro_strength,
			0.0, 1.0
		);
	}
}
