# Sprites (32x32)

Tudo que não tiver PNG continua sendo desenhado como bloco colorido gerado pelo código,
então dá para trocar a arte aos poucos. O filtro de textura do projeto é "Nearest" (pixel art nítida).

## Jogador — `player/<animação>/frame_01.png, frame_02.png, ...`

Desenhe em **tons de cinza**: a cor de cada jogador é aplicada por cima (modulate).
O jogo carrega todos os quadros em sequência (`frame_01`, `frame_02`...) até não achar o próximo,
então pode ter qualquer quantidade de quadros por animação.

| Pasta | Quando toca | Quadros | Velocidade |
|---|---|---|---|
| `walk_down/` | andando para baixo (o 1º quadro é o parado) | 8 | 12 fps, repete |
| `walk_up/` | andando para cima | 8 | 12 fps, repete |
| `walk_right/` | andando para a direita | 8 | 12 fps, repete |
| `walk_left/` | andando para a esquerda | 8 | 12 fps, repete |
| `place_bomb/` | ao soltar uma bomba | 5 | 16 fps, uma vez |
| `throw/` | ao arremessar uma bomba com a Luva | 8 | 18 fps, uma vez |
| `dizzy/` | parado com doença da Caveira | 8 | 8 fps, repete |
| `death/` | ao morrer (o corpo fica no último quadro, desbotando) | 8 | 12 fps, uma vez |
| `victory/` | vencedor no fim da rodada | 3 | 6 fps, vai e volta |

As velocidades ficam em `ANIM_FPS`, em `scripts/game_view.gd`.

## Arena — arquivos soltos nesta pasta

| Arquivo | O que é |
|---|---|
| `floor.png` / `floor_alt.png` | Chão (alternado em xadrez) |
| `hard.png` | Bloco indestrutível (bordas e pilares) |
| `soft.png` | Bloco destrutível (só se `deskOffice/` não existir) |
| `fallen.png` | Bloco que cai na morte súbita |
| `bomb.png` | Bomba |
| `flame.png` | Fogo da explosão |

## Itens — `items/item_<nome>.png`

Item sem PNG continua como bloco colorido com a sigla (B+, F+...). O mesmo sprite aparece
na arena e na legenda de itens da sala de espera.

| Arquivo | O que é |
|---|---|
| `item_bomb_up.png` | Bomba +1 |
| `item_fire_up.png` | Fogo +1 |
| `item_full_fire.png` | Fogo Máximo |
| `item_speed_up.png` | Patins |
| `item_kick.png` | Chute |
| `item_punch.png` | Luva |
| `item_remote.png` | Controle Remoto |
| `item_pierce.png` | Bomba Perfurante |
| `item_line.png` | Bomba em Linha |
| `item_power.png` | Super Bomba |
| `item_wall_pass.png` | Atravessa Paredes |
| `item_bomb_pass.png` | Atravessa Bombas |
| `item_vest.png` | Colete |
| `item_heart.png` | Coração |
| `item_skull.png` | Caveira |

## Mapa alagado

| Arquivo | O que é |
|---|---|
| `Alligator/alligator_01.png`, `_02.png`... | Jacaré saindo do buraco (alterna os quadros). Desenhado com 32 de largura; se o PNG for quadrado, estica para 52 de altura (parece grande); se for mais alto, mantém a proporção. A parte de cima do sprite aparece primeiro ao subir |
| `water/water_01.png ... water_08.png` | Água animada por cima do chão (32x32, emenda nas bordas: as ondas continuam de um tile para o outro). Velocidade em `WATER_FPS`, em `scripts/game_view.gd` |
| `floor_water.png` / `floor_water_alt.png` | Chão embaixo da água (opcional, só aparece sem a pasta `water/`). Sem eles, o jogo pega o chão normal e troca o verde por azul |

O jogador pego usa um quadro de `player/death/` na boca do jacaré.

## Bloco destrutível animado — `deskOffice/deskOffice_01.png ... deskOffice_14.png`

Quando a pasta existe, a mesa substitui o `soft.png` e toca em loop (velocidade em `SOFT_FPS`,
em `scripts/game_view.gd`). Cada mesa começa num quadro diferente. Pode ter qualquer quantidade de quadros.

## Borda do escritório — `officeWall/`

Quando `officeWall/wall_plain.png` existe, a borda da arena usa estes sprites no lugar do `hard.png`
(os pilares do meio continuam com `hard.png`). Partes transparentes mostram o fundo, fora da sala.

| Arquivo | Onde |
|---|---|
| `wall_plain.png` | Parede de cima, sem decoração |
| `wall_clock.png` | Parede de cima com relógio (só um, no meio) |
| `wall_air_conditioner.png` | Parede de cima com ar-condicionado |
| `wall_notice_board.png` | Parede de cima com quadro de avisos |
| `wall_left.png` | Parede da esquerda (faixa no lado direito do tile) |
| `wall_right.png` | Parede da direita (faixa no lado esquerdo do tile) |
| `wall_bottom.png` | Parede de baixo (faixa no topo do tile) |

A posição de cada decoração na parede de cima fica em `WALL_DECOR`, em `scripts/game_view.gd`.
