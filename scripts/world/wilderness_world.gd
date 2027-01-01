class_name WildernessWorld
extends Node3D

## Streams the endless wilderness around the player.
##
## Chunks are generated on worker threads and installed on the main thread a
## few per frame, so walking never stalls. A chunk far enough away is freed, and
## a chunk is generated identically every time it is entered, because every
## random decision is seeded from the chunk's coordinates and the world seed.
##
## Three radii control the cost, all from [WorldSettings]:
##   view distance    - chunks that exist at all
##   physics radius   - chunks that get collision, so the player can walk
##   grass radius     - chunks that get instanced grass, the most expensive part
##
## The water is one plane that follows the player rather than thousands of
## per-chunk quads, because the sea is one continuous surface and splitting it
## per chunk would show the seams.

## Emitted once the chunk the player spawns in is standing, so the HUD knows it
## can stop showing a loading state.
signal world_ready
## Emitted every time more of the world finishes loading, for a loading readout.
signal progress_changed(loaded: int, wanted: int)

const GameState := preload("res://scripts/core/game_state.gd")

@export var player_path: NodePath
@export var chunk_root_path: NodePath
@export var water_path: NodePath
@export var environment_path: NodePath

## Leave this off to generate the world with this world's own settings rather
## than whatever is in [GameState]. The menu backdrop uses it to show a world of
## its own instead of the one being resumed. Set before the node is ready.
var settings_override: WorldSettings
## Ground collision is pointless for a world nobody walks in, and building the
## triangle soup for it is the most expensive part of a chunk. The menu backdrop
## turns it off.
var collision_enabled := true

## The world's terrain functions, shared with the map and anything else that
## needs to know the shape of the land.
var terrain: WorldTerrain
var settings: WorldSettings

var _player: Node3D
var _chunk_root: Node3D
var _water: MeshInstance3D
var _environment: Environment

var _view_distance: int
var _physics_radius: int

var _ground_material: ShaderMaterial
var _tree_material: ShaderMaterial
var _bush_material: ShaderMaterial
var _rock_material: StandardMaterial3D
var _litter_material: ShaderMaterial
## species -> the material that draws it as a card, for the tree species whose
## side was rendered. Anything missing here keeps its model at every distance.
var _billboard_materials: Dictionary = {}
var _grass_field: GrassField

## What the player has taken, by chunk cell and then by prop id. A prop that is
## gone, felled to a stump or stripped of its berries is decided here and drawn
## by the chunk's own buffers, so what was harvested stays harvested for as long
## as the world is open.
var _prop_state: Dictionary = {}

## cell -> Chunk, holding the nodes so they can be freed together.
var _chunks: Dictionary = {}

## Finished on a worker thread, waiting to be turned into nodes.
var _lock := Mutex.new()
var _finished_ground: Array[ChunkBuild] = []
var _in_flight := 0
var _requested: Dictionary = {}
var _shutting_down := false
var _max_in_flight := 2
var _wanted_total := 0
## The cell the player was last standing in, so moving between chunks can
## refresh which chunks carry collision.
var _last_player_cell := Vector2i(2147483647, 2147483647)
## Chunks that want a collider but have not been given one yet. Built one per
## frame, because baking one is a job the player would otherwise feel as a
## stutter every time they walk into a new chunk.
var _collider_queue: Array[Vector2i] = []
## Chunks that have fallen outside the view and are waiting to be released.
##
## A chunk leaving the view leaves [_chunks] at once, so it no longer counts as
## standing and anything asking about the ground there behaves as if it were
## gone. Only the nodes are released a few at a time: letting go of a whole row
## in one frame - each with a ground mesh and a layer per species present
## - is a spike the player feels on crossing a chunk boundary.
var _doomed: Array[Chunk] = []


## How many chunks are currently standing, for the readout.
func get_chunk_count() -> int:
	return _chunks.size()


