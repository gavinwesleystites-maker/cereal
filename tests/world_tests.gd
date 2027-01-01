class_name WorldTests
extends RefCounted

## Test suite for the wilderness world.
##
## Deliberately dependency-free: no GUT or GdUnit4 is installed in this project,
## so this is a plain object with a [method run] that returns how many checks
## failed. [code]res://tests/run_tests.gd[/code] turns that into a command-line
## entry point, and it can also be driven straight from the editor.
##
## It covers the parts where a mistake is silent rather than loud - saved
## settings losing a field, props floating above the ground, a triangle wound the
## wrong way disappearing under back-face culling, an instance buffer transposed
## so everything renders skewed - because those are the failures a player sees
## but a compiler does not.

const TEMP_ROOT := "user://test_tmp"

const WorldLibrary := preload("res://scripts/core/world_library.gd")

var _passed := 0
var _failed := 0
var _failure_messages: PackedStringArray = []
var _current := ""


## Runs every test and returns the number of failed checks, so a caller can turn
## it into an exit code.
func run() -> int:
	_run("settings survive a save and load", _test_settings_round_trip)
	_run("a clone does not write through to its original", _test_settings_clone)
	_run("the same seed grows the same land", _test_terrain_determinism)
	_run("terrain heights are finite", _test_terrain_finite)
	_run("ground blend weights are a partition of one", _test_ground_weights_partition)
	_run("a chunk's mesh, normals and colours agree", _test_chunk_geometry)
	_run("triangles are wound to face up", _test_chunk_winding)
	_run("normals agree across a chunk seam", _test_seam_normals)
	_run("collision uses the same triangles as the mesh", _test_collision_matches_mesh)
	_run("prop instance buffers are complete", _test_prop_buffers)
	_run("props stand on the drawn surface, not the ideal one", _test_props_on_surface)
	_run("grass grows where it can, as thick as the ground allows", _test_grass_field)
	_run("instance buffers match the engine's layout", _test_multimesh_packing)
	_run("prop meshes are baked once and can be instanced", _test_prop_meshes)
	_run("forest_amount means the share of the land", _test_forest_amount_is_coverage)
	_run("dead trees keep to parched ground", _test_dead_trees_are_rare)
	_run("a walkable spawn is found", _test_spawn_point)
	_run("map colours read the way the world looks", _test_map_colours)
	_run("the map's terrain is the ground that is there", _test_map_band_mesh)
	_run("the map's marker points up and forward", _test_map_marker_arrow)
	_run("the map asks for enough ground to fill the view", _test_map_coverage)
	_run("the world library creates, lists and deletes", _test_world_library)
	_report()
	return _failed


# --- harness ----------------------------------------------------------------
func _run(name: String, body: Callable) -> void:
	_current = name
	var before := _failed
	body.call()
	print("%s  %s" % ["PASS" if _failed == before else "FAIL", name])


func check(condition: bool, message: String) -> void:
	if condition:
		_passed += 1
	else:
		_failed += 1
		_failure_messages.append("%s: %s" % [_current, message])
		print("       ! %s" % message)


func check_eq(actual: Variant, expected: Variant, message: String) -> void:
	check(actual == expected, "%s (got %s, expected %s)" % [message, actual, expected])


func _report() -> void:
	print("")
	print("=".repeat(64))
	if _failed == 0:
		print("All %d checks passed." % _passed)
	else:
		print("%d of %d checks FAILED:" % [_failed, _passed + _failed])
		for message in _failure_messages:
			print("  - %s" % message)
	print("=".repeat(64))


func _settings_with_seed(value: int) -> WorldSettings:
	var settings := WorldSettings.new()
	settings.world_seed = value
	return settings


# --- settings ---------------------------------------------------------------
func _test_settings_round_trip() -> void:
	DirAccess.make_dir_recursive_absolute(TEMP_ROOT)
	var original := WorldSettings.new()
	original.id = "round-trip"
	original.world_name = "Test world"
	original.world_seed = 987654
	original.hill_height = 17.5
	original.view_distance = 9
	original.grass_density = 3.4
	original.tree_billboard_distance = 175.0
	original.grass_lush = Color(0.1, 0.7, 0.3)
	original.water_deep = Color(0.02, 0.11, 0.2)
	original.description = "line one\nline two"

	var path := TEMP_ROOT.path_join("round_trip.json")
	check_eq(original.save_to(path), OK, "the settings file is written")

	var loaded := WorldSettings.load_from(path)
	check(loaded != null, "the settings file loads back")
	if loaded == null:
		return

	# Comparing the whole dictionary catches a field that silently fails to
	# survive, rather than only the handful sampled by hand.
	var before := original.to_dict()
	var after := loaded.to_dict()
	var lost := PackedStringArray()
	for key: String in before:
		if str(before[key]) != str(after[key]):
			lost.append(key)
	check_eq(lost.size(), 0, "%d settings all survive the round trip (lost: %s)" % [before.size(), lost])
	check(loaded.grass_lush.is_equal_approx(original.grass_lush), "a colour survives exactly")
	check_eq(loaded.description, original.description, "a multi-line description survives")


