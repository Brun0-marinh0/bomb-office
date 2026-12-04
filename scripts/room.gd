extends Node
## Uma sala no servidor: lobby, placar, sequência de rodadas e a simulação (server_game.gd).
## O nó Main recebe as RPCs e repassa para a sala do jogador; a sala responde
## só para os jogadores dela (main._send_to).

const G = preload("res://scripts/g.gd")
const ServerGame = preload("res://scripts/server_game.gd")
const Codec = preload("res://scripts/snapshot_codec.gd")
const WINNER_MSG_MAX := 20
const MAP_RESEND := 30     # manda o mapa inteiro pelo menos a cada 30 snapshots (1 s), para quem entrou no meio
const ROUND_GRACE_MS := 400.0  # bomba/ação de humanos ignoradas logo após a rodada começar

signal changed            # algo que aparece na lista de salas mudou (jogadores, estado)
signal emptied            # nenhum humano na sala: o Main exclui a sala

var main: Node
var code := ""
var room_name := ""
var password := ""

var lobby := {}            # id -> {id, name, color, bot}
var order: Array = []      # ids em ordem de entrada (o primeiro humano é o líder)
var wins := {}
var cfg_wins := 3
var cfg_time := 180
var blocked_items := 0      # bits (1 << item) dos itens que o líder bloqueou nesta sala
var state := "lobby"       # lobby | vote | round | round_end | match_end
var map_mode := G.MAP_NORMAL   # escolhido na votação (G.MAP_*); revanche usa o mesmo
var map_votes := {}        # id -> opção votada (G.MAP_*)
var _vote_no := 0          # invalida o timer da votação se ela já acabou
var roster: Array = []
var sim: Node = null
var round_no := 0
var _snap_tick := 0
var _bot_seq := 0
var test_mode := false
var sim_speed := 1
var last_winner := 0       # vencedor da última rodada (pode mandar mensagem no modal)
var closed := false
var server_ms := 0.0       # relógio da sala (os clientes interpolam por ele); nunca zera
var _round_at_ms := 0.0     # quando a rodada libera (fim da contagem 3-2-1)
var stats := {}             # id -> {kills, deaths, suicides, items} somados na partida
var rematch_votes := {}     # ids que votaram em revanche na tela de resultado
var _match_no := 0          # invalida o timer da tela de resultado se começar outra partida
const RESULTS_TIME := 30.0  # segundos na tela de resultado antes de voltar ao lobby
var _last_map := PackedByteArray()
var _map_age := 0
var _jitter_at := {}       # teste --fake-jitter: id -> instante liberado do último envio
var _stat_old := 0         # teste: bytes do formato antigo / novo, para comparar
var _stat_new := 0
var _stat_n := 0


func _ready() -> void:
	sim = ServerGame.new()
	sim.name = "Sim"
	add_child(sim)
	sim.round_over.connect(_on_round_over)
	sim.game_event.connect(_on_sim_event)


func log_line(msg: String) -> void:
	print("[servidor] [%s] %s" % [room_name, msg])


# =================================================================== envio
func _humans_ids() -> Array:
	var out: Array = []
	for id in order:
		if not lobby[id].bot:
			out.append(id)
	return out


func send_all(m: StringName, a: Array) -> void:
	if test_mode:
		return
	for id in _humans_ids():
		main._send_to(id, m, a)


# =================================================================== lobby
func players_count() -> int:
	return order.size()


func is_full() -> bool:
	return order.size() >= G.MAX_PLAYERS and not (state == "lobby" and _has_bot())


func join(id: int, pname: String) -> bool:
	if lobby.has(id):
		return true
	if order.size() >= G.MAX_PLAYERS and not (state == "lobby" and _remove_bot()):
		return false
	lobby[id] = {"id": id, "name": _unique_name(main._clean_name(pname)), "color": _free_color(), "bot": false}
	order.append(id)
	wins[id] = 0
	log_line("%s entrou (id %d) — %d na sala" % [lobby[id].name, id, order.size()])
	push_lobby()
	if state == "vote":
		_push_map_votes()   # quem entrou durante a votação também vota
	changed.emit()
	return true


