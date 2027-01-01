extends CanvasLayer

## In-game overlay: crosshair, a readout, the map and the pause menu.
##
## This node processes while the tree is paused, because it is the thing that
## pauses the tree. Everything it shows is built with [UiKit] so it matches the
## menus outside the game.

const MAP_SCENE := "res://scenes/map.tscn"

const GameState := preload("res://scripts/core/game_state.gd")
const ItemDB := preload("res://scripts/items/item_db.gd")

var _world: WildernessWorld

var _fps_readout: Label
var _place_readout: Label
var _readout_panel: PanelContainer
var _crosshair: Control
var _load_panel: PanelContainer
var _load_readout: Label
var _hint_panel: PanelContainer
var _map_layer: Control
var _pause_layer: Control
var _prompt_panel: PanelContainer
var _prompt_label: Label
var _toast_panel: PanelContainer
var _toast_label: Label
var _pack_layer: Control
var _pack_items: VBoxContainer
var _pack_recipes: VBoxContainer

var _info_timer := 0.0
var _hint_timer := 0.0
var _toast_timer := 0.0
## Seconds left before the loading notice gives up and goes away.
var _load_timeout := -1.0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	var parent := get_parent()
	if parent is WildernessWorld:
		_world = parent
		_world.progress_changed.connect(_on_progress)
		_world.world_ready.connect(_on_world_ready)

	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	UiKit.style(root)
	add_child(root)

	_build_crosshair(root)
	_build_readout(root)
	_build_prompt(root)
	_build_toast(root)
	_build_hints(root)
	_build_loading(root)
	_build_map(root)
	_build_pack(root)
	_build_pause_menu(root)

	# The gathering node under the player is what knows what is being looked at
	# and what came off it, so the HUD listens to it rather than working any of
	# that out for itself.
	var gathering := _gathering()
	if gathering != null:
		gathering.gathered.connect(_on_gathered)
		gathering.inventory_changed.connect(_on_inventory_changed)


# --- construction -----------------------------------------------------------
func _build_crosshair(root: Control) -> void:
	_crosshair = Control.new()
	_crosshair.set_anchors_preset(Control.PRESET_FULL_RECT)
	_crosshair.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(_crosshair)
	# Four short bars with a gap in the middle, so the centre stays clear.
	for spec in [
		Vector4(-1, -9, 1, -4), Vector4(-1, 4, 1, 9),
		Vector4(-9, -1, -4, 1), Vector4(4, -1, 9, 1),
	]:
		var bar := ColorRect.new()
		bar.color = Color(1, 1, 1, 0.75)
		bar.anchor_left = 0.5
		bar.anchor_right = 0.5
		bar.anchor_top = 0.5
		bar.anchor_bottom = 0.5
		bar.offset_left = spec.x
		bar.offset_top = spec.y
		bar.offset_right = spec.z
		bar.offset_bottom = spec.w
		bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_crosshair.add_child(bar)


func _build_readout(root: Control) -> void:
	var panel := UiKit.sunken()
	_readout_panel = panel
	panel.set_anchors_preset(Control.PRESET_TOP_LEFT)
	panel.position = Vector2(16, 14)
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(panel)

	var box := UiKit.vbox(2)
	panel.add_child(box)
	_place_readout = UiKit.mono("")
	_fps_readout = UiKit.mono("")
	box.add_child(_place_readout)
	box.add_child(_fps_readout)


func _build_hints(root: Control) -> void:
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	center.offset_top = -58.0
	center.offset_bottom = -18.0
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(center)

	_hint_panel = UiKit.sunken()
	_hint_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	center.add_child(_hint_panel)
	_hint_panel.add_child(UiKit.mono("WASD move  ·  Shift sprint  ·  E gather  ·  I pack  ·  F fly  ·  M map  ·  Esc menu"))


