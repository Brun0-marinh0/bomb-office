extends Control
## Contagem 3-2-1 do começo da rodada, na fonte do título (VT323), com falha de sinal (glitch)
## na troca de cada número. Depois do "VAI!" aparece o cartão da rodada: "RODADA N" e qual
## personagem você é (sprite na sua cor + nome da cor). Não bloqueia o mouse nem o teclado.

signal number_changed(n: int)   # 3, 2, 1, 0 (= VAI!): o main dá um tranco na câmera

const G = preload("res://scripts/g.gd")
const MenuStyle = preload("res://scripts/menu_style.gd")

const NUM_PX := 150          # tamanho dos números (antes do MenuStyle.fs)
const GLITCH_IN := 0.14      # falha no começo de cada número...
const GLITCH_OUT := 0.10     # ...e no fim, antes de trocar
const POP := 0.18            # número entra um pouco maior e assenta
const GO_TIME := 0.6         # quanto tempo o "VAI!" fica
const CARD_TIME := 2.4       # cartão da rodada
const CARD_FADE := 0.4

var _secs := 0.0
var _t := 0.0
var _start_ms := 0           # relógio real: a contagem fica junto com o servidor mesmo se o jogo engasgar
var _card_start_ms := 0
var _running := false
var _last_n := -1
var _card_t := -1.0
var _round := 1
var _playing := false
var _color := 0


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	visible = false


## info: round (int), playing (bool), color (índice da cor do jogador)
func start(secs: float, info: Dictionary) -> void:
	_secs = secs
	_t = 0.0
	_start_ms = Time.get_ticks_msec()
	_running = true
	_last_n = -1
	_card_t = -1.0
	_round = int(info.get("round", 1))
	_playing = bool(info.get("playing", false))
	_color = int(info.get("color", 0))
	visible = true


func stop() -> void:
	_running = false
	_card_t = -1.0
	visible = false


func _process(dt: float) -> void:
	if not visible:
		return
	var now := Time.get_ticks_msec()
	if _running:
		_t = (now - _start_ms) / 1000.0
		var n := maxi(0, ceili(_secs - _t))
		if _t >= _secs + GO_TIME:
			_running = false
			_card_t = 0.0
			_card_start_ms = now
		elif n != _last_n:
			_last_n = n
			number_changed.emit(n)
	elif _card_t >= 0.0:
		_card_t = (now - _card_start_ms) / 1000.0
		if _card_t >= CARD_TIME:
			stop()
	queue_redraw()


func _draw() -> void:
	if _running:
		_draw_count()
	elif _card_t >= 0.0:
		_draw_card()


# ------------------------------------------------------------------ 3, 2, 1, VAI!
func _draw_count() -> void:
	var go := _t >= _secs
	var text := "VAI!" if go else str(maxi(1, ceili(_secs - _t)))
	var local := (_t - _secs) if go else fmod(_t, 1.0)   # tempo dentro do número atual
	var length := GO_TIME if go else 1.0
	var f: Font = MenuStyle.font()
	var px := MenuStyle.fs(NUM_PX)
	var center := size * 0.5
	# faixa escura atrás do número, como a legenda de um DVR
	draw_rect(Rect2(0, center.y - px * 0.42, size.x, px * 0.84), Color(0, 0, 0, 0.32))
	var k := 1.0 - clampf(local / POP, 0.0, 1.0)
	var sc := 1.0 + 0.35 * k * k
	var col: Color = MenuStyle.AMBER if go else MenuStyle.TEXT
	var w := f.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, px).x
	var p := Vector2(-w * 0.5, px * 0.3)
	draw_set_transform(center, 0.0, Vector2(sc, sc))
	if local < GLITCH_IN or local > length - GLITCH_OUT:
		_glitch_text(f, p, text, px, w, col)
	else:
		draw_string_outline(f, p, text, HORIZONTAL_ALIGNMENT_LEFT, -1, px, 10, MenuStyle.INK)
		draw_string(f, p, text, HORIZONTAL_ALIGNMENT_LEFT, -1, px, col)
	draw_set_transform(Vector2.ZERO)


