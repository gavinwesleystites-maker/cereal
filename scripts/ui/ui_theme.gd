class_name UiTheme
extends RefCounted

## One dark, calm theme for every screen in the game.
##
## Built in code rather than as a .tres so the palette lives next to the
## constants that use it, and so a colour can be changed in one place. Every
## control the UI creates gets its look from here, which is what keeps the menu,
## the worlds list, the editor and the in-game HUD looking like one product.

# --- palette ----------------------------------------------------------------
const INK := Color("0b0e11")
const PANEL := Color(0.075, 0.09, 0.10, 0.94)
const PANEL_RAISED := Color(0.115, 0.135, 0.150, 0.96)
const PANEL_SUNKEN := Color(0.045, 0.055, 0.065, 0.9)
const BORDER := Color(1.0, 1.0, 1.0, 0.10)
const BORDER_STRONG := Color(1.0, 1.0, 1.0, 0.20)
const ACCENT := Color("7fb069")
const ACCENT_HOT := Color("9ccb87")
const ACCENT_DIM := Color("4f7043")
const TEXT := Color("e8ede9")
const TEXT_DIM := Color("93a29a")
const TEXT_FAINT := Color("63706a")
const DANGER := Color("cc5a41")
const DANGER_HOT := Color("e07257")

const RADIUS := 6
const FONT_SIZE := 16


static func build() -> Theme:
	var theme := Theme.new()
	theme.default_font_size = FONT_SIZE

	_style_button(theme)
	_style_panels(theme)
	_style_inputs(theme)
	_style_labels(theme)
	_style_slider(theme)
	_style_misc(theme)
	return theme


static func flat(
	color: Color, radius := RADIUS,
	border_color := Color(0, 0, 0, 0), border_width := 0,
	margin := Vector4(12, 8, 12, 8)
) -> StyleBoxFlat:
	var box := StyleBoxFlat.new()
	box.bg_color = color
	box.corner_radius_top_left = radius
	box.corner_radius_top_right = radius
	box.corner_radius_bottom_left = radius
	box.corner_radius_bottom_right = radius
	if border_width > 0:
		box.border_color = border_color
		box.set_border_width_all(border_width)
	box.content_margin_left = margin.x
	box.content_margin_top = margin.y
	box.content_margin_right = margin.z
	box.content_margin_bottom = margin.w
	return box