## Tira o jogador (saiu da sala ou caiu). Se era o líder, o próximo humano assume.
func remove_member(id: int) -> void:
	if not lobby.has(id):
		return
	var was_leader := id == leader()
	log_line("%s saiu" % lobby[id].name)
	lobby.erase(id)
	order.erase(id)
	wins.erase(id)
	if state == "round":
		sim.remove_player(id)
	rematch_votes.erase(id)
	map_votes.erase(id)
	if not test_mode and _humans(order) == 0:
		emptied.emit()
		return
	if was_leader and leader() != 0:
		log_line("%s agora é o líder" % lobby[leader()].name)
	if state != "lobby" and _humans(order) == 0:
		_back_to_lobby()
	else:
		push_lobby()
		if state == "match_end":
			_push_votes()
			_check_rematch()   # quem saiu era o único que faltava votar
		elif state == "vote":
			_push_map_votes()
			_check_vote_done()
	changed.emit()


func add_bot() -> void:
	if order.size() >= G.MAX_PLAYERS:
		return
	_bot_seq += 1
	var id := -_bot_seq
	lobby[id] = {"id": id, "name": _unique_name("Bot"), "color": _free_color(), "bot": true, "difficulty": 1}
	order.append(id)
	wins[id] = 0


func _has_bot() -> bool:
	for id in order:
		if lobby[id].bot:
			return true
	return false


func _remove_bot() -> bool:
	for i in range(order.size() - 1, -1, -1):
		var id: int = order[i]
		if lobby[id].bot:
			lobby.erase(id)
			wins.erase(id)
			order.remove_at(i)
			return true
	return false


func _free_color() -> int:
	for c in G.MAX_PLAYERS:
		var used := false
		for id in order:
			if lobby[id].color == c:
				used = true
		if not used:
			return c
	return 0


func _unique_name(base: String) -> String:
	var taken := {}
	for id in order:
		taken[lobby[id].name] = true
	if not taken.has(base) and base != "Bot":
		return base
	var n := 1 if base == "Bot" else 2
	while taken.has("%s %d" % [base, n]):
		n += 1
	return "%s %d" % [base, n]


func leader() -> int:
	for id in order:
		if not lobby[id].bot:
			return id
	return 0


func _humans(ids: Array) -> int:
	var n := 0
	for id in ids:
		if lobby.has(id) and not lobby[id].bot:
			n += 1
	return n


func push_lobby() -> void:
	var list: Array = []
	for id in order:
		var e: Dictionary = lobby[id]
		list.append([id, e.name, e.color, e.bot, int(e.get("difficulty", 1))])
	send_all(&"rpc_lobby", [list, leader(), state, cfg_wins, cfg_time,
		main.share_url, main.share_fixed, room_name, code, blocked_items])


func _wins_for(ids: Array) -> Dictionary:
	var w := {}
	for id in ids:
		w[id] = int(wins.get(id, 0))
	return w


## Botão "Encerrar sala" do líder: todos voltam para a lista e a sala é excluída.
func close(msg: String) -> void:
	closed = true
	state = "lobby"
	sim.running = false
	log_line("sala encerrada pelo líder")
	for id in _humans_ids():
		main._send_to(id, &"rpc_left_room", [msg])


# =================================================================== comandos do líder / jogadores
func cfg(sender: int, w: int, t: int) -> void:
	if sender != leader() or state != "lobby":
		return
	cfg_wins = clampi(w, 1, 9)
	cfg_time = clampi(t, 60, 300)
	push_lobby()


## Líder bloqueia/libera um item: bloqueado não aparece nas partidas desta sala.
func toggle_item(sender: int, item: int) -> void:
	if sender != leader() or state != "lobby" or item <= G.I_NONE or item >= G.ITEM_COUNT:
		return
	blocked_items ^= 1 << item
	push_lobby()


## Líder troca a dificuldade de um bot: Fácil -> Normal -> Difícil -> Fácil.
func bot_difficulty(sender: int, bot_id: int) -> void:
	if sender != leader() or state != "lobby" or not lobby.has(bot_id) or not lobby[bot_id].bot:
		return
	lobby[bot_id].difficulty = (int(lobby[bot_id].get("difficulty", 1)) + 1) % 3
	push_lobby()


func bots(sender: int, add: bool) -> void:
	if sender != leader() or state != "lobby":
		return
	if add:
		add_bot()
	else:
		_remove_bot()
	push_lobby()
	changed.emit()


