class_name WorldMap
extends Control

## A top-down map of the wilderness, drawn from the same terrain functions the
## world is built from, so what it shows is what is there.
##
## Rendering a map means sampling the terrain once per pixel, which is far too
## much work for one frame, so the work is spread over several frames and the
## result is filled in progressively. The climate is sampled on a coarse grid
## and interpolated, because it varies over kilometres while the shape of the
## land varies over metres.
##
## One instance serves three jobs: the full-screen map in game, the preview in
## the worlds list, and standing alone in the map scene.

## Emitted when the close button is used, so whoever opened the map can dismiss
## it without knowing anything else about it.
signal close_requested

const GameState := preload("res://scripts/core/game_state.gd")
const WorldLibrary := preload("res://scripts/core/world_library.gd")

## Ground shading for the map, so ridges and valleys are readable.
const HILLSHADE_DIRECTION := Vector3(-0.55, 0.68, -0.48)
## Pixels between climate samples. Climate is a large-scale field, so sampling it
## sparsely and interpolating is invisible and much cheaper.
const CLIMATE_STEP := 8
## Rows of pixels to sample per frame. Sampling one pixel costs about a dozen
## noise lookups, so this is the dial that decides how much of the frame budget
## the map is allowed to spend while it fills in.
const ROWS_PER_FRAME := 6
## Longest side of the rendered map texture. The map is stylised and scaled up
## with nearest filtering, so more pixels than this buy nothing but waiting.
const MAX_RESOLUTION := 240

@export var show_close_button := false
## When embedded in a menu, the map fills its parent and adds no window chrome.
@export var embedded := false
## Whether the view keeps re-centring on the player as they walk.
@export var follow_player := true

var terrain: WorldTerrain
var settings: WorldSettings

## World-space point at the centre of the view.
var center := Vector2.ZERO
## World units covered across the map's short side.
var span := 900.0
var player_position := Vector2.ZERO
var player_heading := 0.0

var _resolution := 0
var _image: Image
var _texture: ImageTexture
var _heights := PackedFloat32Array()
var _climate := PackedFloat32Array()
var _climate_res := 0
var _rows_coloured := 0
var _rendering := false
var _dragging := false
var _follow_player := true

const MIN_SPAN := 120.0
const MAX_SPAN := 6000.0


func _ready() -> void:
	_follow_player = follow_player
	# A map with no world of its own falls back to the one that was last open,
	# so running this scene on its own still shows something.
	if terrain == null:
		var active := GameState.active_world
		if active == null:
			active = WorldLibrary.most_recent_world()
		if active == null:
			active = WorldSettings.new()
		settings = active
		terrain = WorldTerrain.new(active)
	mouse_filter = Control.MOUSE_FILTER_STOP
	focus_mode = Control.FOCUS_ALL
	_start_render()


func focus_on_player(world_terrain: WorldTerrain, world_settings: WorldSettings) -> void:
	terrain = world_terrain
	settings = world_settings
	_follow_player = true
	var player := get_tree().get_first_node_in_group("player") as Node3D
	if player != null:
		player_position = Vector2(player.global_position.x, player.global_position.z)
		center = player_position
	_start_render()


## Points the map at a fixed patch of a world, with no player to follow. Used
## for the preview in the world list and the world editor.
func show_area(
	world_terrain: WorldTerrain, world_settings: WorldSettings, world_center: Vector2, world_span: float
) -> void:
	terrain = world_terrain
	settings = world_settings
	center = world_center
	span = clampf(world_span, MIN_SPAN, MAX_SPAN)
	_follow_player = false
	_start_render()


# --- render pipeline --------------------------------------------------------
func _start_render() -> void:
	if terrain == null:
		return
	# The map is stylised and scaled up with nearest filtering, so rendering it
	# at the window's full resolution would only make it slower to appear.
	_resolution = clampi(int(minf(size.x, size.y) / 3.0) if size.y > 1.0 else MAX_RESOLUTION, 96, MAX_RESOLUTION)
	_image = Image.create_empty(_resolution, _resolution, false, Image.FORMAT_RGB8)
	_heights.resize(_resolution * _resolution)
	_climate_res = int(ceil(float(_resolution) / float(CLIMATE_STEP))) + 2
	# Two values per climate cell: dryness and how forested it is.
	_climate.resize(_climate_res * _climate_res * 2)
	_rows_coloured = 0
	_rendering = true
	_build_climate()
	queue_redraw()


func _world_step() -> float:
	return span / float(_resolution)


func _origin() -> Vector2:
	return center - Vector2(span, span) * 0.5


