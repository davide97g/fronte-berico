extends RefCounted
## Shared cozy UI look: warm cream panels, rounded corners, soft shadows,
## Nunito (body) + Fredoka (titles/numbers). Built in code so it works with
## no editor resources. Usage: `control.theme = UiTheme.get_theme()`.
##
## Type variations: "Title", "Section", "Muted", "Big" (Label);
## "Pill", "Primary", "Ghost", "Swatch" (Button); "Card", "Key", "Toast",
## "Chip" (PanelContainer).

const CREAM := Color("#f7eedc")
const CREAM_DARK := Color("#ecdcbf")
const CREAM_DEEP := Color("#e0caa5")
const BORDER := Color("#d8c19c")
const INK := Color("#4a3426")
const INK_SOFT := Color("#7d6249")
const TERRACOTTA := Color("#c4603b")
const TERRACOTTA_HI := Color("#d6744d")
const TERRACOTTA_LO := Color("#a84d2d")
const SAGE := Color("#7f9a64")
const SHADOW := Color(0.22, 0.13, 0.05, 0.30)

static var _theme: Theme
static var _fonts := {}


static func font(family: String, weight: int) -> Font:
	var key := "%s:%d" % [family, weight]
	if _fonts.has(key):
		return _fonts[key]
	var path := "res://assets/ui/fonts/%s.ttf" % family
	var f: Font = null
	if ResourceLoader.exists(path):
		var base: Font = load(path)
		var fv := FontVariation.new()
		fv.base_font = base
		fv.variation_opentype = {TextServerManager.get_primary_interface().name_to_tag("wght"): weight}
		f = fv
	else:
		f = ThemeDB.fallback_font
	_fonts[key] = f
	return f


static func title_font() -> Font:
	return font("Fredoka", 600)


static func body_font() -> Font:
	return font("Nunito", 700)


static func box(bg: Color, radius := 14, border := 0, border_col := BORDER, margin := 10.0) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = bg
	s.set_corner_radius_all(radius)
	s.corner_detail = 10
	s.anti_aliasing = true
	s.set_border_width_all(border)
	s.border_color = border_col
	s.set_content_margin_all(margin)
	return s


static func panel_box() -> StyleBoxFlat:
	var s := box(Color(CREAM, 0.97), 22, 2, BORDER, 20.0)
	s.shadow_color = SHADOW
	s.shadow_size = 16
	s.shadow_offset = Vector2(0, 6)
	return s


static func circle_texture(size: int, fill: Color, ring: Color, ring_w: float) -> ImageTexture:
	var img := Image.create(size, size, false, Image.FORMAT_RGBA8)
	var c := (size - 1) * 0.5
	var r := size * 0.5 - 1.0
	for y in size:
		for x in size:
			var d := Vector2(x - c, y - c).length()
			var a := clampf(r - d + 0.5, 0.0, 1.0)
			var col := fill if d < r - ring_w else ring
			img.set_pixel(x, y, Color(col, col.a * a))
	return ImageTexture.create_from_image(img)


