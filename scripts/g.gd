extends RefCounted
## Constantes e regras do jogo, compartilhadas entre servidor e clientes.
## Use com: const G = preload("res://scripts/g.gd")

const TILE := 32          # tamanho do sprite/tile em pixels
const W := 17             # largura da arena padrão em tiles (inclui bordas)
const H := 13             # altura da arena padrão em tiles (inclui bordas)
# o mapa de cada rodada se ajusta à quantidade de jogadores (bots contam): até N jogadores -> [largura, altura]
# (sempre ímpar: pilares nas casas pares)
const MAP_SIZES := [[2, 13, 11], [4, 17, 13], [6, 19, 15], [8, 21, 17]]
const MAX_PLAYERS := 8
const MAX_ROOMS := 8        # salas abertas ao mesmo tempo no servidor
const DEFAULT_PORT := 9080
# versão do protocolo de rede: AUMENTE sempre que mudar RPCs ou o formato do snapshot.
# Cliente com versão diferente do servidor (aba aberta antes de atualizar) é recusado,
# em vez de entrar na sala e decodificar o snapshot errado.
const PROTOCOL := 6

# ---------------------------------------------------------------- mapa (votado antes da partida)
const MAP_NORMAL := 0
const MAP_FLOOD := 1        # escritório alagado: chão azul, gotas e jacarés
const MAP_MIX := 2          # cada rodada sorteia normal ou alagado
const MAP_MODE_NAMES := ["NORMAL", "ALAGADO", "OS DOIS"]
const MAP_MODE_DESCS := ["O escritório de sempre", "Chão inundado e jacarés no piso", "Cada rodada sorteia um dos dois"]
const VOTE_TIME := 10.0     # segundos de votação depois que o líder clica INICIAR

# ---------------------------------------------------------------- jacarés (mapa alagado)
const GATOR_SPAWN := 4.0        # um círculo novo a cada N segundos
const GATOR_SPAWN_SUDDEN := 2.0 # mais frequente na morte súbita
const GATOR_MAX_BASE := 3       # máximo de círculos ao mesmo tempo = BASE + nº de jogadores
const GATOR_SPAWN_NEAR := [2, 5]  # nasce de preferência a 2..5 casas de algum jogador
const GATOR_GROW_IDLE := 0.07   # crescimento sozinho (por segundo; 1.0 = tamanho máximo, ~14 s)
const GATOR_GROW_WALK := 0.35   # com alguém passando por cima
const GATOR_GROW_STAND := 0.9   # com alguém parado em cima
const GATOR_SCARE_SHRINK := 0.5 # explosão em cima do círculo espanta o jacaré: foge 1 casa e o círculo diminui
const GATOR_SCARE_RANGE := 2    # só espanta se o fogo pegar o círculo a até N casas da bomba
const GATOR_STEP := 2.5         # jacaré cheio anda 1 casa a cada N s em direção ao jogador mais próximo
const GATOR_TELL := 0.9         # aviso (marola na próxima casa) antes de andar
const GATOR_SLIDE := 0.45       # duração do deslize de uma casa para a outra
const GATOR_CHASE_RANGE := 14   # só persegue quem está a até N passos (caminho livre)
const GATOR_RISE := 0.35        # tempo subindo / descendo
const GATOR_UP := 1.0           # tempo lá em cima engolindo uma bomba
const GATOR_STUN := 3.0         # tempo preso depois de ser pego
# estados do jacaré
const GS_GROW := 0
const GS_RISE := 1
const GS_UP := 2
const GS_SINK := 3
const GS_BITE_RISE := 4
const GS_BITE_SINK := 5


## Versão do jogo: application/config/version no project.godot (aparece na inicialização).
static func version() -> String:
	return str(ProjectSettings.get_setting("application/config/version", "1.0.0"))

# ---------------------------------------------------------------- tiles
const T_EMPTY := 0
const T_HARD := 1         # bloco indestrutível (borda e pilares)
const T_SOFT := 2         # bloco destrutível
const T_BURNING := 3      # bloco destrutível pegando fogo (vira vazio)
const T_FALLEN := 4       # bloco que caiu na morte súbita

# ---------------------------------------------------------------- itens
const I_NONE := 0
const I_BOMB_UP := 1
const I_FIRE_UP := 2
const I_FULL_FIRE := 3
const I_SPEED_UP := 4
const I_KICK := 5
const I_PUNCH := 6
const I_REMOTE := 7
const I_PIERCE := 8
const I_LINE := 9
const I_POWER := 10
const I_WALL_PASS := 11
const I_BOMB_PASS := 12
const I_VEST := 13
const I_HEART := 14
const I_SKULL := 15
const ITEM_COUNT := 16

# nome do arquivo de sprite: assets/sprites/item_<key>.png
const ITEM_KEYS := ["", "bomb_up", "fire_up", "full_fire", "speed_up", "kick", "punch", "remote",
	"pierce", "line", "power", "wall_pass", "bomb_pass", "vest", "heart", "skull"]
