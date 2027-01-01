extends RefCounted

## Session state that outlives a single scene: which world is open, scene
## transitions with a fade, and the player's preferences.
##
## Reached by preloading the script rather than by an autoload or a global class
## name:
##
## [codeblock]
## const GameState := preload("res://scripts/core/game_state.gd")
##
## GameState.start_world(world)
## [/codeblock]
##
## Everything is static, so there is one set of values for the whole run and no
## node to keep alive. The only thing that needs a place in the scene tree is the
## fade overlay used between scenes, and that is created under the tree's root
## the first time it is needed: the root is the one node that survives a scene
## change, so the overlay gets the lifetime an autoload would have had.

const SCENE_MAIN_MENU := "res://scenes/main_menu.tscn"
const SCENE_WORLD := "res://scenes/world.tscn"
const PREF_PATH := "user://preferences.cfg"
const FADE_LAYER_NAME := "GameStateFade"

## Preloaded by path so this resolves in every context, with no dependence on
## the project's class cache or autoload list being current.
const WorldLibrary := preload("res://scripts/core/world_library.gd")

# --- session ----------------------------------------------------------------
## The world currently being played, or null in the menus.
static var active_world: WorldSettings

static var _play_started_at: float = 0.0
static var _transitioning := false
static var _fade_layer: CanvasLayer
static var _fade_rect: ColorRect

# --- preferences ------------------------------------------------------------
static var mouse_sensitivity: float = 0.0022
static var invert_y: bool = false
static var field_of_view: float = 90.0
static var master_volume: float = 1.0
## Multiplies the active world's view distance, so players can trade draw
## distance for frame rate without editing the world.
static var view_distance_scale: float = 1.0
static var grass_enabled: bool = true
static var show_fps: bool = false
static var fullscreen: bool = false


## Runs once, when this script is first loaded, so preferences are in place
## before anything asks for them.
static func _static_init() -> void:
	load_preferences()


static func _scene_tree() -> SceneTree:
	return Engine.get_main_loop() as SceneTree


## The overlay scene transitions fade through. It lives under the tree root, so
## it outlives the scene being replaced and can fade the new one back in.
static func _fade() -> ColorRect:
	if _fade_rect != null and is_instance_valid(_fade_rect):
		return _fade_rect
	var tree := _scene_tree()
	if tree == null or tree.root == null:
		return null
	_fade_layer = CanvasLayer.new()
	_fade_layer.name = FADE_LAYER_NAME
	_fade_layer.layer = 128
	# Pausing the game must not freeze the thing that unpauses it.
	_fade_layer.process_mode = Node.PROCESS_MODE_ALWAYS
	tree.root.add_child(_fade_layer)
	_fade_rect = ColorRect.new()
	_fade_rect.color = Color("0b0e11")
	_fade_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	_fade_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_fade_rect.modulate.a = 0.0
	_fade_layer.add_child(_fade_rect)
	return _fade_rect


## Starts a session: records the world and the start time, then opens the game.
static func start_world(settings: WorldSettings) -> void:
	active_world = settings
	if settings != null:
		WorldLibrary.mark_played(settings)
	_play_started_at = Time.get_ticks_msec() / 1000.0
	transition_to(SCENE_WORLD)


## Banks the play time and clears the session. Safe to call more than once.
static func end_session() -> void:
	if active_world == null:
		return
	var now := Time.get_ticks_msec() / 1000.0
	var elapsed := now - _play_started_at
	_play_started_at = now
	if elapsed > 0.0 and elapsed < 86400.0:
		WorldLibrary.mark_played(active_world, elapsed)
	active_world = null


static func to_main_menu() -> void:
	end_session()
	transition_to(SCENE_MAIN_MENU)