func _test_settings_clone() -> void:
	var original := _settings_with_seed(5)
	original.world_name = "Original"
	var copy := original.clone()
	copy.world_name = "Changed"
	copy.hill_height = 99.0
	check_eq(original.world_name, "Original", "editing a clone leaves the original's name alone")
	check(is_equal_approx(original.hill_height, 11.0), "editing a clone leaves the original's dials alone")


# --- terrain ----------------------------------------------------------------
func _test_terrain_determinism() -> void:
	var a := WorldTerrain.new(_settings_with_seed(4242))
	var b := WorldTerrain.new(_settings_with_seed(4242))
	var c := WorldTerrain.new(_settings_with_seed(4243))
	var identical := true
	var different := false
	for i in 60:
		var x := i * 137.0 - 4000.0
		var z := sin(float(i)) * 2500.0
		if not is_equal_approx(a.height(x, z), b.height(x, z)):
			identical = false
		if absf(a.height(x, z) - c.height(x, z)) > 0.01:
			different = true
	check(identical, "the same seed rebuilds the same landscape")
	check(different, "a different seed gives a different landscape")


func _test_terrain_finite() -> void:
	var terrain := WorldTerrain.new(_settings_with_seed(31337))
	var bad := 0
	for i in 400:
		var angle := float(i) * 0.37
		var radius := float(i) * 90.0
		var h := terrain.height(cos(angle) * radius, sin(angle) * radius)
		if not is_finite(h):
			bad += 1
	check_eq(bad, 0, "heights are finite out to 36 km from the origin")


func _test_ground_weights_partition() -> void:
	var terrain := WorldTerrain.new(_settings_with_seed(11))
	var over_one := 0
	var worst := 0.0
	var out_of_range := 0
	for i in 70:
		for j in 70:
			var x := (i - 35) * 26.0
			var z := (j - 35) * 26.0
			var h := terrain.height(x, z)
			var weights := terrain.ground_weights(x, z, h, terrain.slope(x, z, 2.0))
			var total := weights.r + weights.g + weights.b
			worst = maxf(worst, total)
			if total > 1.0001:
				over_one += 1
			if weights.r < 0.0 or weights.g < 0.0 or weights.b < 0.0 or weights.a < 0.0 or weights.a > 1.0:
				out_of_range += 1
	check_eq(over_one, 0, "dirt + stone + sand never exceeds one (worst %.4f)" % worst)
	check_eq(out_of_range, 0, "no weight is negative and dryness is within 0..1")


# --- chunks -----------------------------------------------------------------
func _test_chunk_geometry() -> void:
	var terrain := WorldTerrain.new(_settings_with_seed(777))
	var chunk := ChunkBuild.build(terrain, Vector2i(3, -2))
	var corners := ChunkBuild.VERTS * ChunkBuild.VERTS
	check_eq(chunk.vertices.size(), corners, "one vertex per grid point")
	check_eq(chunk.normals.size(), corners, "a normal for every vertex")
	check_eq(chunk.colors.size(), corners, "a colour for every vertex")
	check_eq(chunk.indices.size(), ChunkBuild.QUADS * ChunkBuild.QUADS * 6, "two triangles per quad")
	check_eq(chunk.origin, Vector2(192, -128), "the chunk occupies its own cell of the world")

	var stray := 0
	for index in chunk.indices:
		if index < 0 or index >= corners:
			stray += 1
	check_eq(stray, 0, "every index points at a real vertex")

	var flat_normals := 0
	for normal in chunk.normals:
		if not is_equal_approx(normal.length(), 1.0):
			flat_normals += 1
	check_eq(flat_normals, 0, "every normal is unit length, which lighting depends on")


## Which way an up-facing triangle's right-hand normal points, taken from the
## engine instead of from reasoning about it. A PlaneMesh faces +Y and is visible
## from above, so the sign of its winding is the engine's own answer. Godot uses
## clockwise front faces, which makes that sign negative.
func _up_facing_sign() -> float:
	var plane := PlaneMesh.new()
	var arrays: Array = plane.surface_get_arrays(0)
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	var a := verts[indices[0]]
	var b := verts[indices[1]]
	var c := verts[indices[2]]
	return signf((b - a).cross(c - a).y)


func _test_chunk_winding() -> void:
	var expected := _up_facing_sign()
	check(expected < 0.0,
		"the engine's own up-facing plane winds clockwise, so its right-hand normal points down")

	var terrain := WorldTerrain.new(_settings_with_seed(2025))
	var backwards := 0
	var checked := 0
	for cell in [Vector2i(0, 0), Vector2i(4, 1), Vector2i(-3, 6), Vector2i(12, -9)]:
		var chunk := ChunkBuild.build(terrain, cell)
		for triangle in int(chunk.indices.size() / 3.0):
			var a := chunk.vertices[chunk.indices[triangle * 3]]
			var b := chunk.vertices[chunk.indices[triangle * 3 + 1]]
			var c := chunk.vertices[chunk.indices[triangle * 3 + 2]]
			checked += 1
			if signf((b - a).cross(c - a).y) != expected:
				backwards += 1
	check(checked > 1000, "the winding check looked at a meaningful number of triangles")
	check_eq(backwards, 0, "every triangle is wound the way the engine draws a front face")
	# The normal *attribute* is independent of winding and must still point up,
	# because that is what lighting reads.
	var pointing_down := 0
	for normal in ChunkBuild.build(terrain, Vector2i(0, 0)).normals:
		if normal.y <= 0.0:
			pointing_down += 1
	check_eq(pointing_down, 0, "every normal attribute points up, so the ground is lit from above")