## What the player is looking at, just under the crosshair: what it is, what it
## would take, and how far through it they are.
func _build_prompt(root: Control) -> void:
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(center)

	var drop := UiKit.margins(0, 84, 0, 0)
	drop.mouse_filter = Control.MOUSE_FILTER_IGNORE
	center.add_child(drop)

	_prompt_panel = UiKit.sunken()
	_prompt_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_prompt_panel.visible = false
	drop.add_child(_prompt_panel)
	_prompt_label = UiKit.mono("")
	_prompt_panel.add_child(_prompt_label)


## What came off the last thing that came apart.
func _build_toast(root: Control) -> void:
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	center.offset_top = -112.0
	center.offset_bottom = -72.0
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(center)

	_toast_panel = UiKit.raised()
	_toast_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_toast_panel.visible = false
	center.add_child(_toast_panel)
	_toast_label = UiKit.label("")
	_toast_panel.add_child(_toast_label)


func _build_loading(root: Control) -> void:
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(center)

	_load_panel = UiKit.raised()
	_load_panel.custom_minimum_size = Vector2(280, 0)
	_load_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	center.add_child(_load_panel)
	_load_readout = UiKit.label("Growing the world…")
	_load_readout.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_load_panel.add_child(_load_readout)


func _build_map(root: Control) -> void:
	_map_layer = Control.new()
	_map_layer.set_anchors_preset(Control.PRESET_FULL_RECT)
	_map_layer.visible = false
	root.add_child(_map_layer)

	var backdrop := ColorRect.new()
	backdrop.color = Color(0.02, 0.03, 0.035, 0.86)
	backdrop.set_anchors_preset(Control.PRESET_FULL_RECT)
	_map_layer.add_child(backdrop)

	var map_scene: PackedScene = load(MAP_SCENE)
	if map_scene == null:
		push_error("Map scene missing at %s" % MAP_SCENE)
		return
	var map := map_scene.instantiate() as Control
	map.set_anchors_preset(Control.PRESET_FULL_RECT)
	map.set("show_close_button", true)
	_map_layer.add_child(map)
	map.connect("close_requested", func() -> void: set_map_open(false))


## What is carried and what can be made from it.
func _build_pack(root: Control) -> void:
	_pack_layer = Control.new()
	_pack_layer.set_anchors_preset(Control.PRESET_FULL_RECT)
	_pack_layer.visible = false
	root.add_child(_pack_layer)

	var backdrop := ColorRect.new()
	backdrop.color = Color(0.02, 0.03, 0.035, 0.86)
	backdrop.set_anchors_preset(Control.PRESET_FULL_RECT)
	_pack_layer.add_child(backdrop)

	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	_pack_layer.add_child(center)

	var panel := UiKit.raised()
	panel.custom_minimum_size = Vector2(720, 380)
	center.add_child(panel)

	var box := UiKit.vbox(12)
	panel.add_child(box)
	box.add_child(UiKit.title("Pack"))
	box.add_child(UiKit.dim("Everything taken from the world, and what it makes."))
	box.add_child(UiKit.separator())

	var columns := UiKit.hbox(26)
	box.add_child(columns)
	var left := UiKit.vbox(6)
	var right := UiKit.vbox(6)
	columns.add_child(UiKit.grow(left))
	columns.add_child(UiKit.grow(right))

	left.add_child(UiKit.heading("Carrying"))
	_pack_items = UiKit.vbox(4)
	left.add_child(_pack_items)

	right.add_child(UiKit.heading("Crafting"))
	_pack_recipes = UiKit.vbox(4)
	right.add_child(_pack_recipes)

	box.add_child(UiKit.separator())
	var close := UiKit.primary("Close  (I)")
	close.pressed.connect(func() -> void: set_pack_open(false))
	box.add_child(close)