const ITEM_NAMES := ["", "Bomba +1", "Fogo +1", "Fogo Máximo", "Patins", "Chute", "Luva",
	"Controle Remoto", "Bomba Perfurante", "Bomba em Linha", "Super Bomba", "Atravessa Paredes",
	"Atravessa Bombas", "Colete", "Coração", "Caveira"]
const ITEM_LABELS := ["", "B+", "F+", "FM", "S+", "CH", "LV", "RC", "PF", "LN", "SB", "AP", "AB",
	"CL", "CR", ":("]
const ITEM_DESCS := ["",
	"+1 bomba ao mesmo tempo",
	"+1 de alcance da explosão",
	"Alcance máximo da explosão",
	"Anda mais rápido",
	"Ande contra uma bomba para chutá-la",
	"AÇÃO: arremessa a bomba à frente por 3 casas",
	"Bombas só explodem quando você aperta AÇÃO",
	"Explosão atravessa blocos destrutíveis",
	"Aperte BOMBA em cima de uma bomba: solta todas em linha",
	"Sua primeira bomba tem alcance máximo",
	"Atravessa blocos destrutíveis por 10 segundos",
	"Passa por cima de bombas por 15 segundos",
	"Invencível por 10 segundos",
	"Aguenta uma explosão",
	"Doença aleatória! Passa para quem encostar em você"]
const ITEM_COLORS := [Color(0, 0, 0, 0),
	Color(0.30, 0.30, 0.40), Color(1.00, 0.55, 0.15), Color(0.90, 0.15, 0.10), Color(0.30, 0.75, 1.00),
	Color(0.55, 0.35, 0.20), Color(0.95, 0.70, 0.55), Color(0.20, 0.45, 0.95), Color(0.65, 0.30, 0.90),
	Color(0.90, 0.80, 0.20), Color(0.85, 0.10, 0.45), Color(0.45, 0.35, 0.25), Color(0.45, 0.45, 0.55),
	Color(0.20, 0.75, 0.45), Color(1.00, 0.40, 0.55), Color(0.10, 0.10, 0.10)]
# chance relativa de cada item aparecer embaixo de um bloco
const ITEM_WEIGHTS := [0, 14, 14, 2, 10, 5, 4, 3, 3, 3, 3, 1, 1, 2, 3, 5]

# ---------------------------------------------------------------- doenças (caveira)
const D_NONE := 0
const D_SLOW := 1
const D_FAST := 2
const D_DIARRHEA := 3
const D_CONSTIPATION := 4
const D_SHORT_FIRE := 5
const D_REVERSE := 6
const D_SHORT_FUSE := 7
const DISEASE_COUNT := 8
const DISEASE_NAMES := ["", "Lentidão", "Hiper velocidade", "Diarreia de bombas", "Não solta bombas",
	"Fogo fraco", "Controles invertidos", "Pavio curto"]

# ---------------------------------------------------------------- ajustes de jogo
const FUSE := 2.5               # segundos até a bomba explodir
const SHORT_FUSE := 1.0
const CHAIN_DELAY := 0.06       # atraso da reação em cadeia
const FLAME_TIME := 0.55        # duração do fogo
const START_BOMBS := 1
const START_FIRE := 2
const MAX_BOMBS := 10
const MAX_FIRE := 10
const POWER_RANGE := 20
const BASE_SPEED := 3.6         # tiles por segundo
const SPEED_STEP := 0.55
const MAX_SPEED_LVL := 8
const SLOW_SPEED := 1.6
const FAST_SPEED := 9.0
const KICK_SPEED := 9.0
const PUNCH_DIST := 3
const PUNCH_TIME_PER_TILE := 0.12
const DISEASE_TIME := 15.0
const VEST_TIME := 10.0
const WALL_PASS_TIME := 10.0    # atravessa paredes dura pouco: é o item mais forte
const BOMB_PASS_TIME := 15.0
const HEART_INVULN := 2.0
const SOFT_DENSITY := 0.72      # chance de um tile livre ter bloco destrutível
const ITEM_CHANCE := 0.40       # chance de um bloco esconder um item
const SUDDEN_DEATH_AT := 60.0   # segundos restantes quando começa a morte súbita
const SUDDEN_STEP := 0.3        # intervalo entre blocos caindo
const CORNER_ASSIST := 0.02     # quanto desalinhado ainda "escorrega" para o corredor
const ROUND_END_DELAY := 2.0    # espera para detectar mortes simultâneas (empate)
const COUNTDOWN := 3.0          # 3-2-1 no começo de cada rodada (ninguém se move)

const PLAYER_COLORS := [Color(0.95, 0.95, 0.95), Color(0.92, 0.22, 0.22), Color(0.25, 0.45, 1.0),
	Color(0.20, 0.85, 0.30), Color(1.0, 0.85, 0.15), Color(1.0, 0.45, 0.80), Color(0.25, 0.92, 0.95),
	Color(0.62, 0.38, 0.95)]