static func _style_button(theme: Theme) -> void:
	theme.set_stylebox("normal", "Button", flat(PANEL_RAISED, RADIUS, BORDER, 1, Vector4(18, 10, 18, 10)))
	theme.set_stylebox("hover", "Button", flat(Color(0.155, 0.185, 0.20, 0.98), RADIUS, BORDER_STRONG, 1, Vector4(18, 10, 18, 10)))
	theme.set_stylebox("pressed", "Button", flat(ACCENT_DIM, RADIUS, ACCENT, 1, Vector4(18, 10, 18, 10)))
	theme.set_stylebox("focus", "Button", flat(Color(0, 0, 0, 0), RADIUS, ACCENT, 2, Vector4(18, 10, 18, 10)))
	theme.set_stylebox("disabled", "Button", flat(Color(0.10, 0.11, 0.12, 0.6), RADIUS, BORDER, 1, Vector4(18, 10, 18, 10)))
	theme.set_color("font_color", "Button", TEXT)
	theme.set_color("font_hover_color", "Button", Color.WHITE)
	theme.set_color("font_pressed_color", "Button", Color.WHITE)
	theme.set_color("font_focus_color", "Button", TEXT)
	theme.set_color("font_disabled_color", "Button", TEXT_FAINT)
	theme.set_constant("h_separation", "Button", 8)

	# A button that reads as the main action on a screen.
	theme.set_type_variation("PrimaryButton", "Button")
	theme.set_stylebox("normal", "PrimaryButton", flat(ACCENT_DIM, RADIUS, ACCENT, 1, Vector4(20, 12, 20, 12)))
	theme.set_stylebox("hover", "PrimaryButton", flat(ACCENT, RADIUS, ACCENT_HOT, 1, Vector4(20, 12, 20, 12)))
	theme.set_stylebox("pressed", "PrimaryButton", flat(ACCENT_HOT, RADIUS, Color.WHITE, 1, Vector4(20, 12, 20, 12)))
	theme.set_stylebox("focus", "PrimaryButton", flat(ACCENT_DIM, RADIUS, ACCENT_HOT, 2, Vector4(20, 12, 20, 12)))
	theme.set_color("font_color", "PrimaryButton", Color("f2f8f0"))
	theme.set_color("font_hover_color", "PrimaryButton", Color("16210f"))

	# A button for something destructive, styled to be read before it is clicked.
	theme.set_type_variation("DangerButton", "Button")
	theme.set_stylebox("normal", "DangerButton", flat(Color(0.20, 0.10, 0.09, 0.9), RADIUS, Color(0.55, 0.25, 0.20, 1), 1, Vector4(18, 10, 18, 10)))
	theme.set_stylebox("hover", "DangerButton", flat(DANGER, RADIUS, DANGER_HOT, 1, Vector4(18, 10, 18, 10)))
	theme.set_stylebox("pressed", "DangerButton", flat(DANGER_HOT, RADIUS, Color.WHITE, 1, Vector4(18, 10, 18, 10)))
	theme.set_stylebox("focus", "DangerButton", flat(Color(0.20, 0.10, 0.09, 0.9), RADIUS, DANGER_HOT, 2, Vector4(18, 10, 18, 10)))
	theme.set_color("font_color", "DangerButton", Color("f0d6d0"))
	theme.set_color("font_hover_color", "DangerButton", Color.WHITE)

	# A quiet, flat button for list rows and secondary actions.
	theme.set_type_variation("GhostButton", "Button")
	theme.set_stylebox("normal", "GhostButton", flat(Color(0, 0, 0, 0), RADIUS, Color(0, 0, 0, 0), 0, Vector4(12, 8, 12, 8)))
	theme.set_stylebox("hover", "GhostButton", flat(Color(1, 1, 1, 0.07), RADIUS, Color(0, 0, 0, 0), 0, Vector4(12, 8, 12, 8)))
	theme.set_stylebox("pressed", "GhostButton", flat(Color(1, 1, 1, 0.12), RADIUS, Color(0, 0, 0, 0), 0, Vector4(12, 8, 12, 8)))
	theme.set_stylebox("focus", "GhostButton", flat(Color(0, 0, 0, 0), RADIUS, ACCENT, 2, Vector4(12, 8, 12, 8)))
	theme.set_color("font_color", "GhostButton", TEXT_DIM)
	theme.set_color("font_hover_color", "GhostButton", TEXT)

	# A whole card that behaves like a button, for the rows of the world list.
	# Its content is drawn by child labels, so its own text is unused.
	theme.set_type_variation("CardButton", "Button")
	theme.set_stylebox("normal", "CardButton", flat(PANEL_RAISED, RADIUS, BORDER, 1, Vector4(14, 12, 14, 12)))
	theme.set_stylebox("hover", "CardButton", flat(Color(0.145, 0.17, 0.185, 0.98), RADIUS, BORDER_STRONG, 1, Vector4(14, 12, 14, 12)))
	theme.set_stylebox("pressed", "CardButton", flat(Color(0.16, 0.20, 0.17, 1.0), RADIUS, ACCENT_DIM, 1, Vector4(14, 12, 14, 12)))
	theme.set_stylebox("focus", "CardButton", flat(PANEL_RAISED, RADIUS, ACCENT, 2, Vector4(14, 12, 14, 12)))
	theme.set_color("font_color", "CardButton", TEXT)
	theme.set_color("font_hover_color", "CardButton", Color.WHITE)