func _build_pause_menu(root: Control) -> void:
	_pause_layer = Control.new()
	_pause_layer.set_anchors_preset(Control.PRESET_FULL_RECT)
	_pause_layer.visible = false
	root.add_child(_pause_layer)

	var backdrop := ColorRect.new()
	backdrop.color = Color(0.02, 0.03, 0.035, 0.78)
	backdrop.set_anchors_preset(Control.PRESET_FULL_RECT)
	_pause_layer.add_child(backdrop)

	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	_pause_layer.add_child(center)

	var panel := UiKit.raised()
	panel.custom_minimum_size = Vector2(400, 0)
	center.add_child(panel)

	var box := UiKit.vbox(16)
	panel.add_child(box)

	var title_box := UiKit.vbox(2)
	title_box.add_child(UiKit.title("Paused"))
	var world_name := "Wilderness"
	if _world != null and _world.settings != null:
		world_name = _world.settings.world_name
	title_box.add_child(UiKit.dim(world_name))
	box.add_child(title_box)
	box.add_child(UiKit.separator())

	var resume := UiKit.primary("Resume")
	resume.pressed.connect(func() -> void: set_paused(false))
	box.add_child(resume)

	var map_button := UiKit.button("Map")
	map_button.pressed.connect(func() -> void: set_map_open(true))
	box.add_child(map_button)

	var pack_button := UiKit.button("Pack")
	pack_button.pressed.connect(func() -> void: set_pack_open(true))
	box.add_child(pack_button)

	var options := UiKit.button("Options")
	options.pressed.connect(_show_options)
	box.add_child(options)

	box.add_child(UiKit.separator())
	var menu := UiKit.button("Save and quit to menu")
	menu.pressed.connect(_quit_to_menu)
	box.add_child(menu)

	var quit := UiKit.ghost("Quit game")
	quit.pressed.connect(func() -> void: get_tree().quit())
	box.add_child(quit)

	resume.grab_focus()


func _show_options() -> void:
	var options_scene: PackedScene = load("res://scenes/ui/options.tscn")
	if options_scene == null:
		push_error("Options scene missing")
		return
	var options := options_scene.instantiate() as Control
	options.set("embedded", true)
	_pause_layer.add_child(options)
	options.connect("close_requested", func() -> void: options.queue_free())


# --- state ------------------------------------------------------------------
func _input(event: InputEvent) -> void:
	if event.is_action_pressed("pause"):
		get_viewport().set_input_as_handled()
		if is_map_open():
			set_map_open(false)
		elif is_pack_open():
			set_pack_open(false)
		else:
			set_paused(not get_tree().paused)
	elif event.is_action_pressed("toggle_map"):
		get_viewport().set_input_as_handled()
		set_map_open(not is_map_open())
	elif event.is_action_pressed("toggle_inventory"):
		get_viewport().set_input_as_handled()
		set_pack_open(not is_pack_open())


## The crosshair and the readout belong to the game view, so they step aside
## while a full-screen overlay covers it. Left up, the readout prints through the
## map's own header.
func _set_game_overlay_visible(shown: bool) -> void:
	if _crosshair != null:
		_crosshair.visible = shown
	if _readout_panel != null:
		_readout_panel.visible = shown
	if _prompt_panel != null and not shown:
		_prompt_panel.visible = false


# --- the pack ---------------------------------------------------------------
func is_pack_open() -> bool:
	return _pack_layer != null and _pack_layer.visible


func set_pack_open(open: bool) -> void:
	if _pack_layer == null:
		return
	_pack_layer.visible = open
	_pause_layer.visible = false
	_set_game_overlay_visible(not open)
	# Reading the pack is a menu, so the world stops while it is up.
	get_tree().paused = open
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE if open else Input.MOUSE_MODE_CAPTURED
	if open:
		_refresh_pack()


## The gathering node under the player: what is being looked at, and what is
## carried. Found through the player group so the HUD needs no node path.
func _gathering() -> Gathering:
	var player := get_tree().get_first_node_in_group("player")
	if player == null:
		return null
	return player.get_node_or_null("Gathering") as Gathering


