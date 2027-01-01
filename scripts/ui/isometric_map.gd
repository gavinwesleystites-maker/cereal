class_name IsometricMap
extends Control

## The map, drawn as an isometric diorama of the real wilderness.
##
## An orthographic camera is tilted to the classic isometric angle and looks
## down at terrain built from the same [WorldTerrain] functions the world itself
## grows from, so the hills, water and woods in the map are the ones the player
## is standing in rather than a drawing of them. A marker arrow shows where they
## are and which way they face.
##
## The terrain is sampled on a coarse grid sized to the view rather than built
## out of world chunks: the world needs two units of ground resolution, which a
## map does not, and a view's worth of chunks would take a fifth of a second to
## appear. Sampling the same functions coarsely covers several times the ground
## for a quarter of the cost, and building it in bands means the diorama
## resolves over a few frames instead of stalling the game.
##
## This is the full-screen map reached with the map key. The world editor and
## the worlds list keep using [WorldMap], whose flat top-down drawing is the
## right tool for surveying a whole region at once.

## Emitted when the close button is used, so whoever opened the map can dismiss
## it without knowing anything else about it.
signal close_requested

const GameState := preload("res://scripts/core/game_state.gd")
const WorldLibrary := preload("res://scripts/core/world_library.gd")

## The classic isometric tilt: yawed 45 degrees and pitched by atan(1/sqrt(2)).
##
## The pitch alone decides how the ground is foreshortened, so every yaw is still
## an axonometric view and the 45 degree one is only the yaw that looks
## symmetrical. The map starts here and can be turned away from it.
const ISO_YAW := 45.0
const ISO_PITCH := 35.264
## How far the view may be tilted. Shallow of this the ground is seen too
## edge-on to read as a map and the view needs a great deal more terrain behind
## it; steeper and the relief flattens towards a floor plan.
const MIN_PITCH := 20.0
const MAX_PITCH := 75.0
## Degrees the view turns per pixel of a right-drag, and per press of the turn
## keys.
const ORBIT_DEGREES_PER_PIXEL := 0.5
const TURN_STEP := 45.0
## How fast a keyed turn eases to its target, as the fraction of the remaining
## turn covered each second.
const TURN_RATE := 9.0
## Samples per side of the map's height grid. The grid covers a fixed number of
## samples rather than a fixed distance, so zooming out coarsens the terrain
## instead of building more of it.
const GRID := 96
## Grid rows per band, so the terrain arrives over several frames.
const BAND_ROWS := 12
## Terrain generated beyond what the view asks for, as a fraction of it, so the
## sea never shows through the corners of the land.
const COVERAGE_MARGIN := 0.12
## The sea is one plane, sized for the widest and shallowest view the map can be
## put into, so it never shows an edge however the map is turned, tilted or
## zoomed. Waves do not need subdividing on it: at map scale the mesh cannot
## resolve them and the sea reads from its own shading.
const WATER_SIDE := 2500.0
## Tree candidates per side of the map area.
const TREE_SIDE := 96
## How far the camera sits back from the point it looks at. The camera is
## orthographic, so this only has to clear the terrain, not frame it.
const CAMERA_DISTANCE := 1400.0
const ZOOM_STEP := 50.0
const MIN_SPAN := 160.0
const MAX_SPAN := 620.0
## World units a held direction pans per second, as a fraction of the span, so
## panning feels the same at every zoom.
const PAN_RATE := 0.6
## Marker length as a fraction of the span.
const MARKER_RATE := 0.05
## Trees are drawn larger on the map than in the world. At world size a tree is
## a couple of pixels across when the whole view is hundreds of units wide, so a
## forest would be invisible; a diorama wants a readable canopy.
const TREE_MAP_SCALE := 2.0
## How far the view may drift over the terrain before it is rebuilt, and how much
## it may zoom out past it. Keeps a drag from rebuilding the diorama every frame.
const DRIFT_LIMIT := 0.2