func _world_of(ix: int, iy: int) -> Vector2:
	var step := _world_step()
	var corner := _origin()
	return Vector2(corner.x + ix * step, corner.y + iy * step)


## The climate fields, sampled sparsely. Filling this costs a fraction of the
## per-pixel pass, so it is not worth spreading over frames.
func _build_climate() -> void:
	var step := _world_step() * CLIMATE_STEP
	var corner := _origin()
	for cy in _climate_res:
		for cx in _climate_res:
			var x := corner.x + cx * step
			var z := corner.y + cy * step
			var index := (cy * _climate_res + cx) * 2
			_climate[index] = terrain.dryness(x, z)
			_climate[index + 1] = 1.0 if terrain.is_forest(x, z) else 0.0


## Bilinear lookup into the coarse climate grid, so a pixel in between two
## samples gets a climate value blended from all four around it.
func _sample_climate(ix: int, iy: int) -> Vector2:
	var fx := float(ix) / float(CLIMATE_STEP)
	var fy := float(iy) / float(CLIMATE_STEP)
	var cx := mini(int(fx), _climate_res - 2)
	var cy := mini(int(fy), _climate_res - 2)
	var tx := fx - cx
	var ty := fy - cy
	var top_left := (cy * _climate_res + cx) * 2
	var top_right := top_left + 2
	var bottom_left := ((cy + 1) * _climate_res + cx) * 2
	var bottom_right := bottom_left + 2
	var dry := lerpf(
		lerpf(_climate[top_left], _climate[top_right], tx),
		lerpf(_climate[bottom_left], _climate[bottom_right], tx),
		ty
	)
	var forest := lerpf(
		lerpf(_climate[top_left + 1], _climate[top_right + 1], tx),
		lerpf(_climate[bottom_left + 1], _climate[bottom_right + 1], tx),
		ty
	)
	return Vector2(dry, forest)


func _process(_delta: float) -> void:
	if not _rendering:
		if _follow_player:
			var player := get_tree().get_first_node_in_group("player") as Node3D
			if player != null:
				var here := Vector2(player.global_position.x, player.global_position.z)
				player_heading = player.rotation.y
				if here.distance_to(player_position) > span * 0.08:
					player_position = here
					center = here
					_start_render()
				else:
					player_position = here
					queue_redraw()
		return

	var res := _resolution
	var step := _world_step()
	var corner := _origin()
	var rows := mini(ROWS_PER_FRAME, res - _rows_coloured)
	for r in rows:
		var iy := _rows_coloured
		for ix in res:
			_heights[iy * res + ix] = terrain.height(corner.x + ix * step, corner.y + iy * step)
		# Colour the row two above, which now has both neighbours known.
		if iy >= 2:
			_colour_row(iy - 2, step)
		_rows_coloured += 1
	if _rows_coloured >= res:
		_colour_row(res - 2, step)
		_colour_row(res - 1, step)
		_texture = ImageTexture.create_from_image(_image)
		_rendering = false
	queue_redraw()


func _colour_row(iy: int, step: float) -> void:
	var res := _resolution
	var light := HILLSHADE_DIRECTION.normalized()
	var up := mini(iy + 1, res - 1)
	var down := maxi(iy - 1, 0)
	for ix in res:
		var index := iy * res + ix
		var left := _heights[iy * res + maxi(ix - 1, 0)]
		var right := _heights[iy * res + mini(ix + 1, res - 1)]
		var back := _heights[down * res + ix]
		var front := _heights[up * res + ix]
		var dx := (right - left) / (2.0 * step)
		var dz := (front - back) / (2.0 * step)
		var slope_value := sqrt(dx * dx + dz * dz)
		var height_value := _heights[index]
		var climate := _sample_climate(ix, iy)
		var col := terrain.map_pixel(height_value, slope_value, climate.x, climate.y > 0.5)
		# Shade by the surface normal so relief reads even in flat colour.
		var normal := Vector3(-dx, 1.0, -dz).normalized()
		var shade := clampf(normal.dot(light) * 0.85 + 0.35, 0.55, 1.35)
		_image.set_pixel(ix, iy, Color(col.r * shade, col.g * shade, col.b * shade))


# --- drawing ----------------------------------------------------------------
func _map_rect() -> Rect2:
	var margin := 0.0 if embedded else 18.0
	return Rect2(Vector2(margin, margin), size - Vector2(margin, margin) * 2.0)


