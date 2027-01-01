class_name WorldEditorPanel
extends VBoxContainer

## Create or edit a world.
##
## The form is generated from [WorldSettings]' exported properties rather than
## being laid out by hand, so a new dial added to the settings appears here, with
## the right kind of control and the range it declares, without this file being
## touched. That is what keeps the editor and the world in step.
##
## Editing happens on a copy, so Cancel really cancels. The preview to the right
## is the same map control the game shows, rebuilt a moment after you stop
## dragging, which makes every change visible before committing to it.

signal saved(world_settings: WorldSettings)
signal cancelled
signal play_requested(world_settings: WorldSettings)

const WorldLibrary := preload("res://scripts/core/world_library.gd")

## Groups of settings that are bookkeeping rather than world shape.
const SKIP_GROUPS: PackedStringArray = ["Times"]
## Fields given a dedicated control at the top of the form.
const SKIP_FIELDS: PackedStringArray = [
	"id", "world_name", "world_seed", "description",
	"created_unix", "modified_unix", "last_played_unix", "play_seconds",
]
## Seconds of quiet after a change before the preview is rebuilt.
const PREVIEW_DELAY := 0.28
const PREVIEW_SPAN := 1600.0

var _working: WorldSettings
var _is_new := true
var _form: VBoxContainer
var _name_field: LineEdit
var _seed_field: LineEdit
var _summary_label: Label
var _preview: WorldMap
var _preview_center := Vector2.ZERO
var _dirty := false
var _countdown := 0.0


func _ready() -> void:
	add_theme_constant_override("separation", 14)


## Opens the editor. Pass null to create a world from scratch.
func open(world_settings: WorldSettings) -> void:
	_is_new = world_settings == null
	_working = WorldSettings.new() if _is_new else world_settings.clone()
	_preview_center = Vector2.ZERO
	for child in get_children():
		child.queue_free()
	_build()
	_rebuild_preview()


# --- layout -----------------------------------------------------------------
func _build() -> void:
	var header := UiKit.hbox(10)
	var title_box := UiKit.vbox(2)
	UiKit.grow(title_box)
	title_box.add_child(UiKit.heading("Create a world" if _is_new else "Edit world"))
	title_box.add_child(UiKit.dim(
		"Every world is generated from these numbers, so the same seed always "
		+ "grows the same landscape."
	))
	header.add_child(title_box)

	var cancel := UiKit.ghost("Cancel")
	cancel.pressed.connect(func() -> void: cancelled.emit())
	header.add_child(cancel)

	var save := UiKit.button("Save")
	save.pressed.connect(func() -> void: _save(false))
	header.add_child(save)

	var save_play := UiKit.primary("Save and play")
	save_play.pressed.connect(func() -> void: _save(true))
	header.add_child(save_play)
	add_child(header)

	var columns := UiKit.hbox(14)
	UiKit.fill(columns)
	add_child(columns)

	var form_scroll := ScrollContainer.new()
	form_scroll.custom_minimum_size = Vector2(400, 0)
	form_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	form_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	form_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	columns.add_child(form_scroll)

	_form = UiKit.vbox(9)
	_form.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	form_scroll.add_child(_form)

	_build_identity()
	_build_generated_fields()

	var preview_panel := UiKit.raised()
	UiKit.fill(preview_panel)
	columns.add_child(preview_panel)
	var preview_box := UiKit.vbox(10)
	preview_panel.add_child(preview_box)

	# Every label in here wraps. A long one that does not makes the panel's
	# minimum width wider than the window, which pushes the whole page off the
	# right-hand edge.
	var preview_heading := UiKit.vbox(2)
	preview_heading.add_child(UiKit.heading("Preview"))
	preview_heading.add_child(UiKit.wrapped("A patch of this world's landscape", "CaptionLabel"))
	preview_box.add_child(preview_heading)
	_summary_label = UiKit.accent(_working.biome_summary())
	preview_box.add_child(_summary_label)

	var holder := Control.new()
	holder.custom_minimum_size = Vector2(0, 320)
	holder.size_flags_vertical = Control.SIZE_EXPAND_FILL
	preview_box.add_child(holder)
	_preview = WorldMap.new()
	_preview.embedded = true
	_preview.follow_player = false
	_preview.set_anchors_preset(Control.PRESET_FULL_RECT)
	holder.add_child(_preview)

	preview_box.add_child(UiKit.wrapped(
		"Kept in the same style as the world: water, then plains and desert, "
		+ "then rock on the slopes and snow on the peaks."
	))
	var reroll := UiKit.button("Re-roll the landscape")
	reroll.pressed.connect(_reroll)
	preview_box.add_child(reroll)


func _build_identity() -> void:
	_form.add_child(UiKit.spacer(4))
	_form.add_child(UiKit.heading("Identity"))
	_form.add_child(UiKit.separator())

	_name_field = UiKit.text_field(_working.world_name, "World name")
	_name_field.text_changed.connect(func(text: String) -> void:
		_working.world_name = text
	)
	_form.add_child(UiKit.field_row("Name", _name_field))

	var seed_row := UiKit.hbox(8)
	_seed_field = UiKit.text_field(_working.seed_label())
	_seed_field.text_submitted.connect(_on_seed_entered)
	_seed_field.focus_exited.connect(func() -> void: _on_seed_entered(_seed_field.text))
	UiKit.grow(_seed_field)
	seed_row.add_child(_seed_field)
	var reroll_seed := UiKit.button("Random")
	reroll_seed.pressed.connect(_reroll)
	seed_row.add_child(reroll_seed)
	_form.add_child(UiKit.field_row("Seed", seed_row))

	var description := UiKit.multiline_field(_working.description, "Notes about this world")
	description.text_changed.connect(func() -> void: _working.description = description.text)
	_form.add_child(UiKit.dim("Description"))
	_form.add_child(description)