## Mesma falha do título do menu (MenuStyle.Title): cópias vermelha/ciano deslocadas,
## tremida e faixas de interferência cortando o texto.
func _glitch_text(f: Font, p: Vector2, text: String, px: int, w: float, col: Color) -> void:
	var j := Vector2(randf_range(-14, 14), randf_range(-3, 3))
	draw_string(f, p + j + Vector2(-7, 0), text, HORIZONTAL_ALIGNMENT_LEFT, -1, px, Color(1, 0.1, 0.1, 0.75))
	draw_string(f, p + j + Vector2(7, 0), text, HORIZONTAL_ALIGNMENT_LEFT, -1, px, Color(0.1, 0.9, 1, 0.75))
	draw_string(f, p + j, text, HORIZONTAL_ALIGNMENT_LEFT, -1, px, col)
	for i in 4:
		var y := p.y - px * randf_range(0.05, 0.85)
		draw_rect(Rect2(p.x - 30, y, w + 60, randf_range(2, 8)), Color(MenuStyle.INK, 0.85))


# ------------------------------------------------------------------ cartão da rodada
func _draw_card() -> void:
	var a := clampf(_card_t / 0.15, 0.0, 1.0) * clampf((CARD_TIME - _card_t) / CARD_FADE, 0.0, 1.0)
	var f: Font = MenuStyle.font()
	var center := size * 0.5
	var box := Rect2(center - Vector2(230, 120), Vector2(460, 240))
	draw_rect(box, Color(MenuStyle.PANEL_BG, MenuStyle.PANEL_BG.a * a))
	draw_rect(box, Color(MenuStyle.AMBER, a), false, 2.0)
	var glitching := _card_t < 0.16
	var title := "RODADA %d" % _round
	var tpx := MenuStyle.fs(44)
	var tw := f.get_string_size(title, HORIZONTAL_ALIGNMENT_LEFT, -1, tpx).x
	var tp := Vector2(center.x - tw * 0.5, box.position.y + 58)
	if glitching:
		_glitch_text(f, tp, title, tpx, tw, Color(MenuStyle.AMBER, a))
	else:
		draw_string(f, tp, title, HORIZONTAL_ALIGNMENT_LEFT, -1, tpx, Color(MenuStyle.AMBER, a))
	if not _playing:
		_center_text(f, "ASSISTINDO", center.y + 10, 30, Color(MenuStyle.TEXT, a))
		_center_text(f, "você entra na próxima rodada", center.y + 46, 18, Color(MenuStyle.MUTED, a))
		return
	_center_text(f, "VOCÊ É", center.y - 18, 18, Color(MenuStyle.MUTED, a))
	# personagem: primeiro quadro andando para baixo, na cor do jogador
	var pc: Color = G.player_color(_color)
	var frames: Array = Sprites.frames("walk_down")
	var tex: Texture2D = frames[0] if not frames.is_empty() else Sprites.tex("player")
	var bob := sin(_card_t * 6.0) * 2.0
	var sprite_r := Rect2(Vector2(center.x - 32, center.y - 6 + bob), Vector2(64, 64))
	draw_texture_rect(tex, sprite_r, false, Color(pc, a))
	_center_text(f, "BLOCO " + G.player_color_name(_color).to_upper(), center.y + 92, 28, Color(pc, a))


func _center_text(f: Font, text: String, y: float, size_px: int, col: Color) -> void:
	var px := MenuStyle.fs(size_px)
	var w := f.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, px).x
	var p := Vector2(size.x * 0.5 - w * 0.5, y)
	draw_string_outline(f, p, text, HORIZONTAL_ALIGNMENT_LEFT, -1, px, 6, Color(MenuStyle.INK, col.a))
	draw_string(f, p, text, HORIZONTAL_ALIGNMENT_LEFT, -1, px, col)
