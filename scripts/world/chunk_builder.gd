class_name ChunkBuild
extends RefCounted

## One chunk of world, generated on a background thread.
##
## Nothing in here touches the scene tree: the result is plain data that the
## main thread turns into meshes, colliders and instance buffers. Grass is not
## here; [code]grass_field.gd[/code] streams it on a finer grid of its own.
##
## Props are placed by interpolating the same height grid the mesh is built
## from, so a tree sits exactly on the surface you can see.

## Side of a chunk, in world units.
const SIZE := 64.0
## Quads per side. SIZE / QUADS is the ground resolution.
const QUADS := 32
const STEP := SIZE / QUADS
## Vertices per side of the height grid.
const VERTS := QUADS + 1
## Height samples per side: the mesh grid plus one ring on every side.
##
## The ring is what makes normals agree across a chunk boundary. Every vertex,
## including the ones on the border, then gets a true central difference over the
## same 2 * STEP span, which is exactly the value the neighbouring chunk works
## out for the same world position. Without it the border vertices fall back to a
## one-sided difference, the two chunks disagree, and every boundary draws a
## shading ridge down the hillside.
const GRID := VERTS + 2
## Scatter cells per side for trees, bushes and rocks.
const PROP_CELLS := 13
const PROP_STEP := SIZE / PROP_CELLS

## Floats per instance in a MultiMesh buffer: a twelve-float transform and four
## floats of custom data.
const INSTANCE_STRIDE := 16
const CUSTOM_OFFSET := 12

var cell: Vector2i
var origin := Vector2.ZERO

# Ground mesh.
var vertices := PackedVector3Array()
var normals := PackedVector3Array()
var colors := PackedColorArray()
var indices := PackedInt32Array()

# Collision, as a flat triangle soup from the same grid and indices as the mesh.
var collider_faces := PackedVector3Array()

var min_height := 0.0
var max_height := 0.0

## Every harvestable prop: {id, species, xform, variant, dryness, scale}. The id
## is the same each time the chunk is built, so what was harvested stays so.
var props: Array[Dictionary] = []
## Leaf and needle litter, already in MultiMesh layout.
var litter := PackedFloat32Array()

var _next_id := 0
var _water_level := 0.0


## Safe to call from a worker thread.
static func build(terrain: WorldTerrain, chunk_cell: Vector2i) -> ChunkBuild:
	var out := ChunkBuild.new()
	out.cell = chunk_cell
	out.origin = Vector2(float(chunk_cell.x * int(SIZE)), float(chunk_cell.y * int(SIZE)))
	out._build_ground(terrain)
	out._scatter_props(terrain)
	return out


## Instance buffers by the species to draw. [param state] maps a prop id to
## "gone", "stump" (a felled tree) or "picked" (a bush with no berries left).
func make_buffers(state: Dictionary) -> Dictionary:
	var out: Dictionary = {}
	for prop in props:
		var species := shown_species(prop, state)
		if species.is_empty():
			continue
		var xform: Transform3D = prop["xform"]
		if species == "stump":
			var s: float = prop["scale"]
			xform = Transform3D(Basis().scaled(Vector3(s, s, s)), xform.origin)
		if not out.has(species):
			out[species] = PackedFloat32Array()
		var buffer: PackedFloat32Array = out[species]
		buffer.append_array(pack_instance(xform, prop["variant"], prop["dryness"]))
		out[species] = buffer
	return out


static func shown_species(prop: Dictionary, state: Dictionary) -> String:
	match state.get(prop["id"], ""):
		"gone":
			return ""
		"stump":
			return "stump"
		"picked":
			return "bush_plain"
	return prop["species"]