func start(sender: int) -> void:
	if sender == leader() and state == "lobby" and order.size() >= 1:
		_open_vote()


# =================================================================== votação do mapa
## Líder clicou INICIAR: todos os humanos votam no mapa (G.VOTE_TIME segundos, ou até todos votarem).
func _open_vote() -> void:
	state = "vote"
	map_votes.clear()
	_vote_no += 1
	var vn := _vote_no
	log_line("votação do mapa aberta")
	push_lobby()
	send_all(&"rpc_map_vote_open", [G.VOTE_TIME])
	_push_map_votes()
	changed.emit()
	await get_tree().create_timer(G.VOTE_TIME).timeout
	if state == "vote" and vn == _vote_no and not closed and is_inside_tree():
		_finish_vote()


func vote_map(sender: int, opt: int) -> void:
	if state != "vote" or not lobby.has(sender) or lobby[sender].bot:
		return
	if opt < G.MAP_NORMAL or opt > G.MAP_MIX:
		return
	map_votes[sender] = opt
	log_line("%s votou no mapa %s" % [lobby[sender].name, G.MAP_MODE_NAMES[opt]])
	_push_map_votes()
	_check_vote_done()


func _check_vote_done() -> void:
	if state != "vote":
		return
	var humans := _humans_ids()
	if humans.is_empty():
		return
	for id in humans:
		if not map_votes.has(id):
			return
	_finish_vote()


func _push_map_votes() -> void:
	var counts := [0, 0, 0]
	for id in map_votes:
		if lobby.has(id):
			counts[int(map_votes[id])] += 1
	send_all(&"rpc_map_votes", [counts, map_votes.duplicate(), _humans_ids().size()])


## Mais votado vence; empate = voto do líder (se ele votou numa das empatadas); ninguém votou = Normal.
func _finish_vote() -> void:
	_vote_no += 1
	var counts := [0, 0, 0]
	for id in map_votes:
		if lobby.has(id):
			counts[int(map_votes[id])] += 1
	var best: int = counts.max()
	var mode := G.MAP_NORMAL
	if best > 0:
		var tied: Array = []
		for i in counts.size():
			if counts[i] == best:
				tied.append(i)
		mode = tied[0]
		var lv = map_votes.get(leader(), -1)
		if tied.size() > 1 and tied.has(lv):
			mode = lv
	map_mode = mode
	log_line("mapa escolhido: %s (votos %s)" % [G.MAP_MODE_NAMES[mode], str(counts)])
	start_match()


func abort(sender: int) -> void:
	if sender == leader() and state != "lobby":
		log_line("partida encerrada pelo líder")
		_back_to_lobby()


func winner_msg(sender: int, text: String) -> void:
	if state != "round_end" and state != "match_end":
		return
	if sender != last_winner or not lobby.has(sender) or lobby[sender].bot:
		return
	var clean := ""
	for ch in text.strip_edges():
		if ch.unicode_at(0) >= 32:
			clean += ch
	clean = clean.substr(0, WINNER_MSG_MAX).strip_edges().to_upper()
	if clean != "":
		log_line("mensagem do vencedor %s: %s" % [lobby[sender].name, clean])
		send_all(&"rpc_winner_text", [sender, clean])


func input(sender: int, d: Vector2i, d2 := Vector2i.ZERO) -> void:
	if state == "round":
		sim.set_input(sender, d, d2)


func bomb(sender: int) -> void:
	if state == "round" and _round_ready():
		sim.request_bomb(sender)


func action(sender: int) -> void:
	if state == "round" and _round_ready():
		sim.request_action(sender)


## Rodada liberada: acabou a contagem 3-2-1 (+ respiro). Comando que chegou antes disso
## (ex.: Enter do chat do vencedor) não solta bomba em cima de quem acabou de nascer.
func _round_ready() -> bool:
	return server_ms - _round_at_ms >= ROUND_GRACE_MS


func _counting_down() -> bool:
	return server_ms < _round_at_ms