static func _style_panels(theme: Theme) -> void:
	theme.set_stylebox("panel", "PanelContainer", flat(PANEL, RADIUS, BORDER, 1, Vector4(16, 14, 16, 14)))
	theme.set_stylebox("panel", "Panel", flat(PANEL, RADIUS, BORDER, 1, Vector4(16, 14, 16, 14)))
	# Variants used by the toolkit so panels can stack visually.
	theme.set_type_variation("RaisedPanel", "PanelContainer")
	theme.set_stylebox("panel", "RaisedPanel", flat(PANEL_RAISED, RADIUS, BORDER, 1, Vector4(16, 14, 16, 14)))
	theme.set_type_variation("SunkenPanel", "PanelContainer")
	theme.set_stylebox("panel", "SunkenPanel", flat(PANEL_SUNKEN, RADIUS, BORDER, 1, Vector4(12, 10, 12, 10)))

	theme.set_stylebox("panel", "ScrollContainer", flat(Color(0, 0, 0, 0), 0, Color(0, 0, 0, 0), 0, Vector4(0, 0, 0, 0)))


static func _style_inputs(theme: Theme) -> void:
	theme.set_stylebox("normal", "LineEdit", flat(PANEL_SUNKEN, RADIUS, BORDER, 1, Vector4(12, 9, 12, 9)))
	theme.set_stylebox("focus", "LineEdit", flat(PANEL_SUNKEN, RADIUS, ACCENT, 1, Vector4(12, 9, 12, 9)))
	theme.set_stylebox("read_only", "LineEdit", flat(Color(0.05, 0.06, 0.07, 0.6), RADIUS, BORDER, 1, Vector4(12, 9, 12, 9)))
	theme.set_color("font_color", "LineEdit", TEXT)
	theme.set_color("font_placeholder_color", "LineEdit", TEXT_FAINT)
	theme.set_color("caret_color", "LineEdit", ACCENT_HOT)
	theme.set_color("selection_color", "LineEdit", ACCENT_DIM)

	theme.set_stylebox("normal", "TextEdit", flat(PANEL_SUNKEN, RADIUS, BORDER, 1, Vector4(12, 9, 12, 9)))
	theme.set_stylebox("focus", "TextEdit", flat(PANEL_SUNKEN, RADIUS, ACCENT, 1, Vector4(12, 9, 12, 9)))
	theme.set_color("font_color", "TextEdit", TEXT)

	theme.set_stylebox("normal", "OptionButton", flat(PANEL_RAISED, RADIUS, BORDER, 1, Vector4(14, 9, 14, 9)))
	theme.set_stylebox("hover", "OptionButton", flat(Color(0.155, 0.185, 0.20, 0.98), RADIUS, BORDER_STRONG, 1, Vector4(14, 9, 14, 9)))
	theme.set_stylebox("pressed", "OptionButton", flat(ACCENT_DIM, RADIUS, ACCENT, 1, Vector4(14, 9, 14, 9)))
	theme.set_stylebox("focus", "OptionButton", flat(Color(0, 0, 0, 0), RADIUS, ACCENT, 2, Vector4(14, 9, 14, 9)))
	theme.set_color("font_color", "OptionButton", TEXT)

	theme.set_stylebox("panel", "PopupMenu", flat(PANEL_RAISED, RADIUS, BORDER, 1, Vector4(6, 6, 6, 6)))
	theme.set_stylebox("hover", "PopupMenu", flat(ACCENT_DIM, 4, Color(0, 0, 0, 0), 0, Vector4(8, 6, 8, 6)))
	theme.set_color("font_color", "PopupMenu", TEXT)
	theme.set_color("font_hover_color", "PopupMenu", Color.WHITE)