## Everything belonging to one chunk, parented to a node at the chunk origin so
## every child works in local coordinates.
class Chunk extends RefCounted:
	var cell: Vector2i
	var root: Node3D
	var ground: MeshInstance3D
	var ground_body: StaticBody3D
	## Species drawn as real geometry, and the billboard that stands in for each
	## of them further out. The two share one instance buffer.
	var models: Dictionary = {}
	var billboards: Dictionary = {}
	var litter: MultiMeshInstance3D
	var build: ChunkBuild


func _ready() -> void:
	settings = settings_override
	if settings == null:
		settings = GameState.active_world
	if settings == null:
		# Opened directly rather than from the menu: make a world to stand in.
		settings = WorldSettings.new()
	terrain = WorldTerrain.new(settings)

	_player = get_node_or_null(player_path) as Node3D
	_chunk_root = get_node_or_null(chunk_root_path) as Node3D
	_water = get_node_or_null(water_path) as MeshInstance3D
	var world_env := get_node_or_null(environment_path) as WorldEnvironment
	if world_env != null:
		_environment = world_env.environment

	if _player == null:
		push_error("WildernessWorld needs a player. Set Player Path in the Inspector.")
		return
	if _chunk_root == null:
		_chunk_root = self

	_view_distance = GameState.effective_view_distance(settings)
	_physics_radius = settings.physics_radius
	_max_in_flight = clampi(OS.get_processor_count() - 1, 1, 4)

	_build_materials()
	_build_water()
	_apply_environment()
	_build_grass()

	# The chunk the player stands in is built immediately, on this thread, so
	# there is ground under them before the first frame of physics runs.
	var spawn := terrain.spawn_point()
	var spawn_cell := cell_of(spawn)
	_install(ChunkBuild.build(terrain, spawn_cell))
	_player.global_position = Vector3(spawn.x, spawn.y + 1.05, spawn.z)

	_wanted_total = _wanted_cells().size()
	world_ready.emit()


func _exit_tree() -> void:
	# A worker thread must never touch this node after it is freed, so block
	# until every task has finished before letting go.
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
	_update_water()
	_install_finished()
	if GameState.is_transitioning():
		return
	# Collision follows the player at chunk granularity, so crossing a chunk
	# boundary is when the set of collidable chunks gets re-centred.
	var here := cell_of(_player.global_position)
	if here != _last_player_cell:
		_last_player_cell = here
		_refresh_far_colliders()
	_build_one_collider()
	_pump()
	_free_distant()
	_keep_player_above_ground()


# --- setup ------------------------------------------------------------------
func _build_materials() -> void:
	_ground_material = WorldMaterials.ground(settings)
	_tree_material = WorldMaterials.foliage(settings, WorldMaterials.TREE_SWAY_SCALE)
	_bush_material = WorldMaterials.foliage(settings, WorldMaterials.BUSH_SWAY_SCALE)
	_rock_material = WorldMaterials.rock()
	_litter_material = WorldMaterials.litter(settings)
	# One card material per tree species whose side was rendered. Built once
	# here rather than per chunk, so every chunk shares them.
	for species in PropMeshes.TREES:
		var texture := PropMeshes.billboard_texture(species)
		if texture != null:
			_billboard_materials[species] = WorldMaterials.billboard(texture)


## Grass lives on a node of its own and streams on a finer grid than the chunks,
## because a field wants far more tufts per square metre than a chunk wants to
## carry props for.
func _build_grass() -> void:
	if GameState.effective_grass_radius(settings) <= 0:
		return
	_grass_field = GrassField.new()
	_grass_field.name = "Grass"
	_grass_field.player = _player
	_grass_field.terrain = terrain
	_grass_field.settings = settings
	add_child(_grass_field)


## The water plane's geometry is authored in the scene so it can be seen and
## tuned in the editor; only its material depends on the world's colours.
func _build_water() -> void:
	if _water == null:
		return
	_water.material_override = WorldMaterials.water(settings)
	_water.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_water.position = Vector3(0.0, terrain.water_level, 0.0)