@export var show_close_button := false
## When embedded in a menu, the map fills its parent and adds no window chrome.
@export var embedded := false

var terrain: WorldTerrain
var settings: WorldSettings
## World-space point under the centre of the view, x and z.
var center := Vector2.ZERO
var player_position := Vector2.ZERO
## Where the player is facing, in radians.
var player_heading := 0.0
## World units across the short side of the view.
var span := 400.0

var _camera: Camera3D
var _terrain_root: Node3D
var _water: MeshInstance3D
var _marker: Node3D
var _ground_material: ShaderMaterial
var _tree_material: ShaderMaterial
var _dragging := false
var _orbiting := false
var _material_settings: WorldSettings

## Where the camera is turned to, in radians, and the angle a keyed turn is
## easing towards - INF when the view is not turning.
var _yaw := deg_to_rad(ISO_YAW)
var _pitch := deg_to_rad(ISO_PITCH)
var _turn_target := INF

## The terrain the diorama currently holds, and how much of it is built.
var _bands: Array[Node3D] = []
var _heights := PackedFloat32Array()
var _base := Vector2.ZERO
var _map_side := 0.0
var _step := 1.0
var _rows_built := 0
var _terrain_center := Vector2.ZERO
var _needs_rebuild := false
var _rng := RandomNumberGenerator.new()


func _ready() -> void:
	# The game is paused while the map is up, and the map is the thing that is
	# still meant to be running.
	process_mode = Node.PROCESS_MODE_ALWAYS
	mouse_filter = Control.MOUSE_FILTER_STOP
	focus_mode = Control.FOCUS_ALL
	_build_view()
	if terrain == null:
		# A map with no world of its own falls back to the one that was last
		# open, so running this scene on its own still shows something.
		var active := GameState.active_world
		if active == null:
			active = WorldLibrary.most_recent_world()
		if active == null:
			active = WorldSettings.new()
		settings = active
		terrain = WorldTerrain.new(active)
	_refresh(true)


## Points the map at a running world and centres it and the marker on the player.
func focus_on_player(world_terrain: WorldTerrain, world_settings: WorldSettings) -> void:
	terrain = world_terrain
	settings = world_settings
	reset_view()
	_refresh(true)


## Points the map at a fixed patch of a world, with no player to follow.
func show_area(
	world_terrain: WorldTerrain, world_settings: WorldSettings, world_center: Vector2, world_span: float
) -> void:
	terrain = world_terrain
	settings = world_settings
	center = world_center
	span = clampf(world_span, MIN_SPAN, MAX_SPAN)
	_refresh(true)


## Centres the map on the player and forgets any panning. Called by whoever shows
## the map, so a freshly opened map is looking at the player again.
func reset_view() -> void:
	var player := get_tree().get_first_node_in_group("player") as Node3D
	if player != null:
		player_position = Vector2(player.global_position.x, player.global_position.z)
		player_heading = player.global_rotation.y
		center = player_position


