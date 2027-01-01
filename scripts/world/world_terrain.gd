class_name WorldTerrain
extends RefCounted

## The shape of the land, as pure continuous functions of (x, z).
##
## This class holds the single source of truth for terrain: the same (x, z)
## always returns the same height for a given seed, no matter which order the
## chunks around the player are built in. Everything else - the mesh, the
## collision heightmap, the map view, where trees may grow - reads from here.
##
## Water sits at [member water_level]; anything carved below it is underwater.
##
## Noise layout: one [FastNoiseLite] instance is reused for every layer, with a
## fixed offset per layer so the layers come out uncorrelated. That keeps the
## cost at one sampler instead of fifteen.

## Offset, in noise units, that separates one layer from the next.
const _LAYER_STRIDE := 37.1

## Standard deviation of a remapped Perlin layer, measured empirically.
## Remapped Perlin is bell-shaped rather than uniform, so a naive threshold of
## "0.7" covers 10% of the world, not 30%. Converting the dials through the
## normal quantile makes them behave like the fraction of the world they say
## they are, which is what the world editor sliders promise.
const _NOISE_SIGMA := 0.16

# Layer indices. Any whole number works as long as they all differ.
const _L_HILLS := 1
const _L_ROUGH := 2
const _L_WARP_X := 3
const _L_WARP_Z := 4
const _L_MOUNTAIN_MASK := 5
const _L_RIDGE := 6
const _L_PEAK_DETAIL := 7
const _L_LAKE := 8
const _L_RIVER_MEANDER_X := 9
const _L_RIVER_MEANDER_Z := 10
const _L_RIVER := 11
const _L_STREAM := 12
const _L_FOREST := 13
const _L_TEMPERATURE := 14
const _L_MOISTURE := 15
const _L_GROUND_VARY := 16
const _L_GRASS_PATCH := 17
const _L_GRASS_CLUMP := 18
const _L_STAND := 19
const _L_GRASS_SHADE := 20
const _L_RIDGE_WARP_X := 21
const _L_RIDGE_WARP_Z := 22

## Radius of the rounded corner at the ridge fold. Small enough that a crest is
## still a crest, large enough that it is a curve rather than a corner.
const _RIDGE_ROUND := 0.03
## Where the folded ridge is levelled off on the flat side, so the flanks ease
## into the valley floor instead of arriving with a kink.
const _RIDGE_FLOOR := 0.12

var settings: WorldSettings
var world_seed: int
var water_level: float

var _noise := FastNoiseLite.new()

# Thresholds derived from the coverage dials at construction. Derived once
# rather than per sample, so the hot path stays a single compare.
var _mountain_threshold: float
var _lake_threshold: float
var _forest_threshold: float


func _init(world_settings: WorldSettings) -> void:
	settings = world_settings
	world_seed = settings.world_seed if settings.world_seed != 0 else 1
	water_level = settings.water_level
	_noise.seed = world_seed
	_noise.noise_type = FastNoiseLite.TYPE_PERLIN
	_noise.fractal_type = FastNoiseLite.FRACTAL_NONE
	# The frequency scaling is applied per layer in nz(), so leave this at 1.
	_noise.frequency = 1.0
	_mountain_threshold = _coverage_threshold(settings.mountain_amount)
	_lake_threshold = _coverage_threshold(settings.lake_amount)
	_forest_threshold = _coverage_threshold(settings.forest_amount)


## The noise level that leaves [param amount] of the world above it.
static func _coverage_threshold(amount: float) -> float:
	if amount <= 0.001:
		return 2.0
	if amount >= 0.999:
		return -1.0
	return clampf(0.5 + _NOISE_SIGMA * _probit(1.0 - amount), -1.0, 2.0)


