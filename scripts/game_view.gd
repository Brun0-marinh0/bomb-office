extends Node2D
## Renderiza a arena a partir dos snapshots enviados pelo servidor (somente clientes).
## Tudo é desenhado com texturas 32x32 vindas do autoload Sprites.

const G = preload("res://scripts/g.gd")
const WebAudio = preload("res://scripts/web_audio.gd")

signal boomed   # explosão na tela (a câmera de vigilância falha um instante)

## Atraso proposital do desenho em relação ao servidor. Com ~3 snapshots de folga,
## atrasos irregulares da rede (Wi-Fi, TCP) não viram trancos no movimento.
const INTERP_DELAY := 0.1
const SNAP_JUMP := 1.5    # salto maior que isso (em casas) não é interpolado: teletransporta

var has_data := false
var mw := G.W       # tamanho do mapa da rodada (vem no snapshot; muda com a quantidade de jogadores)
var mh := G.H
var tiles := PackedByteArray()
var flames := PackedByteArray()
var items := PackedByteArray()
var players: Array = []
var bombs: Array = []
var flooded := false  # mapa alagado: chão azul, gotas e jacarés
var gators: Array = []   # [célula, tamanho 0..1, estado G.GS_*, progresso 0..1, vítima]
var pdisp := {}      # id -> posição exibida (interpolada)
var bdisp := {}
# buffer de interpolação: snapshots [tempo do servidor (s), snapshot] ainda não exibidos
var _buf: Array = []
var _cur_ts := -1.0
var _lag_min := INF  # menor (chegada local - tempo do servidor) visto: estima o relógio do servidor
var _starved := false
var underruns := 0   # quantas vezes o buffer esvaziou (diagnóstico --net-stats)
var _events: Array = []   # [instante local para rodar, tipo, dados]
var arena: Node2D         # chão, pilares e paredes: só redesenha quando o mapa muda
var water_layer: Node2D   # água do mapa alagado: só redesenha quando a animação troca de quadro
var _water_frame := -1
var _arena_tiles := PackedByteArray()
var _shake_off := Vector2.ZERO
var colors := {}
var names := {}
var my_id := 0
var t := 0.0
var shake := 0.0
var actions := {}    # id -> [animação, instante em que começou] (soltar bomba / arremessar)
var death_t := {}    # id -> instante da morte
var _splashes: Array = []   # [instante, célula] de jacarés espantados por explosão
var winner := 0      # vencedor da rodada (animação de comemoração)

## Decoração da parede de cima (assets/sprites/officeWall/); colunas sem entrada usam wall_plain.
const WALL_DECOR := {3: "wall_notice_board", 5: "wall_air_conditioner", 8: "wall_clock", 11: "wall_air_conditioner", 13: "wall_notice_board"}

const SOFT_FPS := 10.0  # animação da mesa (bloco destrutível), assets/sprites/deskOffice/
const BOMB_FPS := 10.0  # animação da bomba, assets/sprites/bomb/
const ANIM_FPS := {"walk": 12.0, "place_bomb": 16.0, "throw": 18.0, "dizzy": 8.0, "death": 12.0, "victory": 6.0}

## Efeitos sonoros (assets/sounds/). Se o arquivo não existir, o jogo segue sem som.
const SFX_EXPLOSION := "res://assets/sounds/explosion/boom.mp3"
var sfx_boom: AudioStreamPlayer


func _ready() -> void:
	sfx_boom = AudioStreamPlayer.new()
	sfx_boom.max_polyphony = 8  # explosões em cadeia tocam sobrepostas
	sfx_boom.bus = "Efeitos"   # volume ajustado em Configurações (settings_menu.gd)
	if ResourceLoader.exists(SFX_EXPLOSION):
		sfx_boom.stream = load(SFX_EXPLOSION)
		WebAudio.preload_sound(SFX_EXPLOSION)
	add_child(sfx_boom)
	# a água fica embaixo da arena (que no mapa alagado não desenha o chão, só pilares e paredes)
	water_layer = WaterLayer.new()
	water_layer.view = self
	water_layer.show_behind_parent = true
	water_layer.texture_repeat = CanvasItem.TEXTURE_REPEAT_ENABLED
	water_layer.visible = false
	add_child(water_layer)
	arena = ArenaLayer.new()
	arena.view = self
	arena.show_behind_parent = true
	add_child(arena)


func play_boom() -> void:
	if sfx_boom.stream == null:
		return
	if WebAudio.active():
		WebAudio.play_sfx(SFX_EXPLOSION)
	else:
		sfx_boom.play()


func set_roster(list: Array) -> void:
	for e in list:
		colors[e[0]] = e[2]
		names[e[0]] = e[1]


func reset() -> void:
	has_data = false
	pdisp.clear()
	bdisp.clear()
	players = []
	bombs = []
	actions.clear()
	death_t.clear()
	winner = 0
	_buf.clear()
	_events.clear()
	_cur_ts = -1.0
	_lag_min = INF
	_starved = false
	_arena_tiles = PackedByteArray()
	_bomb_last.clear()