func _test_collision_matches_mesh() -> void:
	var terrain := WorldTerrain.new(_settings_with_seed(808))
	var chunk := ChunkBuild.build(terrain, Vector2i(-7, 2))
	check_eq(chunk.collider_faces.size(), chunk.indices.size(), "one collision vertex per mesh index")
	var mismatched := 0
	for i in chunk.indices.size():
		if chunk.collider_faces[i] != chunk.vertices[chunk.indices[i]]:
			mismatched += 1
	check_eq(mismatched, 0, "collision is the same triangles the player can see")


func _test_prop_buffers() -> void:
	var terrain := WorldTerrain.new(_settings_with_seed(606))
	var stride := ChunkBuild.INSTANCE_STRIDE
	var trees := 0
	var litter := 0
	var scattered := 0
	for cell in [Vector2i(0, 0), Vector2i(1, 0), Vector2i(0, 1), Vector2i(-1, -1), Vector2i(2, 3), Vector2i(-3, 2)]:
		var chunk := ChunkBuild.build(terrain, cell)
		# A cell of open water has nothing to gather, and correctly no layers.
		if chunk.props.is_empty():
			continue
		scattered += chunk.props.size()

		# Every prop says what it is, where it stands and how big it is. That is
		# what the gathering code reads to decide what a swing takes and what
		# comes off it.
		var complete := 0
		for prop in chunk.props:
			if prop.has("id") and prop.has("species") and prop.has("xform") and prop.has("scale"):
				complete += 1
		check_eq(complete, chunk.props.size(),
			"every prop in %s carries an id, a species, a place and a size" % cell)

		var buffers := chunk.make_buffers({})
		var grouped := 0
		for species in buffers.keys():
			var buffer: PackedFloat32Array = buffers[species]
			check_eq(buffer.size() % stride, 0, "the %s buffer holds whole instances in %s" % [species, cell])
			grouped += buffer.size() / stride
			if species in PropMeshes.TREES:
				trees += 1
		check_eq(grouped, chunk.props.size(),
			"grouping the props by species loses none of them in %s" % cell)

		check_eq(chunk.litter.size() % stride, 0, "the litter buffer holds whole instances in %s" % cell)
		litter += chunk.litter.size() / stride

		# What is taken has to change what is drawn, or a felled tree would come
		# back the moment the player walked away and returned.
		var sample: Dictionary = chunk.props[0]
		var after := chunk.make_buffers({sample["id"]: "gone"})
		var left := 0
		for species in after.keys():
			left += after[species].size() / stride
		check_eq(left, chunk.props.size() - 1,
			"a prop recorded as gone is no longer drawn in %s" % cell)
		if sample["species"] in PropMeshes.TREES:
			var felled := chunk.make_buffers({sample["id"]: "stump"})
			check(felled.has("stump"), "a felled tree is left as a stump in %s" % cell)

	check(scattered > 0, "these chunks hold things to gather")
	check(trees > 0, "these chunks grow trees")
	check(litter > 0, "leaves or needles fall on the floor of these chunks")


## Props are placed by interpolating the chunk's own height grid, so a tree
## stands on the surface that is drawn rather than on the ideal one.
## Two chunks that share a border must agree about the normal along it.
##
## A one-sided difference at the border - which is what this used to do - leaves
## the two sides disagreeing by enough to draw a shading ridge down every seam.
## The ring of extra height samples the chunk builder takes is what removes it,
## and this is the check that keeps it removed.
func _test_seam_normals() -> void:
	var terrain := WorldTerrain.new(_settings_with_seed(31))
	var left := ChunkBuild.build(terrain, Vector2i(4, 7))
	var right := ChunkBuild.build(terrain, Vector2i(5, 7))
	var worst := 0.0
	for iz in ChunkBuild.VERTS:
		# Column QUADS of the left chunk and column 0 of the right one are the
		# same world positions.
		var a: Vector3 = left.normals[ChunkBuild.QUADS * ChunkBuild.VERTS + iz]
		var b: Vector3 = right.normals[iz]
		worst = maxf(worst, a.angle_to(b))
	check(worst < 0.0005, "the normals either side of a chunk seam agree (%.5f rad)" % worst)

	# And they have to describe the terrain, not merely each other, so that any
	# chunk computing that column lands on the same answer.
	var off := 0
	for iz in ChunkBuild.VERTS:
		var i := ChunkBuild.QUADS * ChunkBuild.VERTS + iz
		var point: Vector3 = left.vertices[i]
		var wx := left.origin.x + point.x
		var wz := left.origin.y + point.z
		# The same span the builder uses, so the two agree to the last bit.
		var reach := ChunkBuild.STEP
		var dx := (terrain.height(wx + reach, wz) - terrain.height(wx - reach, wz)) / (2.0 * reach)
		var dz := (terrain.height(wx, wz + reach) - terrain.height(wx, wz - reach)) / (2.0 * reach)
		if left.normals[i].angle_to(Vector3(-dx, 1.0, -dz).normalized()) > 0.02:
			off += 1
	check_eq(off, 0, "every border normal follows the terrain's own gradient")


