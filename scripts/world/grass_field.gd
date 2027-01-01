class_name GrassField
extends Node3D

## The grass standing on the world, streamed on a finer grid than the terrain.
##
## Grass wants to be far denser than the chunks care to carry props for, and it
## is only worth drawing near the player, so it streams on its own grid of
## [constant CELL]-unit cells out to [member WorldSettings.grass_field_radius].
##
## How much grows where comes from [method WorldTerrain.fertility], and the
## height, the thickness and the shading of what does grow follow the same
## number: a damp meadow is a thick carpet of tall, deep-green tufts, and a dry
## ridge holds a few short, pale ones. A second, much broader noise gives whole
## valleys a shade of their own, so a field is never one flat green.
##
## Close in, a tuft is real geometry: a clump of bent blades. Past
## [member WorldSettings.grass_near_distance] it becomes a single card turned to
## face the camera. That swap is what makes a field this dense affordable, and
## it is the same instance buffer either way.
##
## Cells are scattered on worker threads and installed a couple per frame, the
## way the terrain chunks are, because scattering a cell is thousands of terrain
## samples and must not happen inside a frame.

const CELL := 16.0
const INSTANCE_STRIDE := ChunkBuild.INSTANCE_STRIDE
## Cells turned into nodes per frame. A cell is a few hundred instances, so this
## is a frame's worth of upload rather than a burst.
const INSTALL_BUDGET := 2

## Salt for the scatter, so grass does not land where the chunk's props did.
const _SALT := 7
## Clumps per square metre for each unit of [member WorldSettings.grass_density].
const _THICKEN := 5.5
## One clump in this many also stands as a far card, widened to cover for the rest.
const _FAR_STRIDE := 5
## Furthest the real blades are drawn; past this they are too small to make out.
const _NEAR_LIMIT := 18.0

## The player to stream around. Set by the world before the field is added.
var player: Node3D
var terrain: WorldTerrain
var settings: WorldSettings

var _clumps: ShaderMaterial
var _cards: ShaderMaterial

## cell -> the two layers drawing it, in world coordinates.
var _cells: Dictionary = {}
## Cells whose nodes are waiting to be released, and cells waiting to be built.
var _doomed: Array[MultiMeshInstance3D] = []
var _wanted: Array[Vector2i] = []
var _requested: Dictionary = {}

var _lock := Mutex.new()
var _finished: Array = []
var _in_flight := 0
var _shutting_down := false
var _max_in_flight := 2
var _last_cell := Vector2i(2147483647, 2147483647)


func _ready() -> void:
	_clumps = WorldMaterials.grass(settings)
	_cards = WorldMaterials.grass(settings, true)
	_max_in_flight = clampi(OS.get_processor_count() - 1, 1, 4)
	_last_cell = cell_at(player.global_position)
	_refresh()


func _exit_tree() -> void:
	# A worker thread must never touch this node after it is freed.
	_lock.lock()
	_shutting_down = true
	_lock.unlock()
	while true:
		_lock.lock()
		var busy := _in_flight
		_lock.unlock()
		if busy <= 0:
			break
		OS.delay_msec(2)


func _process(_delta: float) -> void:
	var here := cell_at(player.global_position)
	if here != _last_cell:
		_last_cell = here
		_refresh()
	_install_finished()
	_pump()
	_release()


## How many cells are standing, for the readout and for the tests.
func cell_count() -> int:
	return _cells.size()


static func cell_at(world_position: Vector3) -> Vector2i:
	return Vector2i(floori(world_position.x / CELL), floori(world_position.z / CELL))


# --- streaming --------------------------------------------------------------
## Works out which cells should stand and which should go.
func _refresh() -> void:
	var radius: int = settings.grass_field_radius
	var wanted: Array[Vector2i] = []
	for dx in range(-radius, radius + 1):
		for dz in range(-radius, radius + 1):
			# A round field, so the far corners are not paid for and never seen.
			if dx * dx + dz * dz > radius * radius + radius:
				continue
			wanted.append(_last_cell + Vector2i(dx, dz))
	# Nearest first, so the grass underfoot arrives before the grass at the edge.
	wanted.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		return (a - _last_cell).length_squared() < (b - _last_cell).length_squared()
	)
	_wanted = wanted

	for cell: Vector2i in _cells.keys():
		if (cell - _last_cell).length_squared() > (radius + 1) * (radius + 1):
			var layers: Array = _cells[cell]
			for layer: MultiMeshInstance3D in layers:
				_doomed.append(layer)
			_cells.erase(cell)


func _pump() -> void:
	_lock.lock()
	var spare := _max_in_flight - _in_flight
	_lock.unlock()
	for cell: Vector2i in _wanted:
		if spare <= 0:
			return
		if _cells.has(cell) or _requested.has(cell):
			continue
		_requested[cell] = true
		_lock.lock()
		_in_flight += 1
		_lock.unlock()
		spare -= 1
		WorkerThreadPool.add_task(_task.bind(cell))


func _task(cell: Vector2i) -> void:
	var buffer := _scatter(cell)
	_lock.lock()
	_in_flight -= 1
	_requested.erase(cell)
	if _shutting_down:
		_lock.unlock()
		return
	_finished.append([cell, buffer])
	_lock.unlock()