## Snapshot recebido (ms = relógio do servidor). Entra no buffer e é exibido INTERP_DELAY depois.
func push_snapshot(ms: int, s: Array) -> void:
	var ts := ms / 1000.0
	if ts <= _cur_ts or (not _buf.is_empty() and ts <= float(_buf.back()[0])):
		return   # velho ou repetido
	_lag_min = minf(_lag_min, t - ts)
	_buf.append([ts, s])
	if not has_data:
		_apply(_buf.pop_front())


func _apply(entry: Array) -> void:
	_cur_ts = entry[0]
	var s: Array = entry[1]
	mw = int(s[7])
	mh = int(s[8])
	tiles = s[1]
	flames = s[2]
	items = s[3]
	players = s[4]
	bombs = s[5]
	var fl: bool = s[9] if s.size() > 9 else false
	gators = s[10] if s.size() > 10 else []
	has_data = true
	if tiles != _arena_tiles or fl != flooded:
		flooded = fl
		_arena_tiles = tiles
		arena.queue_redraw()
		water_layer.visible = flooded
		water_layer.queue_redraw()


## Avança o "relógio de exibição" e interpola jogadores e bombas entre dois snapshots.
func _advance(dt: float) -> void:
	if _lag_min == INF:
		return
	_lag_min += dt * 0.02   # deriva lenta: se a rede piorar de vez, o atraso se ajusta sozinho
	var render := t - _lag_min - INTERP_DELAY
	# muito atrasado (aba em segundo plano, rede travou e voltou): pula para perto do mais novo
	if not _buf.is_empty() and float(_buf.back()[0]) - render > INTERP_DELAY * 4.0:
		_lag_min = t - float(_buf.back()[0])
		render = t - _lag_min - INTERP_DELAY
	while not _buf.is_empty() and float(_buf[0][0]) <= render:
		_apply(_buf.pop_front())
	var f := 0.0
	var nxt: Array = []
	if not _buf.is_empty():
		_starved = false
		var nts := float(_buf[0][0])
		f = clampf((render - _cur_ts) / maxf(nts - _cur_ts, 0.001), 0.0, 1.0)
		nxt = _buf[0][1]
	elif render > _cur_ts + 0.05 and not _starved:
		_starved = true
		underruns += 1
	_interp(players, nxt[4] if not nxt.is_empty() else [], f, pdisp)
	_interp(bombs, nxt[5] if not nxt.is_empty() else [], f, bdisp)


func _interp(cur: Array, nxt: Array, f: float, out: Dictionary) -> void:
	out.clear()
	var next_pos := {}
	for e in nxt:
		next_pos[e[0]] = Vector2(e[1], e[2])
	for e in cur:
		var a := Vector2(e[1], e[2])
		var b: Vector2 = next_pos.get(e[0], a)
		out[e[0]] = a if a.distance_to(b) > SNAP_JUMP else a.lerp(b, f)


## Eventos (explosão, morte...) rodam com o mesmo atraso do desenho, para coincidir com a tela.
func on_event(kind: String, data: Array) -> void:
	_events.append([t + INTERP_DELAY, kind, data])


func _run_event(kind: String, data: Array) -> void:
	match kind:
		"boom":
			shake = maxf(shake, 0.12)
			play_boom()
			boomed.emit()
		"placed":
			actions[data[0]] = ["place_bomb", t]
		"punch":
			actions[data[0]] = ["throw", t]
		"death":
			death_t[data[0]] = t
		"gator_scare":
			_splashes.append([t, Vector2i(data[0], data[1])])


## Escolhe o quadro da animação do jogador. Retorna null se não houver sprites (usa o bloco).
func _player_frame(e: Array) -> Texture2D:
	var id: int = e[0]
	var bits: int = e[6]
	var anim := ""
	var elapsed := 0.0
	var loop := true
	if not e[3]:
		anim = "death"
		elapsed = t - float(death_t.get(id, -100.0))
		loop = false
	elif id == winner:
		anim = "victory"
		elapsed = t
	elif actions.has(id) and t - float(actions[id][1]) < _anim_length(actions[id][0]):
		anim = actions[id][0]
		elapsed = t - float(actions[id][1])
		loop = false
	elif (bits & 2048) != 0:
		anim = "walk_" + _dir_name(int(e[4]), int(e[5]))
		elapsed = t
	elif int(e[7]) != 0 or (bits & 8192) != 0:   # doença da caveira ou preso pelo jacaré
		anim = "dizzy"
		elapsed = t
	else:
		var idle: Array = Sprites.frames("walk_" + _dir_name(int(e[4]), int(e[5])))
		return idle[0] if not idle.is_empty() else null
	var list: Array = Sprites.frames(anim)
	if list.is_empty():
		return null
	var fps: float = ANIM_FPS.get("walk" if anim.begins_with("walk_") else anim, 10.0)
	var i := int(elapsed * fps)
	if anim == "victory":
		var n := list.size()
		i = i % maxi(1, n * 2 - 2)
		if i >= n:
			i = n * 2 - 2 - i   # vai e volta
	elif loop:
		i = i % list.size()
	else:
		i = clampi(i, 0, list.size() - 1)
	return list[i]


func _anim_length(anim: String) -> float:
	return Sprites.frames(anim).size() / float(ANIM_FPS.get(anim, 10.0))