# --- the viewport -----------------------------------------------------------
func _build_view() -> void:
	var container := SubViewportContainer.new()
	container.name = "IsoView"
	container.set_anchors_preset(Control.PRESET_FULL_RECT)
	container.stretch = true
	# The map handles its own mouse input, so the container must not swallow it.
	container.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(container)

	var viewport := SubViewport.new()
	viewport.name = "IsoViewport"
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	viewport.msaa_3d = Viewport.MSAA_2X
	viewport.handle_input_locally = false
	# A viewport shares the world it is in unless it is given its own. Sharing
	# means the map is subject to whatever the game left there: its fog, which at
	# the map camera's distance is opaque, and its own geometry. The map has to
	# be its own little world to be shown at map scale at all.
	viewport.own_world_3d = true
	container.add_child(viewport)

	var scene := Node3D.new()
	scene.name = "Scene"
	viewport.add_child(scene)
	scene.add_child(_build_environment())

	var sun := DirectionalLight3D.new()
	sun.name = "Sun"
	# The same light angle the world and the menu backdrop use, so the map's
	# relief is shaded the way the place it shows is.
	sun.transform = Transform3D(
		Vector3(-0.6691305, 0.4368096, -0.60121685),
		Vector3(0, 0.809017, 0.58778524),
		Vector3(0.74314487, 0.39330503, -0.54133797),
		Vector3.ZERO
	)
	sun.light_energy = 1.15
	sun.light_angular_distance = 0.6
	sun.shadow_enabled = true
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	sun.directional_shadow_max_distance = 900.0
	sun.shadow_normal_bias = 1.5
	scene.add_child(sun)

	_camera = Camera3D.new()
	_camera.name = "IsoCamera"
	_camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	_camera.near = 1.0
	# Room for a shallow tilt, where the far edge of the visible ground lies a
	# long way further from the camera than the point it is aimed at.
	_camera.far = CAMERA_DISTANCE * 4.0
	_camera.current = true
	scene.add_child(_camera)

	_terrain_root = Node3D.new()
	_terrain_root.name = "Terrain"
	scene.add_child(_terrain_root)

	_water = MeshInstance3D.new()
	_water.name = "Water"
	var plane := PlaneMesh.new()
	plane.size = Vector2(WATER_SIDE, WATER_SIDE)
	_water.mesh = plane
	_water.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	scene.add_child(_water)

	_marker = Node3D.new()
	_marker.name = "Marker"
	# A dark arrow under a bright one, so the marker stays legible over snow,
	# sand and water alike.
	#
	# Both layers need a render priority above the sea's. Turning the depth test
	# off puts them in the transparent queue alongside the water, where draw
	# order is otherwise decided by depth: the sea plane is centred on the same
	# spot as the marker, so the comparison between them is a coin toss and the
	# dark layer kept losing, leaving the outline stuck behind the water.
	_marker.add_child(_marker_layer(UiTheme.INK, 1.34, 2))
	_marker.add_child(_marker_layer(UiTheme.DANGER_HOT, 1.0, 3))
	scene.add_child(_marker)


func _build_environment() -> WorldEnvironment:
	var sky := Sky.new()
	var panorama := PanoramaSkyMaterial.new()
	# The world's own sky, so the map is recognisably the same place.
	panorama.panorama = load("res://textures/sky/sky_sunny007_hdr.exr")
	sky.sky_material = panorama

	var environment := Environment.new()
	environment.background_mode = Environment.BG_SKY
	environment.sky = sky
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	environment.ambient_light_sky_contribution = 1.0
	environment.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	environment.tonemap_mode = Environment.TONE_MAPPER_AGX
	environment.tonemap_white = 6.0

	var node := WorldEnvironment.new()
	node.name = "WorldEnvironment"
	node.environment = environment
	return node


## One layer of the marker. The depth test is off so a hill between the camera
## and the player never hides where they are on their own map, and the draw order
## is pinned with a render priority rather than left to the transparent queue,
## which would sometimes put the dark layer on top and lose the bright one.
func _marker_layer(colour: Color, thickness: float, priority: int) -> MeshInstance3D:
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = colour
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.no_depth_test = true
	mat.render_priority = priority

	var arrow := MeshInstance3D.new()
	arrow.mesh = arrow_mesh()
	arrow.material_override = mat
	arrow.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	arrow.scale = Vector3.ONE * thickness
	return arrow