func _draw() -> void:
	var rect := _map_rect()
	draw_rect(rect, Color("0a0d0f"), true)
	if _texture != null:
		# Nearest filtering keeps the map's pixel grid crisp at any zoom.
		draw_texture_rect(_texture, rect, false)
	_draw_grid(rect)
	_draw_marker(rect)
	if not embedded:
		_draw_scale(rect)
		_draw_legend(rect)
		_draw_readout(rect)
		if show_close_button:
			_draw_close(rect)


func _draw_grid(rect: Rect2) -> void:
	# A one kilometre grid, so distance on the map can be judged at a glance.
	var grid := 1000.0
	while span / grid > 12.0:
		grid *= 2.0
	while span / grid < 3.0:
		grid *= 0.5
	var corner := _origin()
	var first_x := ceilf(corner.x / grid) * grid
	var x := first_x
	while x < corner.x + span:
		var px := rect.position.x + (x - corner.x) / span * rect.size.x
		draw_line(Vector2(px, rect.position.y), Vector2(px, rect.end.y), Color(1, 1, 1, 0.06), 1.0)
		x += grid
	var first_y := ceilf(corner.y / grid) * grid
	var y := first_y
	while y < corner.y + span:
		var py := rect.position.y + (y - corner.y) / span * rect.size.y
		draw_line(Vector2(rect.position.x, py), Vector2(rect.end.x, py), Color(1, 1, 1, 0.06), 1.0)
		y += grid


func _world_to_screen(world: Vector2, rect: Rect2) -> Vector2:
	var corner := _origin()
	return rect.position + (world - corner) / span * rect.size


func _draw_marker(rect: Rect2) -> void:
	if player_position == Vector2.ZERO and not _follow_player:
		return
	var point := _world_to_screen(player_position, rect)
	if not rect.has_point(point):
		# Off the edge: pin an arrow to the border instead of losing the player.
		point.x = clampf(point.x, rect.position.x + 12.0, rect.end.x - 12.0)
		point.y = clampf(point.y, rect.position.y + 12.0, rect.end.y - 12.0)
		draw_circle(point, 5.0, UiTheme.ACCENT_HOT)
		draw_arc(point, 8.0, 0.0, TAU, 20, Color(0, 0, 0, 0.65), 2.0)
		return
	# A view cone plus a dot, so heading is readable as well as position.
	var forward := Vector2(sin(player_heading), -cos(player_heading))
	var side := Vector2(-forward.y, forward.x)
	var cone := PackedVector2Array([
		point,
		point + forward * 26.0 + side * 12.0,
		point + forward * 26.0 - side * 12.0,
	])
	draw_colored_polygon(cone, Color(UiTheme.ACCENT.r, UiTheme.ACCENT.g, UiTheme.ACCENT.b, 0.28))
	draw_circle(point, 5.0, UiTheme.ACCENT_HOT)
	draw_arc(point, 5.0, 0.0, TAU, 20, Color(0.05, 0.08, 0.05, 0.9), 2.0)


func _draw_scale(rect: Rect2) -> void:
	var font := get_theme_default_font()
	if font == null:
		return
	# Pick a round distance that covers about a fifth of the map.
	var distance := span * 0.2
	var magnitude := pow(10.0, floor(log(distance) / log(10.0)))
	var nice := magnitude
	for factor in [1.0, 2.0, 5.0, 10.0]:
		if magnitude * factor <= distance * 1.6:
			nice = magnitude * factor
	var length := nice / span * rect.size.x
	var origin := Vector2(rect.position.x + 20.0, rect.end.y - 26.0)
	draw_line(origin, origin + Vector2(length, 0), Color(1, 1, 1, 0.85), 2.0)
	draw_line(origin + Vector2(0, -5), origin + Vector2(0, 5), Color(1, 1, 1, 0.85), 2.0)
	draw_line(origin + Vector2(length, -5), origin + Vector2(length, 5), Color(1, 1, 1, 0.85), 2.0)
	var text := "%s m" % str(roundi(nice)) if nice < 1000.0 else "%s km" % String.num(nice / 1000.0, 1)
	draw_string(font, origin + Vector2(0, -10), text, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color(1, 1, 1, 0.8))


func _draw_legend(rect: Rect2) -> void:
	var font := get_theme_default_font()
	if font == null or settings == null:
		return
	var entries: Array = [
		["Water", settings.water_shallow],
		["Plains", settings.grass_lush],
		["Desert", settings.sand],
		["Rock", settings.rock],
		["Snow", settings.snow],
	]
	# Below the readout, which also sits in the top-left corner. Drawn at the
	# same height the two would overprint each other.
	var origin := Vector2(rect.position.x + 20.0, rect.position.y + 68.0)
	var y := origin.y
	for entry in entries:
		draw_rect(Rect2(origin.x, y - 9.0, 12.0, 12.0), entry[1], true)
		draw_string(font, Vector2(origin.x + 18.0, y), entry[0], HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color(1, 1, 1, 0.72))
		y += 18.0


