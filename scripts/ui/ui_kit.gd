class_name UiKit
extends RefCounted

## Small builders that every screen uses to lay itself out.
##
## The point is consistency: a heading, a card or a labelled slider looks and
## behaves the same in the main menu, the worlds list, the world editor and the
## in-game HUD, because they all come from these functions rather than from each
## screen styling its own controls.

static var _theme: Theme


static func theme() -> Theme:
	if _theme == null:
		_theme = UiTheme.build()
	return _theme


## Gives a control the shared theme, which every descendant then inherits.
static func style(control: Control) -> Control:
	control.theme = theme()
	return control


# --- layout -----------------------------------------------------------------
static func vbox(separation := 10) -> VBoxContainer:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", separation)
	return box


static func hbox(separation := 10) -> HBoxContainer:
	var box := HBoxContainer.new()
	box.add_theme_constant_override("separation", separation)
	return box


static func margins(left: int, top: int, right: int, bottom: int) -> MarginContainer:
	var box := MarginContainer.new()
	box.add_theme_constant_override("margin_left", left)
	box.add_theme_constant_override("margin_top", top)
	box.add_theme_constant_override("margin_right", right)
	box.add_theme_constant_override("margin_bottom", bottom)
	return box


static func spacer(height: float) -> Control:
	var node := Control.new()
	node.custom_minimum_size = Vector2(0, height)
	node.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return node


static func separator() -> HSeparator:
	return HSeparator.new()


static func grow(control: Control) -> Control:
	control.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return control


static func fill(control: Control) -> Control:
	control.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	control.size_flags_vertical = Control.SIZE_EXPAND_FILL
	return control


# --- text -------------------------------------------------------------------
static func _text(text: String, variation: String) -> Label:
	var node := Label.new()
	node.text = text
	if variation != "":
		node.theme_type_variation = variation
	return node


static func label(text: String) -> Label:
	return _text(text, "")


static func dim(text: String) -> Label:
	return _text(text, "CaptionLabel")


static func heading(text: String) -> Label:
	return _text(text, "HeadingLabel")


static func title(text: String) -> Label:
	return _text(text, "TitleLabel")


static func accent(text: String) -> Label:
	return _text(text, "AccentLabel")


static func mono(text: String) -> Label:
	return _text(text, "MonoLabel")


static func wrapped(text: String, variation := "") -> Label:
	var node := _text(text, variation)
	node.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	node.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return node


## A heading with a quieter line under it.
static func section(header: String, subtitle := "") -> VBoxContainer:
	var box := vbox(2)
	box.add_child(heading(header))
	if not subtitle.is_empty():
		box.add_child(dim(subtitle))
	return box


# --- buttons ----------------------------------------------------------------
static func _button(text: String, variation: String) -> Button:
	var node := Button.new()
	node.text = text
	if variation != "":
		node.theme_type_variation = variation
	node.focus_mode = Control.FOCUS_ALL
	return node


static func button(text: String) -> Button:
	return _button(text, "")


static func primary(text: String) -> Button:
	return _button(text, "PrimaryButton")


static func ghost(text: String) -> Button:
	return _button(text, "GhostButton")


static func danger(text: String) -> Button:
	return _button(text, "DangerButton")


## A card-shaped button for list rows. Put the row's content inside it.
static func card_button() -> Button:
	var node := _button("", "CardButton")
	node.alignment = HORIZONTAL_ALIGNMENT_LEFT
	node.action_mode = BaseButton.ACTION_MODE_BUTTON_PRESS
	return node


# --- panels -----------------------------------------------------------------
static func _panel(variation: String) -> PanelContainer:
	var node := PanelContainer.new()
	if variation != "":
		node.theme_type_variation = variation
	return node


static func panel() -> PanelContainer:
	return _panel("")


static func raised() -> PanelContainer:
	return _panel("RaisedPanel")


static func sunken() -> PanelContainer:
	return _panel("SunkenPanel")


# --- fields -----------------------------------------------------------------
static func text_field(value: String, placeholder := "") -> LineEdit:
	var field := LineEdit.new()
	field.text = value
	field.placeholder_text = placeholder
	field.custom_minimum_size = Vector2(0, 34)
	return field


static func multiline_field(value: String, placeholder := "") -> TextEdit:
	var field := TextEdit.new()
	field.text = value
	field.placeholder_text = placeholder
	field.custom_minimum_size = Vector2(0, 84)
	field.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	return field


## A label on the left and a control on the right, on one line.
static func field_row(caption: String, control: Control) -> HBoxContainer:
	var row := hbox(12)
	var name_label := label(caption)
	grow(name_label)
	row.add_child(name_label)
	control.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(control)
	return row