## Acklam's inverse normal CDF, |error| < 1.2e-9. Only runs while setting a
## world up, never per sample.
static func _probit(p: float) -> float:
	const A: Array[float] = [
		-3.969683028665376e+01, 2.209460984245205e+02, -2.759285104469687e+02,
		1.383577518672690e+02, -3.066479806614716e+01, 2.506628277459239e+00,
	]
	const B: Array[float] = [
		-5.447609879822406e+01, 1.615858368580409e+02, -1.556989798598866e+02,
		6.680131188771972e+01, -1.328068155288572e+01,
	]
	const C: Array[float] = [
		-7.784894002430293e-03, -3.223964580411365e-01, -2.400758277161838e+00,
		-2.549732539343734e+00, 4.374664141464968e+00, 2.938163982698783e+00,
	]
	const D: Array[float] = [
		7.784695709041462e-03, 3.224671290700398e-01, 2.445134137142996e+00,
		3.754408661907416e+00,
	]
	var q := clampf(p, 1e-9, 1.0 - 1e-9)
	if q < 0.02425:
		var r := sqrt(-2.0 * log(q))
		return (((((C[0] * r + C[1]) * r + C[2]) * r + C[3]) * r + C[4]) * r + C[5]) / ((((D[0] * r + D[1]) * r + D[2]) * r + D[3]) * r + 1.0)
	if q <= 1.0 - 0.02425:
		var s := q - 0.5
		var t := s * s
		return (((((A[0] * t + A[1]) * t + A[2]) * t + A[3]) * t + A[4]) * t + A[5]) * s / (((((B[0] * t + B[1]) * t + B[2]) * t + B[3]) * t + B[4]) * t + 1.0)
	var u := sqrt(-2.0 * log(1.0 - q))
	return -(((((C[0] * u + C[1]) * u + C[2]) * u + C[3]) * u + C[4]) * u + C[5]) / ((((D[0] * u + D[1]) * u + D[2]) * u + D[3]) * u + 1.0)



## One noise layer, remapped to 0..1. Smaller [param s] means larger features.
func nz(x: float, z: float, s: float, layer: int) -> float:
	var offset := layer * _LAYER_STRIDE
	return _noise.get_noise_2d(x * s + offset, z * s + offset) * 0.5 + 0.5


# --- climate ----------------------------------------------------------------
## How far the raw climate noise is stretched away from its average. Remapped
## Perlin clusters near 0.5, so without this every world would be uniformly
## temperate and neither deserts nor tundra would ever appear.
const _CLIMATE_GAIN := 2.6


## Stretches a noise sample so climate extremes happen, then shifts it by the
## world's dial: 0.5 leaves the region as generated, 1 pushes it hot or wet.
static func _climate(raw: float, bias: float) -> float:
	var widened := clampf(0.5 + (raw - 0.5) * _CLIMATE_GAIN, 0.0, 1.0)
	return clampf(lerpf(widened, bias, 0.5), 0.0, 1.0)


## 0 = frozen, 0.5 = temperate, 1 = scorched. Drives sand, dry grass and snow.
func temperature(x: float, z: float) -> float:
	return _climate(nz(x, z, 0.00035, _L_TEMPERATURE), settings.temperature_bias)


## 0 = barren, 1 = sodden. Drives forest density and grass colour.
## Climate is correlated on purpose: hot ground tends to be dry ground, which
## is what lets deserts and rainforests form as regions you can walk across,
## instead of random specks where two independent fields happen to line up.
func moisture(x: float, z: float) -> float:
	var raw := lerpf(nz(x, z, 0.00042, _L_MOISTURE), 1.0 - temperature(x, z), 0.45)
	return _climate(raw, settings.moisture_bias)


## How parched the ground is, 0 lush to 1 desert. Handed to the ground shader
## in the vertex colour's alpha channel to tint the grass texture.
func dryness(x: float, z: float) -> float:
	var hot := smoothstep(0.35, 0.75, temperature(x, z))
	var dry := 1.0 - smoothstep(0.28, 0.7, moisture(x, z))
	return clampf(hot * dry, 0.0, 1.0)