func _dir_name(fx: int, fy: int) -> String:
	if fx > 0:
		return "right"
	if fx < 0:
		return "left"
	if fy < 0:
		return "up"
	return "down"


func _process(dt: float) -> void:
	t += dt
	shake = maxf(0.0, shake - dt)
	while not _events.is_empty() and float(_events[0][0]) <= t:
		var ev: Array = _events.pop_front()
		_run_event(ev[1], ev[2])
	_advance(dt)
	_shake_off = Vector2(randf_range(-3, 3), randf_range(-3, 3)) if shake > 0.0 else Vector2.ZERO
	if arena.position != _shake_off:
		arena.position = _shake_off
		water_layer.position = _shake_off
	if flooded:
		var wf := int(t * WATER_FPS)
		if wf != _water_frame:
			_water_frame = wf
			water_layer.queue_redraw()
	queue_redraw()


func _is_edge(x: int, y: int) -> bool:
	return x == 0 or y == 0 or x == mw - 1 or y == mh - 1


## Borda do escritório: parede alta em cima (com decorações), parede fina nos lados e embaixo.
## As partes transparentes dos sprites deixam ver o fundo, fora da sala.
func _draw_wall(ci: CanvasItem, x: int, y: int, r: Rect2) -> void:
	if y == 0 or y == mh - 1:
		var tex := Sprites.tex("officeWall/" + (WALL_DECOR.get(x - (mw - G.W) / 2, "wall_plain") if y == 0 else "wall_bottom"))
		# nos cantos só o pedaço que encontra a parede lateral (que tem 7 px de espessura)
		if x == 0:
			ci.draw_texture_rect_region(tex, Rect2(r.position + Vector2(25, 0), Vector2(7, 32)), Rect2(25, 0, 7, 32))
		elif x == mw - 1:
			ci.draw_texture_rect_region(tex, Rect2(r.position, Vector2(7, 32)), Rect2(0, 0, 7, 32))
		else:
			ci.draw_texture_rect(tex, r, false)
	elif x == 0:
		ci.draw_texture_rect(Sprites.tex("officeWall/wall_left"), r, false)
	else:
		ci.draw_texture_rect(Sprites.tex("officeWall/wall_right"), r, false)


## Parte fixa da arena (chão, pilares, paredes, blocos caídos), desenhada pela ArenaLayer
## só quando o mapa muda — antes eram ~220 sprites redesenhados a cada quadro.
func _draw_static(ci: CanvasItem) -> void:
	if not has_data or tiles.size() != mw * mh:
		return
	var T := float(G.TILE)
	var floor_a := Sprites.water_floor("floor") if flooded else Sprites.tex("floor")
	var floor_b := Sprites.water_floor("floor_alt") if flooded else Sprites.tex("floor_alt")
	var hard := Sprites.tex("hard")
	var fallen := Sprites.tex("fallen")
	var use_wall := Sprites.is_custom("officeWall/wall_plain")
	var water_on := flooded and not Sprites.seq("water/water_").is_empty()
	for y in mh:
		for x in mw:
			var r := Rect2(x * T, y * T, T, T)
			var tt: int = tiles[y * mw + x]
			if tt == G.T_HARD and use_wall and _is_edge(x, y):
				_draw_wall(ci, x, y, r)
			elif tt == G.T_HARD:
				ci.draw_texture_rect(hard, r, false)
			elif tt == G.T_FALLEN:
				ci.draw_texture_rect(fallen, r, false)
			elif water_on:
				# chão é a água (WaterLayer, embaixo); a casa "alternada" fica um pouco mais escura
				if (x + y) % 2 != 0:
					ci.draw_rect(r, Color(0.0, 0.02, 0.06, 0.1))
			else:
				ci.draw_texture_rect(floor_a if (x + y) % 2 == 0 else floor_b, r, false)


class ArenaLayer extends Node2D:
	var view: Node2D

	func _draw() -> void:
		view._draw_static(self)


class WaterLayer extends Node2D:
	var view: Node2D

	func _draw() -> void:
		view._draw_water(self)


## Água animada do mapa alagado: um único retângulo repetindo o quadro atual por toda a parte de
## dentro da sala (todos no mesmo quadro: as ondas emendam de um tile para o outro). Antes eram
## ~300 sprites redesenhados a cada quadro; agora só 5x por segundo, quando a animação troca.
func _draw_water(ci: CanvasItem) -> void:
	var water: Array = Sprites.seq("water/water_")
	if not has_data or not flooded or water.is_empty() or mw < 3 or mh < 3:
		return
	var T := float(G.TILE)
	var wt: Texture2D = water[int(t * WATER_FPS) % water.size()]
	ci.draw_texture_rect(wt, Rect2(T, T, (mw - 2) * T, (mh - 2) * T), true)


