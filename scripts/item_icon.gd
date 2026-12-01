extends Control
## Ícone de item (legenda do lobby e painel "SEUS ITENS"). Desenha no tamanho px x px.

var item := 1
var px := 32.0


func _ready() -> void:
	custom_minimum_size = Vector2(px, px)
	size_flags_vertical = Control.SIZE_SHRINK_CENTER
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func _draw() -> void:
	Sprites.draw_item(self, item, Rect2(Vector2.ZERO, Vector2(px, px)))