# --- terrain ----------------------------------------------------------------
## Ground height in world units. Below [member water_level] is underwater.
func height(x: float, z: float) -> float:
	var h := 3.0 + (nz(x, z, 0.006, _L_HILLS) - 0.5) * 2.0 * settings.hill_height
	h += (nz(x, z, 0.028, _L_ROUGH) - 0.5) * 3.2

	# Mountains: a mask decides where a range exists, a ridge profile gives it
	# a spine, and the mask is warped so the range edge is not a smooth blob.
	var mask := mountain_mask(x, z)
	# Ridged noise. Folding the range about its middle makes crests, but a plain
	# abs() leaves a corner at the fold and a pow() on top of it turns that into
	# the razor crease you see running along a ridgeline. A soft absolute rounds
	# the corner off, and the gentler exponent keeps the flanks convex, so peaks
	# read as eroded rock rather than as folded paper.
	#
	# The ridge is also warped, by the same kind of offset the mask uses, so the
	# spine wanders instead of following one noise field's grain.
	var ridge_warp := Vector2(
		(nz(x, z, 0.0021, _L_RIDGE_WARP_X) - 0.5) * 90.0,
		(nz(x, z, 0.0021, _L_RIDGE_WARP_Z) - 0.5) * 90.0
	)
	var folded := nz(x + ridge_warp.x, z + ridge_warp.y, 0.0055, _L_RIDGE) * 2.0 - 1.0
	var soft_fold := sqrt(folded * folded + _RIDGE_ROUND)
	var ridged := clampf(1.0 - (soft_fold - _RIDGE_FLOOR) / (1.0 - _RIDGE_FLOOR), 0.0, 1.0)
	var peaks := mask * pow(ridged, 1.7) * settings.mountain_height
	# Detail that scales with the range, so a tall peak is rough and a foothill
	# is not, and never enough of it to break the surface into facets.
	peaks += mask * (nz(x + ridge_warp.x, z + ridge_warp.y, 0.019, _L_PEAK_DETAIL) - 0.5) * 22.0 * mask
	h += maxf(peaks, 0.0)

	# Lakes: broad, shallow bowls, but never on top of a mountain range.
	var lake := smoothstep(_lake_threshold, _lake_threshold + 0.12, nz(x, z, 0.004, _L_LAKE))
	h = lerpf(h, water_level - 7.0, lake * (1.0 - mask))

	# Rivers and streams: wander the sample point, then carve a narrow channel
	# where the wandered coordinate crosses the middle of the noise.
	var wx := x + (nz(x, z, 0.012, _L_RIVER_MEANDER_X) - 0.5) * 60.0
	var wz := z + (nz(x, z, 0.012, _L_RIVER_MEANDER_Z) - 0.5) * 60.0
	var open := 1.0 - smoothstep(0.1, 0.6, mask)

	var r := absf(nz(wx, wz, 0.0022, _L_RIVER) - 0.5)
	var rw := settings.river_width
	h = lerpf(h, minf(h, water_level + 1.5), (1.0 - smoothstep(rw * 0.6, rw * 2.8, r)) * open)
	h = lerpf(h, water_level - 3.0, (1.0 - smoothstep(rw * 0.4, rw, r)) * open)

	var s := absf(nz(wx, wz, 0.006, _L_STREAM) - 0.5)
	var sw := settings.stream_width
	h = lerpf(h, minf(h, water_level - 1.2), (1.0 - smoothstep(sw * 0.2, sw, s)) * open)
	return h


## 0 outside the mountain ranges, 1 deep inside one.
func mountain_mask(x: float, z: float) -> float:
	var warp := Vector2(
		(nz(x, z, 0.0016, _L_WARP_X) - 0.5) * 240.0,
		(nz(x, z, 0.0016, _L_WARP_Z) - 0.5) * 240.0
	)
	return smoothstep(_mountain_threshold, _mountain_threshold + 0.18, nz(x + warp.x, z + warp.y, 0.0017, _L_MOUNTAIN_MASK))


## Like [method mountain_mask], but also high within about 110 units of a range,
## so foothills get the big stones too.
func mountain_nearness(x: float, z: float) -> float:
	var near := mountain_mask(x, z)
	for offset: Vector2 in [Vector2(110, 0), Vector2(-110, 0), Vector2(0, 110), Vector2(0, -110)]:
		near = maxf(near, mountain_mask(x + offset.x, z + offset.y) * 0.8)
	return near