func _build_ground(terrain: WorldTerrain) -> void:
	var heights := PackedFloat32Array()
	heights.resize(GRID * GRID)
	min_height = INF
	max_height = -INF

	for gx in GRID:
		for gz in GRID:
			# Grid index g is one step out from mesh index g - 1 on the low side,
			# so the mesh sits at g = 1 .. QUADS + 1 inside this grid.
			var h := terrain.height(origin.x + (gx - 1) * STEP, origin.y + (gz - 1) * STEP)
			heights[gx * GRID + gz] = h
			# Only the mesh proper is drawn, so only it sets the bounds; the ring
			# is a 2 m margin and would otherwise inflate the chunk's box.
			if gx >= 1 and gx <= QUADS and gz >= 1 and gz <= QUADS:
				min_height = minf(min_height, h)
				max_height = maxf(max_height, h)

	vertices.resize(VERTS * VERTS)
	normals.resize(VERTS * VERTS)
	colors.resize(VERTS * VERTS)

	for ix in VERTS:
		for iz in VERTS:
			var index := ix * VERTS + iz
			var h := heights[(ix + 1) * GRID + (iz + 1)]
			vertices[index] = Vector3(ix * STEP, h, iz * STEP)

			# Central differences, ring included, so the span is 2 * STEP
			# everywhere and never collapses to one side at the border.
			var left := heights[ix * GRID + (iz + 1)]
			var right := heights[(ix + 2) * GRID + (iz + 1)]
			var back := heights[(ix + 1) * GRID + iz]
			var front := heights[(ix + 1) * GRID + (iz + 2)]
			var dx := (right - left) / (2.0 * STEP)
			var dz := (front - back) / (2.0 * STEP)
			normals[index] = Vector3(-dx, 1.0, -dz).normalized()

			colors[index] = terrain.ground_weights(
				origin.x + ix * STEP, origin.y + iz * STEP, h, sqrt(dx * dx + dz * dz)
			)

	# Two triangles per quad. Godot treats *clockwise* winding as the front face.
	indices.resize(QUADS * QUADS * 6)
	var write := 0
	for ix in QUADS:
		for iz in QUADS:
			# a is (x, z), b is (x, z+1), c is (x+1, z), d is (x+1, z+1).
			var a := ix * VERTS + iz
			var b := a + 1
			var c := a + VERTS
			var d := c + 1
			indices[write] = a
			indices[write + 1] = c
			indices[write + 2] = b
			indices[write + 3] = b
			indices[write + 4] = c
			indices[write + 5] = d
			write += 6

	collider_faces.resize(indices.size())
	for i in indices.size():
		collider_faces[i] = vertices[indices[i]]


func _scatter_props(terrain: WorldTerrain) -> void:
	var rng := terrain.cell_rng(cell)
	var settings := terrain.settings
	var size := settings.tree_size
	_water_level = terrain.water_level
	# Mountain nearness barely changes across a chunk, so sample it once.
	var mountain := terrain.mountain_nearness(origin.x + SIZE * 0.5, origin.y + SIZE * 0.5)

	for gx in PROP_CELLS:
		for gz in PROP_CELLS:
			_next_id = gx * PROP_CELLS + gz
			var x := (float(gx) + rng.randf()) * PROP_STEP
			var z := (float(gz) + rng.randf()) * PROP_STEP
			var wx := origin.x + x
			var wz := origin.y + z
			var h := _sample(x, z)
			if h < _water_level + 0.7:
				continue
			var steep := _gradient(x, z).length()
			var roll := rng.randf()
			var tree_chance := terrain.tree_chance(wx, wz)
			var dry := terrain.dryness(wx, wz)
			# Everything planted on a gradient is sunk into it by how steep the
			# gradient is, so a trunk stands in the slope instead of hanging over
			# the downhill side of it. The flat-ground sink is the floor of that.
			var sink := 0.15 + minf(steep, 1.4) * 0.25
			var base := Vector3(x, h - sink, z)

			if roll < tree_chance:
				if steep > 1.9 or h > settings.snow_line * 1.05:
					continue
				var species := terrain.tree_species(wx, wz, h, rng)
				var scale := (0.72 + rng.randf() * 0.62) * size
				var basis := Basis(Vector3.UP, rng.randf() * TAU).rotated(
					Vector3.RIGHT, (rng.randf() - 0.5) * 0.05
				).scaled(Vector3(scale, scale * (0.85 + rng.randf() * 0.35), scale))
				_add_prop(species, Transform3D(basis, base), scale, dry, rng)
				_add_litter_under(species, x, z, scale, rng)
				continue

			# Forest floor litter between the trunks.
			if terrain.is_forest(wx, wz) and dry < 0.4 and rng.randf() < 0.3:
				_add_litter(x, z, rng.randf_range(0.35, 0.8), terrain.grows_conifers(wx, wz), rng)

			if roll < tree_chance + terrain.shrub_chance(wx, wz) * 0.5 or (dry > 0.45 and rng.randf() < 0.05):
				if steep > 1.5:
					continue
				var scale := (0.6 + rng.randf() * 0.7) * size
				var basis := Basis(Vector3.UP, rng.randf() * TAU).scaled(
					Vector3(scale, scale * (0.8 + rng.randf() * 0.4), scale)
				)
				_add_prop(terrain.bush_species(wx, wz, rng), Transform3D(basis, Vector3(x, h - 0.1 - minf(steep, 1.4) * 0.2, z)), scale, dry, rng)
			elif steep > 1.1 or rng.randf() < settings.rock_density * 0.14 + mountain * 0.17:
				var species := "rock"
				var scale := (0.5 + rng.randf() * 1.3) * size * (1.0 + mountain * 1.5)
				# Great boulders belong to the mountains and their foothills.
				if steep < 1.3 and rng.randf() < 0.004 + mountain * 0.32:
					scale = (2.0 + rng.randf() * 2.4) * size * (0.7 + mountain * 0.5)
					var kind := rng.randf()
					if kind < 0.35:
						species = "boulder"
					elif kind < 0.55:
						species = "boulder_granite"
					elif kind < 0.72:
						species = "boulder_iron"
					elif kind < 0.83:
						species = "boulder_copper"
					else:
						species = "boulder_coal"
				var basis := Basis(Vector3.UP, rng.randf() * TAU).rotated(
					Vector3.RIGHT, rng.randf() * 0.3
				).scaled(Vector3(scale, scale * (0.6 + rng.randf() * 0.5), scale * (0.8 + rng.randf() * 0.4)))
				# A boulder sinks by its own bulk, plus a little for the gradient,
				# so a large one is planted rather than perched on one edge.
				_add_prop(species, Transform3D(basis, Vector3(x, h - 0.08 * scale - minf(steep, 1.4) * 0.12, z)), scale, dry, rng)