# =================================================================== partida
func start_match() -> void:
	roster = order.slice(0, G.MAX_PLAYERS)
	for id in roster:
		wins[id] = 0
	round_no = 0
	_match_no += 1
	stats.clear()
	rematch_votes.clear()
	for id in roster:
		stats[id] = {"kills": 0, "deaths": 0, "suicides": 0, "items": 0}
	log_line("partida iniciada com %d jogadores (vence quem fizer %d)" % [roster.size(), cfg_wins])
	_start_round()
	changed.emit()


func _start_round() -> void:
	roster = roster.filter(func(id): return lobby.has(id))
	# quem entrou na sala durante a rodada anterior joga a partir desta (o mapa cresce junto)
	for id in order:
		if not roster.has(id) and roster.size() < G.MAX_PLAYERS:
			roster.append(id)
			wins[id] = 0
			stats[id] = {"kills": 0, "deaths": 0, "suicides": 0, "items": 0}
			log_line("%s entra na rodada %d" % [lobby[id].name, round_no + 1])
	if roster.is_empty() or (not test_mode and _humans(roster) == 0):
		_back_to_lobby()
		return
	round_no += 1
	var entries: Array = []
	for id in roster:
		entries.append({"id": id, "name": lobby[id].name, "bot": lobby[id].bot,
			"difficulty": int(lobby[id].get("difficulty", 1))})
	entries.shuffle()
	sim.blocked_items = blocked_items
	var flood := map_mode == G.MAP_FLOOD or (map_mode == G.MAP_MIX and randf() < 0.5)
	sim.gator_speed = maxf(0.1, float(main.args.get("gator-speed", "1")))   # teste
	sim.gator_bite_test = main.args.has("gator-bite-test")   # teste
	sim.start_round(entries, float(cfg_time), flood)
	state = "round"
	# contagem 3-2-1: o mapa aparece, mas a simulação só anda depois dela
	_round_at_ms = server_ms + G.COUNTDOWN * 1000.0 / sim_speed
	_snap_tick = 0
	_last_map = PackedByteArray()   # primeiro snapshot da rodada leva o mapa
	push_lobby()
	send_all(&"rpc_round_start", [round_no, roster.duplicate(), _wins_for(roster), G.COUNTDOWN])


func _physics_process(delta: float) -> void:
	server_ms += delta * 1000.0
	if state != "round" or closed:
		return
	if not _counting_down():
		for i in sim_speed:
			if sim.running:
				sim.tick(delta)
	_snap_tick += 1
	if state == "round" and _snap_tick % 2 == 0:
		_send_snapshot(false)


## Codifica o snapshot uma vez (scripts/snapshot_codec.gd) e manda os mesmos bytes para todos.
func _send_snapshot(force_map: bool) -> void:
	var s: Array = sim.snapshot()
	var map: PackedByteArray = s[1] + s[3]
	_map_age += 1
	var with_map := force_map or _map_age >= MAP_RESEND or map != _last_map
	if with_map:
		_last_map = map
		_map_age = 0
	var data := Codec.encode(int(server_ms), s, with_map)
	if test_mode:
		_stat_old += var_to_bytes(s).size()
		_stat_new += data.size()
		_stat_n += 1
		return
	var jitter := int(main.args.get("fake-jitter", "0"))
	if jitter <= 0:
		send_all(&"rpc_snapshot", [data])
		return
	# teste: atrasa cada envio (sem trocar a ordem, como numa rede Wi-Fi ruim)
	var now := Time.get_ticks_msec() / 1000.0
	for id in _humans_ids():
		var at := maxf(float(_jitter_at.get(id, 0.0)), now + randf() * jitter / 1000.0)
		_jitter_at[id] = at
		get_tree().create_timer(at - now).timeout.connect(func():
			if lobby.has(id) and not closed:
				main._send_to(id, &"rpc_snapshot", [data]))


## Teste: tamanho médio do snapshot no formato antigo (Array de Variants) e no novo.
func snapshot_stats() -> String:
	if _stat_n == 0:
		return ""
	return "snapshot médio: antigo %d B, novo %d B (%d amostras)" % [_stat_old / _stat_n, _stat_new / _stat_n, _stat_n]