func _apply_environment() -> void:
	if _environment == null:
		return
	_environment.fog_density = settings.fog_density
	# Match the distant haze to the sky above the horizon so the two blend.
	# Aerial perspective is what does that: it tints the fog towards the sky's
	# own colour in each direction, instead of one flat colour everywhere, which
	# is what leaves the horizon showing as a band.
	if _environment.background_mode == Environment.BG_SKY:
		_environment.fog_aerial_perspective = 0.5


func _update_water() -> void:
	if _water == null:
		return
	# The waves are a function of world position, so moving the plane does not
	# make the surface slide: it just keeps the sea under the player.
	_water.global_position = Vector3(_player.global_position.x, terrain.water_level, _player.global_position.z)


# --- streaming --------------------------------------------------------------
static func cell_of(world_position: Vector3) -> Vector2i:
	return Vector2i(
		floori(world_position.x / ChunkBuild.SIZE),
		floori(world_position.z / ChunkBuild.SIZE)
	)


## Cells around the player, near ones first so the ground appears underfoot
## before the horizon fills in.
func _wanted_cells() -> Array[Vector2i]:
	var here := cell_of(_player.global_position)
	var out: Array[Vector2i] = []
	var limit := float(_view_distance) + 0.5
	for dx in range(-_view_distance, _view_distance + 1):
		for dz in range(-_view_distance, _view_distance + 1):
			if float(dx * dx + dz * dz) > limit * limit:
				continue
			out.append(here + Vector2i(dx, dz))
	out.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		return (a - here).length_squared() < (b - here).length_squared()
	)
	return out


func _pump() -> void:
	var wanted := _wanted_cells()
	_wanted_total = wanted.size()
	_lock.lock()
	var spare := _max_in_flight - _in_flight
	_lock.unlock()

	for cell in wanted:
		if spare > 0 and not _chunks.has(cell) and not _requested.has(cell):
			_requested[cell] = true
			_lock.lock()
			_in_flight += 1
			_lock.unlock()
			spare -= 1
			WorkerThreadPool.add_task(_task_ground.bind(cell))


func _task_ground(cell: Vector2i) -> void:
	var build := ChunkBuild.build(terrain, cell)
	_lock.lock()
	_in_flight -= 1
	_requested.erase(cell)
	if _shutting_down:
		_lock.unlock()
		return
	_finished_ground.append(build)
	_lock.unlock()


func _install_finished() -> void:
	# A budget per frame keeps a burst of finished chunks from causing a spike,
	# while the first few frames still fill in quickly. Installing a chunk
	# uploads a terrain mesh, builds every prop layer and queues a collider, so
	# two is as many as can be paid for without the frame being felt.
	var ground_budget := 2
	_lock.lock()
	var ground: Array[ChunkBuild] = _finished_ground
	_finished_ground = []
	_lock.unlock()

	for build in ground:
		if ground_budget <= 0:
			_lock.lock()
			_finished_ground.append(build)
			_lock.unlock()
			continue
		if absi(build.cell.x - cell_of(_player.global_position).x) <= _view_distance + 1 and not _chunks.has(build.cell):
			_install(build)
			ground_budget -= 1

	var loaded := _chunks.size()
	if loaded > 0:
		progress_changed.emit(loaded, _wanted_total)


func _free_distant() -> void:
	var here := cell_of(_player.global_position)
	var limit := _view_distance + 1
	for cell: Vector2i in _chunks.keys():
		if absi(cell.x - here.x) > limit or absi(cell.y - here.y) > limit:
			_doomed.append(_chunks[cell])
			_chunks.erase(cell)
	if _doomed.is_empty():
		return
	var budget := 3
	while budget > 0 and not _doomed.is_empty():
		var chunk: Chunk = _doomed.pop_front()
		if chunk.root != null:
			chunk.root.queue_free()
			chunk.root = null
		budget -= 1