func _draw() -> void:
	if not has_data:
		return
	var T := float(G.TILE)
	if _shake_off != Vector2.ZERO:
		draw_set_transform(_shake_off)
	var soft := Sprites.tex("soft")
	var soft_anim: Array = Sprites.seq("deskOffice/deskOffice_")
	var flame := Sprites.tex("flame")

	# ---- arena: só o que muda (mesas animadas, blocos queimando, itens); o resto está na ArenaLayer
	for y in mh:
		for x in mw:
			var k := y * mw + x
			var tt: int = tiles[k]
			var r := Rect2(x * T, y * T, T, T)
			if tt == G.T_SOFT or tt == G.T_BURNING:
				var st: Texture2D = soft
				if not soft_anim.is_empty():
					# cada mesa começa num quadro diferente para não piscarem todas juntas
					var f := int(t * SOFT_FPS + (x * 7 + y * 13)) % soft_anim.size()
					st = soft_anim[f]
				if tt == G.T_SOFT:
					draw_texture_rect(st, r, false)
				else:
					draw_texture_rect(st, r, false, Color(1.0, 0.45 + 0.3 * sin(t * 40.0), 0.2))
			elif tt == G.T_EMPTY and items[k] != 0:
				Sprites.draw_item(self, items[k], r)

	# ---- buracos dos jacarés (no chão, por baixo das bombas e dos jogadores)
	if flooded:
		_draw_holes()

	# ---- bombas
	var btex := Sprites.tex("bomb")
	var bomb_anim: Array = Sprites.seq("bomb/bomb_")   # assets/sprites/bomb/bomb_01.png...
	var bomb_custom := Sprites.is_custom("bomb") or not bomb_anim.is_empty()
	var remote_anim: Array = Sprites.seq("clock_bomb/clock_bomb_")   # bomba do Controle Remoto
	for e in bombs:
		var id: int = e[0]
		var pos: Vector2 = bdisp.get(id, Vector2(e[1], e[2]))
		var z: float = e[3]
		var kind: int = e[4]
		var frac: float = e[5]
		# pavio: a bomba pulsa cada vez mais rápido e mais forte (3 Hz -> 14 Hz) e fica
		# vermelha no final (ajuda a medir a fuga)
		var is_remote_bomb := (kind & 1) != 0
		var lit := clampf(1.0 - frac, 0.0, 1.0)
		var el := lit * G.FUSE
		var phase := TAU * (3.0 * el + 0.5 * (14.0 - 3.0) / G.FUSE * el * el)
		var amp := 0.04 if is_remote_bomb else lerpf(0.05, 0.16, lit)
		var pulse := 1.0 + amp * sin(phase if not is_remote_bomb else t * 6.0)
		var sz := T * pulse
		var c := pos * T - Vector2(0, z * T)
		if z > 0.01:
			draw_rect(Rect2(pos * T + Vector2(-9, 8), Vector2(18, 5)), Color(0, 0, 0, 0.35))
		var tint := Color.WHITE
		if (kind & 1) != 0:
			tint = Color(0.55, 0.7, 1.0)
		elif (kind & 2) != 0:
			tint = Color(0.85, 0.55, 1.0)
		if (kind & 4) != 0:
			tint = Color(1.0, 0.5, 0.5)
		var bt: Texture2D = btex
		var remote := (kind & 1) != 0 and not remote_anim.is_empty()
		if remote:
			# relógio: só explode quando o dono aperta AÇÃO; sprite próprio, sem tinta azul
			bt = remote_anim[int(t * BOMB_FPS + id) % remote_anim.size()]
			if (kind & 4) == 0:
				tint = Color.WHITE
		elif not bomb_anim.is_empty():
			# pavio aceso; cada bomba começa num quadro diferente
			bt = bomb_anim[int(t * BOMB_FPS + id) % bomb_anim.size()]
		if not is_remote_bomb and frac < 0.4:
			tint = tint.lerp(Color(1.0, 0.25, 0.2), (0.5 + 0.5 * sin(phase)) * 0.6)
		var brect := Rect2(c - Vector2(sz, sz) * 0.5, Vector2(sz, sz))
		if flooded and z <= 0.01:
			# no chão do mapa alagado: parte de baixo dentro d'água; chutada (andando) abre anéis
			var sliding := pos.distance_squared_to(_bomb_last.get(id, pos)) > 0.00001
			_bomb_last[id] = pos
			_draw_wading(bt, brect, tint, sliding, id, BOMB_WADE_Y)
		else:
			draw_texture_rect(bt, brect, false, tint)
		if not bomb_custom and not remote:
			if (kind & 1) != 0:
				draw_rect(Rect2(c - Vector2(2, 2), Vector2(4, 4)), Color(1, 0.2, 0.2) if int(t * 4) % 2 == 0 else Color(0.4, 0, 0))
			elif int(t * 10) % 2 == 0:
				draw_rect(Rect2(c + Vector2(5, -12), Vector2(5, 5)), Color(1, 0.85, 0.2))

	_flush_wade()
	# ---- fogo
	var fa := 0.85 + 0.15 * sin(t * 30.0)
	for k in flames.size():
		if flames[k] != 0:
			var x := k % mw
			var y := k / mw
			draw_texture_rect(flame, Rect2(x * T, y * T, T, T), false, Color(1, 1, 1, fa))

	# ---- jogadores
	var ptex := Sprites.tex("player")
	var pcustom := Sprites.is_custom("player")
	var font := ThemeDB.fallback_font
	var sorted := players.duplicate()
	# mortos primeiro (ficam por baixo), depois os vivos de cima para baixo
	sorted.sort_custom(func(a, b): return (not a[3]) if a[3] != b[3] else a[2] < b[2])
	var tags: Array = []   # [id, posição do nome, cor] dos vivos
	for e in sorted:
		var id: int = e[0]
		var frame := _player_frame(e)
		if not e[3] and frame == null:
			continue   # sem sprites: morto some (como antes)
		var pos: Vector2 = pdisp.get(id, Vector2(e[1], e[2]))
		var center := pos * T
		var r := Rect2(center - Vector2(T, T) * 0.5, Vector2(T, T))
		var bits: int = e[6]
		if e[3] and (bits & 4096) != 0:
			continue   # na boca do jacaré: desenhado junto com ele (_draw_gators)
		var col: Color = G.player_color(int(colors.get(id, 0)))
		if not e[3]:
			# corpo fica no chão, desbotando depois da animação de morte
			var since := t - float(death_t.get(id, -100.0))
			col.a = clampf(1.0 - (since - 0.7) * 0.5, 0.35, 1.0)
			if flooded:
				_draw_wading(frame, r, col, false, id)   # corpo boiando
			else:
				draw_texture_rect(frame, r, false, col)
			continue
		if int(e[7]) != 0 and int(t * 6.0) % 2 == 0:
			col = col.lerp(Color(0.45, 1.0, 0.3), 0.6)
		if (bits & 768) != 0 and int(t * 14.0) % 2 == 0:
			col.a = 0.35
		var ptx: Texture2D = frame if frame != null else ptex
		if flooded:
			_draw_wading(ptx, r, col, (bits & 2048) != 0, id)   # pés dentro d'água
		else:
			draw_texture_rect(ptx, r, false, col)
		if frame == null and not pcustom:
			var f := Vector2(e[4], e[5])
			var eye := center + f * 6.0
			var side := Vector2(-f.y, f.x) * 5.0
			var ec := Color(0.05, 0.05, 0.08, col.a)
			draw_rect(Rect2(eye + side - Vector2(2, 2), Vector2(4, 4)), ec)
			draw_rect(Rect2(eye - side - Vector2(2, 2), Vector2(4, 4)), ec)
		if (bits & 256) != 0:
			draw_rect(r.grow(-1.0), Color(0.3, 1.0, 0.5, 0.9), false, 2.0)
		if (bits & 1024) != 0:
			draw_rect(Rect2(r.position + Vector2(T - 9, 1), Vector2(7, 6)), Color(1.0, 0.35, 0.5))
		if (bits & 8192) != 0:
			# preso depois do jacaré: gotinhas girando em cima da cabeça
			for k in 3:
				var a := t * 5.0 + TAU * k / 3.0
				draw_circle(center + Vector2(cos(a) * 9.0, -15.0 + sin(a) * 3.0), 2.0, Color(0.6, 0.85, 1.0, 0.95))
		tags.append([id, Vector2(center.x, r.position.y - 3), col])

	_flush_wade()
	# ---- jacarés saindo da água (por cima dos jogadores que estão perto) e gotas caindo
	if flooded:
		_draw_gators()
		_draw_rain()

	# ---- nomes: desenhados depois de todos os corpos e empilhados quando dois jogadores
	# estão na mesma casa (senão um nome cobre o outro e parece que alguém sumiu)
	var placed: Array = []
	var my_tag = null
	for tg in tags:
		var p: Vector2 = tg[1]
		var moved := true
		while moved:
			moved = false
			for q in placed:
				if absf(p.x - q.x) < 46.0 and absf(p.y - q.y) < 11.0:
					p.y = q.y - 11.0
					moved = true
		placed.append(p)
		var id: int = tg[0]
		var nm: String = names.get(id, "?")
		var ncol := Color(1, 0.92, 0.3) if id == my_id else Color.WHITE
		var tw := font.get_string_size(nm, HORIZONTAL_ALIGNMENT_LEFT, -1, 10).x
		# quadradinho da cor do jogador antes do nome: identifica mesmo com os corpos sobrepostos
		var sq := Rect2(Vector2(p.x - tw * 0.5 - 9, p.y - 7), Vector2(6, 6))
		draw_rect(sq.grow(1.0), Color(0, 0, 0, 0.85))
		draw_rect(sq, Color(tg[2], 1.0))
		var npos := Vector2(p.x - 50, p.y)
		draw_string_outline(font, npos, nm, HORIZONTAL_ALIGNMENT_CENTER, 100, 10, 3, Color(0, 0, 0, 0.85))
		draw_string(font, npos, nm, HORIZONTAL_ALIGNMENT_CENTER, 100, 10, ncol)
		if id == my_id:
			my_tag = [p, ncol]
	if my_tag != null:
		var tip: Vector2 = my_tag[0] + Vector2(0, -11)
		draw_colored_polygon(PackedVector2Array([tip, tip + Vector2(-5, -6), tip + Vector2(5, -6)]), my_tag[1])