# --- materials --------------------------------------------------------------
## The world's own materials, re-tuned for looking at from a long way off.
##
## Both the ground and the foliage shaders fade themselves out with distance -
## the ground drops its texture and the trees shrink away - which is what keeps
## a horizon cheap and quiet in game. A map camera sits hundreds of units back,
## so left alone both would give a flat, treeless view.
func _ensure_materials() -> void:
	if settings == null:
		return
	# Rebuilt whenever the world being looked at changes: the map falls back to
	# a world of its own before it is told which one to follow, and materials
	# left over from that would show the wrong colours.
	if _material_settings == settings:
		return
	_material_settings = settings

	_ground_material = WorldMaterials.ground(settings)
	# Larger tiles so the grain reads at map scale rather than aliasing, and the
	# detail fade pushed past any distance the map camera can be at.
	_ground_material.set_shader_parameter("tile", 18.0)
	_ground_material.set_shader_parameter("detail_begin", 100000.0)
	_ground_material.set_shader_parameter("detail_end", 200000.0)

	_tree_material = WorldMaterials.foliage(settings, WorldMaterials.TREE_SWAY_SCALE)
	_tree_material.set_shader_parameter("draw_distance", 1000000.0)
	# A map is a still picture of the world; swaying on it is just noise.
	_tree_material.set_shader_parameter("wind_strength", 0.0)

	var water := WorldMaterials.water(settings)
	# Fully opaque. The map's seabed is coarse and brightly lit, and letting even
	# a few percent of it through prints the terrain grid onto the sea as a
	# lattice of dots. Depth still reads, from the colour blend.
	water.set_shader_parameter("opacity_shallow", 1.0)
	water.set_shader_parameter("opacity_deep", 1.0)
	# The ripples are metres across, which at map scale is a few pixels and
	# aliases the sea into a lattice. Slowing them gives a slow sheen at a
	# wavelength far longer than the view.
	water.set_shader_parameter("ripple_scale", 0.02)
	_water.material_override = water


# --- filling the diorama ----------------------------------------------------
func _refresh(force: bool) -> void:
	if terrain == null or settings == null:
		return
	_ensure_materials()
	_update_camera()
	_update_marker()
	if force or _needs_rebuild or _stale():
		_restart_terrain()
	queue_redraw()


## True when the view has drifted far enough over the terrain, or asks for more
## ground than is standing, that the diorama no longer covers what is being
## looked at.
func _stale() -> bool:
	if _rows_built == 0:
		return true
	if center.distance_to(_terrain_center) > span * DRIFT_LIMIT:
		return true
	# Zooming out and tilting towards the horizon both ask for more ground. The
	# slack keeps a nudge of either from rebuilding the whole diorama.
	return span * _required_coverage() > _map_side * 1.04


## How much ground a view asks for, as a multiple of its span, for a given tilt
## and window aspect.
##
## The view meets the ground in a rectangle as wide as the window and stretched
## away from the camera by the tilt, and the camera's yaw turns it. The terrain
## therefore has to be the size of that rectangle's bounding box, whichever way
## the camera happens to be pointed - which is widest at the shallowest tilt.
##
## The pure part of the question, so the relationship between tilt and terrain
## can be checked without a running map.
static func coverage_for(pitch: float, aspect: float) -> float:
	var into := 1.0 / maxf(sin(pitch), 0.2)
	return (aspect + into) / sqrt(2.0) + COVERAGE_MARGIN


func _required_coverage() -> float:
	return coverage_for(_pitch, maxf(size.x / maxf(size.y, 1.0), 1.0))


func _restart_terrain() -> void:
	for band in _bands:
		if is_instance_valid(band):
			band.queue_free()
	_bands.clear()
	_rows_built = 0
	_needs_rebuild = false
	_map_side = span * _required_coverage()
	_step = _map_side / float(GRID)
	_base = center - Vector2(_map_side * 0.5, _map_side * 0.5)
	_terrain_center = center
	_heights.resize((GRID + 1) * (GRID + 1))
	# Seeded from the view, so the same view always grows the same trees.
	_rng.seed = hash(Vector2i(roundi(_base.x), roundi(_base.y)))
	_update_water()


func _update_water() -> void:
	if _water != null:
		_water.position = Vector3(_terrain_center.x, terrain.water_level, _terrain_center.y)


