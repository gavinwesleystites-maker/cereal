class_name WorldMaterials
extends RefCounted

## Builds every material a world needs, from its [WorldSettings].
##
## This is the one place that knows how the shaders are wired up, so a world can
## be regenerated with new colours or a different snow line simply by asking for
## a fresh set of materials.
##
## The ground shader multiplies each texture by a normalisation tint instead of
## replacing it with a flat colour. The tint is the wanted colour divided by the
## texture's own average, measured here, which is what lets the world editor's
## colour pickers choose an absolute colour while the art keeps its grain.

const GROUND_SHADER: Shader = preload("res://shaders/ground.gdshader")
const GRASS_SHADER: Shader = preload("res://shaders/grass.gdshader")
const LITTER_SHADER: Shader = preload("res://shaders/litter.gdshader")
const FOLIAGE_SHADER: Shader = preload("res://shaders/foliage.gdshader")
const WATER_SHADER: Shader = preload("res://shaders/water.gdshader")

const TEX_GRASS := "res://textures/ground/grass.png"
const TEX_DIRT := "res://textures/ground/dirt.png"
const TEX_STONE := "res://textures/ground/stone.png"
const TEX_SAND := "res://textures/ground/sand.png"

## How much of a tree's height is free to sway. Trees are over five units tall
## so their trunk stays planted; a bush is barely one unit and sways as a whole.
const TREE_SWAY_SCALE := 0.34
const BUSH_SWAY_SCALE := 1.0

static var _mean_cache: Dictionary = {}


static func ground(settings: WorldSettings) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = GROUND_SHADER
	mat.set_shader_parameter("grass_tex", load(TEX_GRASS))
	mat.set_shader_parameter("dirt_tex", load(TEX_DIRT))
	mat.set_shader_parameter("stone_tex", load(TEX_STONE))
	mat.set_shader_parameter("sand_tex", load(TEX_SAND))

	var grass_mean := _mean_linear(TEX_GRASS)
	# Keep the grass texture's pixel grain, but bring its overall value down
	# slightly so the ground reads as a deeper, less washed-out green.
	mat.set_shader_parameter("grass_tint", _tint(settings.grass_lush, grass_mean) * 0.55)
	mat.set_shader_parameter("grass_tint_dry", _tint(settings.grass_dry, grass_mean) * 0.55)
	mat.set_shader_parameter("dirt_tint", _tint(settings.dirt, _mean_linear(TEX_DIRT)))
	mat.set_shader_parameter("stone_tint", _tint(settings.rock, _mean_linear(TEX_STONE)))
	mat.set_shader_parameter("sand_tint", _tint(settings.sand, _mean_linear(TEX_SAND)))

	mat.set_shader_parameter("grass_lush", settings.grass_lush)
	mat.set_shader_parameter("grass_dry", settings.grass_dry)
	mat.set_shader_parameter("dirt_color", settings.dirt)
	mat.set_shader_parameter("rock_color", settings.rock)
	mat.set_shader_parameter("sand_color", settings.sand)
	mat.set_shader_parameter("snow_color", settings.snow)
	mat.set_shader_parameter("snow_height", settings.snow_line)
	# Start the texture grain fading before the fog thickens, so there is never
	# a band where the ground is both untextured and clearly visible.
	mat.set_shader_parameter("detail_begin", 30.0)
	mat.set_shader_parameter("detail_end", 110.0)
	return mat


static func grass(settings: WorldSettings, card_mode := false) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = GRASS_SHADER
	# Keep the tufts in the same family as the ground they stand on. Tipped
	# brighter than the terrain they read as separate objects stuck in it.
	mat.set_shader_parameter("base_color", settings.grass_lush.darkened(0.42))
	mat.set_shader_parameter("tip_color", settings.grass_lush.lightened(0.02))
	mat.set_shader_parameter("dry_base_color", settings.grass_dry.darkened(0.4))
	mat.set_shader_parameter("dry_tip_color", settings.grass_dry)
	mat.set_shader_parameter("draw_distance", settings.grass_draw_distance)
	mat.set_shader_parameter("card_mode", card_mode)
	return mat


## Leaf and needle litter, coloured from the world's own palette so a fallen
## leaf matches the earth it falls on.
static func litter(settings: WorldSettings) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = LITTER_SHADER
	mat.set_shader_parameter("leaf_color", settings.grass_dry.darkened(0.25))
	mat.set_shader_parameter("leaf_color_b", settings.dirt.lightened(0.18))
	mat.set_shader_parameter("needle_color", settings.dirt.darkened(0.12))
	mat.set_shader_parameter("needle_color_b", settings.grass_dry.darkened(0.62))
	return mat


## A pre-rendered tree on a card, for the far half of a wood.
##
## Alpha scissor rather than blended transparency: distant trees then stay in
## the opaque pass, where they write depth and never sort against each other or
## against the grass standing under them.
static func billboard(texture: Texture2D) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_texture = texture
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	mat.billboard_keep_scale = true
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
	mat.alpha_scissor_threshold = 0.45
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.roughness = 1.0
	mat.metallic_specular = 0.12
	return mat


static func foliage(settings: WorldSettings, sway_scale: float) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = FOLIAGE_SHADER
	var tint := settings.foliage_tint
	mat.set_shader_parameter("albedo_tint", Vector3(tint.r, tint.g, tint.b))
	mat.set_shader_parameter("sway_scale", sway_scale)
	mat.set_shader_parameter("draw_distance", settings.tree_draw_distance)
	return mat


static func rock() -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.roughness = 0.95
	# Barely any specular, so boulders do not catch a highlight that makes them
	# read as polished.
	mat.metallic_specular = 0.2
	return mat


static func water(settings: WorldSettings) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = WATER_SHADER
	mat.set_shader_parameter("shallow_color", settings.water_shallow)
	mat.set_shader_parameter("deep_color", settings.water_deep)
	mat.set_shader_parameter("foam_color", settings.foam)
	# A world with more roughness dialled in gets a livelier sea, so choppy
	# terrain and calm terrain do not look identical from the shore.
	mat.set_shader_parameter("wave_scale", 0.8 + settings.hill_height * 0.02)
	return mat


## The average colour of a texture, in linear space. Sampled on a coarse grid
## because these are 32x32 images and an exact average buys nothing.
static func _mean_linear(path: String) -> Color:
	if _mean_cache.has(path):
		return _mean_cache[path]
	var tex: Texture2D = load(path)
	var mean := Color(0.5, 0.5, 0.5)
	if tex != null:
		var image := tex.get_image()
		if image != null:
			if image.is_compressed():
				image.decompress()
			var step_x := maxi(1, int(image.get_width() / 16.0))
			var step_y := maxi(1, int(image.get_height() / 16.0))
			var total := Vector3.ZERO
			var count := 0
			for y in range(0, image.get_height(), step_y):
				for x in range(0, image.get_width(), step_x):
					var c := image.get_pixel(x, y)
					total += Vector3(c.r, c.g, c.b)
					count += 1
			if count > 0:
				var avg := total / float(count)
				mean = Color(avg.x, avg.y, avg.z).srgb_to_linear()
	_mean_cache[path] = mean
	return mean


## The multiplier that lifts a texture's average colour up to the wanted colour.
static func _tint(desired: Color, mean_linear: Color) -> Vector3:
	var target := desired.srgb_to_linear()
	return Vector3(
		target.r / maxf(mean_linear.r, 0.03),
		target.g / maxf(mean_linear.g, 0.03),
		target.b / maxf(mean_linear.b, 0.03)
	)