func _on_round_over(winner: int) -> void:
	if winner != 0:
		wins[winner] = int(wins.get(winner, 0)) + 1
	state = "round_end"
	_add_round_stats()
	var wname: String = lobby[winner].name if lobby.has(winner) else "?"
	log_line("rodada %d: %s" % [round_no, ("vitória de " + wname) if winner != 0 else "empate"])
	var w := _wins_for(roster)
	last_winner = winner
	_send_snapshot(true)
	send_all(&"rpc_round_end", [winner, w])
	var champion := winner != 0 and int(wins[winner]) >= cfg_wins
	# vencedor humano ganha mais tempo para escrever a mensagem
	var human_winner: bool = lobby.has(winner) and not lobby[winner].bot
	var wait := 5.0     # dá tempo de ler o placar (e a próxima rodada ainda tem 3-2-1)
	if champion:
		wait = 4.0
	elif human_winner:
		wait = 9.0
	await get_tree().create_timer(wait / sim_speed).timeout
	if state != "round_end" or closed or not is_inside_tree():
		return
	if test_mode and (champion or round_no >= 20):
		print("[teste] fim da partida. placar: %s" % str(w))
		print("[teste] %s" % snapshot_stats())
		get_tree().quit(0)
		return
	if not champion:
		_start_round()
		return
	state = "match_end"
	rematch_votes.clear()
	log_line("CAMPEÃO: %s" % wname)
	send_all(&"rpc_match_end", [winner, w, _stats_list(), RESULTS_TIME])
	_push_votes()
	var mn := _match_no
	await get_tree().create_timer(RESULTS_TIME).timeout
	if state == "match_end" and mn == _match_no and not closed and is_inside_tree():
		_back_to_lobby()


func _add_round_stats() -> void:
	for p in sim.players.values():
		if not stats.has(p.id):
			continue
		var s: Dictionary = stats[p.id]
		s.kills += int(p.kills)
		s.items += int(p.picked)
		if not p.alive:
			s.deaths += 1
			if p.suicide:
				s.suicides += 1


## [[id, vitórias, abates, mortes, suicídios, itens], ...] na ordem do placar.
func _stats_list() -> Array:
	var out: Array = []
	for id in roster:
		var s: Dictionary = stats.get(id, {"kills": 0, "deaths": 0, "suicides": 0, "items": 0})
		out.append([id, int(wins.get(id, 0)), s.kills, s.deaths, s.suicides, s.items])
	out.sort_custom(func(a, b): return a[1] > b[1] if a[1] != b[1] else a[2] > b[2])
	return out


# =================================================================== tela de resultado
## Revanche por votação: quando todos os humanos da sala votarem, começa outra partida.
func vote_rematch(sender: int) -> void:
	if state != "match_end" or not lobby.has(sender) or lobby[sender].bot:
		return
	if rematch_votes.has(sender):
		rematch_votes.erase(sender)   # clicou de novo: retira o voto
	else:
		rematch_votes[sender] = true
	_push_votes()
	_check_rematch()


func _check_rematch() -> void:
	if state != "match_end":
		return
	var humans := _humans_ids()
	if humans.is_empty():
		return
	for id in humans:
		if not rematch_votes.has(id):
			return
	log_line("revanche aceita por todos")
	start_match()


func _push_votes() -> void:
	var ids: Array = []
	for id in rematch_votes:
		if lobby.has(id):
			ids.append(id)
	send_all(&"rpc_rematch_votes", [ids, _humans_ids().size()])


## Líder encerra a tela de resultado e volta todo mundo para o lobby.
func results_to_lobby(sender: int) -> void:
	if state == "match_end" and sender == leader():
		_back_to_lobby()


func _back_to_lobby() -> void:
	state = "lobby"
	sim.running = false
	push_lobby()
	changed.emit()


func _on_sim_event(kind: String, data: Array) -> void:
	if test_mode:
		if kind == "death" and lobby.has(data[0]):
			print("[teste]   %s morreu (faltando %ds)" % [lobby[data[0]].name, int(sim.time_left)])
		elif kind == "gator" and lobby.has(data[0]):
			print("[teste]   jacaré pegou %s (faltando %ds)" % [lobby[data[0]].name, int(sim.time_left)])
		elif kind == "gator_eat":
			print("[teste]   jacaré engoliu uma bomba em %d,%d" % [data[0], data[1]])
		elif kind == "gator_scare":
			print("[teste]   jacaré espantado -> %d,%d" % [data[0], data[1]])
		return
	send_all(&"rpc_event", [kind, data])