func _add_prop(
	species: String, xform: Transform3D, scale: float, dry: float, rng: RandomNumberGenerator
) -> void:
	props.append({
		"id": _next_id, "species": species, "xform": xform,
		"variant": rng.randf(), "dryness": dry, "scale": scale,
	})


func _add_litter_under(species: String, x: float, z: float, scale: float, rng: RandomNumberGenerator) -> void:
	if species.begins_with("dead"):
		return
	var needles := species == "pine" or species == "spruce"
	for i in (5 if needles else 7):
		var angle := rng.randf() * TAU
		var reach := rng.randf_range(0.2, 2.4) * scale
		_add_litter(x + cos(angle) * reach, z + sin(angle) * reach, rng.randf_range(0.4, 0.85), needles, rng)


func _add_litter(x: float, z: float, scale: float, needles: bool, rng: RandomNumberGenerator) -> void:
	if x < 0.0 or z < 0.0 or x > SIZE or z > SIZE:
		return
	var slope := _gradient(x, z)
	var h := _sample(x, z)
	if slope.length() > 0.8 or h < _water_level + 0.3:
		return
	var up := Vector3(-slope.x, 1.0, -slope.y).normalized()
	var basis := Basis(Quaternion(Vector3.UP, up)) * Basis(Vector3.UP, rng.randf() * TAU)
	litter.append_array(pack_instance(
		Transform3D(basis.scaled_local(Vector3.ONE * scale), Vector3(x, h + 0.05, z)),
		rng.randf(), 1.0 if needles else 0.0
	))


# --- height lookups ---------------------------------------------------------
## Bilinear height from the built grid.
func _sample(x: float, z: float) -> float:
	var fx := clampf(x / STEP, 0.0, QUADS)
	var fz := clampf(z / STEP, 0.0, QUADS)
	var ix := mini(int(fx), QUADS - 1)
	var iz := mini(int(fz), QUADS - 1)
	var tx := fx - ix
	var tz := fz - iz
	var i := ix * VERTS + iz
	var h00 := vertices[i].y
	var h10 := vertices[i + VERTS].y
	var h01 := vertices[i + 1].y
	var h11 := vertices[i + VERTS + 1].y
	return lerpf(lerpf(h00, h10, tx), lerpf(h01, h11, tx), tz)


## Local slope from the grid, in rise per unit of run.
func _gradient(x: float, z: float) -> Vector2:
	var dx := (_sample(x + STEP, z) - _sample(x - STEP, z)) / (2.0 * STEP)
	var dz := (_sample(x, z + STEP) - _sample(x, z - STEP)) / (2.0 * STEP)
	return Vector2(dx, dz)


# --- MultiMesh packing ------------------------------------------------------
## Three basis rows of four (the fourth being the origin), then custom data.
static func pack_instance(
	xform: Transform3D, variant: float, dryness: float, extra := 0.0
) -> PackedFloat32Array:
	var b := xform.basis
	var o := xform.origin
	return PackedFloat32Array([
		b.x.x, b.y.x, b.z.x, o.x,
		b.x.y, b.y.y, b.z.y, o.y,
		b.x.z, b.y.z, b.z.z, o.z,
		clampf(variant, 0.0, 1.0), clampf(dryness, 0.0, 1.0), clampf(extra, 0.0, 1.0), 1.0,
	])


## Just the transform part, for anything that only needs the twelve floats.
static func pack_transform(xform: Transform3D) -> PackedFloat32Array:
	var packed := pack_instance(xform, 0.0, 0.0)
	packed.resize(12)
	return packed