# --- building chunk nodes ---------------------------------------------------
func _install(build: ChunkBuild) -> void:
	if _chunks.has(build.cell):
		return
	var chunk := Chunk.new()
	chunk.cell = build.cell
	chunk.build = build
	chunk.root = Node3D.new()
	chunk.root.name = "Chunk_%d_%d" % [build.cell.x, build.cell.y]
	chunk.root.position = Vector3(build.origin.x, 0.0, build.origin.y)
	_chunk_root.add_child(chunk.root)

	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = build.vertices
	arrays[Mesh.ARRAY_NORMAL] = build.normals
	arrays[Mesh.ARRAY_COLOR] = build.colors
	arrays[Mesh.ARRAY_INDEX] = build.indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	# A tight custom AABB skips a per-frame bounds recalculation over thousands
	# of vertices.
	mesh.custom_aabb = AABB(
		Vector3(0.0, build.min_height, 0.0),
		Vector3(ChunkBuild.SIZE, maxf(build.max_height - build.min_height, 0.01), ChunkBuild.SIZE)
	)

	chunk.ground = MeshInstance3D.new()
	chunk.ground.name = "Ground"
	chunk.ground.mesh = mesh
	chunk.ground.material_override = _ground_material
	chunk.root.add_child(chunk.ground)

	var heights := Vector2(chunk.build.min_height, chunk.build.max_height)
	_build_props(chunk, heights)

	_chunks[build.cell] = chunk
	# A chunk that lands under the player wants a collider too, and asking for it
	# here means the queue below picks it up on the next frame.
	if _needs_collider(build.cell) and not _collider_queue.has(build.cell):
		_collider_queue.append(build.cell)


## Turns a chunk's props into the layers that draw them.
##
## One instanced layer per species present, plus a billboard twin for the tree
## species whose side was rendered, which between them let the far half of a
## wood cost a quad per tree. Litter is a layer of its own rather than a
## species, because it is not something anyone can take.
func _build_props(chunk: Chunk, heights: Vector2) -> void:
	var buffers := chunk.build.make_buffers(prop_state(chunk.cell))
	var swap: float = settings.tree_billboard_distance
	for species in buffers.keys():
		var buffer: PackedFloat32Array = buffers[species]
		var has_card := _billboard_materials.has(species)
		var model := _add_instances(
			PropMeshes.species(species), buffer, _material_for(species), true, heights,
			0.0, swap if has_card else settings.tree_draw_distance
		)
		if model != null:
			chunk.root.add_child(model)
			chunk.models[species] = model
		if has_card:
			var card := _add_instances(
				PropMeshes.billboard(species), buffer, _billboard_materials[species],
				true, heights, swap, settings.tree_draw_distance
			)
			if card != null:
				chunk.root.add_child(card)
				chunk.billboards[species] = card

	chunk.litter = _add_instances(
		PropMeshes.litter_patch(), chunk.build.litter, _litter_material, false, heights,
		0.0, settings.tree_draw_distance
	)
	if chunk.litter != null:
		chunk.root.add_child(chunk.litter)


## Which of the shared materials draws a species. Anything that is not a bush or
## a stone is a tree, so a new tree species needs no wiring here.
func _material_for(species: String) -> Material:
	if species == "rock" or species == "stump" or species.begins_with("boulder"):
		return _rock_material
	if species.begins_with("bush"):
		return _bush_material
	return _tree_material


# --- gathering --------------------------------------------------------------
## What has been taken from one chunk, by prop id.
func prop_state(cell: Vector2i) -> Dictionary:
	return _prop_state.get(cell, {})


## Everything taken so far, by chunk cell, for saving.
func prop_state_by_cell() -> Dictionary:
	return _prop_state