## A green wood should look alive. Bare skeletons belong to parched ground, not
## scattered through a healthy forest.
##
## Thresholds are taken from the world's own dryness spread rather than fixed
## numbers, because a fixed cutoff measures one seed's climate instead of the
## rule: on a wet world nothing would ever pass it.
func _test_dead_trees_are_rare() -> void:
	var terrain := WorldTerrain.new(_settings_with_seed(88))
	var rng := RandomNumberGenerator.new()
	rng.seed = 5
	# x is how parched the ground is, y is 1 when a bare skeleton grew there.
	var samples: Array[Vector2] = []
	for gx in 60:
		for gz in 60:
			var x := float(gx) * 45.0
			var z := float(gz) * 45.0
			var h := terrain.height(x, z)
			if h < terrain.water_level + 2.0 or h > terrain.settings.snow_line * 0.8:
				continue
			var dead := 1.0 if terrain.tree_species(x, z, h, rng).begins_with("dead") else 0.0
			samples.append(Vector2(terrain.dryness(x, z), dead))
	check(samples.size() > 400, "the check looked at a real amount of ground (%d)" % samples.size())
	samples.sort_custom(func(a: Vector2, b: Vector2) -> bool: return a.x < b.x)
	var slice := maxi(samples.size() / 5, 1)
	var wettest := _dead_share(samples.slice(0, slice))
	var driest := _dead_share(samples.slice(samples.size() - slice))
	check(wettest < 0.06, "the wettest fifth of the ground keeps its skeletons rare (%.1f%%)" % (wettest * 100.0))
	check(driest > wettest * 2.0,
		"the driest fifth grows far more of them (%.1f%% against %.1f%%)" % [driest * 100.0, wettest * 100.0])


func _dead_share(samples: Array) -> float:
	var dead := 0.0
	for sample: Vector2 in samples:
		dead += sample.y
	return dead / float(maxi(samples.size(), 1))


func _test_props_on_surface() -> void:
	var terrain := WorldTerrain.new(_settings_with_seed(5150))
	var floated := 0
	var inspected := 0
	var underwater := 0
	var snow_topped := 0
	for cell in [Vector2i(5, 5), Vector2i(6, 5), Vector2i(5, 6), Vector2i(-4, 8)]:
		var chunk := ChunkBuild.build(terrain, cell)
		for prop in chunk.props:
			var origin: Vector3 = (prop["xform"] as Transform3D).origin
			var drawn := chunk._sample(origin.x, origin.z)
			inspected += 1
			# A prop is set into the ground on purpose, and a big boulder sinks by
			# its own bulk, so the allowance grows with how big the prop is.
			if origin.y > drawn + 0.01 or origin.y < drawn - (0.5 + 0.1 * float(prop["scale"])):
				floated += 1
			if drawn < terrain.water_level + 0.5:
				underwater += 1
			# Scree above the snow line is exactly what should be up there, so
			# only the plants are asked to keep below it.
			var species: String = prop["species"]
			if drawn > terrain.settings.snow_line * 1.06 and (species in PropMeshes.TREES or species.begins_with("bush")):
				snow_topped += 1
	check(inspected > 100, "the placement check looked at a meaningful number of props")
	check_eq(floated, 0, "every prop stands on the surface that is actually drawn, none floats")
	check_eq(underwater, 0, "nothing is scattered under water")
	check_eq(snow_topped, 0, "nothing is scattered above the snow line")


