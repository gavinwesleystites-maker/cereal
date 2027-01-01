class_name PropMeshes
extends RefCounted

## Bakes the meshes that get drawn thousands of times per world.
##
## A [MultiMesh] draws one mesh, so each model is merged into a single
## vertex-coloured surface once, and every instance in the world shares it.
## The result is cached statically.

const TREE_SCENE := "res://models/foilage/tree.blend"
const FOLIAGE_DIR := "res://models/foilage/"
const BILLBOARD_DIR := "res://textures/billboards/"

const TREES: PackedStringArray = [
	"broadleaf", "oak", "birch", "pine", "spruce", "willow", "maple", "aspen", "dead_oak", "dead_snag",
]
const BUSHES: PackedStringArray = ["bush_plain", "bush_red", "bush_blue", "bush_dead"]
const BOULDERS: PackedStringArray = [
	"boulder", "boulder_granite", "boulder_iron", "boulder_copper", "boulder_coal",
]
## Ore fleck colour of each boulder kind.
const _FLECKS := {
	"boulder_granite": Color(0.42, 0.24, 0.2), "boulder_iron": Color(0.3, 0.09, 0.03),
	"boulder_copper": Color(0.04, 0.27, 0.17), "boulder_coal": Color(0.01, 0.01, 0.012),
}

## Height of an unscaled grass clump.
const BLADE_HEIGHT := 0.13
## Blades in one clump. Each is three triangles, and a clump is the unit the
## field scatters, so this is the dial for how thick the grass looks against
## what it costs.
const CLUMP_BLADES := 34
const CLUMP_RADIUS := 0.2

static var _cache: Dictionary = {}


static func species(name: String) -> ArrayMesh:
	if name == "rock":
		return rock()
	if name == "stump":
		return _cached("stump", _make_stump)
	if BOULDERS.has(name):
		return _cached(name, _make_boulder.bind(name))
	var path := TREE_SCENE if name == "broadleaf" else FOLIAGE_DIR + name + ".glb"
	return _cached(name, _grow.bind(name, path))


## The modelled scene only supplies the size; [TreeForge] grows the shape.
static func _grow(name: String, path: String) -> ArrayMesh:
	return TreeForge.build(name, _bake_scene(path).get_aabb())


static func tree() -> ArrayMesh:
	return species("broadleaf")


static func bush() -> ArrayMesh:
	return species("bush_plain")


## A faceted low-poly rock, built rather than modelled so it needs no art.
static func rock() -> ArrayMesh:
	return _cached("rock", _make_rock.bind(12, 8, 0.11, 0xC0FFEE, Color(0.2, 0.19, 0.17), Color.BLACK))


## A clump of bent blades. UV.y runs 0 at the root to 1 at the tip, which the
## grass shader reads for its gradient and its sway.
static func grass_blade() -> ArrayMesh:
	return _cached("blade", _make_clump)


## The side of a square billboard that frames a model, matching the camera that
## rendered its texture in Blender.
static func billboard_size(name: String) -> float:
	var box := species(name).get_aabb()
	var reach := maxf(maxf(-box.position.x, box.end.x), maxf(-box.position.z, box.end.z))
	return maxf(box.end.y, reach * 2.0) * 1.02


static func billboard(name: String) -> ArrayMesh:
	var side := billboard_size(name)
	return _cached("bb_" + name, _make_quad.bind(side, side))


## The pre-rendered side of a species, or null when it has none. Only the tree
## species were rendered, so anything else simply keeps its model at every
## distance.
static func billboard_texture(name: String) -> Texture2D:
	var path := BILLBOARD_DIR + name + ".png"
	if not ResourceLoader.exists(path):
		return null
	return load(path)


## A unit-wide upright card, used for distant grass. Sized to a tuft rather than
## to the clump it replaces, so the card and the geometry fade into one another.
static func grass_card() -> ArrayMesh:
	return _cached("card", _make_quad.bind(0.45, 0.15))


