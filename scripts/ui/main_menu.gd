extends Node3D

## The title screen, over the game's own wilderness.
##
## Rather than a painted backdrop, this runs the real streaming world behind the
## menu and drifts a camera across it, so the first thing a player sees is the
## thing they are about to explore. It is the same [WildernessWorld] the game
## uses, with collision switched off and a smaller view distance, so it is also
## the first proof that the world generator works.
##
## The world shown is the one they would resume: their most recently played
## world, or a freshly seeded one if they have none.

## How far the camera drifts from the origin before the circle brings it back.
const DRIFT_RADIUS := 1400.0

const GameState := preload("res://scripts/core/game_state.gd")
const WorldLibrary := preload("res://scripts/core/world_library.gd")
## Slow enough to feel like a flyover rather than a drive.
const DRIFT_SPEED := 0.012
## Height above the terrain the camera is held at, and how much it bobs.
const CAMERA_HEIGHT := 26.0
const CAMERA_BOB := 9.0

var _world: WildernessWorld
var _flyer: Node3D
var _time := 0.0

var _ui_root: Control
var _title_column: Control
var _page_root: Control
var _page_slot: Control
var _scrim: Control
var _worlds_panel: WorldListPanel
var _editor_panel: WorldEditorPanel


func _ready() -> void:
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_build_backdrop()
	_build_ui()
	_show_page("")


# --- the world behind the menu ----------------------------------------------
func _build_backdrop() -> void:
	var showcase := WorldLibrary.most_recent_world()
	if showcase == null:
		showcase = WorldSettings.new()
	# A copy on a smaller budget: the menu needs to look right, not to be
	# walkable, and it must not pay for collision it will never use.
	var settings: WorldSettings = showcase.clone()
	settings.view_distance = mini(settings.view_distance, 5)
	settings.grass_field_radius = mini(settings.grass_field_radius, 2)
	settings.physics_radius = 0

	var sky := Sky.new()
	var panorama := PanoramaSkyMaterial.new()
	panorama.panorama = load("res://textures/sky/sky_sunny007_hdr.exr")
	sky.sky_material = panorama

	var environment := Environment.new()
	environment.background_mode = Environment.BG_SKY
	environment.sky = sky
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	environment.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	environment.tonemap_mode = Environment.TONE_MAPPER_AGX
	environment.tonemap_white = 6.0
	environment.fog_enabled = true
	environment.fog_light_color = Color(0.62, 0.71, 0.82)
	environment.fog_density = settings.fog_density
	environment.fog_sky_affect = 0.6
	environment.glow_enabled = true
	environment.glow_bloom = 0.06
	environment.glow_hdr_threshold = 0.9
	environment.volumetric_fog_enabled = true
	environment.volumetric_fog_density = 0.008
	environment.volumetric_fog_length = 190.0
	environment.adjustment_enabled = true
	environment.adjustment_contrast = 1.04
	environment.adjustment_saturation = 1.14

	_world = WildernessWorld.new()
	_world.name = "Backdrop"
	_world.settings_override = settings
	_world.collision_enabled = false
	_world.player_path = NodePath("Flyer")
	_world.chunk_root_path = NodePath("Chunks")
	_world.water_path = NodePath("Water")
	_world.environment_path = NodePath("WorldEnvironment")

	# The nodes the world looks up are built first, because it resolves those
	# paths the moment it enters the tree.
	var world_environment := WorldEnvironment.new()
	world_environment.name = "WorldEnvironment"
	world_environment.environment = environment
	_world.add_child(world_environment)

	var sun := DirectionalLight3D.new()
	sun.name = "Sun"
	sun.transform = Transform3D(
		Vector3(-0.6691305, 0.4368096, -0.60121685),
		Vector3(0, 0.809017, 0.58778524),
		Vector3(0.74314487, 0.39330503, -0.54133797),
		Vector3.ZERO
	)
	sun.light_energy = 1.15
	sun.light_angular_distance = 0.6
	sun.shadow_enabled = true
	sun.shadow_normal_bias = 1.5
	sun.directional_shadow_max_distance = 280.0
	_world.add_child(sun)

	var chunks := Node3D.new()
	chunks.name = "Chunks"
	_world.add_child(chunks)

	var water := MeshInstance3D.new()
	water.name = "Water"
	var plane := PlaneMesh.new()
	plane.size = Vector2(520, 520)
	plane.subdivide_width = 150
	plane.subdivide_depth = 150
	water.mesh = plane
	_world.add_child(water)

	_flyer = Node3D.new()
	_flyer.name = "Flyer"
	var camera := Camera3D.new()
	camera.name = "Camera3D"
	camera.fov = 78.0
	camera.far = 1500.0
	camera.position = Vector3(0, 0, 0)
	camera.rotation = Vector3(-0.13, 0, 0)
	_flyer.add_child(camera)
	_world.add_child(_flyer)

	add_child(_world)


