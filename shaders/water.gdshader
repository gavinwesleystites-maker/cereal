shader_type spatial;
render_mode cull_disabled, blend_mix, depth_draw_never, diffuse_burley;

// Water surface.
//
// One large plane follows the player, so the sea is continuous no matter how
// far they walk. Three Gerstner waves displace it in the vertex stage, which
// gives real overhanging crests rather than the sliding ripples of a sin wave.
// The waves are a function of world position, so the plane can be moved to
// follow the player without the surface appearing to slide underneath them.
//
// Colour and foam come from how much water is between the surface and the
// ground behind it, read out of the depth buffer.

uniform sampler2D depth_tex : hint_depth_texture, filter_nearest;

uniform vec4 shallow_color : source_color = vec4(0.24, 0.58, 0.68, 1.0);
uniform vec4 deep_color : source_color = vec4(0.04, 0.17, 0.28, 1.0);
uniform vec4 foam_color : source_color = vec4(0.86, 0.95, 0.97, 1.0);

// xy = travel direction, z = steepness, w = wavelength in world units.
uniform vec4 wave_a = vec4(1.0, 0.25, 0.15, 15.0);
uniform vec4 wave_b = vec4(0.65, -0.76, 0.11, 8.5);
uniform vec4 wave_c = vec4(-0.35, 0.94, 0.08, 5.0);
uniform float wave_speed = 1.0;
uniform float wave_scale = 1.0;

// Distance over which the water colours up from shore colour to deep colour.
uniform float shore_fade = 4.5;
uniform float foam_width = 0.8;
uniform float opacity_shallow = 0.68;
uniform float opacity_deep = 0.94;
// Frequency of the fine ripples that break up the Gerstner triangles. They are
// metres across, which is right beside the water but aliases into a visible
// lattice when the surface is seen from a map camera hundreds of units away, so
// a distant viewer can slow them down.
uniform float ripple_scale = 1.6;

varying vec3 v_normal_world;
varying vec3 v_world;
varying float v_crest;

void gerstner(vec4 wave, vec3 p, inout vec3 offset, inout vec3 tangent, inout vec3 binormal) {
	float wavelength = max(wave.w, 0.1);
	float k = TAU / wavelength;
	float steep = wave.z / k;
	vec2 dir = normalize(wave.xy);
	float f = k * (dot(dir, p.xz) - sqrt(9.8 / k) * TIME * wave_speed);
	float sinf = sin(f);
	float cosf = cos(f);
	offset += vec3(dir.x * steep * cosf, steep * sinf, dir.y * steep * cosf);
	tangent += vec3(-dir.x * dir.x * wave.z * sinf, dir.x * wave.z * cosf, -dir.x * dir.y * wave.z * sinf);
	binormal += vec3(-dir.x * dir.y * wave.z * sinf, dir.y * wave.z * cosf, -dir.y * dir.y * wave.z * sinf);
}

void vertex() {
	vec3 p = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec3 offset = vec3(0.0);
	vec3 tangent = vec3(1.0, 0.0, 0.0);
	vec3 binormal = vec3(0.0, 0.0, 1.0);
	gerstner(wave_a, p, offset, tangent, binormal);
	gerstner(wave_b, p, offset, tangent, binormal);
	gerstner(wave_c, p, offset, tangent, binormal);

	offset *= wave_scale;
	VERTEX += (inverse(MODEL_MATRIX) * vec4(offset, 0.0)).xyz;
	v_crest = offset.y;
	v_world = p + offset;
	// The plane is never rotated, so the model-space normal is already world
	// space and the fragment stage can perturb it directly.
	v_normal_world = normalize(cross(binormal, tangent));
}

void fragment() {
	// Fine ripples to break up the Gerstner triangles.
	vec2 rp = v_world.xz * ripple_scale;
	float rx = sin(rp.x + TIME * 1.7) * cos(rp.y * 1.3 - TIME * 1.1);
	float rz = cos(rp.x * 1.1 - TIME * 1.5) * sin(rp.y + TIME * 1.9);
	vec3 n = normalize(v_normal_world + vec3(rx, 0.0, rz) * 0.14);
	NORMAL = normalize((VIEW_MATRIX * vec4(n, 0.0)).xyz);

	// How deep the water is at this pixel, from the opaque depth buffer.
	//
	// INV_PROJECTION_MATRIX takes the screen position back to view space, which
	// is where VERTEX lives at this stage, so the two subtract directly. Sending
	// the reconstructed point on to world space first - which is what
	// VIEW_MATRIX does - compares a view distance against a world height, and
	// the "depth" that comes out follows whichever way the camera happens to be
	// facing rather than the water. It looked right only because the camera
	// normally looks near enough along the world's own axes for the two to
	// roughly agree.
	float raw_depth = texture(depth_tex, SCREEN_UV).r;
	vec4 upos = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, raw_depth, 1.0);
	vec3 scene_view = upos.xyz / upos.w;
	// The view looks down -Z, so the further away the surface behind is, the more
	// negative its view depth.
	float depth = max(VERTEX.z - scene_view.z, 0.0);

	float deep = smoothstep(0.25, shore_fade, depth);
	ALBEDO = mix(shallow_color.rgb, deep_color.rgb, deep);

	// Foam lines the shore and caps the highest crests.
	float foam = 1.0 - smoothstep(0.0, foam_width, depth);
	foam = max(foam, smoothstep(0.34, 0.62, v_crest / max(wave_scale, 0.05)));
	ALBEDO = mix(ALBEDO, foam_color.rgb, foam);

	ALPHA = mix(opacity_shallow, opacity_deep, deep);
	ALPHA = max(ALPHA, foam * 0.92);
	ROUGHNESS = 0.06;
	METALLIC = 0.0;
	SPECULAR = 0.6;
}