## A flat patch lying on the ground, for leaf litter.
static func litter_patch() -> ArrayMesh:
	return _cached("litter", _make_patch)


static func _cached(key: String, build: Callable) -> ArrayMesh:
	if not _cache.has(key):
		_cache[key] = build.call()
	return _cache[key]


# --- baking from modelled scenes ---------------------------------------------
static func _bake_scene(path: String) -> ArrayMesh:
	var packed: PackedScene = load(path)
	if packed == null:
		push_error("Missing prop model: %s" % path)
		return ArrayMesh.new()
	var root: Node3D = packed.instantiate()
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	var indices := PackedInt32Array()
	_collect(root, Transform3D.IDENTITY, verts, normals, colors, indices)
	root.free()
	return _build(verts, normals, colors, indices)


static func _collect(
	node: Node, xform: Transform3D,
	verts: PackedVector3Array, normals: PackedVector3Array,
	colors: PackedColorArray, indices: PackedInt32Array
) -> void:
	if node is MeshInstance3D:
		var mesh: Mesh = (node as MeshInstance3D).mesh
		if mesh != null:
			for surface in mesh.get_surface_count():
				_append_surface(mesh, surface, xform, verts, normals, colors, indices)
	for child in node.get_children():
		var child_xform := xform
		if child is Node3D:
			child_xform = xform * (child as Node3D).transform
		_collect(child, child_xform, verts, normals, colors, indices)


static func _append_surface(
	mesh: Mesh, surface: int, xform: Transform3D,
	verts: PackedVector3Array, normals: PackedVector3Array,
	colors: PackedColorArray, indices: PackedInt32Array
) -> void:
	var arrays: Array = mesh.surface_get_arrays(surface)
	if arrays.is_empty():
		return
	# A surface array the mesh does not carry comes back as null, so every
	# optional one is checked before it is assigned to a typed array.
	var src_verts := PackedVector3Array()
	var src_normals := PackedVector3Array()
	var src_colors := PackedColorArray()
	var src_indices := PackedInt32Array()
	if arrays[Mesh.ARRAY_VERTEX] is PackedVector3Array:
		src_verts = arrays[Mesh.ARRAY_VERTEX]
	if arrays[Mesh.ARRAY_NORMAL] is PackedVector3Array:
		src_normals = arrays[Mesh.ARRAY_NORMAL]
	if arrays[Mesh.ARRAY_COLOR] is PackedColorArray:
		src_colors = arrays[Mesh.ARRAY_COLOR]
	if arrays[Mesh.ARRAY_INDEX] is PackedInt32Array:
		src_indices = arrays[Mesh.ARRAY_INDEX]
	if src_verts.is_empty():
		return

	# Material colours are sRGB; vertex colours are read as linear.
	var material_color := _surface_color(mesh, surface).srgb_to_linear()
	var normal_basis := xform.basis.inverse().transposed()
	var base_index := verts.size()

	for i in src_verts.size():
		verts.append(xform * src_verts[i])
		var n := Vector3.UP
		if i < src_normals.size():
			n = (normal_basis * src_normals[i]).normalized()
		normals.append(n)
		var col := material_color
		if i < src_colors.size():
			col *= src_colors[i]
		colors.append(col)

	if src_indices.is_empty():
		for i in src_verts.size():
			indices.append(base_index + i)
	else:
		for i in src_indices:
			indices.append(base_index + i)


static func _surface_color(mesh: Mesh, surface: int) -> Color:
	var material := mesh.surface_get_material(surface)
	if material is BaseMaterial3D:
		return (material as BaseMaterial3D).albedo_color
	return Color.WHITE


# --- built props -------------------------------------------------------------
static func _build(
	verts: PackedVector3Array, normals: PackedVector3Array,
	colors: PackedColorArray, indices: PackedInt32Array, uvs := PackedVector2Array()
) -> ArrayMesh:
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_INDEX] = indices
	if not uvs.is_empty():
		arrays[Mesh.ARRAY_TEX_UV] = uvs
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