static func _style_labels(theme: Theme) -> void:
	theme.set_color("font_color", "Label", TEXT)
	theme.set_color("default_color", "RichTextLabel", TEXT)

	theme.set_type_variation("TitleLabel", "Label")
	theme.set_font_size("font_size", "TitleLabel", 34)
	theme.set_color("font_color", "TitleLabel", Color.WHITE)

	theme.set_type_variation("HeadingLabel", "Label")
	theme.set_font_size("font_size", "HeadingLabel", 21)
	theme.set_color("font_color", "HeadingLabel", Color.WHITE)

	theme.set_type_variation("CaptionLabel", "Label")
	theme.set_font_size("font_size", "CaptionLabel", 13)
	theme.set_color("font_color", "CaptionLabel", TEXT_DIM)

	theme.set_type_variation("AccentLabel", "Label")
	theme.set_color("font_color", "AccentLabel", ACCENT_HOT)

	theme.set_type_variation("MonoLabel", "Label")
	theme.set_font_size("font_size", "MonoLabel", 14)
	theme.set_color("font_color", "MonoLabel", TEXT_DIM)
	theme.set_constant("outline_size", "MonoLabel", 4)
	theme.set_color("font_outline_color", "MonoLabel", Color(0, 0, 0, 0.7))


static func _style_slider(theme: Theme) -> void:
	theme.set_stylebox("slider", "HSlider", flat(Color(0.05, 0.06, 0.07, 1), 3, Color(0, 0, 0, 0), 0, Vector4(0, 0, 0, 0)))
	theme.set_stylebox("grabber_area", "HSlider", flat(ACCENT_DIM, 3, Color(0, 0, 0, 0), 0, Vector4(0, 0, 0, 0)))
	theme.set_stylebox("grabber_area_highlight", "HSlider", flat(ACCENT, 3, Color(0, 0, 0, 0), 0, Vector4(0, 0, 0, 0)))
	var grabber := flat(ACCENT_HOT, 5, Color(0, 0, 0, 0), 0, Vector4(0, 0, 0, 0))
	grabber.content_margin_top = 0.0
	theme.set_stylebox("grabber", "HSlider", grabber)
	theme.set_stylebox("grabber_highlight", "HSlider", flat(Color.WHITE, 5, Color(0, 0, 0, 0), 0, Vector4(0, 0, 0, 0)))


static func _style_misc(theme: Theme) -> void:
	theme.set_stylebox("panel", "TooltipPanel", flat(Color(0.06, 0.07, 0.08, 0.97), 4, BORDER, 1, Vector4(10, 7, 10, 7)))
	theme.set_color("font_color", "TooltipLabel", TEXT)

	theme.set_stylebox("normal", "CheckButton", flat(Color(0, 0, 0, 0), 0, Color(0, 0, 0, 0), 0, Vector4(4, 4, 4, 4)))
	theme.set_stylebox("hover", "CheckButton", flat(Color(1, 1, 1, 0.05), 4, Color(0, 0, 0, 0), 0, Vector4(4, 4, 4, 4)))
	theme.set_stylebox("pressed", "CheckButton", flat(Color(1, 1, 1, 0.09), 4, Color(0, 0, 0, 0), 0, Vector4(4, 4, 4, 4)))
	theme.set_stylebox("focus", "CheckButton", flat(Color(0, 0, 0, 0), 4, ACCENT, 2, Vector4(4, 4, 4, 4)))
	theme.set_color("font_color", "CheckButton", TEXT_DIM)
	theme.set_color("font_hover_color", "CheckButton", TEXT)
	theme.set_color("font_pressed_color", "CheckButton", TEXT)

	theme.set_stylebox("focus", "Slider", flat(Color(0, 0, 0, 0), RADIUS, ACCENT, 2, Vector4(0, 0, 0, 0)))
	theme.set_stylebox("panel", "ColorPicker", flat(PANEL_RAISED, RADIUS, BORDER, 1, Vector4(10, 10, 10, 10)))
	theme.set_stylebox("panel", "ColorPickerButton", flat(PANEL_RAISED, RADIUS, BORDER, 1, Vector4(6, 6, 6, 6)))