## How well grass grows here, 0 barely to 1 thick and tall.
func fertility(x: float, z: float, h: float, slope_value: float) -> float:
	var wet := clampf((moisture(x, z) - 0.2) * 1.5, 0.0, 1.0)
	var mild := clampf(1.0 - absf(temperature(x, z) - 0.52) * 2.2, 0.0, 1.0)
	var f := 0.15 + wet * 0.55 + mild * 0.3
	f *= 1.0 - dryness(x, z) * 0.75
	f *= 1.0 - smoothstep(0.25, 0.9, slope_value) * 0.55
	f *= 1.0 - smoothstep(settings.snow_line * 0.4, settings.snow_line * 0.8, h) * 0.8
	# Damp banks grow well.
	f += (1.0 - smoothstep(1.0, 6.0, h - water_level)) * 0.18
	# Broad meadows and bare patches, then finer clumping inside them.
	f += (nz(x, z, 0.028, _L_GRASS_PATCH) - 0.5) * 1.1
	f += (nz(x, z, 0.11, _L_GRASS_CLUMP) - 0.5) * 0.4
	return clampf(f, 0.0, 1.0)


## Which shade of green a patch of grass takes, 0 cool and dark to 1 warm and
## yellow. Much broader than the clumping in [method fertility], so a valley
## reads as a colour of its own rather than the whole world being one green.
func grass_shade(x: float, z: float) -> float:
	return nz(x, z, 0.011, _L_GRASS_SHADE)


## Which tree grows at a point. Species gather in stands rather than mixing
## evenly, with a few strays.
func tree_species(x: float, z: float, h: float, rng: RandomNumberGenerator) -> String:
	var dry := dryness(x, z)
	# Bare skeletons belong to ground that is already parched. A healthy wood
	# keeps the odd standing snag, but only the odd one: at five per cent, which
	# is what this used to be, a green forest read as a dying one.
	if rng.randf() < 0.012 + 0.75 * smoothstep(0.32, 0.72, dry):
		return "dead_oak" if rng.randf() < 0.55 else "dead_snag"
	var stand := nz(x, z, 0.012, _L_STAND)
	if rng.randf() < 0.14:
		stand = rng.randf()
	if grows_conifers(x, z):
		return "spruce" if stand < 0.5 else "pine"
	if h < water_level + 4.0 and moisture(x, z) > 0.45:
		return "willow"
	if stand < 0.36:
		return "birch"
	if stand < 0.45:
		return "aspen"
	if stand < 0.54:
		return "oak"
	if stand < 0.62:
		return "broadleaf"
	return "maple" if stand > 0.68 else "oak"


func bush_species(x: float, z: float, rng: RandomNumberGenerator) -> String:
	if rng.randf() < 0.05 + 0.85 * smoothstep(0.2, 0.6, dryness(x, z)):
		return "bush_dead"
	var roll := rng.randf()
	if roll < 0.2:
		return "bush_red"
	if roll < 0.34 or (temperature(x, z) < 0.4 and roll < 0.5):
		return "bush_blue"
	return "bush_plain"


## Gradient magnitude of the height field, in units of rise per unit of run.
## 0 is flat, 1 is a 45 degree slope, above 2 is a cliff.
func slope(x: float, z: float, probe := 2.0) -> float:
	var dx := height(x + probe, z) - height(x - probe, z)
	var dz := height(x, z + probe) - height(x, z - probe)
	return Vector2(dx, dz).length() / (2.0 * probe)


func is_underwater(x: float, z: float) -> bool:
	return height(x, z) < water_level


# --- where things may grow --------------------------------------------------
## Land the player can walk on: above the water line and not a cliff face.
func is_walkable(x: float, z: float) -> bool:
	return height(x, z) > water_level + 0.6 and slope(x, z) < 1.6


func is_forest(x: float, z: float) -> bool:
	if temperature(x, z) < 0.14:
		# Too cold for a canopy; these become open, rocky tundra.
		return false
	# The moisture offset shifts the tree line without changing the world-wide
	# coverage, so wet regions thicken into forest and dry ones open out.
	var sample := nz(x, z, 0.008, _L_FOREST) + (moisture(x, z) - 0.5) * 0.2
	return sample > _forest_threshold