func _install_finished() -> void:
	_lock.lock()
	var done: Array = _finished
	_finished = []
	_lock.unlock()

	var budget := INSTALL_BUDGET
	for entry: Array in done:
		var cell: Vector2i = entry[0]
		# A cell that was asked for and then walked away from is dropped rather
		# than installed and immediately released.
		if budget <= 0:
			_lock.lock()
			_finished.append(entry)
			_lock.unlock()
			continue
		if _cells.has(cell) or (cell - _last_cell).length_squared() > _field_reach():
			continue
		var buffer: PackedFloat32Array = entry[1][0]
		if buffer.is_empty():
			# Nothing grows there, so remember the cell as done all the same.
			_cells[cell] = []
			continue
		var origin := Vector3(float(cell.x) * CELL, 0.0, float(cell.y) * CELL)
		var near: float = minf(settings.grass_near_distance, _NEAR_LIMIT)
		var far: float = settings.grass_draw_distance
		var clumps := _add_layer(cell, buffer, PropMeshes.grass_blade(), _clumps, 0.0, near, origin)
		var cards := _add_layer(cell, entry[1][1], PropMeshes.grass_card(), _cards, near, far, origin)
		_cells[cell] = [clumps, cards]
		budget -= 1


## Cells release a few at a time for the same reason the chunks do: freeing a
## row of instance buffers in one frame is a spike the player feels.
func _release() -> void:
	var budget := 3
	while budget > 0 and not _doomed.is_empty():
		var layer: MultiMeshInstance3D = _doomed.pop_front()
		if is_instance_valid(layer):
			layer.queue_free()
		budget -= 1


func _field_reach() -> float:
	var radius: float = float(settings.grass_field_radius) + 1.0
	return radius * radius


func _add_layer(
	cell: Vector2i, buffer: PackedFloat32Array, mesh: ArrayMesh,
	material: Material, near_limit: float, far_limit: float, origin: Vector3
) -> MultiMeshInstance3D:
	var multimesh := MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	# Must be set before the instance count, or the engine refuses it.
	multimesh.use_custom_data = true
	multimesh.mesh = mesh
	multimesh.instance_count = int(buffer.size() / float(INSTANCE_STRIDE))
	# The far layer has its own, thinner buffer.
	multimesh.buffer = buffer

	var node := MultiMeshInstance3D.new()
	node.name = "Grass_%d_%d_%s" % [cell.x, cell.y, "near" if near_limit <= 0.0 else "far"]
	node.multimesh = multimesh
	node.material_override = material
	# Grass is short and casts a shadow the size of itself; skipping it saves a
	# second full draw of the field for a difference nobody can see.
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.position = origin
	node.visibility_range_begin = near_limit
	node.visibility_range_begin_margin = near_limit * 0.18
	node.visibility_range_end = far_limit
	node.visibility_range_end_margin = far_limit * 0.18
	node.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
	add_child(node)
	return node


# --- scattering -------------------------------------------------------------
## One cell's tufts, in the MultiMesh layout, in cell-local coordinates so the
## node can carry them out to where the cell is.
##
## Safe to call from a worker thread: it reads the terrain and touches nothing
## in the scene tree.
func _scatter(cell: Vector2i) -> Array:
	var buffer := PackedFloat32Array()
	var far := PackedFloat32Array()
	var per_sqm: float = settings.grass_density * _THICKEN
	if per_sqm <= 0.0:
		return [buffer, far]
	var rng := terrain.cell_rng(cell, _SALT)
	var origin := Vector2(float(cell.x) * CELL, float(cell.y) * CELL)
	var snow_line: float = settings.snow_line

	# The terrain is sampled once a metre and blended between, which costs far
	# less than asking it about every clump.
	var side := int(CELL) + 1
	var heights := PackedFloat32Array()
	var rich := PackedFloat32Array()
	heights.resize(side * side)
	rich.resize(side * side)
	for gz in side:
		for gx in side:
			var sx := origin.x + gx
			var sz := origin.y + gz
			var h := terrain.height(sx, sz)
			var fertile := -1.0
			if h >= terrain.water_level + 0.35 and h <= snow_line:
				var slope := terrain.slope(sx, sz)
				if terrain.is_grass_ground(sx, sz, h, slope):
					fertile = terrain.fertility(sx, sz, h, slope)
			heights[gz * side + gx] = h
			rich[gz * side + gx] = fertile

	var planted := 0
	for i in int(CELL * CELL * per_sqm):
		var lx := rng.randf() * CELL
		var lz := rng.randf() * CELL
		var fertility := rich[roundi(lz) * side + roundi(lx)]
		# Full cover wherever grass holds at all, fading out on barren ground.
		if fertility < 0.0 or rng.randf() > fertility * 2.5:
			continue
		var ix := mini(int(lx), side - 2)
		var iz := mini(int(lz), side - 2)
		var at := iz * side + ix
		var h := lerpf(
			lerpf(heights[at], heights[at + 1], lx - ix),
			lerpf(heights[at + side], heights[at + side + 1], lx - ix),
			lz - iz
		)
		# Ankle to shin height against a person of 1.8 m.
		var tall := (0.6 + fertility * 0.6) * (0.75 + rng.randf() * 0.5)
		var wide := 0.9 + rng.randf() * 0.35
		var turn := Basis(Vector3.UP, rng.randf() * TAU)
		var spot := Vector3(lx, h - 0.015, lz)
		var variant := rng.randf()
		var dry := terrain.dryness(origin.x + lx, origin.y + lz)
		var shade := terrain.grass_shade(origin.x + lx, origin.y + lz)
		buffer.append_array(ChunkBuild.pack_instance(
			Transform3D(turn.scaled(Vector3(wide, tall, wide)), spot), variant, dry, shade
		))
		if planted % _FAR_STRIDE == 0:
			far.append_array(ChunkBuild.pack_instance(
				Transform3D(turn.scaled(Vector3(wide * 2.4, tall * 1.1, wide * 2.4)), spot), variant, dry, shade
			))
		planted += 1
	return [buffer, far]