# =================================================================== mapa alagado
const WATER_FPS := 5.0      # água animada do chão: assets/sprites/water/water_01.png...
const WADE_Y := 24.0        # linha d'água no sprite do jogador (32x32): abaixo dela os pés ficam "dentro" da água
const WADE_TINT := Color(0.30, 0.45, 0.80, 0.55)   # máscara azul-escura nos pés
const BOMB_WADE_Y := 25.0   # linha d'água no sprite da bomba (ela ocupa quase os 32 px)
var _bomb_last := {}        # id -> posição desenhada no quadro anterior (bomba chutada = andando)
const GATOR_H := 52.0      # altura do jacaré na tela (largura 32): sprite quadrado estica para parecer grande
const RAIN_DROPS := 70
const RAIN_FALL := 0.9      # segundos caindo; depois 0,3 s de respingo
const RAIN_SPLASH := 0.3
var _rain_seeds := PackedVector2Array()   # sementes fixas de cada gota (calculadas uma vez)


func _gator_center(g: Array) -> Vector2:
	var to := _cell_center(int(g[0]))
	if g.size() < 7 or float(g[6]) >= 1.0:
		return to
	return _cell_center(int(g[5])).lerp(to, smoothstep(0.0, 1.0, float(g[6])))   # deslizando de uma casa para a outra