## A coarse sphere pushed about, then split into flat faces so it reads as rock.
## Some faces take [param fleck] to show ore.
static func _make_rock(
	segments: int, rings: int, wobble_size: float, seed_value: int, stone: Color, fleck: Color
) -> ArrayMesh:
	var sphere := SphereMesh.new()
	sphere.radial_segments = segments
	sphere.rings = rings
	sphere.radius = 0.5
	sphere.height = 1.0
	var source: Array = sphere.surface_get_arrays(0)
	var src_verts: PackedVector3Array = source[Mesh.ARRAY_VERTEX]
	var src_indices: PackedInt32Array = source[Mesh.ARRAY_INDEX]

	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	# Keyed by position, so the duplicated seam vertices move together.
	var moved: Dictionary = {}
	var jitter := PackedVector3Array()
	for v in src_verts:
		var key := Vector3i((v * 1000.0).round())
		if not moved.has(key):
			var wobble := Vector3(rng.randf_range(-1.0, 1.0), rng.randf_range(-1.0, 1.0), rng.randf_range(-1.0, 1.0))
			moved[key] = v + wobble * wobble_size * v.length()
		jitter.append(moved[key])

	# Broad lumps and ledges first, grain second.
	var noise := FastNoiseLite.new()
	noise.seed = seed_value
	noise.frequency = 2.2
	for i in jitter.size():
		jitter[i] *= 1.0 + noise.get_noise_3dv(src_verts[i]) * 0.55

	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	var indices := PackedInt32Array()
	for i in int(src_indices.size() / 3.0):
		var a := _settle(jitter[src_indices[i * 3]])
		var b := _settle(jitter[src_indices[i * 3 + 1]])
		var c := _settle(jitter[src_indices[i * 3 + 2]])
		# Godot winds front faces clockwise, so the outward normal is c-a x b-a.
		var normal := (c - a).cross(b - a).normalized()
		var shade := 0.9 + 0.15 * rng.randf() + noise.get_noise_3dv(a * 3.0) * 0.55
		var color := stone * shade
		if fleck != Color.BLACK and rng.randf() < 0.22:
			color = fleck * shade
		color.a = 1.0
		for point: Vector3 in [a, b, c]:
			verts.append(point)
			normals.append(normal)
			colors.append(color)
			indices.append(indices.size())
	return _build(verts, normals, colors, indices)


static func _make_boulder(name: String) -> ArrayMesh:
	var stone := Color(0.16, 0.155, 0.145)
	var fleck: Color = _FLECKS.get(name, Color.BLACK)
	if name == "boulder_granite":
		stone = Color(0.27, 0.21, 0.19)
	elif name == "boulder_coal":
		# Pure black means "no flecks", so coal is only nearly black.
		fleck = Color(0.012, 0.012, 0.014)
	return _make_rock(22, 14, 0.09, hash(name), stone, fleck)


static func _settle(v: Vector3) -> Vector3:
	var out := Vector3(v.x, v.y * 0.66 + 0.33, v.z)
	if out.y < 0.06:
		out.y = 0.06 + (out.y - 0.06) * 0.35
	return out


## What is left of a felled tree.
static func _make_stump() -> ArrayMesh:
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	var indices := PackedInt32Array()
	var bark := Color(0.1, 0.06, 0.035)
	var wood := Color(0.42, 0.27, 0.12)
	const SIDES := 9
	for i in SIDES:
		var a := TAU * float(i) / SIDES
		var b := TAU * float(i + 1) / SIDES
		var low_a := Vector3(cos(a) * 0.36, 0.0, sin(a) * 0.36)
		var low_b := Vector3(cos(b) * 0.36, 0.0, sin(b) * 0.36)
		var high_a := Vector3(cos(a) * 0.26, 0.5, sin(a) * 0.26)
		var high_b := Vector3(cos(b) * 0.26, 0.5, sin(b) * 0.26)
		var out := Vector3(cos((a + b) * 0.5), 0.2, sin((a + b) * 0.5)).normalized()
		for point: Vector3 in [low_a, high_a, low_b, low_b, high_a, high_b]:
			verts.append(point)
			normals.append(out)
			colors.append(bark)
		for point: Vector3 in [Vector3(0.0, 0.5, 0.0), high_a, high_b]:
			verts.append(point)
			normals.append(Vector3.UP)
			colors.append(wood)
	for i in verts.size():
		indices.append(i)
	return _build(verts, normals, colors, indices)