func _draw_readout(rect: Rect2) -> void:
	var font := get_theme_default_font()
	if font == null:
		return
	var name_text := settings.world_name if settings != null else "Wilderness"
	var seed_text := str(settings.world_seed) if settings != null else "0"
	var lines := [
		"%s   ·   seed %s" % [name_text, seed_text],
		"x %.0f   z %.0f   ·   %s across   ·   drag to pan, wheel to zoom, C to recentre" % [
			center.x, center.y,
			"%.1f km" % (span / 1000.0) if span >= 1000.0 else "%.0f m" % span,
		],
	]
	var y := rect.position.y + 20.0
	for line in lines:
		draw_string(font, Vector2(rect.position.x + 20.0, y), line, HORIZONTAL_ALIGNMENT_LEFT, -1, 14, Color(1, 1, 1, 0.85))
		y += 20.0
	# Where the map is still filling in.
	if _rendering:
		var percent := int(100.0 * float(_rows_coloured) / float(maxi(_resolution, 1)))
		draw_string(font, Vector2(rect.position.x + 20.0, rect.end.y - 46.0),
			"mapping…  %d%%" % percent, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, UiTheme.ACCENT_HOT)


func _draw_close(rect: Rect2) -> void:
	var font := get_theme_default_font()
	if font == null:
		return
	var box := Rect2(rect.end.x - 168.0, rect.end.y - 44.0, 148.0, 30.0)
	draw_rect(box, Color(0, 0, 0, 0.45), true)
	draw_rect(box, Color(1, 1, 1, 0.25), false, 1.0)
	draw_string(font, box.position + Vector2(0, 20), "Close  (Esc or M)",
		HORIZONTAL_ALIGNMENT_CENTER, box.size.x, 13, Color(1, 1, 1, 0.85))


# --- interaction ------------------------------------------------------------
func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var button := event as InputEventMouseButton
		if button.button_index == MOUSE_BUTTON_WHEEL_UP and button.pressed:
			_zoom(0.82)
			accept_event()
		elif button.button_index == MOUSE_BUTTON_WHEEL_DOWN and button.pressed:
			_zoom(1.22)
			accept_event()
		elif button.button_index == MOUSE_BUTTON_LEFT:
			_dragging = button.pressed
			# Dragging stops the view chasing the player until recentred.
			if button.pressed:
				_follow_player = false
			accept_event()
		elif button.button_index == MOUSE_BUTTON_RIGHT and button.pressed:
			_recenter()
			accept_event()
	elif event is InputEventMouseMotion and _dragging:
		var motion := event as InputEventMouseMotion
		var rect := _map_rect()
		if rect.size.x > 1.0:
			center -= motion.relative * (span / rect.size.x)
			_start_render()
		accept_event()


func _shortcut_input(event: InputEvent) -> void:
	# A closed map must not answer for the keys it uses: this node is kept alive
	# behind a hidden parent, so its own visible flag is no test of whether the
	# player can see it.
	if not is_visible_in_tree():
		return
	if not embedded and event.is_action_pressed("toggle_map"):
		close_requested.emit()
		accept_event()
		return
	if event is InputEventKey and event.pressed and not event.echo:
		match (event as InputEventKey).keycode:
			KEY_C:
				_recenter()
				accept_event()
			KEY_EQUAL, KEY_KP_ADD:
				_zoom(0.82)
				accept_event()
			KEY_MINUS, KEY_KP_SUBTRACT:
				_zoom(1.22)
				accept_event()


func _zoom(factor: float) -> void:
	span = clampf(span * factor, MIN_SPAN, MAX_SPAN)
	_start_render()


func _recenter() -> void:
	_follow_player = true
	var player := get_tree().get_first_node_in_group("player") as Node3D
	if player != null:
		player_position = Vector2(player.global_position.x, player.global_position.z)
	center = player_position
	_start_render()


func _notification(what: int) -> void:
	if what != NOTIFICATION_RESIZED or not is_inside_tree() or terrain == null:
		return
	# Only start over if the size change would actually change the resolution;
	# otherwise every layout pass would throw the work away.
	var wanted := clampi(int(minf(size.x, size.y) / 3.0) if size.y > 1.0 else MAX_RESOLUTION, 96, MAX_RESOLUTION)
	if wanted != _resolution:
		_start_render()