func _update_camera() -> void:
	if _camera == null:
		return
	# Yaw outside tilt, so turning the view spins it about the world's vertical
	# instead of rolling it.
	_camera.rotation = Vector3(-_pitch, _yaw, 0.0)
	_camera.size = span
	# Orthographic, so the distance only has to clear the terrain.
	_camera.position = _focus_point() + _camera.basis.z * CAMERA_DISTANCE


func _focus_point() -> Vector3:
	var ground := terrain.height(center.x, center.y)
	return Vector3(center.x, maxf(ground, terrain.water_level) + 8.0, center.y)


func _update_marker() -> void:
	if _marker == null:
		return
	var here := player_position if player_position != Vector2.ZERO else center
	var ground := terrain.height(here.x, here.y)
	_marker.position = Vector3(here.x, ground + 1.6, here.y)
	_marker.rotation.y = player_heading
	var marker_scale := span * MARKER_RATE
	_marker.scale = Vector3(marker_scale, marker_scale, marker_scale)


# --- the diorama's geometry -------------------------------------------------
func _process(delta: float) -> void:
	if not visible:
		return
	_apply_turn(delta)
	if _handle_pan(delta):
		# Held down, the view keeps moving; rebuilding mid-drag would free and
		# rebuild the terrain every frame, so it waits until the drag settles.
		_needs_rebuild = true
		_update_camera()
		_update_marker()
		return
	if _rows_built > GRID:
		if _needs_rebuild or _stale():
			_refresh(false)
		return
	_build_band()
	queue_redraw()


## Eases a keyed turn towards its target, so a quarter turn reads as the map
## rotating rather than as a different view appearing.
func _apply_turn(delta: float) -> void:
	if is_inf(_turn_target):
		return
	var difference := wrapf(_turn_target - _yaw, -PI, PI)
	if absf(difference) < 0.005:
		_yaw = _turn_target
		_turn_target = INF
	else:
		_yaw += difference * clampf(delta * TURN_RATE, 0.0, 1.0)
	_update_camera()
	queue_redraw()


## Turns one step further than the turn already running, so repeated presses add
## up instead of fighting each other.
func _turn_by(degrees: float) -> void:
	var from := _yaw if is_inf(_turn_target) else _turn_target
	_turn_target = from + deg_to_rad(degrees)


## Puts the view back on the isometric angle without moving it.
func reset_angle() -> void:
	_yaw = deg_to_rad(ISO_YAW)
	_pitch = deg_to_rad(ISO_PITCH)
	_turn_target = INF
	_update_camera()
	_refresh(false)


## Builds the next band of rows, then the trees that stand on it. A band repeats
## the row it shares with the band before it, so the two meet without a crack.
func _build_band() -> void:
	var first := _rows_built
	var last := mini(first + BAND_ROWS, GRID)
	if last <= first:
		_rows_built = GRID + 1
		return
	for row in range(first, last + 1):
		_fill_row(row)
	var node := Node3D.new()
	node.name = "Band_%d" % first
	node.position = Vector3(_base.x, 0.0, _base.y)
	_terrain_root.add_child(node)

	var ground := MeshInstance3D.new()
	ground.name = "Ground"
	ground.mesh = band_mesh(terrain, _base, _step, _heights, first, last)
	ground.material_override = _ground_material
	node.add_child(ground)

	var trees := _band_trees(first, last)
	if trees != null:
		node.add_child(trees)

	_bands.append(node)
	_rows_built = last


func _fill_row(row: int) -> void:
	var wz := _base.y + float(row) * _step
	var offset := row * (GRID + 1)
	for col in GRID + 1:
		_heights[offset + col] = terrain.height(_base.x + float(col) * _step, wz)


func _grid_height(row: int, col: int) -> float:
	return _heights[clampi(row, 0, GRID) * (GRID + 1) + clampi(col, 0, GRID)]