## Grass is scattered by the field rather than by the chunk, and scattering is a
## pure function of the cell, so it can be driven here without a scene tree.
func _test_grass_field() -> void:
	var terrain := WorldTerrain.new(_settings_with_seed(4242))
	var field: GrassField = GrassField.new()
	field.terrain = terrain
	field.settings = terrain.settings
	var stride := ChunkBuild.INSTANCE_STRIDE
	# The scatter's own budget: one candidate per square metre times the density
	# dial times whatever thickening the field applies on top.
	var per_cell := int(GrassField.CELL * GrassField.CELL * terrain.settings.grass_density * GrassField._THICKEN)

	var tufts_total := 0
	var flooded := 0
	var frozen := 0
	var on_bare_ground := 0
	var floated := 0
	var shade_low := INF
	var shade_high := -INF

	for cell in [Vector2i(0, 0), Vector2i(3, 1), Vector2i(-2, 4), Vector2i(7, -3), Vector2i(-6, -5), Vector2i(11, 2)]:
		var buffers: Array = field._scatter(cell)
		check_eq(buffers.size(), 2, "a cell scatters its blades and its far cards in %s" % cell)
		var buffer: PackedFloat32Array = buffers[0]
		var cards: PackedFloat32Array = buffers[1]
		check_eq(cards.size() % stride, 0, "the far card buffer holds whole instances in %s" % cell)
		if buffer.size() > 0:
			check(cards.size() > 0 and cards.size() < buffer.size(),
				"the far cards are thinned out of the blades in %s" % cell)
		var tufts := buffer.size() / stride
		tufts_total += tufts

		# The cards are made from the same clumps, at the same places and with
		# the same custom data, so checking the blades checks both.
		for i in tufts:
			var base := i * stride
			var x := float(cell.x) * GrassField.CELL + buffer[base + 3]
			var z := float(cell.y) * GrassField.CELL + buffer[base + 11]
			var h := terrain.height(x, z)
			if buffer[base + 7] > h + 0.02:
				floated += 1
			if h < terrain.water_level + 0.35:
				flooded += 1
			if h > terrain.settings.snow_line:
				frozen += 1
			if not terrain.is_grass_ground(x, z, h, terrain.slope(x, z)):
				on_bare_ground += 1
			var shade := buffer[base + 14]
			shade_low = minf(shade_low, shade)
			shade_high = maxf(shade_high, shade)

		# How much of the cell took root should track how fertile the cell is.
		# This is what makes a damp meadow a carpet and a dry ridge nearly bare,
		# rather than the same scatter everywhere.
		var expected := 0.0
		var probes := 120
		var rng := terrain.cell_rng(cell, 99)
		var origin_x := float(cell.x) * GrassField.CELL
		var origin_z := float(cell.y) * GrassField.CELL
		for probe in probes:
			var px := origin_x + rng.randf() * GrassField.CELL
			var pz := origin_z + rng.randf() * GrassField.CELL
			var ph := terrain.height(px, pz)
			if ph < terrain.water_level + 0.35 or ph > terrain.settings.snow_line:
				continue
			var pslope := terrain.slope(px, pz)
			# Ground that cannot grow grass counts as nothing taken, rather than
			# being skipped: otherwise the expectation measures the share of
			# fertile ground instead of the share of the cell.
			if terrain.is_grass_ground(px, pz, ph, pslope):
				expected += minf(terrain.fertility(px, pz, ph, pslope) * 2.5, 1.0)
		expected /= float(probes)
		var grown := float(tufts) / float(per_cell)
		check(absf(grown - expected) < 0.25,
			"%s grows grass in proportion to its fertility (%.0f%% grown, %.0f%% expected)" % [
				cell, grown * 100.0, expected * 100.0
			])
	field.free()

	check(tufts_total > 400, "six cells hold a field of grass, not a few tufts (%d)" % tufts_total)
	check_eq(flooded, 0, "no grass grows in water")
	check_eq(frozen, 0, "no grass grows above the snow line")
	# A clump is placed from the nearest sample on a one-metre grid, and that
	# grid is what keeps scattering cheap, so a tuft within half a metre of a
	# boundary can fall on the wrong side of it. A handful is the grid's
	# resolution showing, not the filter failing.
	check(on_bare_ground < tufts_total / 30,
		"almost no grass grows on ground drawn as dirt, stone or sand (%d of %d)" % [on_bare_ground, tufts_total])
	check_eq(floated, 0, "every tuft sits on the surface the player can see")
	check(shade_high - shade_low > 0.15,
		"the shade of grass differs from place to place (%.2f of the range)" % (shade_high - shade_low))


func _test_multimesh_packing() -> void:
	var transform := Transform3D().rotated(Vector3(0.3, 0.7, 0.2).normalized(), 1.1).scaled(
		Vector3(1.7, 0.6, 2.3)
	)
	transform.origin = Vector3(11.5, -3.25, 7.75)
	var packed := ChunkBuild.pack_instance(transform, 0.25, 0.75)
	check_eq(packed.size(), ChunkBuild.INSTANCE_STRIDE, "an instance is sixteen floats: a transform and its custom data")

	# The renderer expects three basis rows, each followed by that row's origin
	# component. Reading columns where rows belong would render every instance
	# sheared, which nothing else in the pipeline would catch. Multiplying a
	# basis by a row vector on the left is what yields a row.
	var row_x := Vector3.RIGHT * transform.basis
	var row_y := Vector3.UP * transform.basis
	var row_z := Vector3.BACK * transform.basis
	var expected := PackedFloat32Array([
		row_x.x, row_x.y, row_x.z, transform.origin.x,
		row_y.x, row_y.y, row_y.z, transform.origin.y,
		row_z.x, row_z.y, row_z.z, transform.origin.z,
	])
	var wrong := 0
	for i in 12:
		if not is_equal_approx(packed[i], expected[i]):
			wrong += 1
	check_eq(wrong, 0, "the buffer matches the engine's float3x4 layout")
	check(is_equal_approx(packed[3], 11.5), "the origin's x sits at the end of the first row")