static func _make_quad(width: float, height: float) -> ArrayMesh:
	var half := width * 0.5
	var verts := PackedVector3Array([
		Vector3(-half, 0.0, 0.0), Vector3(half, 0.0, 0.0),
		Vector3(-half, height, 0.0), Vector3(half, height, 0.0),
	])
	var normals := PackedVector3Array([Vector3.BACK, Vector3.BACK, Vector3.BACK, Vector3.BACK])
	var colors := PackedColorArray([Color.WHITE, Color.WHITE, Color.WHITE, Color.WHITE])
	var uvs := PackedVector2Array([Vector2(0, 1), Vector2(1, 1), Vector2(0, 0), Vector2(1, 0)])
	return _build(verts, normals, colors, PackedInt32Array([0, 2, 1, 1, 2, 3]), uvs)


## A patch of leaf litter, half a metre to its edge. The mask in the shader cuts
## the actual shape, so this is only the card it is cut from.
static func _make_patch() -> ArrayMesh:
	var verts := PackedVector3Array([
		Vector3(-0.5, 0.0, -0.5), Vector3(0.5, 0.0, -0.5),
		Vector3(-0.5, 0.0, 0.5), Vector3(0.5, 0.0, 0.5),
	])
	var normals := PackedVector3Array([Vector3.UP, Vector3.UP, Vector3.UP, Vector3.UP])
	var colors := PackedColorArray([Color.WHITE, Color.WHITE, Color.WHITE, Color.WHITE])
	var uvs := PackedVector2Array([Vector2(0, 0), Vector2(1, 0), Vector2(0, 1), Vector2(1, 1)])
	return _build(verts, normals, colors, PackedInt32Array([0, 1, 2, 2, 1, 3]), uvs)


## Blades bent outwards from a shared patch of root, three triangles each.
static func _make_clump() -> ArrayMesh:
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var uvs := PackedVector2Array()
	var colors := PackedColorArray()
	var indices := PackedInt32Array()
	var rng := RandomNumberGenerator.new()
	rng.seed = 0x6EA55
	for blade in CLUMP_BLADES:
		var angle := TAU * float(blade) / CLUMP_BLADES + rng.randf() * 0.7
		var out := Vector3(cos(angle), 0.0, sin(angle))
		var side := Vector3(-out.z, 0.0, out.x)
		var root := out * CLUMP_RADIUS * (0.15 if blade == 0 else rng.randf_range(0.3, 1.0))
		var tall := BLADE_HEIGHT * (1.0 if blade == 0 else rng.randf_range(0.55, 1.15))
		var lean := tall * rng.randf_range(0.15, 0.45)
		var half := rng.randf_range(0.004, 0.007)
		var mid := root + out * lean * 0.35 + Vector3.UP * tall * 0.62
		var tip := root + out * lean + Vector3.UP * tall
		var base := verts.size()
		verts.append_array([root - side * half, root + side * half, mid - side * half * 0.7, mid + side * half * 0.7, tip])
		uvs.append_array([Vector2(0, 0), Vector2(1, 0), Vector2(0, 0.62), Vector2(1, 0.62), Vector2(0.5, 1)])
		for i in 5:
			normals.append(Vector3.UP)
			colors.append(Color.WHITE)
		indices.append_array([base, base + 1, base + 2, base + 2, base + 1, base + 3, base + 2, base + 3, base + 4])
	return _build(verts, normals, colors, indices, uvs)
