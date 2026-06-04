extends Control

## Radar minimap: player at center (facing up), enemies and missiles as blips.
## Drawn with the canvas API (one _draw call) so hundreds of missile blips stay
## cheap. The player is assigned by the HUD.

var player: Node3D = null
@export var world_range: float = 950.0 # world units from player to the radar edge

const BG := Color(0.02, 0.04, 0.06, 0.5)
const RING := Color(0.45, 0.85, 1.0, 0.45)
const PLAYER_COL := Color(0.5, 0.85, 1.0)
const ENEMY_COL := Color(0.3, 1.0, 0.4)
const MISSILE_ENEMY := Color(1.0, 0.55, 0.2)


func _process(_delta: float) -> void:
	queue_redraw()


func _draw() -> void:
	var r: float = size.x * 0.5
	var c := Vector2(r, r)

	# Radar face + rings.
	draw_circle(c, r, BG)
	draw_arc(c, r, 0.0, TAU, 48, RING, 2.0, true)
	draw_arc(c, r * 0.66, 0.0, TAU, 36, Color(RING.r, RING.g, RING.b, 0.2), 1.0, true)
	draw_arc(c, r * 0.33, 0.0, TAU, 24, Color(RING.r, RING.g, RING.b, 0.2), 1.0, true)

	if not is_instance_valid(player):
		return

	var ppos: Vector3 = player.global_position
	var yaw: float = player.get("cam_yaw")
	var scale: float = r / world_range

	# Player marker (triangle pointing up = forward).
	draw_colored_polygon(PackedVector2Array([
		c + Vector2(0, -8), c + Vector2(-6, 6), c + Vector2(6, 6)]), PLAYER_COL)

	# Incoming (enemy) missiles only — small orange squares. Skip yours / off-radar.
	for m in get_tree().get_nodes_in_group("missiles"):
		if not (m is Node3D):
			continue
		var shooter = m.get("shooter")
		if not (is_instance_valid(shooter) and shooter.is_in_group("enemy")):
			continue
		var off := _to_radar((m as Node3D).global_position, ppos, yaw, scale)
		if off.length() > r:
			continue
		# Tail: a short line trailing opposite the missile's travel direction.
		var vel: Vector3 = m.get("velocity")
		var vx := vel.x * cos(yaw) - vel.z * sin(yaw)
		var vy := vel.x * sin(yaw) + vel.z * cos(yaw)
		var vdir := Vector2(vx, vy)
		if vdir.length() > 0.01:
			vdir = vdir.normalized()
			draw_line(c + off - vdir * 16.0, c + off, Color(MISSILE_ENEMY, 0.7), 2.0)
		draw_rect(Rect2(c + off - Vector2(2.5, 2.5), Vector2(5, 5)), MISSILE_ENEMY)

	# Enemies (red dots; clamp to the rim if beyond range, brighter when above you).
	for e in get_tree().get_nodes_in_group("enemy"):
		if not (e is Mech) or not (e as Mech).is_alive():
			continue
		var off := _to_radar((e as Node3D).global_position, ppos, yaw, scale)
		if off.length() > r:
			off = off.normalized() * r
		var dy: float = (e as Node3D).global_position.y - ppos.y
		var col := ENEMY_COL.lerp(Color(0.7, 1.0, 0.75), clampf(dy / 140.0, 0.0, 1.0))
		draw_circle(c + off, 6.0, col)


# World position → radar offset from center, rotated so the player's facing is up.
func _to_radar(world: Vector3, ppos: Vector3, yaw: float, scale: float) -> Vector2:
	var rx := world.x - ppos.x
	var rz := world.z - ppos.z
	var sx := (rx * cos(yaw) - rz * sin(yaw)) * scale
	var sy := (rx * sin(yaw) + rz * cos(yaw)) * scale
	return Vector2(sx, sy)
