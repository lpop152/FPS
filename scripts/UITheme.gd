## Shared art-direction layer for every screen in the game.
##
## One dark, near-black base with a single fluorescent-green signal colour,
## thin white bracket frames, hard right angles and a condensed uppercase
## type system. Everything UI-related reads its colours, fonts and styleboxes
## from here so the HUD, pause menu, gunsmith bench, mission terminal and
## weapon wheel can never drift apart.
class_name UITheme
extends RefCounted

# --- Palette ------------------------------------------------------------- #
## Near-black with a faint green cast, so panels sit *in* the lighting rather
## than on top of a neutral grey.
const BLACK: Color = Color(0.024, 0.031, 0.026, 1.0)
const PANEL: Color = Color(0.031, 0.043, 0.035, 0.90)
const PANEL_SOLID: Color = Color(0.027, 0.037, 0.031, 1.0)
const PANEL_RAISED: Color = Color(0.055, 0.075, 0.058, 0.94)
const LINE: Color = Color(0.34, 0.45, 0.36, 0.55)
const LINE_SOFT: Color = Color(0.30, 0.40, 0.32, 0.28)

## The only saturated colour in the interface. Used for state, focus and the
## one number the player actually needs mid-fight.
const GREEN: Color = Color(0.647, 1.0, 0.180, 1.0)          # #A5FF2E
const GREEN_BRIGHT: Color = Color(0.78, 1.0, 0.42, 1.0)
const GREEN_DIM: Color = Color(0.36, 0.62, 0.13, 1.0)
const GREEN_GLOW: Color = Color(0.647, 1.0, 0.180, 0.18)

const WHITE: Color = Color(0.918, 0.945, 0.910, 1.0)
const TEXT: Color = Color(0.800, 0.845, 0.800, 1.0)
const MUTED: Color = Color(0.470, 0.545, 0.480, 1.0)
const FAINT: Color = Color(0.340, 0.400, 0.350, 1.0)

const WARN: Color = Color(1.0, 0.686, 0.196, 1.0)           # #FFAF32
const BAD: Color = Color(1.0, 0.290, 0.235, 1.0)            # #FF4A3C

# --- Type scale ---------------------------------------------------------- #
const T_TAG: int = 10       # uppercase micro label
const T_SMALL: int = 12
const T_BODY: int = 14
const T_SUB: int = 16
const T_TITLE: int = 20
const T_HUGE: int = 42      # blocky readouts

static var _font: SystemFont
static var _font_bold: SystemFont
static var _font_mono: SystemFont
static var _theme: Theme


## Condensed grotesque, with a Windows font stack that always resolves. The
## CJK families are last so Chinese text keeps its glyphs while Latin labels
## stay narrow and technical.
static func font() -> Font:
	if _font == null:
		_font = SystemFont.new()
		_font.font_names = PackedStringArray([
			"Bahnschrift", "Arial Narrow", "Segoe UI",
			"Microsoft YaHei UI", "Microsoft YaHei",
		])
		_font.font_stretch = 88
		_font.font_weight = 500
		_font.allow_system_fallback = true
		_font.subpixel_positioning = TextServer.SUBPIXEL_POSITIONING_DISABLED
	return _font


static func font_bold() -> Font:
	if _font_bold == null:
		_font_bold = SystemFont.new()
		_font_bold.font_names = PackedStringArray([
			"Bahnschrift", "Arial Narrow", "Segoe UI Semibold",
			"Microsoft YaHei UI", "Microsoft YaHei",
		])
		_font_bold.font_stretch = 88
		_font_bold.font_weight = 700
		_font_bold.allow_system_fallback = true
		_font_bold.subpixel_positioning = TextServer.SUBPIXEL_POSITIONING_DISABLED
	return _font_bold


## Tabular digits: ammo counts must not jitter while firing.
static func font_mono() -> Font:
	if _font_mono == null:
		_font_mono = SystemFont.new()
		_font_mono.font_names = PackedStringArray([
			"Cascadia Mono", "Consolas", "Lucida Console",
			"Microsoft YaHei UI", "Microsoft YaHei",
		])
		_font_mono.font_weight = 700
		_font_mono.allow_system_fallback = true
		_font_mono.subpixel_positioning = TextServer.SUBPIXEL_POSITIONING_DISABLED
	return _font_mono


# --- Theme --------------------------------------------------------------- #
## One shared Theme so any Control subtree (including dynamically built
## gunsmith / mission panels) inherits the condensed face without every
## widget having to override it by hand.
static func theme() -> Theme:
	if _theme == null:
		_theme = Theme.new()
		_theme.default_font = font()
		_theme.default_font_size = T_SMALL
	return _theme