func _cell_center(k: int) -> Vector2:
	return Vector2((k % mw) + 0.5, (k / mw) + 0.5) * float(G.TILE)


## Quanto do jacaré está fora d'água (0..1) e quanto o jogador na boca foi levantado.
func _gator_rise(g: Array) -> float:
	var prog: float = g[3]
	match int(g[2]):
		G.GS_RISE, G.GS_BITE_RISE:   # mordida: sobe da água já com o jogador na boca
			return prog
		G.GS_UP:
			return 1.0
		G.GS_SINK, G.GS_BITE_SINK:
			return 1.0 - prog
	return 0.0


## Jogador com os pés dentro d'água: o sprite é cortado na linha WADE_Y; a parte de baixo vai
## azul-escura e meio transparente (a água aparece por cima) e uma ondinha contorna os pés.
## Andando, abrem anéis na água.
func _draw_wading(tex: Texture2D, r: Rect2, col: Color, moving: bool, seed_id: int, wade_y := WADE_Y) -> void:
	var T := r.size.y
	var ts := tex.get_size()
	var cut := wade_y / float(G.TILE)
	draw_texture_rect_region(tex, Rect2(r.position, Vector2(r.size.x, T * cut)),
		Rect2(0, 0, ts.x, ts.y * cut), col)
	draw_texture_rect_region(tex, Rect2(r.position + Vector2(0, T * cut), Vector2(r.size.x, T * (1.0 - cut))),
		Rect2(0, ts.y * cut, ts.x, ts.y * (1.0 - cut)), col * WADE_TINT)
	var line := Vector2(r.position.x + r.size.x * 0.5, r.position.y + T * cut + 1.0)
	var a := col.a
	# as ondinhas vão para um lote (_flush_wade desenha todas de uma vez); as elipses vêm prontas do cache
	# ondinha em volta dos pés (frente da elipse), pulsando de leve
	var rx := 9.0 + 0.8 * sin(t * 4.0 + seed_id)
	_wade_into(line, _ellipse(rx, false), Color(0.75, 0.9, 1.0, 0.65 * a))
	if moving:
		# andando: dois anéis abrindo e sumindo
		for k in 2:
			var ph := fposmod(t * 2.0 + k * 0.5 + seed_id * 0.13, 1.0)
			var rr := rx + 2.0 + ph * 8.0
			_wade_into(line, _ellipse(rr, true), Color(0.8, 0.93, 1.0, 0.55 * (1.0 - ph) * a))


var _wade_pts := PackedVector2Array()
var _wade_cols := PackedColorArray()


func _wade_into(c: Vector2, pts: PackedVector2Array, col: Color) -> void:
	for k in pts.size() - 1:
		_wade_pts.append(c + pts[k])
		_wade_pts.append(c + pts[k + 1])
		_wade_cols.append(col)


## Desenha as ondinhas acumuladas por _draw_wading numa chamada só.
func _flush_wade() -> void:
	if not _wade_pts.is_empty():
		draw_multiline_colors(_wade_pts, _wade_cols, 1.0)
		_wade_pts.clear()
		_wade_cols.clear()


## Elipse achatada (altura = 1/3 da largura) centrada na origem: só a frente (meia elipse de baixo)
## ou inteira. Guardada por raio arredondado a 0,5 px: antes eram ~1000 senos/cossenos por quadro.
var _ellipses := {}


func _ellipse(rx: float, full: bool) -> PackedVector2Array:
	var q := int(round(rx * 2.0))
	var key := q * 2 + (1 if full else 0)
	if _ellipses.has(key):
		return _ellipses[key]
	var r := q * 0.5
	var n := 20 if full else 10
	var a0 := 0.0 if full else 0.15
	var a1 := TAU if full else PI - 0.15
	var pts := PackedVector2Array()
	for i in n + 1:
		var ang := lerpf(a0, a1, float(i) / n)
		pts.append(Vector2(cos(ang) * r, sin(ang) * r * 0.33))
	_ellipses[key] = pts
	return pts


