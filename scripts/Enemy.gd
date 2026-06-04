extends Mech

## Enemy mech AI. Drives the shared Mech API through a finite-state machine.
## Each enemy is assigned a personality ARCHETYPE (set by the Arena) so the six
## play differently and hold DIFFERENT ALTITUDE LANES — snipers loiter high,
## brawlers stay low, a high-diver bobs way up — instead of all mirroring the
## player's height. Enemies remain rifle-only and never Quick-Boost.

enum State { ACQUIRE, COMBAT, EVADE, REPOSITION }
enum Arc { SNIPER, BRAWLER, ORBITER, HIGH_DIVER, HARASSER, SKIRMISHER }
const ARCHETYPES := 6

@export var archetype: int = Arc.ORBITER
@export var preferred_range: float = 250.0
@export var min_range: float = 170.0
@export var max_range: float = 360.0
@export var rifle_range: float = 520.0
@export var fire_arc: float = 0.5

var state: int = State.ACQUIRE
var _player: Node3D = null
var _strafe_sign: float = 1.0
var _strafe_timer: float = 0.0
var _evade_timer: float = 0.0
var _missile_timer: float = 0.0
var _anim_t: float = 0.0

# Personality (filled by _apply_archetype).
var _alt_base: float = 30.0 # target height above the player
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
	rifle_damage = 36.0 # hard-hitting pistol
	# Occasional homing-missile volleys — a full hit is almost lethal (~1350 of
	# the player's 1500 HP), so they MUST be dodged.
	missile_count = 5
	missile_damage = 270.0
	_apply_archetype()
	_missile_timer = randf_range(3.0, 6.0)
	_alt_phase = randf() * TAU
	_anim_t = randf() * 10.0
	_strafe_sign = 1.0 if randf() > 0.5 else -1.0
	_strafe_timer = randf_range(_flip_min, _flip_max)


func _apply_archetype() -> void:
	match archetype:
		Arc.SNIPER:
			preferred_range = 420.0; min_range = 320.0; max_range = 560.0; rifle_range = 600.0
			_alt_base = 80.0; _alt_bob = 12.0; _alt_freq = 0.4; _strafe_mag = 0.5
			rifle_interval = 0.18; fire_arc = 0.6; _flip_min = 4.0; _flip_max = 7.0
		Arc.BRAWLER:
			preferred_range = 130.0; min_range = 80.0; max_range = 230.0; rifle_range = 320.0
			_alt_base = 6.0; _alt_bob = 8.0; _alt_freq = 1.0; _strafe_mag = 1.3
			rifle_interval = 0.08; fire_arc = 0.4; _flip_min = 1.2; _flip_max = 2.2
		Arc.ORBITER:
			preferred_range = 250.0; min_range = 170.0; max_range = 360.0; rifle_range = 460.0
			_alt_base = 35.0; _alt_bob = 18.0; _alt_freq = 0.7; _strafe_mag = 1.2
			rifle_interval = 0.12; fire_arc = 0.5; _flip_min = 2.5; _flip_max = 4.5
		Arc.HIGH_DIVER:
			preferred_range = 300.0; min_range = 200.0; max_range = 430.0; rifle_range = 480.0
			_alt_base = 120.0; _alt_bob = 55.0; _alt_freq = 0.5; _strafe_mag = 0.8
			rifle_interval = 0.14; fire_arc = 0.5; _flip_min = 2.0; _flip_max = 4.0
		Arc.HARASSER:
			preferred_range = 230.0; min_range = 140.0; max_range = 390.0; rifle_range = 460.0
			_alt_base = 30.0; _alt_bob = 35.0; _alt_freq = 1.2; _strafe_mag = 1.1
			rifle_interval = 0.1; fire_arc = 0.45; _flip_min = 1.0; _flip_max = 2.0
			_range_jitter = 90.0
		_: # SKIRMISHER
			preferred_range = 200.0; min_range = 130.0; max_range = 300.0; rifle_range = 420.0
			_alt_base = 12.0; _alt_bob = 16.0; _alt_freq = 0.9; _strafe_mag = 1.1
			rifle_interval = 0.12; fire_arc = 0.5; _flip_min = 2.0; _flip_max = 3.5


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
	if _strafe_timer <= 0.0:
		_strafe_sign *= -1.0
		_strafe_timer = randf_range(_flip_min, _flip_max)

	var to_player: Vector3 = _player.global_position - global_position
	var flat := Vector3(to_player.x, 0.0, to_player.z)
	var dist := flat.length()
	var radial: Vector3 = flat.normalized() if dist > 0.01 else -global_transform.basis.z

	_update_state(dist)
	var wish := _movement_intent(radial, dist)

	# Hold a personal altitude lane (NOT the player's level).
	var target_alt: float = maxf(8.0, _player.global_position.y + _alt_base
		+ _alt_bob * sin(_anim_t * _alt_freq + _alt_phase))
	var alt_err := target_alt - global_position.y
	var want_ascend := alt_err > 3.0
	var want_descend := alt_err < -3.0 and not is_on_floor()

	# Evasive Quick Boost is disabled for enemies (override returns false), but
	# we still flip strafe direction when threatened to juke incoming fire.
	if _should_evade() and _evade_timer <= 0.0:
		state = State.EVADE
		_evade_timer = randf_range(0.6, 1.2)
		_strafe_sign *= -1.0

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
	# Range band drifts a little for restless archetypes (harasser).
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

	# Frequent homing-missile volleys in small batches of 2-5 (needs room to home).
	if _missile_timer <= 0.0 and dist > 55.0:
		_missile_timer = randf_range(2.5, 5.0)
		missile_count = randi_range(2, 5)
		fire_missiles(_player)


func _should_evade() -> bool:
	for m in get_tree().get_nodes_in_group("missiles"):
		if not (m is Node3D):
			continue
		var miss := m as Node3D
		if miss.get("shooter") == self:
			continue
		var off: Vector3 = global_position - miss.global_position
		if off.length() < 22.0:
			var mv: Vector3 = miss.get("velocity")
			if mv.dot(off) > 0.0:
				return true
	return false


## Enemies cannot Quick-Boost (override the base to a no-op).
func try_quick_boost(_dir: Vector3) -> bool:
	return false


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
	state = State.ACQUIRE
	visible = true
	set_physics_process(true)
	health_changed.emit(health, max_health)
