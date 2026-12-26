class_name HitSim extends RefCounted
## Pure AABB overlap for combat boxes.
##
## Callers pass world-space rectangles gathered from JSON boxes (characters)
## or projectile CollisionShape2D sizes. These functions do not walk the
## scene tree and do not call Area2D overlap APIs.

const EPS: float = 0.0001


static func make_world_box(
		origin: Vector2,
		facing: float,
		local_pos: Vector2,
		size: Vector2,
		active: bool
	) -> Dictionary:
	var face: float = -1.0 if facing < 0.0 else 1.0
	var center := Vector2(origin.x + face * local_pos.x, origin.y + local_pos.y)
	return {
		"active": active,
		"center": center,
		"size": size,
	}


static func is_hittable(box: Dictionary) -> bool:
	if box.is_empty() or not bool(box.get("active", false)):
		return false
	var size: Vector2 = box.get("size", Vector2.ZERO)
	return size.x > EPS and size.y > EPS


static func overlaps(a: Dictionary, b: Dictionary) -> bool:
	if not is_hittable(a) or not is_hittable(b):
		return false
	var ac: Vector2 = a.get("center", Vector2.ZERO)
	var asize: Vector2 = a.get("size", Vector2.ZERO)
	var bc: Vector2 = b.get("center", Vector2.ZERO)
	var bsize: Vector2 = b.get("size", Vector2.ZERO)
	var a_left: float = ac.x - asize.x * 0.5
	var a_right: float = ac.x + asize.x * 0.5
	var b_left: float = bc.x - bsize.x * 0.5
	var b_right: float = bc.x + bsize.x * 0.5
	if a_left >= b_right or a_right <= b_left:
		return false
	var a_top: float = ac.y - asize.y * 0.5
	var a_bottom: float = ac.y + asize.y * 0.5
	var b_top: float = bc.y - bsize.y * 0.5
	var b_bottom: float = bc.y + bsize.y * 0.5
	if a_top >= b_bottom or a_bottom <= b_top:
		return false
	return true


static func any_overlap(group_a: Array, group_b: Array) -> bool:
	for a_var: Variant in group_a:
		var a: Dictionary = a_var as Dictionary
		for b_var: Variant in group_b:
			var b: Dictionary = b_var as Dictionary
			if overlaps(a, b):
				return true
	return false


static func contact_point(hit_box: Dictionary, hurt_box: Dictionary) -> Vector2:
	if not overlaps(hit_box, hurt_box):
		var hc: Vector2 = hit_box.get("center", Vector2.ZERO)
		var uc: Vector2 = hurt_box.get("center", Vector2.ZERO)
		return (hc + uc) * 0.5
	var ac: Vector2 = hit_box.get("center", Vector2.ZERO)
	var asize: Vector2 = hit_box.get("size", Vector2.ZERO)
	var bc: Vector2 = hurt_box.get("center", Vector2.ZERO)
	var bsize: Vector2 = hurt_box.get("size", Vector2.ZERO)
	var overlap_left: float = maxf(ac.x - asize.x * 0.5, bc.x - bsize.x * 0.5)
	var overlap_right: float = minf(ac.x + asize.x * 0.5, bc.x + bsize.x * 0.5)
	var overlap_top: float = maxf(ac.y - asize.y * 0.5, bc.y - bsize.y * 0.5)
	var overlap_bottom: float = minf(ac.y + asize.y * 0.5, bc.y + bsize.y * 0.5)
	return Vector2((overlap_left + overlap_right) * 0.5, (overlap_top + overlap_bottom) * 0.5)


static func first_overlap_contact(group_a: Array, group_b: Array) -> Vector2:
	for a_var: Variant in group_a:
		var a: Dictionary = a_var as Dictionary
		for b_var: Variant in group_b:
			var b: Dictionary = b_var as Dictionary
			if overlaps(a, b):
				return contact_point(a, b)
	if group_a.size() > 0 and group_b.size() > 0:
		var a0: Dictionary = group_a[0] as Dictionary
		var b0: Dictionary = group_b[0] as Dictionary
		return contact_point(a0, b0)
	return Vector2.ZERO