## Tree chance per scatter point, blending forest, plains and desert rules.
func tree_chance(x: float, z: float) -> float:
	var base := settings.forest_tree_density if is_forest(x, z) else settings.plains_tree_density
	# Deserts are nearly bare, cold ground thins out, high ground too.
	base *= 1.0 - dryness(x, z) * 0.92
	base *= smoothstep(0.05, 0.3, temperature(x, z)) * 0.7 + 0.3
	var h := height(x, z)
	if h > settings.snow_line * 0.8:
		base *= 1.0 - smoothstep(settings.snow_line * 0.8, settings.snow_line * 1.05, h)
	return clampf(base, 0.0, 1.0)


## True on high, cold ground, which grows pines instead of leafy trees.
func grows_conifers(x: float, z: float) -> bool:
	return height(x, z) > settings.snow_line * 0.42 or temperature(x, z) < 0.42


## Where bushes and flowers may grow: gentle ground with some moisture.
func shrub_chance(x: float, z: float) -> float:
	var h := height(x, z)
	if h < water_level + 1.0 or h > settings.snow_line:
		return 0.0
	return clampf(settings.bush_density * (0.35 + moisture(x, z)), 0.0, 1.0)


# --- ground colour ----------------------------------------------------------
## Packs the ground shader's blend weights into one vertex colour:
## [code]r[/code] = dirt, [code]g[/code] = stone, [code]b[/code] = sand,
## [code]a[/code] = dryness, which the shader uses to tint the grass texture.
## Slope is passed in because the chunk builder already knows it from the
## sampled grid, which is cheaper and smoother than re-probing the noise.
func ground_weights(x: float, z: float, h: float, slope_value: float) -> Color:
	# A narrow strip of beach, or every lowland near a lake turns to sand.
	var beach := 1.0 - smoothstep(0.5, 2.2, h - water_level)
	var desert := dryness(x, z)
	var sand := clampf(maxf(beach * (1.0 - slope_value * 0.5), desert * (1.0 - smoothstep(0.3, 0.8, slope_value))), 0.0, 1.0)

	var stone := smoothstep(0.62, 1.25, slope_value)
	stone = maxf(stone, smoothstep(settings.snow_line * 0.72, settings.snow_line * 1.0, h))
	stone *= 1.0 - beach * 0.85

	var dirt := smoothstep(0.3, 0.7, slope_value) * (1.0 - stone) * (1.0 - sand)
	# Break the blend up a little so flat ground is not perfectly uniform.
	var patch := nz(x, z, 0.05, _L_GROUND_VARY)
	dirt = clampf(dirt + (patch - 0.5) * 0.18 * (1.0 - stone), 0.0, 1.0)

	# The shader derives the grass weight as 1 - dirt - stone - sand, so the
	# three channels must stay a partition of one or the ground turns black in
	# the places they overlap.
	var total := dirt + stone + sand
	if total > 1.0:
		var scale := 1.0 / total
		dirt *= scale
		stone *= scale
		sand *= scale

	return Color(dirt, stone, sand, desert)


## Share of the blend grass needs before the ground reads as a meadow. Sand is
## mixed broadly into dry ground, so most of the world sits well under one and a
## bare threshold of, say, 0.9 would leave every field bare.
const _GRASS_GROUND_SHARE := 0.5


## True where the ground shader draws grass rather than dirt, stone or sand.
##
## Anything that stands in the grass - the blades the wind moves, the litter
## under the trees - asks this, so a tuft can never stand on ground painted as
## sand or rock.
func is_grass_ground(x: float, z: float, h: float, slope_value: float) -> bool:
	var weights := ground_weights(x, z, h, slope_value)
	var grass := maxf(1.0 - weights.r - weights.g - weights.b, 0.0)
	if grass < _GRASS_GROUND_SHARE:
		return false
	return grass >= maxf(maxf(weights.r, weights.g), weights.b)