func _refresh_pack() -> void:
	if _pack_items == null:
		return
	for child in _pack_items.get_children():
		child.queue_free()
	for child in _pack_recipes.get_children():
		child.queue_free()

	var gathering := _gathering()
	if gathering == null:
		return
	var inventory := gathering.inventory

	if inventory.counts.is_empty():
		_pack_items.add_child(UiKit.dim("Empty. Chop a tree, break a rock, pick a bush."))
	else:
		var ids: Array = inventory.counts.keys()
		ids.sort()
		for id: String in ids:
			var row := UiKit.hbox(8)
			row.add_child(UiKit.label(ItemDB.item_name(id)))
			row.add_child(UiKit.accent("x%d" % int(inventory.counts[id])))
			_pack_items.add_child(row)

	# Only recipes the player can make now or is part-way towards: the full list
	# is longer than the panel and most of it is not yet reachable.
	var shown := 0
	for recipe: Array in ItemDB.RECIPES:
		var craftable: bool = inventory.can_craft(recipe)
		if not craftable and not _touches(recipe):
			continue
		if shown >= 7:
			break
		shown += 1
		var row := UiKit.hbox(10)
		var make := UiKit.primary("%s  x%d" % [ItemDB.item_name(recipe[0]), int(recipe[1])])
		make.disabled = not craftable
		# Bound rather than closed over: a lambda would read the loop variable
		# as it stands when the button is pressed, not as it stands now.
		make.pressed.connect(_craft.bind(recipe))
		row.add_child(make)
		row.add_child(UiKit.dim(_recipe_cost(recipe)))
		_pack_recipes.add_child(row)
	if shown == 0:
		_pack_recipes.add_child(UiKit.dim("Nothing to make yet."))


func _craft(recipe: Array) -> void:
	var gathering := _gathering()
	if gathering == null:
		return
	if gathering.inventory.craft(recipe):
		_show_toast("Made %s x%d" % [ItemDB.item_name(recipe[0]), int(recipe[1])])
		_refresh_pack()


## True when the player holds any part of what a recipe needs, so a recipe they
## are working towards stays in sight.
func _touches(recipe: Array) -> bool:
	var gathering := _gathering()
	if gathering == null:
		return false
	var inventory := gathering.inventory
	if recipe[3] != "" and inventory.count(recipe[3]) > 0:
		return true
	for input: String in recipe[2]:
		if inventory.count(input) > 0:
			return true
	return false


func _recipe_cost(recipe: Array) -> String:
	var parts: PackedStringArray = []
	for input: String in recipe[2]:
		parts.append("%d %s" % [int(recipe[2][input]), ItemDB.item_name(input)])
	if recipe[3] != "":
		parts.append("at a " + ItemDB.item_name(recipe[3]))
	return "  ".join(parts)


# --- what was gathered ------------------------------------------------------
func _on_gathered(summary: Dictionary) -> void:
	var drops: Dictionary = summary.get("drops", {})
	if drops.is_empty():
		_show_toast("%s came apart with nothing worth taking" % summary["name"])
	else:
		var parts: PackedStringArray = []
		for item: String in drops:
			parts.append("+%d %s" % [int(drops[item]), ItemDB.item_name(item)])
		_show_toast("%s:  %s" % [summary["name"], ",  ".join(parts)])
	if is_pack_open():
		_refresh_pack()


func _on_inventory_changed() -> void:
	if is_pack_open():
		_refresh_pack()


func _show_toast(text: String) -> void:
	if _toast_panel == null:
		return
	_toast_label.text = text
	_toast_panel.visible = true
	_toast_timer = 3.4


## The line under the crosshair: what is in reach, and what it wants.
func _refresh_prompt() -> void:
	if _prompt_panel == null:
		return
	var gathering := _gathering()
	if gathering == null or is_pack_open() or is_map_open() or get_tree().paused:
		_prompt_panel.visible = false
		return
	var info := gathering.target_readout()
	if info.is_empty():
		_prompt_panel.visible = false
		return
	_prompt_panel.visible = true
	if int(info["power"]) <= 0:
		_prompt_label.text = "%s  ·  needs %s" % [
			info["name"], ItemDB.JOB_NAMES.get(info["job"], info["job"])
		]
	else:
		_prompt_label.text = "%s  ·  %d of %d  ·  E" % [
			info["name"], int(info["landed"]) + int(info["power"]), int(info["hits"])
		]