## Puts back what was taken in an earlier session.
##
## Called before any chunk is standing, so most cells have nothing to redraw
## yet; a chunk built later reads the state through [method prop_state] and
## comes up missing whatever was taken from it.
func import_prop_state(data: Dictionary) -> void:
	_prop_state = data.duplicate(true)
	for cell: Vector2i in _prop_state.keys():
		_redraw_props(cell)


## Records what came off a prop and redraws the chunk that held it.
##
## [param result] is "gone" for something taken whole, "stump" for a tree left
## standing as one, and "picked" for a bush stripped of its berries.
func harvest(cell: Vector2i, prop_id: int, result: String) -> void:
	var state: Dictionary = _prop_state.get(cell, {})
	state[prop_id] = result
	_prop_state[cell] = state
	_redraw_props(cell)


## Throws away a chunk's prop layers and builds them again from the same props.
##
## The ground mesh, its collider and the build behind them are all untouched, so
## felling a tree costs a fraction of what crossing a chunk boundary does.
func _redraw_props(cell: Vector2i) -> void:
	var chunk: Chunk = _chunks.get(cell)
	if chunk == null:
		return
	for layer: MultiMeshInstance3D in chunk.models.values():
		if layer != null:
			layer.queue_free()
	for layer: MultiMeshInstance3D in chunk.billboards.values():
		if layer != null:
			layer.queue_free()
	if chunk.litter != null:
		chunk.litter.queue_free()
	chunk.models.clear()
	chunk.billboards.clear()
	chunk.litter = null
	_build_props(chunk, Vector2(chunk.build.min_height, chunk.build.max_height))


## The prop the player is working on, or an empty dictionary.
##
## [param facing] is where they are looking. Alignment with it decides, and
## distance only breaks near-ties, so the prompt follows the crosshair instead
## of always naming whatever happens to be closest - which, standing in a wood,
## is always a tree, and a tree wants an axe the player may not have.
##
## The cells around the point are searched rather than the whole world, so this
## is cheap enough to run every frame.
func nearest_prop(point: Vector3, reach: float, facing := Vector3.ZERO) -> Dictionary:
	var here := cell_of(point)
	var look := facing.normalized() if facing != Vector3.ZERO else Vector3.ZERO
	var best: Dictionary = {}
	var best_score := -INF
	for dx in [-1, 0, 1]:
		for dz in [-1, 0, 1]:
			var chunk: Chunk = _chunks.get(here + Vector2i(dx, dz))
			if chunk == null:
				continue
			var state := prop_state(chunk.cell)
			for prop in chunk.build.props:
				if state.has(prop["id"]):
					continue
				var xform: Transform3D = prop["xform"]
				var spot := xform.origin + Vector3(chunk.build.origin.x, 0.0, chunk.build.origin.y)
				var offset := spot - point
				var distance := offset.length()
				if distance > reach:
					continue
				# Facing outweighs distance, so anything under the crosshair wins
				# over anything closer that is off to one side.
				var score := -distance / reach
				if look != Vector3.ZERO and distance > 0.01:
					score += (offset / distance).dot(look) * 2.0
				if score > best_score:
					best_score = score
					best = {
						"cell": chunk.cell,
						"id": prop["id"],
						"species": prop["species"],
						"position": spot,
						"scale": prop["scale"],
					}
	return best


## True for the chunks near enough to the player to be worth a collider. A chunk
## at the edge of the view distance is never touched, and a triangle soup for
## every one of them would be hundreds of thousands of triangles for the physics
## engine to keep.
func _needs_collider(cell: Vector2i) -> bool:
	if not collision_enabled:
		return false
	var here := cell_of(_player.global_position)
	return absi(cell.x - here.x) <= _physics_radius and absi(cell.y - here.y) <= _physics_radius