const PLAYER_COLOR_NAMES := ["Branco", "Vermelho", "Azul", "Verde", "Amarelo", "Rosa", "Ciano", "Roxo"]
# paleta para daltonismo (Okabe-Ito): cores que continuam distintas com deuteranopia/protanopia
const PLAYER_COLORS_CB := [Color(0.95, 0.95, 0.95), Color(0.90, 0.62, 0.0), Color(0.34, 0.71, 0.91),
	Color(0.0, 0.62, 0.45), Color(0.94, 0.89, 0.26), Color(0.0, 0.45, 0.70), Color(0.84, 0.37, 0.0),
	Color(0.80, 0.47, 0.65)]
const PLAYER_COLOR_NAMES_CB := ["Branco", "Laranja", "Celeste", "Verde", "Amarelo", "Azul", "Vermelhão", "Lilás"]

# acessibilidade (só no cliente; configurações): paleta para daltonismo
static var colorblind := false


static func player_color(i: int) -> Color:
	var pal: Array = PLAYER_COLORS_CB if colorblind else PLAYER_COLORS
	return pal[posmod(i, pal.size())]


static func player_color_name(i: int) -> String:
	var names: Array = PLAYER_COLOR_NAMES_CB if colorblind else PLAYER_COLOR_NAMES
	return names[posmod(i, names.size())]

const DIRS := [Vector2i(0, -1), Vector2i(0, 1), Vector2i(-1, 0), Vector2i(1, 0)]


## Tamanho do mapa para essa quantidade de jogadores.
static func map_size(players: int) -> Vector2i:
	for e in MAP_SIZES:
		if players <= int(e[0]):
			return Vector2i(e[1], e[2])
	var last: Array = MAP_SIZES[MAP_SIZES.size() - 1]
	return Vector2i(last[1], last[2])


## Pontos de nascimento num mapa w x h: 4 cantos primeiro, depois o meio de cada lado.
## O "meio" fica sempre numa coluna/linha ímpar: numa par há um pilar logo atrás do jogador e
## o espaço livre vira só 3 casas em linha (a própria bomba elimina). Em ímpar o espaço é um "T".
## Os lados opostos são espelhados (cima x / baixo w-1-x), para ficar justo.
static func spawns(w: int, h: int) -> Array:
	var r := w - 2
	var b := h - 2
	var mx := _odd_mid(w)
	var my := _odd_mid(h)
	return [Vector2i(1, 1), Vector2i(r, b), Vector2i(r, 1), Vector2i(1, b),
		Vector2i(mx, 1), Vector2i(w - 1 - mx, b), Vector2i(1, my), Vector2i(r, h - 1 - my)]


static func _odd_mid(n: int) -> int:
	var m := n / 2
	return m if m % 2 == 1 else m - 1


## Casas livres garantidas em volta de cada nascimento (nunca menos que 4 em "T" ou "L"):
## a cruz em volta do jogador (pilares e bordas continuam sendo pilares) e, nos cantos,
## mais uma casa na horizontal, para dar para soltar a bomba e fugir pela quina.
static func spawn_safe_cells(s: Vector2i, w: int, h: int) -> Array:
	var out: Array = [s]
	for d in DIRS:
		out.append(s + d)
	var corner := (s.x == 1 or s.x == w - 2) and (s.y == 1 or s.y == h - 2)
	if corner:
		out.append(s + Vector2i(2 if s.x == 1 else -2, 0))
	return out


static func idx(c: Vector2i, w := W) -> int:
	return c.y * w + c.x


static func in_bounds(c: Vector2i, w := W, h := H) -> bool:
	return c.x >= 0 and c.y >= 0 and c.x < w and c.y < h


static func cell_of(p: Vector2) -> Vector2i:
	return Vector2i(floori(p.x), floori(p.y))


static func center_of(c: Vector2i) -> Vector2:
	return Vector2(c) + Vector2(0.5, 0.5)


static func is_pillar(c: Vector2i, w := W, h := H) -> bool:
	if c.x == 0 or c.y == 0 or c.x == w - 1 or c.y == h - 1:
		return true
	return c.x % 2 == 0 and c.y % 2 == 0


## Ordem em que os blocos caem na morte súbita: espiral de fora para dentro.
static func spiral_cells(w := W, h := H) -> Array:
	var res: Array = []
	var left := 1
	var top := 1
	var right := w - 2
	var bottom := h - 2
	while left <= right and top <= bottom:
		for x in range(left, right + 1):
			res.append(Vector2i(x, top))
		for y in range(top + 1, bottom + 1):
			res.append(Vector2i(right, y))
		if top < bottom:
			for x in range(right - 1, left - 1, -1):
				res.append(Vector2i(x, bottom))
		if left < right:
			for y in range(bottom - 1, top, -1):
				res.append(Vector2i(left, y))
		left += 1
		top += 1
		right -= 1
		bottom -= 1
	return res