## The colour the map view paints for one point.
## The map renderer computes the height grid and the climate grid itself, so the
## height and slope arrive as arguments rather than being recomputed here. That
## is what makes a full-screen map cost a fraction of a second instead of a
## minute: slope in particular would otherwise cost four extra terrain samples
## per pixel.
func map_pixel(h: float, slope_value: float, dryness_value: float, forest: bool) -> Color:
	if h < water_level:
		var depth := clampf((water_level - h) / 14.0, 0.0, 1.0)
		return settings.water_shallow.lerp(settings.water_deep, sqrt(depth))

	var col := settings.grass_lush.lerp(settings.grass_dry, dryness_value)
	if forest:
		col = col.lerp(settings.dirt, 0.18)
	var sand := 1.0 - smoothstep(1.5, 5.0, h - water_level)
	sand = maxf(sand, dryness_value * 0.85)
	if sand > 0.0:
		col = col.lerp(settings.sand, clampf(sand, 0.0, 1.0))
	var rock := smoothstep(0.7, 1.4, slope_value)
	rock = maxf(rock, smoothstep(settings.snow_line * 0.75, settings.snow_line, h))
	if rock > 0.0:
		col = col.lerp(settings.rock, clampf(rock, 0.0, 1.0))
	var snow := smoothstep(settings.snow_line - 3.0, settings.snow_line + 3.0, h)
	if snow > 0.0:
		col = col.lerp(settings.snow, snow)
	return col


# --- deterministic per-cell randomness --------------------------------------
## A generator keyed to a chunk cell and the world seed. Prop placement uses
## this, so a chunk looks identical however many times it is rebuilt and in
## whatever order the player walks through it.
func cell_rng(cell: Vector2i, salt := 0) -> RandomNumberGenerator:
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(Vector3i(cell.x, cell.y, world_seed)) ^ (salt * 0x9E3779B1)
	return rng


## Where to drop the player.
##
## Taking the first walkable spot a spiral hits tends to find a flat shelf high
## on a mountain, which is walkable but shows the player nothing worth seeing.
## Candidates are scored instead, and ranked on what makes a wilderness worth
## exploring: low, gentle ground with water and trees within sight.
##
## The search is a fixed grid, so a seed always starts the player in the same
## place, and cheap scoring runs over every candidate while the more expensive
## look around the spot is spent only on the leaders.
func spawn_point() -> Vector3:
	const STEP := 24.0
	const REACH := 18
	var candidates: Array[Dictionary] = []
	for gx in range(-REACH, REACH + 1):
		for gz in range(-REACH, REACH + 1):
			var x := gx * STEP
			var z := gz * STEP
			var h := height(x, z)
			# Above the water line, below the snow, and not a cliff face.
			if h < water_level + 1.5 or h > settings.snow_line - 2.0:
				continue
			var s := slope(x, z)
			if s > 1.0:
				continue
			candidates.append({"x": x, "z": z, "h": h, "s": s})

	if candidates.is_empty():
		return Vector3(0.0, maxf(height(0.0, 0.0), water_level + 2.0), 0.0)

	candidates.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return _landing_score(a) > _landing_score(b)
	)
	var consider := mini(candidates.size(), 24)
	var best: Dictionary = candidates[0]
	var best_score := -INF
	for i in consider:
		var candidate: Dictionary = candidates[i]
		var score := _landing_score(candidate) + _view_score(candidate["x"], candidate["z"])
		if score > best_score:
			best_score = score
			best = candidate
	return Vector3(best["x"], best["h"], best["z"])


## What is cheap to judge: low ground, gentle, and not at the edge of the search.
func _landing_score(candidate: Dictionary) -> float:
	var score := 1.0 / (1.0 + float(candidate["s"]) * 3.0)
	score += 1.0 - smoothstep(0.0, 26.0, float(candidate["h"]) - water_level)
	score -= Vector2(float(candidate["x"]), float(candidate["z"])).length() / 600.0
	return score


## What the spot can see. Water in sight is worth more than a slightly flatter
## patch, and a spot in the woods beats one in the open, but too much water
## either way means an island or a marsh.
func _view_score(x: float, z: float) -> float:
	var water := 0
	var high := 0
	for i in 8:
		var angle := TAU * float(i) / 8.0
		var dx := cos(angle)
		var dz := sin(angle)
		if height(x + dx * 18.0, z + dz * 18.0) < water_level:
			water += 1
		var far := height(x + dx * 55.0, z + dz * 55.0)
		if far < water_level:
			water += 1
		elif far > settings.snow_line:
			high += 1
	# Capped so a lake on three sides is not scored as better than a shoreline.
	var score := 0.5 * float(mini(water, 4)) - 0.35 * float(high)
	if is_forest(x, z):
		score += 0.6
	return score
