@tool
extends Control
## Preview canvas: current sprite frame on a ground line, idle ghost for
## size/position comparison, and hitbox/hurtbox overlays from JSON boxes.
## Game coordinates: origin at character position, +y down. The sprite is
## drawn centred at origin + body_offset + offset * scale.
## Body marker stays at the physics origin so display/body mismatch is visible.

var texture: Texture2D
var region: Rect2 = Rect2()
var props: Dictionary = {}
var ghost_texture: Texture2D
var ghost_region: Rect2 = Rect2()
var ghost_props: Dictionary = {}
var boxes: Array = []
var show_ghost: bool = true
var show_boxes: bool = true


func _ready() -> void:
	custom_minimum_size = Vector2(360, 360)
	clip_contents = true


func refresh() -> void:
	queue_redraw()


func _draw() -> void:
	var rect := Rect2(Vector2.ZERO, size)
	draw_rect(rect, Color(0.12, 0.13, 0.16))
	# Zoom so roughly 640 game px fit the height.
	var zoom: float = minf(size.x / 560.0, size.y / 520.0)
	var origin := Vector2(size.x * 0.42, size.y * 0.62)
	# Ground line: idle feet sit about 148 game px below origin.
	var ground_y := origin.y + 148.0 * zoom
	draw_line(Vector2(0, ground_y), Vector2(size.x, ground_y), Color(0.45, 0.8, 0.45), 1.5)
	# Physics body marker (origin): sprite may be displaced by body_offset.
	draw_circle(origin, 4.0, Color(1, 0.85, 0.2, 0.95))
	draw_line(origin + Vector2(-10, 0), origin + Vector2(10, 0), Color(1, 0.85, 0.2, 0.8))
	draw_line(origin + Vector2(0, -10), origin + Vector2(0, 10), Color(1, 0.85, 0.2, 0.8))
	draw_string(get_theme_default_font(), origin + Vector2(12, -8), "BODY", HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(1, 0.85, 0.2))

	if show_ghost and ghost_texture:
		_draw_sprite(ghost_texture, ghost_region, ghost_props, origin, zoom, Color(1, 1, 1, 0.35))
	if texture:
		_draw_sprite(texture, region, props, origin, zoom, Color.WHITE)
	if show_boxes:
		for box_var: Variant in boxes:
			var box: Dictionary = box_var
			var pos: Vector2 = box["position"]
			var box_size: Vector2 = box["size"]
			var r := Rect2(origin + (pos - box_size * 0.5) * zoom, box_size * zoom)
			var col := Color(1, 0.25, 0.25, 0.9) if str(box["name"]).contains("hit") and not str(box["name"]).contains("hurt") else Color(0.3, 0.9, 0.4, 0.9)
			if str(box["name"]).contains("proximity"):
				col = Color(0.4, 0.6, 1, 0.7)
			draw_rect(r, Color(col, 0.15))
			draw_rect(r, col, false, 1.5)
			draw_string(get_theme_default_font(), r.position + Vector2(2, -3),
				str(box["name"]), HORIZONTAL_ALIGNMENT_LEFT, -1, 11, col)


func _draw_sprite(tex: Texture2D, reg: Rect2, p: Dictionary, origin: Vector2, zoom: float, modulate: Color) -> void:
	if reg.size == Vector2.ZERO:
		reg = Rect2(Vector2.ZERO, tex.get_size())
	var scale: Vector2 = p.get("scale", Vector2(0.51, 0.51))
	var offset: Vector2 = p.get("offset", Vector2(0, -50))
	var rotation: float = float(p.get("rotation", 0.0))
	var flip: bool = bool(p.get("flip_h", false))
	var dest_size := reg.size * scale * zoom
	var body_offset: Vector2 = p.get("body_offset", Vector2.ZERO)
	var centre := origin + (body_offset + offset * scale) * zoom
	draw_set_transform(centre, rotation, Vector2(-1, 1) if flip else Vector2.ONE)
	draw_texture_rect_region(tex, Rect2(-dest_size * 0.5, dest_size), reg, modulate)
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	if modulate.a > 0.9:
		var foot := centre + Vector2(0, dest_size.y * 0.5)
		draw_line(foot + Vector2(-18, 0), foot + Vector2(18, 0), Color(0.35, 0.9, 1, 0.9), 2.0)
		draw_string(get_theme_default_font(), foot + Vector2(20, 4), "FOOT", HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(0.35, 0.9, 1))