## Círculo escuro no chão: cresce até 32x32; cheio, a borda pulsa (jacaré armado).
## Antes de andar, uma marola aparece na próxima casa (dá tempo de sair do caminho).
func _draw_holes() -> void:
	_draw_splashes()
	# bolhas e anéis pequenos de todos os jacarés vão juntos em 2 chamadas no fim (antes, uma por anel)
	_bub_pts.clear()
	_bub_cols.clear()
	_ring_pts.clear()
	_ring_cols.clear()
	for g in gators:
		if g.size() > 7 and int(g[7]) > 0:
			_draw_gator_tell(g)
		var c := _gator_center(g)
		var size: float = g[1]
		var radius := lerpf(3.0, 15.5, size)
		# azul-escuro da mesma família da água (water_*.png: 46,87,157 / 44,79,138), mais fundo
		draw_circle(c, radius, Color(0.09, 0.17, 0.36, 0.7 + 0.25 * size))
		if size >= 0.999 or int(g[2]) != G.GS_GROW:
			var a := 0.5 + 0.35 * sin(t * 6.0)
			draw_arc(c, radius, 0.0, TAU, 20, Color(0.05, 0.11, 0.26, a), 2.0)
			# bolhas subindo: sinal de que tem jacaré embaixo
			for k in 2:
				var ph := fposmod(t * 0.9 + k * 0.5 + float(g[0]) * 0.37, 1.0)
				_ring_into(_bub_pts, _bub_cols, c + Vector2((k * 2 - 1) * 5.0, 2.0 - ph * 4.0), 1.5 + ph * 1.5,
					Color(0.7, 0.9, 1.0, 0.7 * (1.0 - ph)), SPLASH_RING)
	if not _ring_pts.is_empty():
		draw_multiline_colors(_ring_pts, _ring_cols, 1.5)
	if not _bub_pts.is_empty():
		draw_multiline_colors(_bub_pts, _bub_cols, 1.0)


var _bub_pts := PackedVector2Array()
var _bub_cols := PackedColorArray()
var _ring_pts := PackedVector2Array()
var _ring_cols := PackedColorArray()
## Círculo unitário de 16 lados (anéis maiores da marola).
const RING16: Array[Vector2] = [Vector2(1, 0), Vector2(0.9239, 0.3827), Vector2(0.7071, 0.7071),
	Vector2(0.3827, 0.9239), Vector2(0, 1), Vector2(-0.3827, 0.9239), Vector2(-0.7071, 0.7071),
	Vector2(-0.9239, 0.3827), Vector2(-1, 0), Vector2(-0.9239, -0.3827), Vector2(-0.7071, -0.7071),
	Vector2(-0.3827, -0.9239), Vector2(0, -1), Vector2(0.3827, -0.9239), Vector2(0.7071, -0.7071),
	Vector2(0.9239, -0.3827), Vector2(1, 0)]


## Acrescenta um anel (segmentos de `unit` escalados por r em volta de c) a um lote de draw_multiline_colors.
func _ring_into(pts: PackedVector2Array, cols: PackedColorArray, c: Vector2, r: float, col: Color, unit: Array[Vector2]) -> void:
	for k in unit.size() - 1:
		pts.append(c + unit[k] * r)
		pts.append(c + unit[k + 1] * r)
		cols.append(col)


## Jacaré espantado pela explosão: respingo (anéis brancos abrindo e gotas) onde ele foi parar.
const SPLASH_T := 0.6


func _draw_splashes() -> void:
	while not _splashes.is_empty() and t - float(_splashes[0][0]) > SPLASH_T:
		_splashes.pop_front()
	for s in _splashes:
		var ph := clampf((t - float(s[0])) / SPLASH_T, 0.0, 1.0)
		var c := (Vector2(s[1]) + Vector2(0.5, 0.5)) * float(G.TILE)
		for k in 2:
			var r := 5.0 + (ph + k * 0.25) * 14.0
			draw_arc(c, r, 0.0, TAU, 24, Color(0.9, 0.97, 1.0, 0.8 * (1.0 - ph)), 2.0 - k)
		for k in 6:
			var ang := k * TAU / 6.0 + 0.4
			var p := c + Vector2(cos(ang), sin(ang) * 0.6) * (4.0 + ph * 12.0) + Vector2(0, -10.0 * ph * (1.0 - ph) * 2.0)
			draw_circle(p, 1.5 * (1.0 - ph) + 0.5, Color(0.85, 0.95, 1.0, 0.9 * (1.0 - ph)))


## Aviso de que o jacaré vai andar: anéis abrindo e uma sombra escura crescendo na próxima casa,
## com bolhas indo do círculo até lá.
func _draw_gator_tell(g: Array) -> void:
	var T := float(G.TILE)
	var from := _gator_center(g)
	var d: Vector2i = G.DIRS[int(g[7]) - 1]
	var c := from + Vector2(d) * T
	var pulse := 0.5 + 0.5 * sin(t * 10.0)
	draw_circle(c, 7.0 + 4.0 * pulse, Color(0.09, 0.17, 0.36, 0.35 + 0.2 * pulse))
	for k in 2:
		var ph := fposmod(t * 1.6 + k * 0.5, 1.0)
		var r := 4.0 + ph * 11.0
		_ring_into(_ring_pts, _ring_cols, c, r, Color(0.75, 0.9, 1.0, 0.75 * (1.0 - ph)), RING16)
	for k in 3:
		var ph := fposmod(t * 1.8 + k / 3.0, 1.0)
		var p := from.lerp(c, ph)
		_ring_into(_bub_pts, _bub_cols, p + Vector2(0, -2.0 * ph), 1.5, Color(0.75, 0.9, 1.0, 0.8 * (1.0 - ph)), SPLASH_RING)