# --- meshes -----------------------------------------------------------------
func _test_prop_meshes() -> void:
	var tree := PropMeshes.tree()
	var bush := PropMeshes.bush()
	var rock := PropMeshes.rock()
	var blade := PropMeshes.grass_blade()

	for pair in [["tree", tree], ["bush", bush], ["rock", rock], ["blade", blade]]:
		var mesh: ArrayMesh = pair[1]
		check_eq(mesh.get_surface_count(), 1, "the %s is merged into one surface, so it can be instanced" % pair[0])
		check(mesh.surface_get_array_len(0) > 0, "the %s has geometry" % pair[0])

	check(PropMeshes.tree() == tree, "meshes are baked once and reused")
	check(is_equal_approx(tree.get_aabb().position.y, 0.0),
		"the tree's base sits at its origin so it drops onto the ground (y=%.2f)" % tree.get_aabb().position.y)

	# Every species the scatter can name must have a mesh to draw it with. One
	# that cannot be built is an error in the middle of a walk, worth catching
	# here instead.
	for species in PropMeshes.TREES + PropMeshes.BUSHES + PropMeshes.BOULDERS:
		var mesh := PropMeshes.species(species)
		check_eq(mesh.get_surface_count(), 1, "%s is merged into one surface, so it can be instanced" % species)
		check(mesh.surface_get_array_len(0) > 0, "%s has geometry" % species)
	var stump := PropMeshes.species("stump")
	check(stump.surface_get_array_len(0) > 0, "a felled tree leaves something to draw")

	# The far half of a wood is drawn as cards, so each needs a card the size of
	# the model it stands in for, rooted at the base, and the rendered side of
	# the species to put on it.
	for species in PropMeshes.TREES:
		var card := PropMeshes.billboard(species)
		check(is_equal_approx(card.get_aabb().position.y, 0.0), "a %s card is rooted at its base" % species)
		check(card.get_aabb().end.x > 0.5, "a %s card is wide enough to hold the tree" % species)
		var side := PropMeshes.billboard_texture(species)
		if species == "broadleaf":
			check(side == null, "a species with no rendered side keeps its model at every distance")
		else:
			check(side != null, "%s has a rendered side to draw once it is far away" % species)

	# The tree model is thirteen separate nodes with four materials; merged it
	# should carry one surface and per-vertex colour.
	var arrays := tree.surface_get_arrays(0)
	check(arrays[Mesh.ARRAY_COLOR] != null, "the merged tree carries the model's colours as vertex colours")

	var blade_arrays := blade.surface_get_arrays(0)
	var uvs: PackedVector2Array = blade_arrays[Mesh.ARRAY_TEX_UV]
	var lowest := 1e9
	var highest := -1e9
	for uv in uvs:
		lowest = minf(lowest, uv.y)
		highest = maxf(highest, uv.y)
	check(is_equal_approx(lowest, 0.0) and is_equal_approx(highest, 1.0),
		"blade UVs run from root to tip, which the wind and colour gradient depend on")
	check(blade_arrays[Mesh.ARRAY_COLOR] != null, "the blade carries a colour so COLOR is defined in its shader")


# --- generation dials -------------------------------------------------------
func _test_forest_amount_is_coverage() -> void:
	var fractions := PackedFloat32Array()
	for amount in [0.2, 0.5, 0.8]:
		var settings := _settings_with_seed(2024)
		settings.forest_amount = amount
		var terrain := WorldTerrain.new(settings)
		var hits := 0
		var total := 0
		for i in 80:
			for j in 80:
				var x := (i - 40) * 45.0
				var z := (j - 40) * 45.0
				total += 1
				if terrain.is_forest(x, z):
					hits += 1
		fractions.append(float(hits) / float(total))
	check(fractions[0] < fractions[1] and fractions[1] < fractions[2],
		"more forest_amount means more forest (%.0f%% / %.0f%% / %.0f%%)" % [
			fractions[0] * 100.0, fractions[1] * 100.0, fractions[2] * 100.0
		])
	check(fractions[0] < 0.34, "a low dial leaves mostly open country (%.0f%%)" % (fractions[0] * 100.0))
	check(fractions[2] > 0.5, "a high dial fills the land with trees (%.0f%%)" % (fractions[2] * 100.0))


func _test_spawn_point() -> void:
	var found := 0
	var tested := 0
	for value in [1, 42, 999, 123456, 7, 31337]:
		tested += 1
		var terrain := WorldTerrain.new(_settings_with_seed(value))
		var spawn := terrain.spawn_point()
		if terrain.is_walkable(spawn.x, spawn.z):
			found += 1
		if spawn.y <= terrain.water_level:
			check(false, "seed %d spawns the player underwater" % value)
	check(found >= tested - 1, "a dry, walkable spawn is found for nearly every seed (%d of %d)" % [found, tested])