## One band of the height grid as a mesh. Static and separated from the node
## building so the test suite can check its winding without a running scene.
static func band_mesh(
	world_terrain: WorldTerrain, base: Vector2, step: float, heights: PackedFloat32Array,
	first_row: int, last_row: int
) -> ArrayMesh:
	var rows := last_row - first_row + 1
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	var indices := PackedInt32Array()
	verts.resize(rows * (GRID + 1))
	normals.resize(rows * (GRID + 1))
	colors.resize(rows * (GRID + 1))

	# The heights are read through a local helper because the grid's own edges
	# have to clamp rather than wrap.
	var at := func(row: int, col: int) -> float:
		return heights[clampi(row, 0, GRID) * (GRID + 1) + clampi(col, 0, GRID)]

	for r in rows:
		var row := first_row + r
		for col in GRID + 1:
			var h: float = at.call(row, col)
			var dx: float = (at.call(row, col + 1) - at.call(row, col - 1)) / (2.0 * step)
			var dz: float = (at.call(row + 1, col) - at.call(row - 1, col)) / (2.0 * step)
			var index := r * (GRID + 1) + col
			verts[index] = Vector3(float(col) * step, h, float(row) * step)
			normals[index] = Vector3(-dx, 1.0, -dz).normalized()
			colors[index] = world_terrain.ground_weights(
				base.x + float(col) * step,
				base.y + float(row) * step,
				h, Vector2(dx, dz).length()
			)

	# Two triangles per quad. Godot treats clockwise winding as the front face,
	# which for an upward-facing surface means the right-hand normal points down.
	# The index arithmetic differs from the world chunks' because this grid is
	# laid out by column first, but the order around the quad is the same.
	var stride := GRID + 1
	for r in rows - 1:
		for col in GRID:
			var a := r * stride + col
			indices.append_array([a, a + 1, a + stride, a + stride, a + 1, a + stride + 1])

	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


## The trees standing on one band's rows.
func _band_trees(first_row: int, last_row: int) -> MultiMeshInstance3D:
	var stride := maxi(1, int(round(float(GRID) / float(TREE_SIDE))))
	var instances := PackedFloat32Array()
	for row in range(first_row, last_row, stride):
		for col in range(0, GRID, stride):
			var wx := _base.x + float(col) * _step
			var wz := _base.y + float(row) * _step
			var chance := terrain.tree_chance(wx, wz)
			if chance <= 0.0 or _rng.randf() > chance:
				continue
			var h := _grid_height(row, col)
			# Well clear of the water, and with dry ground around it. A single
			# grid vertex can be a spike in a lagoon, and a tree standing on one
			# reads as a tree growing out of the sea.
			if h < terrain.water_level + 2.5 or h > settings.snow_line:
				continue
			var driest := minf(
				minf(_grid_height(row - stride, col), _grid_height(row + stride, col)),
				minf(_grid_height(row, col - stride), _grid_height(row, col + stride))
			)
			if driest < terrain.water_level + 1.0:
				continue
			var tree_scale := (0.85 + _rng.randf() * 0.45) * settings.tree_size * TREE_MAP_SCALE
			var basis := Basis(Vector3.UP, _rng.randf() * TAU).scaled(
				Vector3(tree_scale, tree_scale * (0.85 + _rng.randf() * 0.4), tree_scale)
			)
			if terrain.grows_conifers(wx, wz):
				# Narrower and taller, the same read as the world's conifers.
				basis = basis.scaled(Vector3(0.62, 1.3, 0.62))
			instances.append_array(ChunkBuild.pack_instance(
				Transform3D(basis, Vector3(wx, h - 0.05, wz)), _rng.randf(), 0.0
			))
	if instances.is_empty():
		return null

	var multimesh := MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.use_custom_data = true
	multimesh.mesh = PropMeshes.tree()
	multimesh.instance_count = int(instances.size() / float(ChunkBuild.INSTANCE_STRIDE))
	multimesh.buffer = instances
	# The map's trees are all inside the band, so the bounds are known without
	# scanning thousands of instances.
	multimesh.custom_aabb = AABB(
		Vector3(0.0, -80.0, 0.0),
		Vector3(_map_side + 2.0, _map_side + 200.0, _map_side + 2.0)
	)
	var node := MultiMeshInstance3D.new()
	node.name = "Trees"
	node.multimesh = multimesh
	node.material_override = _tree_material
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return node


