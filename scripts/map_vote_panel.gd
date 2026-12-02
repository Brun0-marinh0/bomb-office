extends Control
## Votação do mapa (por cima da sala de espera): abre quando o líder clica INICIAR.
## 3 opções (G.MAP_MODE_NAMES); cada um vota numa, a contagem aparece em cada botão e
## a partida começa quando todos votarem ou o tempo acabar (o servidor decide).

signal voted(option: int)

const G = preload("res://scripts/g.gd")
const MenuStyle = preload("res://scripts/menu_style.gd")

var _buttons: Array = []
var _status: Label
var _timer_label: Label
var _deadline_ms := 0


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false
	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.6)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(dim)
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(center)
	var panel := MenuStyle.panel(MenuStyle.AMBER)
	center.add_child(panel)
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 14)
	vb.custom_minimum_size.x = 640
	panel.add_child(vb)
	vb.add_child(_centered(MenuStyle.label("VOTAÇÃO DO MAPA", 34, MenuStyle.AMBER, 6)))
	vb.add_child(_centered(MenuStyle.label("Escolha onde a partida vai acontecer", 17, MenuStyle.MUTED, 3)))
	var hb := HBoxContainer.new()
	hb.alignment = BoxContainer.ALIGNMENT_CENTER
	hb.add_theme_constant_override("separation", 16)
	vb.add_child(hb)
	for i in G.MAP_MODE_NAMES.size():
		var col := VBoxContainer.new()
		col.add_theme_constant_override("separation", 6)
		col.custom_minimum_size.x = 196
		hb.add_child(col)
		var b := MenuStyle.DvrButton.new(G.MAP_MODE_NAMES[i], 24)
		b.toggle_mode = true
		b.custom_minimum_size = Vector2(196, 64)
		var opt := i
		b.pressed.connect(func(): voted.emit(opt))
		col.add_child(b)
		_buttons.append(b)
		var d := _centered(MenuStyle.label(G.MAP_MODE_DESCS[i], 15, MenuStyle.MUTED, 3))
		d.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		col.add_child(d)
	_status = _centered(MenuStyle.label("", 18, MenuStyle.TEXT, 3))
	vb.add_child(_status)
	_timer_label = _centered(MenuStyle.label("", 16, MenuStyle.MUTED, 3))
	vb.add_child(_timer_label)


func open(secs: float) -> void:
	_deadline_ms = Time.get_ticks_msec() + int(secs * 1000.0)
	for i in _buttons.size():
		(_buttons[i] as Button).set_pressed_no_signal(false)
		(_buttons[i] as Button).text = G.MAP_MODE_NAMES[i]
	_status.text = "Ninguém votou ainda."
	visible = true


## counts: votos por opção; votes: id -> opção; needed: humanos na sala.
func set_votes(counts: Array, votes: Dictionary, needed: int, my_id: int) -> void:
	var mine := int(votes.get(my_id, -1))
	for i in _buttons.size():
		var b: Button = _buttons[i]
		b.set_pressed_no_signal(i == mine)
		var n := int(counts[i]) if i < counts.size() else 0
		b.text = G.MAP_MODE_NAMES[i] + ("  •  %d" % n if n > 0 else "")
	var total := votes.size()
	if total == 0:
		_status.text = "Ninguém votou ainda."
	else:
		_status.text = "%d de %d votaram" % [total, needed] + ("  •  seu voto: %s" % G.MAP_MODE_NAMES[mine] if mine >= 0 else "")


func close() -> void:
	visible = false


func _process(_dt: float) -> void:
	if not visible:
		return
	var left := maxi(0, ceili((_deadline_ms - Time.get_ticks_msec()) / 1000.0))
	_timer_label.text = "A partida começa em %ds (empate: vale o voto do líder)" % left


func _centered(l: Label) -> Label:
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	return l
