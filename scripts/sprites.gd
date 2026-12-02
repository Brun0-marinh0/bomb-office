extends Node
## Autoload "Sprites".
## Carrega res://assets/sprites/<nome>.png (32x32) se existir.
## Se não existir, gera um bloco colorido 32x32 como placeholder.
## Para trocar os blocos por arte de verdade basta colocar os PNGs na pasta
## (veja assets/sprites/LEIA-ME.md com a lista de nomes).

const G = preload("res://scripts/g.gd")
const SPRITE_DIR := "res://assets/sprites/"

var _cache := {}
var _custom := {}


func tex(key: String) -> Texture2D:
	if _cache.has(key):
		return _cache[key]
	var path := SPRITE_DIR + key + ".png"
	var t: Texture2D = null
	if ResourceLoader.exists(path):
		t = load(path)
	if t != null:
		_custom[key] = true
	else:
		t = _placeholder(key)
	_cache[key] = t
	return t


## Quadros de uma animação do jogador: assets/sprites/player/<anim>/frame_01.png, frame_02.png...
## Retorna [] se a pasta não existir (o jogo volta a desenhar o bloco).
func frames(anim: String) -> Array:
	return seq("player/%s/frame_" % anim)


## Sequência numerada qualquer: seq("deskOffice/deskOffice_") carrega
## assets/sprites/deskOffice/deskOffice_01.png, _02.png... até não achar o próximo.
func seq(prefix: String) -> Array:
	var key := "seq:" + prefix
	if _cache.has(key):
		return _cache[key]
	var list: Array = []
	var i := 1
	while true:
		var path := "%s%s%02d.png" % [SPRITE_DIR, prefix, i]
		if not ResourceLoader.exists(path):
			break
		list.append(load(path))
		i += 1
	_cache[key] = list
	return list


## Chão do mapa alagado: usa floor_water.png / floor_water_alt.png se existirem; senão pega o
## chão normal e troca o verde por azul (gerado uma vez e guardado).
func water_floor(key: String) -> Texture2D:
	var wkey := key.replace("floor", "floor_water")
	if is_custom(wkey):
		return tex(wkey)
	var ck := "water:" + key
	if _cache.has(ck):
		return _cache[ck]
	var img: Image = tex(key).get_image()
	if img.is_compressed():
		img.decompress()
	img.convert(Image.FORMAT_RGBA8)
	for y in img.get_height():
		for x in img.get_width():
			var c := img.get_pixel(x, y)
			if c.a <= 0.0:
				continue
			# matiz para azul água forte (só aparece se não houver assets/sprites/water/)
			img.set_pixel(x, y, Color.from_hsv(0.6, minf(1.0, c.s * 1.6 + 0.2), minf(1.0, c.v * 1.25), c.a))
	var t := ImageTexture.create_from_image(img)
	_cache[ck] = t
	return t


func is_custom(key: String) -> bool:
	if not _cache.has(key):
		tex(key)
	return _custom.get(key, false)


## Desenha um item (sprite + sigla quando for placeholder) dentro de rect.
func draw_item(ci: CanvasItem, item: int, rect: Rect2) -> void:
	if item <= 0 or item >= G.ITEM_COUNT:
		return
	# arte em assets/sprites/items/item_<nome>.png; item sem PNG continua no bloco colorido com sigla
	var key: String = "items/item_" + G.ITEM_KEYS[item]
	ci.draw_texture_rect(tex(key), rect, false)
	if not is_custom(key):
		var font := ThemeDB.fallback_font
		var fs := int(rect.size.y * 0.38)
		var pos := Vector2(rect.position.x, rect.position.y + rect.size.y * 0.5 + fs * 0.36)
		var label: String = G.ITEM_LABELS[item]
		ci.draw_string_outline(font, pos, label, HORIZONTAL_ALIGNMENT_CENTER, rect.size.x, fs, 3, Color(0, 0, 0, 0.9))
		ci.draw_string(font, pos, label, HORIZONTAL_ALIGNMENT_CENTER, rect.size.x, fs, Color.WHITE)


func _placeholder(key: String) -> Texture2D:
	match key:
		"floor":
			return _block(Color(0.24, 0.55, 0.32), 0, false)
		"floor_alt":
			return _block(Color(0.22, 0.51, 0.30), 0, false)
		"hard":
			return _block(Color(0.52, 0.54, 0.60), 0, true)
		"fallen":
			return _block(Color(0.30, 0.28, 0.34), 0, true)
		"soft":
			return _block(Color(0.74, 0.52, 0.30), 1, true)
		"bomb":
			return _block(Color(0.12, 0.12, 0.16), 5, true)
		"player":
			return _block(Color(1, 1, 1), 3, true)
		"flame":
			return _flame()
	if key.get_file().begins_with("item_"):
		var i: int = G.ITEM_KEYS.find(key.get_file().substr(5))
		if i > 0:
			return _block(G.ITEM_COLORS[i], 3, true)
	return _block(Color.MAGENTA, 0, false)


func _block(c: Color, inset: int, bevel: bool) -> Texture2D:
	var s := G.TILE
	var img := Image.create(s, s, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	var r := Rect2i(inset, inset, s - inset * 2, s - inset * 2)
	img.fill_rect(r, c)
	if bevel:
		var light := c.lightened(0.3)
		var dark := c.darkened(0.4)
		for i in range(r.size.x):
			img.set_pixel(r.position.x + i, r.position.y, light)
			img.set_pixel(r.position.x + i, r.end.y - 1, dark)
		for i in range(r.size.y):
			img.set_pixel(r.position.x, r.position.y + i, light)
			img.set_pixel(r.end.x - 1, r.position.y + i, dark)
	return ImageTexture.create_from_image(img)


func _flame() -> Texture2D:
	var s := G.TILE
	var img := Image.create(s, s, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	img.fill_rect(Rect2i(1, 1, s - 2, s - 2), Color(1.0, 0.45, 0.08))
	img.fill_rect(Rect2i(7, 7, s - 14, s - 14), Color(1.0, 0.82, 0.2))
	img.fill_rect(Rect2i(12, 12, s - 24, s - 24), Color(1.0, 1.0, 0.85))
	return ImageTexture.create_from_image(img)