## Works out which chunks should have a collider and which should not.
##
## The ones that lose it are freed at once - that costs nothing - but the ones
## that gain it are only queued. Baking a chunk's eight thousand triangles into
## a shape takes the physics engine several milliseconds, and crossing a chunk
## boundary brings a whole row of chunks into range at once, which is a stutter
## the player feels every few seconds while walking.
func _refresh_far_colliders() -> void:
	_collider_queue.clear()
	for cell: Vector2i in _chunks.keys():
		var chunk: Chunk = _chunks[cell]
		if chunk.ground_body == null:
			if _needs_collider(cell):
				_collider_queue.append(cell)
		elif not _needs_collider(cell):
			chunk.ground_body.queue_free()
			chunk.ground_body = null


## Bakes one of the queued colliders. Nearest first, so the ground underfoot is
## solid before the ground around it.
func _build_one_collider() -> void:
	if _collider_queue.is_empty():
		return
	var here := cell_of(_player.global_position)
	var pick := 0
	var nearest := 1 << 30
	for i in _collider_queue.size():
		var cell := _collider_queue[i]
		var distance := absi(cell.x - here.x) + absi(cell.y - here.y)
		if distance < nearest:
			nearest = distance
			pick = i
	var chosen: Vector2i = _collider_queue[pick]
	_collider_queue.remove_at(pick)

	var chunk: Chunk = _chunks.get(chosen)
	if chunk == null or chunk.ground_body != null or not _needs_collider(chosen):
		return
	var shape := ConcavePolygonShape3D.new()
	shape.set_faces(chunk.build.collider_faces)
	var collider := CollisionShape3D.new()
	collider.shape = shape
	chunk.ground_body = StaticBody3D.new()
	chunk.ground_body.name = "GroundBody"
	chunk.ground_body.add_child(collider)
	chunk.ground.add_child(chunk.ground_body)


## Builds one instanced prop layer. The buffer already holds the transforms and
## the per-instance data in the single layout the renderer wants, so there is
## nothing to convert here.
##
## [param near_limit] and [param far_limit] are the window of distances over
## which the layer is drawn. A layer that a billboard takes over ends at the
## swap distance, and the billboard itself begins there, so the two crossfade
## instead of both being drawn or neither.
func _add_instances(
	mesh: ArrayMesh, buffer: PackedFloat32Array, material: Material,
	casts_shadow: bool, height_range: Vector2,
	near_limit: float, far_limit: float
) -> MultiMeshInstance3D:
	if buffer.is_empty():
		return null
	var multimesh := MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	# Must be set while there are no instances, or the engine refuses the change.
	multimesh.use_custom_data = true
	multimesh.mesh = mesh
	# The buffer always holds a whole number of instances; the cast says so.
	multimesh.instance_count = int(buffer.size() / float(ChunkBuild.INSTANCE_STRIDE))
	multimesh.buffer = buffer
	# A chunk's props live inside the chunk, so the bounds are known without
	# scanning thousands of instances every frame.
	multimesh.custom_aabb = AABB(
		Vector3(0.0, height_range.x - 2.0, 0.0),
		Vector3(ChunkBuild.SIZE, height_range.y - height_range.x + 8.0, ChunkBuild.SIZE)
	)

	var node := MultiMeshInstance3D.new()
	node.multimesh = multimesh
	node.material_override = material
	node.cast_shadow = (
		GeometryInstance3D.SHADOW_CASTING_SETTING_ON if casts_shadow
		else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	)
	node.visibility_range_begin = near_limit
	node.visibility_range_begin_margin = near_limit * 0.15
	node.visibility_range_end = far_limit
	node.visibility_range_end_margin = far_limit * 0.15
	node.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
	return node


## Last line of defence against falling out of the world while its collider is
## still streaming in. Only fires when the player is well below the terrain and
## still dropping, so ordinary walking down a slope never triggers it.
func _keep_player_above_ground() -> void:
	var body := _player as CharacterBody3D
	if body == null:
		return
	var spot := _player.global_position
	var ground := terrain.height(spot.x, spot.z)
	if spot.y < ground - 2.5 and body.velocity.y < 0.0:
		_player.global_position.y = ground + 1.2
		body.velocity.y = 0.0