## Jacaré saindo do buraco: só aparece a parte acima da linha d'água (máscara), com o
## jogador pego na boca subindo e descendo junto.
func _draw_gators() -> void:
	var frames: Array = Sprites.seq("Alligator/alligator_")
	if frames.is_empty():
		return
	var T := float(G.TILE)
	for g in gators:
		var rise := _gator_rise(g)
		if rise <= 0.001:
			continue
		var c := _gator_center(g)
		var water := c.y + 6.0          # linha d'água (pé do jacaré)
		var tex: Texture2D = frames[int(t * 6.0 + float(g[0])) % frames.size()]
		var ts := tex.get_size()
		var gh := GATOR_H if ts.y <= ts.x else T * ts.y / ts.x
		var vis := gh * rise
		# parte de cima da textura, com o pé na linha d'água
		draw_texture_rect_region(tex, Rect2(c.x - T * 0.5, water - vis, T, vis),
			Rect2(0, 0, ts.x, ts.y * rise))
		# jogador na boca (sprite de morte com a cor dele), cortado pela mesma linha d'água
		var victim: int = g[4]
		if victim != 0:
			var death: Array = Sprites.frames("death")
			var vt: Texture2D = death[mini(3, death.size() - 1)] if not death.is_empty() else Sprites.tex("player")
			var lift := 0.0
			if int(g[2]) == G.GS_BITE_RISE:
				lift = float(g[3]) * 8.0
			elif int(g[2]) == G.GS_BITE_SINK:
				lift = 8.0
			var vs := 24.0
			var top := water - vis - vs * 0.45 - lift
			var shown := clampf((water - top) / vs, 0.0, 1.0)
			if shown > 0.0:
				var col: Color = G.player_color(int(colors.get(victim, 0)))
				var vsz := vt.get_size()
				draw_texture_rect_region(vt, Rect2(c.x - vs * 0.5, top, vs, vs * shown),
					Rect2(0, 0, vsz.x, vsz.y * shown), col)
		# borda da água na frente (esconde o "corte" do sprite)
		var rim := PackedVector2Array()
		for i in 13:
			var a := PI * i / 12.0
			rim.append(Vector2(c.x + cos(a) * 15.0, water + sin(a) * 5.0))
		draw_colored_polygon(rim, Color(0.09, 0.17, 0.36, 0.85))
		draw_arc(Vector2(c.x, water), 15.0, PI, TAU, 16, Color(0.75, 0.9, 1.0, 0.5), 1.0)


## Gotas caindo na diagonal por toda a arena, cada uma terminando num respingo no chão.
## Sem estado: a posição vem do índice da gota e do tempo.
func _draw_rain() -> void:
	var T := float(G.TILE)
	var w := mw * T
	var h := mh * T
	var cycle := RAIN_FALL + RAIN_SPLASH
	if _rain_seeds.is_empty():
		for i in RAIN_DROPS:
			_rain_seeds.append(Vector2(fposmod(sin(i * 12.9898) * 43758.5453, 1.0), fposmod(sin(i * 78.233) * 12345.678, 1.0)))
	# tudo numa chamada só para as gotas caindo e outra para os respingos (antes eram 70 por quadro)
	var drops := PackedVector2Array()
	var rings := PackedVector2Array()
	var ring_cols := PackedColorArray()
	for i in RAIN_DROPS:
		var seed_a: float = _rain_seeds[i].x
		var seed_b: float = _rain_seeds[i].y
		var ph := fposmod(t / cycle + seed_a, 1.0) * cycle
		var land := Vector2(seed_b * w, fposmod(seed_a * 7.31 + floorf(t / cycle + seed_a) * 0.618, 1.0) * h)
		if ph < RAIN_FALL:
			var p := land + Vector2(28.0, -110.0) * (1.0 - ph / RAIN_FALL)
			drops.append(p)
			drops.append(p + Vector2(-2.5, 9.0))
		else:
			var s := (ph - RAIN_FALL) / RAIN_SPLASH
			var c := land + Vector2(0, 7)
			var r := 1.5 + s * 5.0
			_ring_into(rings, ring_cols, c, r, Color(0.78, 0.9, 1.0, 0.6 * (1.0 - s)), SPLASH_RING)
	if not drops.is_empty():
		draw_multiline(drops, Color(0.8, 0.92, 1.0, 0.75), 1.5)
	if not rings.is_empty():
		draw_multiline_colors(rings, ring_cols, 1.0)


## Círculo unitário de 8 lados (respingo das gotas).
const SPLASH_RING: Array[Vector2] = [Vector2(1, 0), Vector2(0.7071, 0.7071), Vector2(0, 1),
	Vector2(-0.7071, 0.7071), Vector2(-1, 0), Vector2(-0.7071, -0.7071), Vector2(0, -1),
	Vector2(0.7071, -0.7071), Vector2(1, 0)]