func set_paused(paused: bool) -> void:
	if is_map_open():
		return
	get_tree().paused = paused
	_pause_layer.visible = paused
	_set_game_overlay_visible(not paused)
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE if paused else Input.MOUSE_MODE_CAPTURED


func is_map_open() -> bool:
	return _map_layer != null and _map_layer.visible


func set_map_open(open: bool) -> void:
	if _map_layer == null:
		return
	_map_layer.visible = open
	_pause_layer.visible = false
	_set_game_overlay_visible(not open)
	get_tree().paused = open
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE if open else Input.MOUSE_MODE_CAPTURED
	if open and _world != null:
		var map := _map_layer.get_child(1) if _map_layer.get_child_count() > 1 else null
		if map != null and map.has_method("focus_on_player"):
			map.call("focus_on_player", _world.terrain, _world.settings)


# --- live readout -----------------------------------------------------------
func _process(delta: float) -> void:
	_hint_timer += delta
	# Fade the whole bar, not just its text, or the panel is left behind as an
	# empty black box once the hint has gone.
	if _hint_timer > 9.0 and _hint_panel != null and _hint_panel.modulate.a > 0.0:
		_hint_panel.modulate.a = maxf(0.0, _hint_panel.modulate.a - delta * 0.8)

	if _toast_timer > 0.0:
		_toast_timer -= delta
		if _toast_timer <= 0.0 and _toast_panel != null:
			_toast_panel.visible = false

	_refresh_prompt()

	if _load_timeout > 0.0:
		_load_timeout -= delta
		if _load_timeout <= 0.0 and _load_panel != null:
			_load_panel.visible = false

	_info_timer += delta
	if _info_timer < 0.25:
		return
	_info_timer = 0.0
	_refresh_readout()


func _refresh_readout() -> void:
	if _world == null or _world.terrain == null:
		return
	var player := get_tree().get_first_node_in_group("player") as Node3D
	if player != null:
		var position := player.global_position
		var height := _world.terrain.height(position.x, position.z)
		var biome := _biome_name(position.x, position.z, height)
		_place_readout.text = "x %.0f  z %.0f  y %.0f   %s" % [position.x, position.z, height, biome]
	var fps := Engine.get_frames_per_second()
	_fps_readout.text = "%d fps  ·  %d chunks  ·  seed %d" % [
		fps, _world.get_chunk_count(), _world.settings.world_seed
	]


func _biome_name(x: float, z: float, height: float) -> String:
	var terrain := _world.terrain
	if height < terrain.water_level:
		return "underwater"
	if height > terrain.settings.snow_line:
		return "snowline"
	if terrain.dryness(x, z) > 0.5:
		return "desert"
	if terrain.is_forest(x, z):
		return "forest"
	if terrain.temperature(x, z) < 0.3:
		return "tundra"
	return "plains"


func _on_progress(loaded: int, wanted: int) -> void:
	if _load_panel == null or not _load_panel.visible:
		return
	var percent := 100 if wanted <= 0 else int(100.0 * float(loaded) / float(wanted))
	_load_readout.text = "Growing the world…  %d%%" % percent
	# The chunk underfoot is built before the first frame, so the player is
	# already standing on solid ground. This waits for the horizon to catch up
	# rather than for the ground, and gives up waiting rather than nagging.
	if loaded >= wanted * 0.7:
		_load_panel.visible = false


func _on_world_ready() -> void:
	# Stop waiting for the horizon after a few seconds whether or not it filled
	# in, so a slow machine is not left staring at a progress number.
	_load_timeout = 6.0


func _quit_to_menu() -> void:
	get_tree().paused = false
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	GameState.to_main_menu()