## Walks the settings resource and builds a control for every exported field.
func _build_generated_fields() -> void:
	var probe := WorldSettings.new()
	var pending_group := ""
	var emitted_group := ""
	for property in probe.get_property_list():
		var usage: int = property.usage
		if usage & PROPERTY_USAGE_GROUP:
			pending_group = property.name
			continue
		if pending_group in SKIP_GROUPS:
			continue
		if not (usage & PROPERTY_USAGE_SCRIPT_VARIABLE) or not (usage & PROPERTY_USAGE_EDITOR):
			continue
		if String(property.name) in SKIP_FIELDS:
			continue
		var widget := _widget_for(property)
		if widget == null:
			continue
		if pending_group != emitted_group and not pending_group.is_empty():
			emitted_group = pending_group
			_form.add_child(UiKit.spacer(12))
			_form.add_child(UiKit.heading(pending_group))
			_form.add_child(UiKit.separator())
		_form.add_child(widget)


func _widget_for(property: Dictionary) -> Control:
	var field := String(property.name)
	var caption := _prettify(field)
	var value: Variant = _working.get(field)
	match int(property.type):
		TYPE_BOOL:
			return UiKit.toggle_row(caption, bool(value),
				func(pressed: bool) -> void: _apply(field, pressed))
		TYPE_FLOAT:
			var bounds := _bounds_of(property)
			return UiKit.slider_row(caption, bounds.x, bounds.y, bounds.z, float(value),
				func(changed: float) -> void: _apply(field, changed))
		TYPE_INT:
			var bounds := _bounds_of(property)
			return UiKit.slider_row(caption, bounds.x, bounds.y, maxf(bounds.z, 1.0), float(value),
				func(changed: float) -> void: _apply(field, int(round(changed))))
		TYPE_COLOR:
			return UiKit.color_row(caption, value,
				func(changed: Color) -> void: _apply(field, changed))
		TYPE_STRING:
			var text := UiKit.text_field(String(value))
			text.text_changed.connect(func(changed: String) -> void: _apply(field, changed))
			return UiKit.field_row(caption, text)
	return null


## The range an exported field declares, so the slider spans exactly what the
## setting allows.
func _bounds_of(property: Dictionary) -> Vector3:
	if int(property.hint) == PROPERTY_HINT_RANGE:
		var parts := String(property.hint_string).split(",")
		if parts.size() >= 3:
			return Vector3(float(parts[0]), float(parts[1]), float(parts[2]))
	if int(property.type) == TYPE_INT:
		return Vector3(0.0, 100.0, 1.0)
	return Vector3(0.0, 100.0, 0.1)


static func _prettify(field: String) -> String:
	var spaced := field.replace("_", " ")
	return spaced.substr(0, 1).to_upper() + spaced.substr(1)


# --- editing ----------------------------------------------------------------
func _apply(field: String, value: Variant) -> void:
	_working.set(field, value)
	_mark_dirty()


func _on_seed_entered(text: String) -> void:
	var trimmed := text.strip_edges()
	if trimmed.is_valid_int():
		_working.world_seed = int(trimmed)
		_preview_center = Vector2.ZERO
		_mark_dirty()
	else:
		# Anything that is not a number becomes one, so the field is never a
		# dead end for someone who types a word into it.
		_working.world_seed = absi(hash(trimmed)) % 2147483646 + 1
		_seed_field.text = _working.seed_label()
		_mark_dirty()


func _reroll() -> void:
	_working.randomize_seed()
	_seed_field.text = _working.seed_label()
	_preview_center = Vector2.ZERO
	_mark_dirty()


func _mark_dirty() -> void:
	_dirty = true
	_countdown = PREVIEW_DELAY
	if _summary_label != null:
		_summary_label.text = _working.biome_summary()


func _process(delta: float) -> void:
	if not _dirty:
		return
	_countdown -= delta
	if _countdown > 0.0:
		return
	_dirty = false
	_rebuild_preview()


func _rebuild_preview() -> void:
	if _preview == null or _working == null:
		return
	var terrain := WorldTerrain.new(_working)
	if _preview_center == Vector2.ZERO:
		var spawn := terrain.spawn_point()
		_preview_center = Vector2(spawn.x, spawn.z)
	_preview.show_area(terrain, _working, _preview_center, PREVIEW_SPAN)


func _save(then_play: bool) -> void:
	_working.world_name = _name_field.text.strip_edges()
	if _working.world_name.is_empty():
		_working.world_name = "Unnamed world"
	if _is_new:
		var created := WorldLibrary.create_world(_working.world_name, _working)
		created.description = _working.description
		WorldLibrary.save_world(created)
		_working = created
	else:
		WorldLibrary.save_world(_working)
	saved.emit(_working)
	if then_play:
		play_requested.emit(_working)
