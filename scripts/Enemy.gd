extends Mech

## Enemy mech AI. Drives the shared Mech API through a finite-state machine.
## Each enemy is assigned a personality ARCHETYPE (set by the Arena) so the six
## play differently and hold DIFFERENT ALTITUDE LANES. They are fast, fire very
## quickly, lob frequent missile volleys, DASH to dodge when about to be hit, and
## retreat to cover when wounded.

enum State { ACQUIRE, COMBAT, EVADE, REPOSITION }
enum Arc { SNIPER, BRAWLER, ORBITER, HIGH_DIVER, HARASSER, SKIRMISHER }
const ARCHETYPES := 6

@export var archetype: int = Arc.ORBITER
@export var preferred_range: float = 250.0
@export var min_range: float = 170.0
@export var max_range: float = 360.0
@export var rifle_range: float = 520.0
@export var fire_arc: float = 0.5
@export var dodge_chance: float = 0.7 # chance to dash when about to be hit

var state: int = State.ACQUIRE
var _player: Node3D = null
var _strafe_sign: float = 1.0
var _strafe_timer: float = 0.0
var _evade_timer: float = 0.0
var _missile_timer: float = 0.0
var _dash_cd: float = 0.0
var _cover_timer: float = 0.0      # >0 while actively using cover
var _cover_retry: float = 0.0      # gate between cover attempts
var _cover_target: Vector3 = Vector3.ZERO
var _anim_t: float = 0.0

# Personality (filled by _apply_archetype).
var _alt_base: float = 30.0
var _alt_bob: float = 18.0
var _alt_freq: float = 0.7
var _alt_phase: float = 0.0
var _strafe_mag: float = 1.0
var _range_jitter: float = 0.0
var _flip_min: float = 2.5
var _flip_max: float = 4.5


func _ready() -> void:
	team = "enemy"
	infinite_health = false
	super._ready()
	add_to_group("enemy")
	rifle_damage = 36.0
	missile_count = 5
	missile_damage = 270.0
	# Fast and aggressive.
	max_speed = 48.0
	accel = 150.0
	_apply_archetype()
	rifle_interval = randf_range(0.045, 0.075) # VERY fast fire
	_missile_timer = randf_range(1.0, 2.5)
	_alt_phase = randf() * TAU
	_anim_t = randf() * 10.0
	_strafe_sign = 1.0 if randf() > 0.5 else -1.0
	_strafe_timer = randf_range(_flip_min, _flip_max)


func _apply_archetype() -> void:
	match archetype:
		Arc.SNIPER:
			preferred_range = 420.0; min_range = 320.0; max_range = 560.0; rifle_range = 600.0
			_alt_base = 80.0; _alt_bob = 12.0; _alt_freq = 0.4; _strafe_mag = 0.6
			fire_arc = 0.6; _flip_min = 3.5; _flip_max = 6.0
		Arc.BRAWLER:
			preferred_range = 130.0; min_range = 80.0; max_range = 230.0; rifle_range = 320.0
			_alt_base = 6.0; _alt_bob = 8.0; _alt_freq = 1.1; _strafe_mag = 1.4
			fire_arc = 0.4; _flip_min = 1.0; _flip_max = 1.8
		Arc.ORBITER:
			preferred_range = 250.0; min_range = 170.0; max_range = 360.0; rifle_range = 460.0
			_alt_base = 35.0; _alt_bob = 18.0; _alt_freq = 0.8; _strafe_mag = 1.3
			fire_arc = 0.5; _flip_min = 2.0; _flip_max = 3.5
		Arc.HIGH_DIVER:
			preferred_range = 300.0; min_range = 200.0; max_range = 430.0; rifle_range = 480.0
			_alt_base = 120.0; _alt_bob = 55.0; _alt_freq = 0.5; _strafe_mag = 0.9
			fire_arc = 0.5; _flip_min = 1.8; _flip_max = 3.5
		Arc.HARASSER:
			preferred_range = 230.0; min_range = 140.0; max_range = 390.0; rifle_range = 460.0
			_alt_base = 30.0; _alt_bob = 35.0; _alt_freq = 1.2; _strafe_mag = 1.2
			fire_arc = 0.45; _flip_min = 0.8; _flip_max = 1.6
			_range_jitter = 90.0
		_: # SKIRMISHER
			preferred_range = 200.0; min_range = 130.0; max_range = 300.0; rifle_range = 420.0
			_alt_base = 12.0; _alt_bob = 16.0; _alt_freq = 0.9; _strafe_mag = 1.2
			fire_arc = 0.5; _flip_min = 1.6; _flip_max = 3.0


