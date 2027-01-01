extends Control

## Player options, shared by the main menu and the in-game pause menu.
##
## Every control writes straight through to [GameState], which clamps the value
## and saves it, so there is no separate apply step and nothing to forget.

signal close_requested

const GameState := preload("res://scripts/core/game_state.gd")

## True when shown over a paused game rather than over the main menu.
@export var embedded := false


func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	UiKit.style(self)

	var backdrop := ColorRect.new()
	backdrop.color = Color(0.02, 0.03, 0.035, 0.86)
	backdrop.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(backdrop)

	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(center)

	var panel := UiKit.raised()
	panel.custom_minimum_size = Vector2(520, 0)
	center.add_child(panel)

	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(520, 460)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	panel.add_child(scroll)

	var box := UiKit.vbox(16)
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(box)

	box.add_child(UiKit.section("Options", "Saved as you change them"))

	box.add_child(_group("Controls"))
	box.add_child(UiKit.slider_row(
		"Mouse sensitivity", 0.0004, 0.01, 0.0002, GameState.mouse_sensitivity,
		func(value: float) -> void: GameState.set_preference("mouse_sensitivity", value)
	))
	box.add_child(UiKit.toggle_row(
		"Invert vertical look", GameState.invert_y,
		func(pressed: bool) -> void: GameState.set_preference("invert_y", pressed)
	))
	box.add_child(UiKit.slider_row(
		"Field of view", 60.0, 120.0, 1.0, GameState.field_of_view,
		func(value: float) -> void: GameState.set_preference("field_of_view", value)
	))

	box.add_child(_group("Audio"))
	box.add_child(UiKit.slider_row(
		"Master volume", 0.0, 1.0, 0.01, GameState.master_volume,
		func(value: float) -> void: GameState.set_preference("master_volume", value)
	))

	box.add_child(_group("Graphics"))
	box.add_child(UiKit.toggle_row(
		"Fullscreen", GameState.fullscreen,
		func(pressed: bool) -> void: GameState.set_preference("fullscreen", pressed)
	))
	box.add_child(UiKit.slider_row(
		"Draw distance", 0.5, 2.0, 0.1, GameState.view_distance_scale,
		func(value: float) -> void: GameState.set_preference("view_distance_scale", value)
	))
	box.add_child(UiKit.dim("Applied the next time a world is opened."))
	box.add_child(UiKit.toggle_row(
		"Grass", GameState.grass_enabled,
		func(pressed: bool) -> void: GameState.set_preference("grass_enabled", pressed)
	))
	box.add_child(UiKit.dim("The most expensive thing in the world to draw, and the first thing to turn off."))
	box.add_child(UiKit.toggle_row(
		"Frame rate readout", GameState.show_fps,
		func(pressed: bool) -> void: GameState.set_preference("show_fps", pressed)
	))

	box.add_child(UiKit.spacer(6))
	var close := UiKit.primary("Close")
	close.pressed.connect(func() -> void: close_requested.emit())
	box.add_child(close)


func _group(title: String) -> Control:
	var box := UiKit.vbox(4)
	box.add_child(UiKit.spacer(8))
	box.add_child(UiKit.heading(title))
	box.add_child(UiKit.separator())
	return box


func _input(event: InputEvent) -> void:
	if event.is_action_pressed("pause") or event.is_action_pressed("ui_cancel"):
		get_viewport().set_input_as_handled()
		close_requested.emit()