# --- Styleboxes ---------------------------------------------------------- #
## Flat, square, hairline-bordered. Radius is always 0 — the whole interface
## is built from rectangles.
static func box(bg: Color, border: Color = Color(0, 0, 0, 0), width: int = 1,
		pad: Vector4 = Vector4(14, 10, 14, 10)) -> StyleBoxFlat:
	var sb: StyleBoxFlat = StyleBoxFlat.new()
	sb.bg_color = bg
	sb.set_corner_radius_all(0)
	sb.set_border_width_all(0)
	if border.a > 0.0:
		sb.border_color = border
		sb.set_border_width_all(width)
	sb.content_margin_left = pad.x
	sb.content_margin_top = pad.y
	sb.content_margin_right = pad.z
	sb.content_margin_bottom = pad.w
	sb.anti_aliasing = false
	return sb


static func panel_box() -> StyleBoxFlat:
	return box(PANEL, LINE, 1, Vector4(16, 12, 16, 12))


static func slot_box(selected: bool, hovered: bool = false) -> StyleBoxFlat:
	if selected:
		return box(Color(0.647, 1.0, 0.180, 0.14), GREEN, 1, Vector4(10, 8, 10, 8))
	if hovered:
		return box(Color(0.647, 1.0, 0.180, 0.06), Color(0.647, 1.0, 0.180, 0.55), 1,
				Vector4(10, 8, 10, 8))
	return box(Color(0.043, 0.055, 0.047, 0.92), LINE_SOFT, 1, Vector4(10, 8, 10, 8))


# --- Widget factories ---------------------------------------------------- #
## Uppercase technical label. `tracking` is faked with thin spaces because
## Label has no letter-spacing property; keeping it optional keeps CJK clean.
static func label(text: String, size: int = T_SMALL, color: Color = TEXT,
		bold: bool = false, tracking: bool = false) -> Label:
	var l: Label = Label.new()
	l.text = _track(text, tracking)
	l.add_theme_font_override("font", font_bold() if bold else font())
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return l


## Blocky numeric readout (ammo, score, timer).
static func number(text: String, size: int = T_HUGE, color: Color = WHITE) -> Label:
	var l: Label = Label.new()
	l.text = text
	l.add_theme_font_override("font", font_mono())
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return l


static func _track(text: String, tracking: bool) -> String:
	if not tracking:
		return text
	# Only add air between Latin glyphs; Chinese reads badly with thin spaces.
	var out: String = ""
	for i: int in range(text.length()):
		var ch: String = text[i]
		out += ch
		if ch != " " and ch.unicode_at(0) < 0x2E80:
			out += " "
	return out


## Flat button: transparent by default, green invert on hover/press.
static func button(text: String, primary: bool = false) -> Button:
	var b: Button = Button.new()
	b.text = text.to_upper()
	b.focus_mode = Control.FOCUS_NONE
	b.add_theme_font_override("font", font_bold())
	b.add_theme_font_size_override("font_size", T_SMALL)
	b.add_theme_color_override("font_color", BLACK if primary else TEXT)
	b.add_theme_color_override("font_hover_color", BLACK if primary else GREEN)
	b.add_theme_color_override("font_pressed_color", BLACK)
	b.add_theme_stylebox_override("normal", box(
			GREEN if primary else Color(0.043, 0.055, 0.047, 0.9),
			Color(0, 0, 0, 0) if primary else LINE, 1, Vector4(18, 11, 18, 11)))
	b.add_theme_stylebox_override("hover", box(
			GREEN_BRIGHT if primary else Color(0.075, 0.100, 0.082, 1.0),
			GREEN, 1, Vector4(18, 11, 18, 11)))
	b.add_theme_stylebox_override("pressed", box(
			Color(0.85, 1.0, 0.55, 1.0) if primary else GREEN,
			GREEN, 1, Vector4(18, 11, 18, 11)))
	b.add_theme_stylebox_override("focus", box(Color(0, 0, 0, 0), GREEN, 1,
			Vector4(18, 11, 18, 11)))
	return b


## Add a floating bracket frame behind a Control's children.
static func frame(parent: Control) -> UIFrame:
	var f: UIFrame = UIFrame.new()
	f.name = "Frame"
	f.set_anchors_preset(Control.PRESET_FULL_RECT)
	f.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(f)
	parent.move_child(f, 0)
	return f


## Small square marker used as a bullet/list glyph.
static func tick(parent: Control, pos: Vector2, size: float = 4.0,
		color: Color = GREEN) -> ColorRect:
	var r: ColorRect = ColorRect.new()
	r.color = color
	r.position = pos
	r.size = Vector2(size, size)
	r.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(r)
	return r