func _test_map_colours() -> void:
	var terrain := WorldTerrain.new(_settings_with_seed(99))
	var water := terrain.map_pixel(terrain.water_level - 6.0, 0.0, 0.0, false)
	check(water.b > water.r, "deep water reads blue")
	var snow := terrain.map_pixel(terrain.settings.snow_line + 12.0, 0.0, 0.0, false)
	check(snow.r > 0.7 and snow.g > 0.7 and snow.b > 0.7, "snow reads bright")
	var lush := terrain.map_pixel(terrain.water_level + 20.0, 0.05, 0.0, false)
	var arid := terrain.map_pixel(terrain.water_level + 20.0, 0.05, 1.0, false)
	check(lush.g > lush.r, "lush ground reads green")
	check(arid.r > lush.r, "parched ground reads warmer than lush ground")
	var cliff := terrain.map_pixel(terrain.water_level + 20.0, 3.0, 0.0, false)
	check(cliff.g < 0.75, "a cliff face reads as rock rather than grass")


# --- persistence ------------------------------------------------------------
func _test_world_library() -> void:
	var saved_root: String = WorldLibrary.root
	WorldLibrary.root = TEMP_ROOT.path_join("worlds")
	_remove_dir(WorldLibrary.root)
	WorldLibrary.ensure_root()
	check_eq(WorldLibrary.list_worlds().size(), 0, "a fresh library is empty")

	var alpha := WorldLibrary.create_world("Alpha", null)
	check(alpha != null and not alpha.id.is_empty(), "a created world gets an id")
	check_eq(alpha.world_name, "Alpha", "a created world keeps its name")
	check(not alpha.id.contains("/") and not alpha.id.contains("\\"), "an id cannot escape the library folder")
	check_eq(WorldLibrary.list_worlds().size(), 1, "the new world is listed")

	var beta := WorldLibrary.create_world("Beta", alpha)
	check_eq(beta.world_seed, alpha.world_seed, "a world started from another inherits its landscape")
	check_eq(beta.world_name, "Beta", "and takes its own name")
	check(beta.id != alpha.id, "the two worlds have distinct ids")

	var reloaded := WorldLibrary.load_world(alpha.id)
	check(reloaded != null, "a saved world loads back")
	check_eq(reloaded.world_name, "Alpha", "with its name intact")

	var copy := WorldLibrary.duplicate_world(alpha.id)
	check(copy != null and copy.id != alpha.id, "duplicating makes a distinct world")
	check(copy.world_name.contains("copy"), "the duplicate says that it is a copy")
	check_eq(WorldLibrary.list_worlds().size(), 3, "the duplicate appears in the list")

	WorldLibrary.mark_played(alpha, 90.0)
	check_eq(WorldLibrary.list_worlds()[0].id, alpha.id, "the most recently played world sorts first")
	check(WorldLibrary.load_world(alpha.id).play_seconds >= 90.0, "play time is recorded on disk")

	check(WorldLibrary.delete_world(beta.id), "a world can be deleted")
	check(not WorldLibrary.has_world(beta.id), "the deleted world is gone")
	check_eq(WorldLibrary.list_worlds().size(), 2, "the list shrinks by one")

	# Deleting must never reach outside the library folder, whatever it is asked.
	check(not WorldLibrary.delete_world("../../etc"), "a path outside the library is refused")
	check(not WorldLibrary.delete_world(""), "an empty id is refused")
	check(not WorldLibrary.delete_world(".."), "a traversal id is refused")

	var hostile := WorldLibrary.create_world("../../evil name", null)
	check(not hostile.id.contains("/"), "a hostile name cannot produce a path traversal id")
	check(DirAccess.dir_exists_absolute(WorldLibrary.world_dir(hostile.id)), "and it lands inside the library")

	_remove_dir(WorldLibrary.root)
	WorldLibrary.root = saved_root


## Recursive delete, refused outside the test's own folder.
func _remove_dir(path: String) -> void:
	if not path.begins_with(TEMP_ROOT):
		push_error("Refusing to delete %s outside the test folder" % path)
		return
	var dir := DirAccess.open(path)
	if dir == null:
		return
	dir.list_dir_begin()
	var entry := dir.get_next()
	while not entry.is_empty():
		var full := path.path_join(entry)
		if dir.current_is_dir():
			_remove_dir(full)
		else:
			DirAccess.remove_absolute(full)
		entry = dir.get_next()
	dir.list_dir_end()
	DirAccess.remove_absolute(path)