func _process(delta: float) -> void:
	if _world == null or _world.terrain == null or _flyer == null:
		return
	_time += delta
	var angle := _time * DRIFT_SPEED
	var x := cos(angle) * DRIFT_RADIUS
	var z := sin(angle) * DRIFT_RADIUS
	# Hold a steady height above the ground so the flyover follows the land
	# instead of ploughing through a mountain.
	var ground := _world.terrain.height(x, z)
	var target := Vector3(x, ground + CAMERA_HEIGHT + sin(_time * 0.09) * CAMERA_BOB, z)
	_flyer.global_position = _flyer.global_position.lerp(target, clampf(delta * 1.4, 0.0, 1.0))
	# Face along the circle, which is the tangent of the drift path.
	_flyer.rotation.y = atan2(-sin(angle), cos(angle))


# --- the interface ----------------------------------------------------------
func _build_ui() -> void:
	var layer := CanvasLayer.new()
	layer.name = "UI"
	add_child(layer)

	_ui_root = Control.new()
	_ui_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	UiKit.style(_ui_root)
	layer.add_child(_ui_root)

	_scrim = _build_scrim()
	_ui_root.add_child(_scrim)

	_build_title_column()

	_page_root = Control.new()
	_page_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	_page_root.visible = false
	_ui_root.add_child(_page_root)

	var page_scrim := ColorRect.new()
	page_scrim.color = Color(0.03, 0.04, 0.05, 0.9)
	page_scrim.set_anchors_preset(Control.PRESET_FULL_RECT)
	_page_root.add_child(page_scrim)

	var body := UiKit.margins(40, 28, 40, 28)
	body.set_anchors_preset(Control.PRESET_FULL_RECT)
	_page_root.add_child(body)

	var column := UiKit.vbox(16)
	body.add_child(column)

	var back_row := UiKit.hbox(8)
	var back := UiKit.ghost("‹  Back to menu")
	back.pressed.connect(func() -> void: _show_page(""))
	back_row.add_child(back)
	column.add_child(back_row)

	_page_slot = Control.new()
	_page_slot.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_page_slot.size_flags_vertical = Control.SIZE_EXPAND_FILL
	column.add_child(_page_slot)


## A horizontal fade from the menu side, so the text stays readable without
## hiding the landscape behind it.
func _build_scrim() -> Control:
	var gradient := Gradient.new()
	gradient.offsets = PackedFloat32Array([0.0, 0.55, 1.0])
	gradient.colors = PackedColorArray([
		Color(0.03, 0.04, 0.05, 0.96),
		Color(0.03, 0.04, 0.05, 0.55),
		Color(0.03, 0.04, 0.05, 0.0),
	])
	var texture := GradientTexture2D.new()
	texture.gradient = gradient
	texture.width = 256
	texture.height = 1
	texture.fill_from = Vector2(0, 0)
	texture.fill_to = Vector2(1, 0)

	var scrim := TextureRect.new()
	scrim.texture = texture
	scrim.set_anchors_preset(Control.PRESET_FULL_RECT)
	scrim.stretch_mode = TextureRect.STRETCH_SCALE
	scrim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return scrim