# --- the marker's shape -----------------------------------------------------
## A flat chevron pointing along -Z, which is the direction a node with no
## rotation faces, so the marker can be turned by the player's own heading.
##
## Wound for an upward-facing surface. Godot treats clockwise winding as the
## front face, which puts the right-hand normal of an up-facing triangle on -Y;
## the test suite checks every triangle here against the engine's own PlaneMesh.
static func arrow_mesh() -> ArrayMesh:
	var verts := PackedVector3Array()
	var indices := PackedInt32Array()
	# Head: a back corner, the tip and the other back corner, which is
	# clockwise seen from above and so faces up.
	verts.append(Vector3(-0.62, 0.0, 0.12))
	verts.append(Vector3(0.0, 0.0, -1.0))
	verts.append(Vector3(0.62, 0.0, 0.12))
	indices.append_array([0, 1, 2])
	# Tail, laid out like a ground quad: the corner, then +x, then +z.
	var base := verts.size()
	verts.append(Vector3(-0.2, 0.0, 0.12))
	verts.append(Vector3(0.2, 0.0, 0.12))
	verts.append(Vector3(-0.2, 0.0, 0.72))
	verts.append(Vector3(0.2, 0.0, 0.72))
	indices.append_array([base, base + 1, base + 2])
	indices.append_array([base + 2, base + 1, base + 3])

	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


# --- input ------------------------------------------------------------------
func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var button := event as InputEventMouseButton
		if button.button_index == MOUSE_BUTTON_WHEEL_UP:
			_zoom(-ZOOM_STEP)
		elif button.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_zoom(ZOOM_STEP)
		elif button.button_index == MOUSE_BUTTON_LEFT:
			if button.pressed and show_close_button and _close_rect().has_point(button.position):
				close_requested.emit()
				return
			_dragging = button.pressed
		elif button.button_index == MOUSE_BUTTON_RIGHT:
			_orbiting = button.pressed
	elif event is InputEventMouseMotion and _dragging:
		var motion := event as InputEventMouseMotion
		# The drag moves the land with the cursor, so the centre goes the other
		# way. The view is turned, so the drag has to be turned back into world
		# axes first, or panning runs diagonally.
		var per_pixel := span / maxf(size.y, 1.0)
		var turned := Vector2(motion.relative.x, motion.relative.y).rotated(-_yaw)
		center -= turned * per_pixel
		_needs_rebuild = _stale()
		_update_camera()
		_update_marker()
		queue_redraw()
	elif event is InputEventMouseMotion and _orbiting:
		var motion := event as InputEventMouseMotion
		var per_pixel := deg_to_rad(ORBIT_DEGREES_PER_PIXEL)
		# The land follows the cursor here too: dragging right turns the camera
		# the other way, which is what makes the ground appear to move right.
		_yaw -= motion.relative.x * per_pixel
		# Dragging down tips the view over to look more from above.
		_pitch = clampf(
			_pitch + motion.relative.y * per_pixel, deg_to_rad(MIN_PITCH), deg_to_rad(MAX_PITCH)
		)
		_turn_target = INF
		_needs_rebuild = _stale()
		_update_camera()
		queue_redraw()


## Held directions pan the map. Polled rather than event-driven so the map needs
## no keyboard focus, which it cannot have while the game is paused behind it.
## Returns whether the view moved.
func _handle_pan(delta: float) -> bool:
	var direction := Vector2.ZERO
	if Input.is_action_pressed("ui_left") or Input.is_action_pressed("move_left"):
		direction.x -= 1.0
	if Input.is_action_pressed("ui_right") or Input.is_action_pressed("move_right"):
		direction.x += 1.0
	if Input.is_action_pressed("ui_up") or Input.is_action_pressed("move_forward"):
		direction.y -= 1.0
	if Input.is_action_pressed("ui_down") or Input.is_action_pressed("move_back"):
		direction.y += 1.0
	if direction == Vector2.ZERO:
		return false
	center += direction.normalized() * span * PAN_RATE * delta
	return true