static func get_theme() -> Theme:
	if _theme:
		return _theme
	var t := Theme.new()
	t.default_font = body_font()
	t.default_font_size = 18

	# Panels
	t.set_stylebox("panel", "Panel", panel_box())
	t.set_stylebox("panel", "PanelContainer", panel_box())
	t.set_type_variation("Card", "PanelContainer")
	t.set_stylebox("panel", "Card", box(Color(CREAM_DARK, 0.55), 14, 0, BORDER, 12.0))
	t.set_type_variation("Key", "PanelContainer")
	var key := box(Color("#fffaf0"), 7, 0, BORDER, 0.0)
	key.border_width_bottom = 3
	key.border_color = CREAM_DEEP
	key.content_margin_left = 7
	key.content_margin_right = 7
	key.content_margin_top = 1
	key.content_margin_bottom = 2
	t.set_stylebox("panel", "Key", key)
	t.set_type_variation("Toast", "PanelContainer")
	var toast := box(Color(CREAM, 0.97), 30, 2, BORDER, 0.0)
	toast.content_margin_left = 22
	toast.content_margin_right = 22
	toast.content_margin_top = 9
	toast.content_margin_bottom = 10
	toast.shadow_color = SHADOW
	toast.shadow_size = 10
	toast.shadow_offset = Vector2(0, 4)
	t.set_stylebox("panel", "Toast", toast)
	t.set_type_variation("Chip", "PanelContainer")
	var chip := box(Color(CREAM, 0.9), 18, 0, BORDER, 0.0)
	chip.content_margin_left = 12
	chip.content_margin_right = 14
	chip.content_margin_top = 5
	chip.content_margin_bottom = 6
	chip.shadow_color = Color(SHADOW, 0.18)
	chip.shadow_size = 6
	chip.shadow_offset = Vector2(0, 2)
	t.set_stylebox("panel", "Chip", chip)
	t.set_stylebox("panel", "PopupPanel", panel_box())
	t.set_stylebox("panel", "TooltipPanel", box(CREAM, 10, 1, BORDER, 8.0))
	t.set_color("font_color", "TooltipLabel", INK)

	# Labels
	t.set_color("font_color", "Label", INK)
	t.set_type_variation("Title", "Label")
	t.set_font("font", "Title", title_font())
	t.set_font_size("font_size", "Title", 30)
	t.set_color("font_color", "Title", INK)
	t.set_type_variation("Big", "Label")
	t.set_font("font", "Big", title_font())
	t.set_font_size("font_size", "Big", 22)
	t.set_type_variation("Section", "Label")
	t.set_font("font", "Section", font("Nunito", 800))
	t.set_font_size("font_size", "Section", 14)
	t.set_color("font_color", "Section", TERRACOTTA_LO)
	t.set_type_variation("Muted", "Label")
	t.set_font_size("font_size", "Muted", 15)
	t.set_color("font_color", "Muted", INK_SOFT)

	# Buttons
	_button(t, "Button", CREAM_DARK, Color("#f3e6cd"), CREAM_DEEP, INK, INK, 12)
	t.set_type_variation("Pill", "Button")
	_button(t, "Pill", Color(CREAM_DARK, 0.75), Color("#f3e6cd"), TERRACOTTA, INK_SOFT, CREAM, 20)
	t.set_font_size("font_size", "Pill", 16)
	t.set_type_variation("Primary", "Button")
	_button(t, "Primary", TERRACOTTA, TERRACOTTA_HI, TERRACOTTA_LO, Color("#fff6e8"), Color("#fff6e8"), 16)
	t.set_font("font", "Primary", title_font())
	t.set_font_size("font_size", "Primary", 21)
	t.set_type_variation("Ghost", "Button")
	_button(t, "Ghost", Color(0, 0, 0, 0), Color(CREAM_DARK, 0.8), CREAM_DEEP, INK_SOFT, INK, 12)
	t.set_stylebox("normal", "Ghost", _btn_box(Color(0, 0, 0, 0), 12, BORDER, 2))
	t.set_font_size("font_size", "Ghost", 16)
	for type in ["Button", "Pill", "Primary", "Ghost", "ColorPickerButton"]:
		t.set_stylebox("focus", type, StyleBoxEmpty.new())
	_button(t, "ColorPickerButton", CREAM_DARK, Color("#f3e6cd"), CREAM_DEEP, INK, INK, 12)

	# Sliders
	var track := box(CREAM_DEEP, 6, 0, BORDER, 0.0)
	track.content_margin_top = 4
	track.content_margin_bottom = 4
	t.set_stylebox("slider", "HSlider", track)
	var fill := box(TERRACOTTA, 6, 0, BORDER, 0.0)
	fill.content_margin_top = 4
	fill.content_margin_bottom = 4
	t.set_stylebox("grabber_area", "HSlider", fill)
	var fill_hi := fill.duplicate() as StyleBoxFlat
	fill_hi.bg_color = TERRACOTTA_HI
	t.set_stylebox("grabber_area_highlight", "HSlider", fill_hi)
	t.set_icon("grabber", "HSlider", circle_texture(24, Color("#fffaf0"), TERRACOTTA, 4.0))
	t.set_icon("grabber_highlight", "HSlider", circle_texture(24, Color("#ffffff"), TERRACOTTA_HI, 4.0))
	t.set_icon("tick", "HSlider", circle_texture(4, INK_SOFT, INK_SOFT, 0.0))
	t.set_constant("center_grabber", "HSlider", 0)
	t.set_constant("grabber_offset", "HSlider", 0)
	_theme = t
	return t


static func _btn_box(bg: Color, radius: int, border_col: Color, border: int) -> StyleBoxFlat:
	var s := box(bg, radius, border, border_col, 0.0)
	s.content_margin_left = 14
	s.content_margin_right = 14
	s.content_margin_top = 7
	s.content_margin_bottom = 8
	return s


static func _button(t: Theme, type: String, normal: Color, hover: Color, pressed: Color,
		font_col: Color, pressed_font: Color, radius: int) -> void:
	var n := _btn_box(normal, radius, BORDER, 0)
	var h := _btn_box(hover, radius, BORDER, 0)
	var p := _btn_box(pressed, radius, BORDER, 0)
	var d := _btn_box(Color(normal, normal.a * 0.5), radius, BORDER, 0)
	t.set_stylebox("normal", type, n)
	t.set_stylebox("hover", type, h)
	t.set_stylebox("pressed", type, p)
	t.set_stylebox("hover_pressed", type, p)
	t.set_stylebox("disabled", type, d)
	t.set_color("font_color", type, font_col)
	t.set_color("font_hover_color", type, font_col.lerp(INK, 0.4))
	t.set_color("font_pressed_color", type, pressed_font)
	t.set_color("font_hover_pressed_color", type, pressed_font)
	t.set_color("font_focus_color", type, font_col)
	t.set_color("font_disabled_color", type, Color(font_col, 0.4))


## Makes every Button/Slider under `root` unfocusable so Space/Enter/arrows keep
## driving the photo/garage controls instead of activating widgets.
static func no_focus(root: Node) -> void:
	for n in root.find_children("*", "Control", true, false):
		if n is BaseButton or n is Slider:
			(n as Control).focus_mode = Control.FOCUS_NONE


## Label helper.
static func label(text: String, variation := "", size := 0) -> Label:
	var l := Label.new()
	l.text = text
	if variation != "":
		l.theme_type_variation = variation
	if size > 0:
		l.add_theme_font_size_override("font_size", size)
	return l


## Row: key cap(s) + description, for help/hint strips.
static func key_row(keys: Array, desc: String, size := 15) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 5)
	for k: String in keys:
		var cap := PanelContainer.new()
		cap.theme_type_variation = "Key"
		var kl := label(k, "", size - 1)
		kl.add_theme_font_override("font", font("Nunito", 800))
		kl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		kl.custom_minimum_size.x = 14
		cap.add_child(kl)
		row.add_child(cap)
	var d := label(desc, "Muted", size)
	d.add_theme_color_override("font_color", INK)
	row.add_child(d)
	return row