## A titled slider that shows its current value and reports every change.
static func slider_row(
	caption: String, minimum: float, maximum: float, step: float, value: float, on_change: Callable
) -> VBoxContainer:
	var box := vbox(3)
	var head := hbox(8)
	grow(_name_into(head, caption))
	var readout := dim(format_number(value, step))
	readout.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	readout.custom_minimum_size = Vector2(58, 0)
	head.add_child(readout)
	box.add_child(head)

	var slider := HSlider.new()
	slider.min_value = minimum
	slider.max_value = maximum
	slider.step = step
	slider.value = value
	slider.custom_minimum_size = Vector2(0, 18)
	slider.value_changed.connect(func(changed: float) -> void:
		readout.text = format_number(changed, step)
		on_change.call(changed)
	)
	box.add_child(slider)
	box.set_meta("slider", slider)
	return box


static func color_row(caption: String, color: Color, on_change: Callable) -> HBoxContainer:
	var row := hbox(12)
	grow(_name_into(row, caption))
	var picker := ColorPickerButton.new()
	picker.color = color
	picker.edit_alpha = false
	picker.custom_minimum_size = Vector2(70, 28)
	picker.color_changed.connect(on_change)
	row.add_child(picker)
	return row


static func toggle_row(caption: String, pressed: bool, on_change: Callable) -> CheckButton:
	var toggle := CheckButton.new()
	toggle.text = caption
	toggle.button_pressed = pressed
	toggle.focus_mode = Control.FOCUS_ALL
	toggle.toggled.connect(on_change)
	return toggle


static func option_row(caption: String, options: PackedStringArray, selected: int, on_change: Callable) -> HBoxContainer:
	var row := hbox(12)
	grow(_name_into(row, caption))
	var picker := OptionButton.new()
	for option in options:
		picker.add_item(option)
	picker.selected = clampi(selected, 0, maxi(options.size() - 1, 0))
	picker.item_selected.connect(on_change)
	row.add_child(picker)
	return row


static func _name_into(row: BoxContainer, caption: String) -> Label:
	var name_label := label(caption)
	name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(name_label)
	return name_label


# --- helpers ----------------------------------------------------------------
## Reads a slider back out of a row built by [method slider_row].
static func slider_of(row: Node) -> HSlider:
	return row.get_meta("slider") as HSlider


static func set_slider(row: Node, value: float) -> void:
	var slider := slider_of(row)
	if slider != null:
		slider.value = value


## Prints a number with just enough decimals to show the step it moves in. A
## fixed two decimals turned a mouse sensitivity of 0.0022 into "0.00", which
## reads as a broken setting rather than a fine-grained one.
static func format_number(value: float, step: float) -> String:
	if step >= 1.0:
		return str(roundi(value))
	if step >= 0.01:
		return "%.2f" % value
	if step >= 0.001:
		return "%.3f" % value
	return "%.4f" % value


## Whole units from a count of seconds, truncated. Written through floats so the
## deliberate rounding down is explicit rather than an integer-division warning.
static func _whole(seconds: int, unit: int) -> int:
	return floori(float(seconds) / float(unit))


## "3 minutes ago", "2 days ago", for the world list.
static func relative_time(unix_time: int) -> String:
	if unix_time <= 0:
		return "never played"
	var seconds := maxi(0, int(Time.get_unix_time_from_system()) - unix_time)
	if seconds < 60:
		return "just now"
	if seconds < 3600:
		return "%d min ago" % _whole(seconds, 60)
	if seconds < 86400:
		return "%d h ago" % _whole(seconds, 3600)
	var days := _whole(seconds, 86400)
	return "%d day ago" % days if days == 1 else "%d days ago" % days


## "3h 12m", for the time spent in a world.
static func duration(seconds: float) -> String:
	var total := int(seconds)
	if total < 60:
		return "%ds" % total
	if total < 3600:
		return "%dm %ds" % [_whole(total, 60), total % 60]
	return "%dh %dm" % [_whole(total, 3600), _whole(total % 3600, 60)]


## A simple modal confirmation, used before deleting a world.
static func confirm(parent: Node, title_text: String, body: String, confirm_text: String, on_confirm: Callable) -> void:
	var layer := CanvasLayer.new()
	layer.layer = 64
	parent.add_child(layer)

	var backdrop := ColorRect.new()
	backdrop.color = Color(0, 0, 0, 0.6)
	backdrop.set_anchors_preset(Control.PRESET_FULL_RECT)
	layer.add_child(backdrop)

	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	layer.add_child(center)

	var box := raised()
	box.custom_minimum_size = Vector2(420, 0)
	center.add_child(box)

	var column := vbox(14)
	box.add_child(column)
	column.add_child(heading(title_text))
	column.add_child(wrapped(body))
	column.add_child(spacer(4))

	var buttons := hbox(10)
	buttons.alignment = BoxContainer.ALIGNMENT_END
	var cancel := button("Cancel")
	cancel.pressed.connect(layer.queue_free)
	var confirm_button := danger(confirm_text)
	confirm_button.pressed.connect(func() -> void:
		layer.queue_free()
		on_confirm.call()
	)
	buttons.add_child(cancel)
	buttons.add_child(confirm_button)
	column.add_child(buttons)
	cancel.grab_focus()