func _zoom(amount: float) -> void:
	span = clampf(span + amount, MIN_SPAN, MAX_SPAN)
	_update_camera()
	_update_marker()
	_needs_rebuild = _stale()
	if _needs_rebuild:
		_refresh(false)
	queue_redraw()


func _close_rect() -> Rect2:
	return Rect2(size.x - 168.0, size.y - 44.0, 148.0, 30.0)


func _unhandled_input(event: InputEvent) -> void:
	# visible_in_tree, not visible: the HUD hides the layer this map sits in, so
	# the map's own flag stays true and a plain check here let a closed map eat
	# the turn keys - E among them - out of the middle of the game.
	if not is_visible_in_tree():
		return
	var key := event as InputEventKey
	if key == null or not key.pressed or key.echo:
		return
	match key.keycode:
		KEY_C:
			reset_view()
			_refresh(true)
		KEY_R:
			reset_angle()
		KEY_Q:
			_turn_by(-TURN_STEP)
		KEY_E:
			_turn_by(TURN_STEP)
		_:
			return
	get_viewport().set_input_as_handled()


# --- chrome -----------------------------------------------------------------
func _draw() -> void:
	if embedded:
		return
	var font := get_theme_default_font()
	if font == null:
		return
	_draw_readout(font)
	if show_close_button:
		_draw_close()


func _draw_readout(font: Font) -> void:
	var world_name := settings.world_name if settings != null else "Wilderness"
	var seed_text := str(settings.world_seed) if settings != null else "0"
	var lines := [
		"%s   ·   seed %s   ·   top of the map is %s" % [world_name, seed_text, _facing_name()],
		"%.0f, %.0f   ·   %s across   ·   drag to pan, right-drag to turn, Q and E to spin, wheel to zoom, R to reset, C to recentre" % [
			center.x, center.y,
			"%.1f km" % (span / 1000.0) if span >= 1000.0 else "%.0f m" % span,
		],
	]
	if _rows_built <= GRID:
		lines[1] = "building the view…   %d%%" % int(100.0 * float(_rows_built) / float(GRID))
	var y := 20.0
	for line in lines:
		# A shadow first, because the map is a photograph of bright ground and
		# white text vanishes against snow.
		draw_string(font, Vector2(21.0, y + 1.0), line, HORIZONTAL_ALIGNMENT_LEFT, -1, 14, Color(0, 0, 0, 0.55))
		draw_string(font, Vector2(20.0, y), line, HORIZONTAL_ALIGNMENT_LEFT, -1, 14, Color(1, 1, 1, 0.92))
		y += 20.0


## The compass direction that appears at the top of the map, so a turned view can
## be read against the world's own north. World -Z is taken as north, which is
## the direction a node with no rotation faces.
func _facing_name() -> String:
	const NAMES := ["N", "NE", "E", "SE", "S", "SW", "W", "NW"]
	var bearing := wrapf(-_yaw, 0.0, TAU)
	return str(NAMES[int(round(bearing / (TAU / 8.0))) % 8])


func _draw_close() -> void:
	var font := get_theme_default_font()
	if font == null:
		return
	var box := _close_rect()
	draw_rect(box, Color(0, 0, 0, 0.45), true)
	draw_rect(box, Color(1, 1, 1, 0.25), false, 1.0)
	draw_string(font, box.position + Vector2(0, 20), "Close  (Esc or M)",
		HORIZONTAL_ALIGNMENT_CENTER, box.size.x, 13, Color(1, 1, 1, 0.85))