# --- the isometric map ------------------------------------------------------
## The map's terrain is sampled on its own coarse grid rather than built from
## world chunks, so it has its own copy of the winding rule and its own index
## arithmetic. Both are silent when wrong: the terrain simply vanishes under
## back-face culling, or draws a seam between bands.
func _test_map_band_mesh() -> void:
	var terrain := WorldTerrain.new(_settings_with_seed(4242))
	var first := 10
	var last := 22
	var base := Vector2(120.0, -80.0)
	var step := 6.0
	var stride := IsometricMap.GRID + 1
	var heights := PackedFloat32Array()
	heights.resize(stride * stride)
	for row in range(first, last + 1):
		for col in stride:
			heights[row * stride + col] = terrain.height(
				base.x + float(col) * step, base.y + float(row) * step
			)

	var mesh := IsometricMap.band_mesh(terrain, base, step, heights, first, last)
	var arrays: Array = mesh.surface_get_arrays(0)
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var colors: PackedColorArray = arrays[Mesh.ARRAY_COLOR]
	var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]

	var rows := last - first + 1
	check_eq(verts.size(), rows * stride, "the band has one vertex per grid point")
	check_eq(normals.size(), verts.size(), "every vertex has a normal")
	check_eq(colors.size(), verts.size(), "every vertex carries a blend weight")
	check_eq(indices.size(), (rows - 1) * IsometricMap.GRID * 6,
		"the band is two triangles per ground cell")

	# The whole point of the map is that it shows the real ground, so every
	# vertex has to be where the terrain says it is.
	var misplaced := 0
	for r in rows:
		var row := first + r
		for col in stride:
			var want := Vector3(
				float(col) * step,
				terrain.height(base.x + float(col) * step, base.y + float(row) * step),
				float(row) * step
			)
			if not verts[r * stride + col].is_equal_approx(want):
				misplaced += 1
	check_eq(misplaced, 0, "every map vertex sits on the terrain")

	var expected := _up_facing_sign()
	var backwards := 0
	for triangle in int(indices.size() / 3.0):
		var a := verts[indices[triangle * 3]]
		var b := verts[indices[triangle * 3 + 1]]
		var c := verts[indices[triangle * 3 + 2]]
		if signf((b - a).cross(c - a).y) != expected:
			backwards += 1
	check_eq(backwards, 0, "every map triangle is wound the way the engine draws a front face")

	var pointing_down := 0
	for normal in normals:
		if normal.y <= 0.0:
			pointing_down += 1
	check_eq(pointing_down, 0, "every map normal points up, so the relief is lit from above")


## The marker arrow is drawn with the depth test off and both faces visible, so
## its winding cannot be seen going wrong on screen - which is exactly why it
## needs a test. It also has to point along -Z, because that is the direction a
## node faces unrotated, which is how it is turned to the player's heading.
func _test_map_marker_arrow() -> void:
	check(is_equal_approx(IsometricMap.ISO_YAW, 45.0), "the map is yawed 45 degrees")
	check(absf(tan(deg_to_rad(IsometricMap.ISO_PITCH)) - 1.0 / sqrt(2.0)) < 0.0005,
		"the map is pitched by atan(1/sqrt(2)), which is what makes it isometric")

	var arrow := IsometricMap.arrow_mesh()
	var arrays: Array = arrow.surface_get_arrays(0)
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	check_eq(indices.size(), 9, "the arrow is a head and a tail, three triangles")
	var out_of_range := 0
	for i in indices:
		if i < 0 or i >= verts.size():
			out_of_range += 1
	check_eq(out_of_range, 0, "every arrow index refers to a vertex that exists")

	var expected := _up_facing_sign()
	var backwards := 0
	for triangle in int(indices.size() / 3.0):
		var a := verts[indices[triangle * 3]]
		var b := verts[indices[triangle * 3 + 1]]
		var c := verts[indices[triangle * 3 + 2]]
		if signf((b - a).cross(c - a).y) != expected:
			backwards += 1
	check_eq(backwards, 0, "every arrow triangle faces up like the engine's own plane")

	var front := INF
	var back := -INF
	for v in verts:
		front = minf(front, v.z)
		back = maxf(back, v.z)
	check(front < 0.0, "the arrow's point is on -Z, the way an unrotated node faces")
	check(absf(front) > absf(back), "the point reaches further forward than the tail reaches back")

	var flat := 0
	for v in verts:
		if v.y != 0.0:
			flat += 1
	check_eq(flat, 0, "the arrow lies flat, so it reads as a mark on the ground")


## The map can be turned and tilted, and what it has to draw changes with both.
## Get the relationship wrong and the sea shows through the corners of the land,
## which is a silent failure right up until someone turns the map.
func _test_map_coverage() -> void:
	var aspect := 1152.0 / 648.0
	var at_isometric := IsometricMap.coverage_for(deg_to_rad(IsometricMap.ISO_PITCH), aspect)
	check(absf(at_isometric - 2.6) < 0.05,
		"the isometric angle asks for about two and a half spans of terrain each way")

	# Tilting towards the horizon spreads the view much further over the ground.
	var shallow := IsometricMap.coverage_for(deg_to_rad(IsometricMap.MIN_PITCH), aspect)
	var steep := IsometricMap.coverage_for(deg_to_rad(IsometricMap.MAX_PITCH), aspect)
	check(shallow > at_isometric, "a shallower tilt asks for more ground")
	check(steep < at_isometric, "a steeper tilt, towards a floor plan, asks for less")

	# Yaw cannot leave the terrain short. Turning the view turns the rectangle it
	# meets the ground in, so what has to be covered is that rectangle's bounding
	# box, which is widest when it sits at an angle to the terrain's own axes.
	var across := aspect
	var into := 1.0 / sin(deg_to_rad(IsometricMap.ISO_PITCH))
	var bounding_box := sqrt(across * across + into * into)
	check(at_isometric > bounding_box,
		"the ground asked for at the isometric angle covers a turned view's bounding box")

	# And a wider window needs more of it, because the view is wider too.
	var wide := IsometricMap.coverage_for(deg_to_rad(IsometricMap.ISO_PITCH), 3.5)
	check(wide > at_isometric, "a wider window asks for more ground")