## Fades out, swaps scene, fades back in. Re-entries are ignored.
static func transition_to(scene_path: String) -> void:
	if _transitioning:
		return
	var tree := _scene_tree()
	if tree == null:
		return
	var fade := _fade()
	if fade == null:
		tree.change_scene_to_file(scene_path)
		return
	_transitioning = true
	if tree.paused:
		tree.paused = false
	var tween := _fade_layer.create_tween()
	tween.tween_property(fade, "modulate:a", 1.0, 0.22)
	tween.tween_callback(func() -> void: tree.change_scene_to_file(scene_path))
	tween.tween_interval(0.08)
	tween.tween_property(fade, "modulate:a", 0.0, 0.3)
	tween.tween_callback(func() -> void: _transitioning = false)


static func is_transitioning() -> bool:
	return _transitioning


## The view distance a world should load with, after the player's preference.
static func effective_view_distance(settings: WorldSettings) -> int:
	if settings == null:
		return 4
	return maxi(2, mini(12, roundi(float(settings.view_distance) * view_distance_scale)))


static func effective_grass_radius(settings: WorldSettings) -> int:
	if settings == null or not grass_enabled:
		return 0
	return settings.grass_field_radius


# --- preferences ------------------------------------------------------------
static func set_preference(key: String, value: Variant) -> void:
	match key:
		"mouse_sensitivity":
			mouse_sensitivity = clampf(float(value), 0.0004, 0.01)
		"invert_y":
			invert_y = bool(value)
		"field_of_view":
			field_of_view = clampf(float(value), 60.0, 120.0)
		"master_volume":
			master_volume = clampf(float(value), 0.0, 1.0)
			_apply_volume()
		"view_distance_scale":
			view_distance_scale = clampf(float(value), 0.5, 2.0)
		"grass_enabled":
			grass_enabled = bool(value)
		"show_fps":
			show_fps = bool(value)
		"fullscreen":
			fullscreen = bool(value)
			DisplayServer.window_set_mode(
				DisplayServer.WINDOW_MODE_FULLSCREEN if fullscreen else DisplayServer.WINDOW_MODE_WINDOWED
			)
		_:
			push_warning("Unknown preference: %s" % key)
			return
	save_preferences()


static func get_preference(key: String) -> Variant:
	match key:
		"mouse_sensitivity":
			return mouse_sensitivity
		"invert_y":
			return invert_y
		"field_of_view":
			return field_of_view
		"master_volume":
			return master_volume
		"view_distance_scale":
			return view_distance_scale
		"grass_enabled":
			return grass_enabled
		"show_fps":
			return show_fps
		"fullscreen":
			return fullscreen
	return null


static func save_preferences() -> void:
	var config := ConfigFile.new()
	for key: String in _preference_keys():
		config.set_value("player", key, get_preference(key))
	config.save(PREF_PATH)


## Reads the saved preferences straight into the static values. It deliberately
## does not go through [method set_preference], so loading cannot write the file
## back or force the window into fullscreen behind the player.
static func load_preferences() -> void:
	var config := ConfigFile.new()
	if config.load(PREF_PATH) == OK:
		mouse_sensitivity = clampf(float(config.get_value("player", "mouse_sensitivity", mouse_sensitivity)), 0.0004, 0.01)
		invert_y = bool(config.get_value("player", "invert_y", invert_y))
		field_of_view = clampf(float(config.get_value("player", "field_of_view", field_of_view)), 60.0, 120.0)
		master_volume = clampf(float(config.get_value("player", "master_volume", master_volume)), 0.0, 1.0)
		view_distance_scale = clampf(float(config.get_value("player", "view_distance_scale", view_distance_scale)), 0.5, 2.0)
		grass_enabled = bool(config.get_value("player", "grass_enabled", grass_enabled))
		show_fps = bool(config.get_value("player", "show_fps", show_fps))
		fullscreen = bool(config.get_value("player", "fullscreen", fullscreen))
	_apply_volume()


static func _apply_volume() -> void:
	AudioServer.set_bus_volume_db(0, linear_to_db(maxf(master_volume, 0.0001)))


static func _preference_keys() -> PackedStringArray:
	return PackedStringArray([
		"mouse_sensitivity",
		"invert_y",
		"field_of_view",
		"master_volume",
		"view_distance_scale",
		"grass_enabled",
		"show_fps",
		"fullscreen",
	])