func _build_title_column() -> void:
	_title_column = UiKit.vbox(0)
	var column := _title_column as VBoxContainer
	column.anchor_left = 0.0
	column.anchor_right = 0.0
	column.anchor_top = 0.0
	column.anchor_bottom = 1.0
	column.offset_left = 72.0
	column.offset_right = 512.0
	column.alignment = BoxContainer.ALIGNMENT_CENTER
	_ui_root.add_child(column)

	var title := UiKit.title(str(ProjectSettings.get_setting("application/config/name", "Cereal")))
	column.add_child(title)
	column.add_child(UiKit.dim("An endless wilderness, grown from a seed."))
	column.add_child(UiKit.spacer(22))

	var recent := WorldLibrary.most_recent_world()
	if recent != null:
		var resume := UiKit.primary("Continue  ·  %s" % recent.world_name)
		resume.custom_minimum_size = Vector2(0, 44)
		resume.pressed.connect(func() -> void: GameState.start_world(recent))
		column.add_child(resume)

	var worlds := UiKit.button("Your worlds")
	worlds.custom_minimum_size = Vector2(0, 40)
	worlds.pressed.connect(func() -> void: _show_page("worlds"))
	column.add_child(worlds)

	var create := UiKit.button("Create a world")
	create.custom_minimum_size = Vector2(0, 40)
	create.pressed.connect(func() -> void: _open_editor(null))
	column.add_child(create)

	var options := UiKit.button("Options")
	options.custom_minimum_size = Vector2(0, 40)
	options.pressed.connect(_open_options)
	column.add_child(options)

	column.add_child(UiKit.spacer(14))
	var quit := UiKit.ghost("Quit")
	quit.pressed.connect(func() -> void: get_tree().quit())
	column.add_child(quit)

	column.add_child(UiKit.spacer(20))
	column.add_child(UiKit.dim("WASD to walk  ·  Shift to sprint  ·  Space to jump  ·  F to fly"))


# --- pages ------------------------------------------------------------------
func _show_page(page_name: String) -> void:
	var showing_page := not page_name.is_empty()
	_title_column.visible = not showing_page
	_page_root.visible = showing_page
	_scrim.visible = not showing_page
	if not showing_page:
		for child in _page_slot.get_children():
			child.visible = false
		return
	match page_name:
		"worlds":
			_ensure_worlds_panel()
			_show_only(_worlds_panel)
			_worlds_panel.refresh()
		"editor":
			_show_only(_editor_panel)


func _show_only(page: Control) -> void:
	for child in _page_slot.get_children():
		child.visible = child == page


func _ensure_worlds_panel() -> void:
	if _worlds_panel != null:
		return
	_worlds_panel = WorldListPanel.new()
	_worlds_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_worlds_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_worlds_panel.play_requested.connect(func(world: WorldSettings) -> void: GameState.start_world(world))
	_worlds_panel.edit_requested.connect(_open_editor)
	_worlds_panel.create_requested.connect(func() -> void: _open_editor(null))
	_page_slot.add_child(_worlds_panel)


func _open_editor(world: WorldSettings) -> void:
	if _editor_panel == null:
		_editor_panel = WorldEditorPanel.new()
		_editor_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_editor_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
		_editor_panel.cancelled.connect(func() -> void: _show_page("worlds"))
		_editor_panel.play_requested.connect(func(saved: WorldSettings) -> void: GameState.start_world(saved))
		_editor_panel.saved.connect(func(_saved: WorldSettings) -> void:
			# A newly created world should be waiting in the list behind the
			# editor rather than only appearing the next time it is opened.
			if _worlds_panel != null:
				_worlds_panel.refresh()
		)
		_page_slot.add_child(_editor_panel)
	_editor_panel.open(world)
	# Goes through _show_page so the title column and its scrim are swapped out
	# for the page; showing the panel alone leaves the editor inside a hidden
	# page and nothing appears to happen.
	_show_page("editor")


func _open_options() -> void:
	var options_scene: PackedScene = load("res://scenes/ui/options.tscn")
	if options_scene == null:
		push_error("Options scene missing")
		return
	var options := options_scene.instantiate() as Control
	_ui_root.add_child(options)
	options.connect("close_requested", func() -> void: options.queue_free())


func _input(event: InputEvent) -> void:
	if event.is_action_pressed("pause") and _page_root.visible:
		get_viewport().set_input_as_handled()
		_show_page("")
