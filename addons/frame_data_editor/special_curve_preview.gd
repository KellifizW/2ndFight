@tool
extends Control
## Jump/movement curve preview for one special: simulates the caster
## jump (delay, vertical speed, gravity) and horizontal movement curve
## from the JSON fields, drawn against startup/active/recovery bands
## from the matching animation's frame_summary. Approximate mirror of
## PureSimCore._special_step (120 Hz physics, px units) so Wan can see
## whether the body curve lines up with the animation.

var special: Dictionary = {}
var summary: Dictionary = {}


func _init() -> void:
	custom_minimum_size = Vector2(0, 150)


func refresh() -> void:
	queue_redraw()


## Returns {height: PackedFloat32Array (px above floor per logic frame),
## dist: PackedFloat32Array (px travelled), apex, apex_frame, land_frame}
func simulate() -> Dictionary:
	var duration := maxi(1, int(special.get("duration_frames", 1)))
	var height := PackedFloat32Array()
	var dist := PackedFloat32Array()
	height.resize(duration + 1)
	dist.resize(duration + 1)
	# Horizontal: base speed over duration, curve multipliers mirror
	# PureSimCore (three_phase/accelerate/decelerate/none).
	var move_distance := float(special.get("move_distance", 0.0))
	var base_speed := move_distance / maxf(float(duration) / 60.0, 0.001)
	var curve_raw: Variant = special.get("acceleration_curve", 0)
	var curve: String = str(curve_raw) if curve_raw is String else \
		["none", "accelerate", "decelerate", "three_phase"][clampi(int(curve_raw), 0, 3)]
	# Vertical: caster jump after delay; gravity field is fixed-point
	# (px * 1000), so px/s^2 = value / 1000. World gravity fallback
	# 7400000 matches PureSimCore.GRAVITY.
	var jump_on := bool(special.get("caster_jump_enabled", false)) \
		or float(special.get("caster_jump_vertical_speed", 0.0)) != 0.0
	var delay := int(special.get("caster_jump_delay_frames", 0))
	var vy := 0.0
	var y := 0.0
	var x := 0.0
	var jumped := false
	var apex := 0.0
	var apex_frame := 0
	var land_frame := -1
	var dt := 1.0 / 120.0
	for logic in range(duration + 1):
		height[logic] = -y
		dist[logic] = x
		if -y > apex:
			apex = -y
			apex_frame = logic
		if jumped and land_frame == -1 and logic > delay and y >= 0.0:
			land_frame = logic
		for _sub in 2:  # 2 physics frames per logic frame
			var phys := logic * 2 + _sub
			if jump_on and not jumped and phys >= delay * 2:
				vy = float(special.get("caster_jump_vertical_speed", 0.0))
				y = -1.0
				jumped = true
			if jumped and y < 0.0:
				var g := float(special.get("caster_jump_gravity", 0.0))
				if g <= 0.0:
					g = float(special.get("gravity", 0.0))
				if g <= 0.0:
					g = 7400000.0
				vy += g / 1000.0 * dt
				y += vy * dt
				if y > 0.0:
					y = 0.0
			var ratio := float(phys) / maxf(float(duration * 2), 1.0)
			var vx := 0.0
			if move_distance > 0.0 and ratio < 1.0:
				match curve:
					"accelerate":
						vx = base_speed * ratio * ratio
					"decelerate":
						vx = base_speed * (1.0 - ratio) * (1.0 - ratio)
					"three_phase":
						vx = _three_phase(ratio, base_speed)
					_:
						vx = base_speed
			x += vx * dt
	return {"height": height, "dist": dist, "apex": apex,
		"apex_frame": apex_frame, "land_frame": land_frame,
		"duration": duration}


func _three_phase(ratio: float, base_speed: float) -> float:
	var stat_end := float(special.get("stationary_ratio", 0.0))
	var accel := float(special.get("acceleration_ratio", 0.0))
	var decel := float(special.get("deceleration_ratio", 0.0))
	if ratio < stat_end:
		return 0.0
	if ratio < stat_end + accel:
		var progress := (ratio - stat_end) / maxf(accel, 0.001)
		var remaining := 1.0 - progress
		return base_speed * (1.0 + remaining * remaining) * 3.5
	if ratio < stat_end + accel + decel:
		var progress2 := (ratio - stat_end - accel) / maxf(decel, 0.001)
		var remaining2 := 1.0 - progress2
		return base_speed * remaining2 * remaining2 * 2.0
	return 0.0


