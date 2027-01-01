class_name WorldListPanel
extends VBoxContainer

## The player's saved worlds: a list of cards on the left, a preview of the
## selected world on the right, and every action that can be taken on one.
##
## Duplicating and deleting are handled here because they are list operations
## that only need to refresh the list. Playing and editing change what the whole
## application is doing, so they are reported to whoever owns this panel.

signal play_requested(world_settings: WorldSettings)
signal edit_requested(world_settings: WorldSettings)
signal create_requested

const WorldLibrary := preload("res://scripts/core/world_library.gd")

## How much of the world the preview shows, in world units.
const PREVIEW_SPAN := 1400.0

var _list_box: VBoxContainer
var _details: VBoxContainer
var _count_label: Label
var _selected: WorldSettings
var _preview: WorldMap


func _ready() -> void:
	add_theme_constant_override("separation", 14)
	_build()
	refresh()


func _build() -> void:
	var header := UiKit.hbox(12)
	var title_box := UiKit.vbox(2)
	UiKit.grow(title_box)
	title_box.add_child(UiKit.heading("Your worlds"))
	_count_label = UiKit.dim("")
	title_box.add_child(_count_label)
	header.add_child(title_box)

	var new_world := UiKit.primary("New world")
	new_world.pressed.connect(func() -> void: create_requested.emit())
	header.add_child(new_world)
	add_child(header)

	var columns := UiKit.hbox(14)
	UiKit.fill(columns)
	add_child(columns)

	var list_scroll := ScrollContainer.new()
	list_scroll.custom_minimum_size = Vector2(360, 0)
	list_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	list_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	columns.add_child(list_scroll)

	_list_box = UiKit.vbox(10)
	_list_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	list_scroll.add_child(_list_box)

	var details_panel := UiKit.raised()
	UiKit.fill(details_panel)
	columns.add_child(details_panel)
	_details = UiKit.vbox(12)
	details_panel.add_child(_details)


# --- list -------------------------------------------------------------------
func refresh() -> void:
	var worlds: Array[WorldSettings] = WorldLibrary.list_worlds()
	for child in _list_box.get_children():
		child.queue_free()
	_count_label.text = "1 world saved" if worlds.size() == 1 else "%d worlds saved" % worlds.size()

	if worlds.is_empty():
		var empty := UiKit.sunken()
		var box := UiKit.vbox(8)
		empty.add_child(box)
		box.add_child(UiKit.label("No worlds yet."))
		box.add_child(UiKit.dim("Create one and it will be here whenever you come back."))
		_list_box.add_child(empty)
		_selected = null
		_show_details(null)
		return

	var still_valid := false
	for world in worlds:
		if _selected != null and world.id == _selected.id:
			still_valid = true
	if not still_valid:
		_selected = worlds[0]

	for world in worlds:
		_list_box.add_child(_make_card(world))
	_show_details(_selected)


func _make_card(world: WorldSettings) -> Button:
	var card := UiKit.card_button()
	card.custom_minimum_size = Vector2(0, 82)
	card.toggle_mode = true
	card.button_pressed = _selected != null and world.id == _selected.id
	card.set_meta("world_id", world.id)
	card.pressed.connect(func() -> void: _select(world))

	var margin := UiKit.margins(14, 12, 14, 12)
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	card.add_child(margin)
	var box := UiKit.vbox(3)
	margin.add_child(box)

	var top := UiKit.hbox(8)
	var name_label := UiKit.label(world.world_name)
	UiKit.grow(name_label)
	name_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	top.add_child(name_label)
	top.add_child(UiKit.dim(UiKit.relative_time(world.last_played_unix)))
	box.add_child(top)

	box.add_child(UiKit.dim("seed %s  ·  %s" % [world.seed_label(), world.biome_summary()]))
	box.add_child(UiKit.dim(
		"never played" if world.play_seconds < 1.0 else "explored for %s" % UiKit.duration(world.play_seconds)
	))
	return card


func _select(world: WorldSettings) -> void:
	_selected = world
	for child in _list_box.get_children():
		var card := child as Button
		if card != null and card.has_meta("world_id"):
			card.button_pressed = String(card.get_meta("world_id")) == world.id
	_show_details(world)


# --- details ----------------------------------------------------------------
func _show_details(world: WorldSettings) -> void:
	for child in _details.get_children():
		child.queue_free()
	_preview = null

	if world == null:
		_details.add_child(UiKit.heading("No world selected"))
		_details.add_child(UiKit.dim("Choose a world, or create a new one."))
		return

	_details.add_child(UiKit.heading(world.world_name))
	if not world.description.strip_edges().is_empty():
		_details.add_child(UiKit.wrapped(world.description))
	_details.add_child(UiKit.dim(world.biome_summary()))

	var facts := UiKit.vbox(3)
	facts.add_child(UiKit.dim("seed %s" % world.seed_label()))
	facts.add_child(UiKit.dim("created %s" % Time.get_datetime_string_from_unix_time(world.created_unix, true).substr(0, 10)))
	facts.add_child(UiKit.dim("last opened %s" % UiKit.relative_time(world.last_played_unix)))
	facts.add_child(UiKit.dim(
		"play time %s" % (UiKit.duration(world.play_seconds) if world.play_seconds >= 1.0 else "none yet")
	))
	_details.add_child(facts)

	# The preview is the same map control the game uses, so the shape shown here
	# is generated by the very same terrain code. It has to be pointed at its
	# world before it enters the tree, because that is where it would otherwise
	# fall back to whichever world happened to be open last.
	var preview_panel := UiKit.sunken()
	preview_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	preview_panel.custom_minimum_size = Vector2(0, 260)
	_details.add_child(preview_panel)
	var holder := Control.new()
	holder.custom_minimum_size = Vector2(0, 240)
	holder.size_flags_vertical = Control.SIZE_EXPAND_FILL
	preview_panel.add_child(holder)

	var preview_terrain := WorldTerrain.new(world)
	var spawn := preview_terrain.spawn_point()
	_preview = WorldMap.new()
	_preview.embedded = true
	_preview.follow_player = false
	_preview.terrain = preview_terrain
	_preview.settings = world
	_preview.center = Vector2(spawn.x, spawn.z)
	_preview.span = PREVIEW_SPAN
	_preview.set_anchors_preset(Control.PRESET_FULL_RECT)
	holder.add_child(_preview)

	var actions := UiKit.hbox(8)
	var play := UiKit.primary("Play")
	play.pressed.connect(func() -> void: play_requested.emit(world))
	actions.add_child(play)

	var edit := UiKit.button("Edit")
	edit.pressed.connect(func() -> void: edit_requested.emit(world))
	actions.add_child(edit)

	var copy := UiKit.ghost("Duplicate")
	copy.pressed.connect(func() -> void: _duplicate(world))
	actions.add_child(copy)

	var remove := UiKit.danger("Delete")
	remove.pressed.connect(func() -> void: _delete(world))
	actions.add_child(remove)
	_details.add_child(actions)


func _duplicate(world: WorldSettings) -> void:
	var copy := WorldLibrary.duplicate_world(world.id)
	if copy != null:
		_selected = copy
		refresh()


func _delete(world: WorldSettings) -> void:
	UiKit.confirm(
		self,
		"Delete this world?",
		"\"%s\" and everything recorded about it will be removed. This cannot be undone." % world.world_name,
		"Delete world",
		func() -> void:
			WorldLibrary.delete_world(world.id)
			if _selected != null and _selected.id == world.id:
				_selected = null
			refresh()
	)