func _physics_process(delta: float) -> void:
	if not _alive:
		return
	_anim_t += delta
	_player = _find_player()
	if _player == null:
		apply_movement(Vector3.ZERO, false, false, false, delta)
		return

	_strafe_timer -= delta
	_evade_timer -= delta
	_missile_timer -= delta
	_dash_cd -= delta
	_cover_timer -= delta
	_cover_retry -= delta
	if _strafe_timer <= 0.0:
		_strafe_sign *= -1.0
		_strafe_timer = randf_range(_flip_min, _flip_max)

	var to_player: Vector3 = _player.global_position - global_position
	var flat := Vector3(to_player.x, 0.0, to_player.z)
	var dist := flat.length()
	var radial: Vector3 = flat.normalized() if dist > 0.01 else -global_transform.basis.z

	_update_state(dist)

	# Dash to dodge when about to be hit (not every time).
	if _dash_cd <= 0.0 and _under_fire() and randf() < dodge_chance:
		_dash_cd = randf_range(0.45, 1.0)
		_evade_timer = randf_range(0.5, 1.0)
		var side := radial.cross(Vector3.UP) * _strafe_sign
		try_quick_boost((side + Vector3.UP * 0.45).normalized())

	# Retreat to cover when wounded (or occasionally when pressured).
	if _cover_timer <= 0.0 and _cover_retry <= 0.0:
		if health < max_health * 0.4 or (_under_fire() and randf() < 0.015):
			_cover_target = _cover_point()
			_cover_timer = randf_range(2.0, 3.5)
			_cover_retry = randf_range(4.0, 7.0)

	var wish: Vector3
	var target_alt: float
	if _cover_timer > 0.0:
		# Break for cover.
		state = State.REPOSITION
		var to_cover := _cover_target - global_position
		wish = Vector3(to_cover.x, 0.0, to_cover.z).limit_length(1.0)
		target_alt = _cover_target.y
		if to_cover.length() < 18.0:
			_cover_timer = 0.0 # arrived
	else:
		wish = _movement_intent(radial, dist)
		target_alt = maxf(8.0, _player.global_position.y + _alt_base
			+ _alt_bob * sin(_anim_t * _alt_freq + _alt_phase))
		# Long gap: boost-rush to close in fast.
		if dist > max_range and _dash_cd <= 0.0:
			_dash_cd = randf_range(0.3, 0.6)
			try_quick_boost(radial)

	var alt_err := target_alt - global_position.y
	var want_ascend := alt_err > 3.0
	var want_descend := alt_err < -3.0 and not is_on_floor()

	apply_movement(wish, want_ascend, want_descend, false, delta)
	face_direction(to_player, delta)
	_handle_weapons(to_player, dist)


func _update_state(dist: float) -> void:
	if _evade_timer > 0.0:
		state = State.EVADE
	elif dist > max_range or dist < min_range:
		state = State.REPOSITION
	elif dist <= rifle_range:
		state = State.COMBAT
	else:
		state = State.ACQUIRE


func _movement_intent(radial: Vector3, dist: float) -> Vector3:
	var pref := preferred_range + _range_jitter * sin(_anim_t * 0.4 + _alt_phase)
	var range_error: float = dist - pref
	var radial_move: float = clampf(range_error / 25.0, -1.0, 1.0)
	var move := radial * radial_move
	if state == State.COMBAT or state == State.EVADE:
		var tangent := radial.cross(Vector3.UP) * _strafe_sign
		move += tangent * _strafe_mag
	elif state == State.ACQUIRE:
		move = radial
	return move.limit_length(1.0)


func _handle_weapons(to_player: Vector3, dist: float) -> void:
	if dist > rifle_range:
		return
	var forward: Vector3 = -global_transform.basis.z
	var aim_dir: Vector3 = to_player.normalized()
	if forward.dot(aim_dir) < fire_arc:
		return
	# Rifle: lead the player.
	var lead := Vector3.ZERO
	if _player is CharacterBody3D:
		var t: float = clampf(dist / rifle_speed, 0.0, 0.5)
		lead = (_player as CharacterBody3D).velocity * t
	fire_rifle(_player.global_position + Vector3(0, 1.0, 0) + lead)

	# Frequent missile volleys.
	if _missile_timer <= 0.0 and dist > 55.0:
		_missile_timer = randf_range(1.7, 3.0)
		fire_missiles(_player)


## True when a missile is about to hit, or the player is aiming right at us.
func _under_fire() -> bool:
	if _should_evade():
		return true
	if _player == null:
		return false
	var to_e: Vector3 = global_position - _player.global_position
	var d := to_e.length()
	if d > 360.0:
		return false
	var pf: Vector3 = -_player.global_transform.basis.z
	return pf.dot(to_e.normalized()) > 0.985


func _should_evade() -> bool:
	for m in get_tree().get_nodes_in_group("missiles"):
		if not (m is Node3D):
			continue
		var miss := m as Node3D
		if miss.get("shooter") == self:
			continue
		var off: Vector3 = global_position - miss.global_position
		if off.length() < 26.0:
			var mv: Vector3 = miss.get("velocity")
			if mv.dot(off) > 0.0:
				return true
	return false


## A point on the far side of the nearest cover building from the player.
func _cover_point() -> Vector3:
	var best: Node3D = null
	var best_d := INF
	for c in get_tree().get_nodes_in_group("cover"):
		if not (c is Node3D):
			continue
		var d := global_position.distance_to((c as Node3D).global_position)
		if d < best_d:
			best_d = d
			best = c
	if best == null or _player == null:
		return global_position
	var away := best.global_position - _player.global_position
	away.y = 0.0
	if away.length() < 0.1:
		away = Vector3.FORWARD
	away = away.normalized()
	return Vector3(best.global_position.x, 28.0, best.global_position.z) + away * 38.0


func _find_player() -> Node3D:
	for p in get_tree().get_nodes_in_group("player"):
		if p is Node3D and (p as Node3D).is_inside_tree():
			return p
	return null


# --- Death / respawn ---------------------------------------------------------
func die() -> void:
	if not _alive:
		return
	_alive = false
	spawn_explosion(global_position, 3.5)
	visible = false
	set_physics_process(false)
	died.emit()


func revive(at: Vector3) -> void:
	global_position = at
	velocity = Vector3.ZERO
	health = max_health
	energy = max_energy
	_alive = true
	_evade_timer = 0.0
	_cover_timer = 0.0
	state = State.ACQUIRE
	visible = true
	set_physics_process(true)
	health_changed.emit(health, max_health)