func _draw() -> void:
	var rect := Rect2(Vector2.ZERO, size)
	draw_rect(rect, Color(0.08, 0.09, 0.12))
	if special.is_empty():
		return
	var sim := simulate()
	var duration: int = sim["duration"]
	var height: PackedFloat32Array = sim["height"]
	var dist: PackedFloat32Array = sim["dist"]
	var pad_l := 34.0
	var pad_r := 8.0
	var pad_t := 16.0
	var pad_b := 18.0
	var plot := Rect2(pad_l, pad_t, size.x - pad_l - pad_r, size.y - pad_t - pad_b)
	var fx := func(frame: float) -> float:
		return plot.position.x + plot.size.x * frame / maxf(float(duration), 1.0)
	# Startup/active/recovery bands from frame_summary.
	if not summary.is_empty():
		var first_active := float(summary.get("first_active_frame", 0))
		var last_active := float(summary.get("last_active_frame", 0))
		draw_rect(Rect2(fx.call(0.0), plot.position.y,
			fx.call(first_active) - fx.call(0.0), plot.size.y), Color(0.2, 0.25, 0.4, 0.5))
		draw_rect(Rect2(fx.call(first_active), plot.position.y,
			fx.call(last_active + 1.0) - fx.call(first_active), plot.size.y),
			Color(0.7, 0.2, 0.2, 0.55))
		draw_rect(Rect2(fx.call(last_active + 1.0), plot.position.y,
			fx.call(float(duration)) - fx.call(last_active + 1.0), plot.size.y),
			Color(0.15, 0.35, 0.2, 0.45))
		var font := get_theme_default_font()
		draw_string(font, Vector2(fx.call(1.0), 12), "startup", HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color(0.7, 0.8, 1.0))
		draw_string(font, Vector2(fx.call(first_active) + 2, 12), "active", HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color(1.0, 0.7, 0.7))
		draw_string(font, Vector2(fx.call(last_active + 1.0) + 2, 12), "recovery", HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color(0.7, 1.0, 0.8))
	# Ground line + frame axis.
	var ground_y := plot.position.y + plot.size.y
	draw_line(Vector2(plot.position.x, ground_y), Vector2(plot.end.x, ground_y),
		Color(0.4, 0.9, 0.4), 1.5)
	var font2 := get_theme_default_font()
	for f in range(0, duration + 1, 10):
		draw_line(Vector2(fx.call(float(f)), ground_y),
			Vector2(fx.call(float(f)), ground_y + 4), Color(0.6, 0.6, 0.6))
		draw_string(font2, Vector2(fx.call(float(f)) - 4, size.y - 4), str(f),
			HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color(0.75, 0.75, 0.75))
	# Height curve (yellow) scaled to apex or 160px, distance (cyan)
	# scaled to its own max; both labelled with peak values.
	var h_max := maxf(float(sim["apex"]), 160.0)
	var d_max := 1.0
	for v in dist:
		d_max = maxf(d_max, v)
	var h_points := PackedVector2Array()
	var d_points := PackedVector2Array()
	for i in height.size():
		h_points.append(Vector2(fx.call(float(i)),
			ground_y - plot.size.y * height[i] / h_max))
		d_points.append(Vector2(fx.call(float(i)),
			ground_y - plot.size.y * dist[i] / d_max))
	if d_max > 1.0:
		draw_polyline(d_points, Color(0.3, 0.8, 1.0), 1.5)
	draw_polyline(h_points, Color(1.0, 0.85, 0.2), 2.0)
	var label := "apex %.0fpx @f%d" % [float(sim["apex"]), int(sim["apex_frame"])]
	if int(sim["land_frame"]) >= 0:
		label += "  land f%d" % int(sim["land_frame"])
		var lx: float = fx.call(float(sim["land_frame"]))
		draw_line(Vector2(lx, plot.position.y), Vector2(lx, ground_y),
			Color(1.0, 0.85, 0.2, 0.6), 1.0)
	if d_max > 1.0:
		label += "  dist %.0fpx" % d_max
	draw_string(font2, Vector2(plot.position.x + 2, plot.position.y + 12), label,
		HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(1.0, 0.95, 0.8))
