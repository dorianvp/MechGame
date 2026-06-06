extends Mech

## Player mech: AC4-style keyboard + mouse control with a third-person camera,
## boost flight, lock-on and the rifle / missile loadout. Immortal (infinite HP).

@export var mouse_sensitivity: float = 0.0025
@export var cam_distance: float = 16.0
@export var cam_height: float = 6.0
@export var head_height: float = 3.0
@export var cam_follow: float = 16.0
@export var lock_range: float = 220.0
@export var focus_follow: float = 4.0 # how fast the camera pans onto a (new) target
@export var soft_lock_arc: float = 0.2 # min aim alignment (dot) to soft-lock an enemy
@export var double_tap_window: float = 0.28 # max gap to register a double-tap boost
@export var base_fov: float = 78.0
@export var shake_strength: float = 1.6 # camera-shake intensity

var camera: Camera3D
var cam_yaw: float = 0.0
var cam_pitch: float = -0.15
var current_target: Node3D = null
var locked: bool = false
var _focus: Vector3 = Vector3.ZERO # smoothed point the camera looks at
var _focus_init: bool = false
var _ascend_tap: float = 0.0 # double-tap windows for vertical boosts
var _descend_tap: float = 0.0
var _cam_input_timer: float = 0.0 # >0 while the player is actively steering the camera
var _shake: float = 0.0 # camera-shake trauma (decays)
var _prev_vel_dir: Vector3 = Vector3.ZERO # lagged heading, for sharp-turn detection
var _turn_cd: float = 0.0
var _was_on_floor: bool = true

signal target_changed(target: Node3D)
signal lock_state_changed(is_locked: bool)
signal secondary_changed(index: int)

const SECONDARY_NAMES := ["MISSILES", "CLUSTER", "RAILGUN", "MORTAR", "FLAK"]
var secondary_weapon: int = 0 # index into SECONDARY_NAMES (keys 1-5)


func _ready() -> void:
	team = "player"
	infinite_health = false
	max_health = 1500.0 # mortal now — this is a level, not a sandbox
	# Player-only weapon tuning (the enemy keeps the base Mech rates):
	rifle_interval = 0.04 # full machine-gun rate of fire
	missile_interval = 0.12 # near-instant missile spam
	super._ready()
	add_to_group("player")
	_build_camera()
	took_damage.connect(_on_self_damage)
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func add_shake(amount: float) -> void:
	_shake = minf(_shake + amount, 1.3)


func _on_self_damage(amount: float) -> void:
	add_shake(clampf(amount / 180.0, 0.12, 0.85))


func _detect_impacts(vy_before: float) -> void:
	# Landing: dust ring + shake scaled by impact speed.
	var on_floor := is_on_floor()
	if on_floor and not _was_on_floor and vy_before < -14.0:
		var impact := -vy_before
		Fx.land(global_position + Vector3(0, -1.8, 0), clampf(impact / 22.0, 0.6, 2.2))
		add_shake(clampf(impact / 45.0, 0.12, 0.6))
	_was_on_floor = on_floor

	# Sharp turn at speed: a small juke puff + tiny shake.
	var hvel := Vector3(velocity.x, 0.0, velocity.z)
	if hvel.length() > 20.0:
		var dir := hvel.normalized()
		if _prev_vel_dir.length() > 0.1 and _turn_cd <= 0.0 and dir.dot(_prev_vel_dir) < 0.55:
			_turn_cd = 0.4
			Fx.burst(global_position + Vector3(0, 0.4, 0), Color(0.7, 0.9, 1.0), 0.7)
			add_shake(0.16)
		_prev_vel_dir = _prev_vel_dir.slerp(dir, 0.12) if _prev_vel_dir.length() > 0.1 else dir
	else:
		_prev_vel_dir = Vector3.ZERO


func _build_camera() -> void:
	# Use the scene's Camera3D if present; otherwise create one.
	camera = get_node_or_null("Camera3D")
	if camera == null:
		camera = Camera3D.new()
		camera.name = "Camera3D"
		camera.fov = base_fov
		camera.far = 9000.0
		add_child(camera)
	camera.top_level = true # world-space transform, immune to body rotation
	camera.global_position = global_position - Vector3(0, 0, -cam_distance)
	# Explicitly activate so the camera always renders.
	camera.current = true
	camera.make_current()


func _input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		var mm := event as InputEventMouseMotion
		cam_yaw -= mm.relative.x * mouse_sensitivity
		cam_pitch = clampf(cam_pitch - mm.relative.y * mouse_sensitivity, deg_to_rad(-70.0), deg_to_rad(60.0))
		if mm.relative.length() > 0.5:
			_cam_input_timer = 0.2 # player is steering the camera (enables soft-lock)
	elif event.is_action_pressed("release_mouse"):
		if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
			Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
		else:
			Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func _physics_process(delta: float) -> void:
	_cam_input_timer = maxf(0.0, _cam_input_timer - delta)
	_ascend_tap = maxf(0.0, _ascend_tap - delta)
	_descend_tap = maxf(0.0, _descend_tap - delta)
	_shake = maxf(0.0, _shake - delta * 2.5)
	_turn_cd = maxf(0.0, _turn_cd - delta)
	_handle_lock_input()
	_handle_weapon_switch()
	_validate_target()

	var basis := Basis(Vector3.UP, cam_yaw)
	var fwd := -basis.z
	var right := basis.x
	var iv := Input.get_vector("move_left", "move_right", "move_forward", "move_back")
	var wish := (right * iv.x) + (fwd * -iv.y)
	wish.y = 0.0

	var ascend := Input.is_action_pressed("ascend")
	var descend := Input.is_action_pressed("descend")
	var overed := Input.is_action_pressed("overed_boost")

	# Double-tap ascend/descend → a vertical Quick Boost (up / down).
	if Input.is_action_just_pressed("ascend"):
		if _ascend_tap > 0.0:
			try_quick_boost(Vector3.UP)
			_ascend_tap = 0.0
		else:
			_ascend_tap = double_tap_window
	if Input.is_action_just_pressed("descend"):
		if _descend_tap > 0.0:
			try_quick_boost(Vector3.DOWN)
			_descend_tap = 0.0
		else:
			_descend_tap = double_tap_window

	# Quick Boost: dash in the input direction (or forward if standing still).
	if Input.is_action_just_pressed("quick_boost"):
		var dash_dir := wish
		if dash_dir.length() < 0.05:
			dash_dir = fwd
		try_quick_boost(dash_dir)

	var vy_before := velocity.y
	apply_movement(wish, ascend, descend, overed, delta)
	_detect_impacts(vy_before)

	# Face the aim direction (or the locked target).
	if locked and is_instance_valid(current_target):
		# Soft lock: while the player is steering the camera, re-target to the
		# enemy nearest the aim and let the mouse move the camera freely. When
		# idle, gently keep the locked target framed.
		if _cam_input_timer > 0.0:
			var aimed := _best_aligned_enemy()
			if aimed != null and aimed != current_target:
				_set_lock(true, aimed)
		var to_t: Vector3 = current_target.global_position - global_position
		face_direction(to_t, delta)
		if _cam_input_timer <= 0.0:
			var desired_yaw := atan2(-to_t.x, -to_t.z)
			cam_yaw = lerp_angle(cam_yaw, desired_yaw, clampf(6.0 * delta, 0.0, 1.0))
	else:
		rotation.y = lerp_angle(rotation.y, cam_yaw, clampf(turn_speed * delta, 0.0, 1.0))

	_update_camera(delta)
	_handle_weapons()


func _update_camera(delta: float) -> void:
	var basis := Basis(Vector3.UP, cam_yaw) * Basis(Vector3.RIGHT, cam_pitch)
	var look_dir := -basis.z
	var pivot := global_position + Vector3(0, head_height, 0)
	var desired_pos := pivot - look_dir * cam_distance + Vector3(0, cam_height, 0)
	# Speed-adaptive follow: the faster you move, the tighter the camera tracks,
	# so the mech doesn't outrun the frame during boosts/dashes.
	var hspeed := Vector3(velocity.x, 0.0, velocity.z).length()
	var follow := cam_follow + clampf(hspeed * 0.18, 0.0, 36.0)
	camera.global_position = camera.global_position.lerp(desired_pos, 1.0 - exp(-follow * delta))

	# While steering the camera (soft-lock sweep) or unlocked, free-look along the
	# aim so the view responds to the mouse. When locked and idle, frame the target.
	var steering := _cam_input_timer > 0.0
	var desired_focus: Vector3
	if locked and is_instance_valid(current_target) and not steering:
		desired_focus = current_target.global_position + Vector3(0, 1.0, 0)
	else:
		desired_focus = pivot + look_dir * 60.0

	if not _focus_init:
		_focus = desired_focus
		_focus_init = true
	elif locked and not steering:
		# Ease the look point so the camera glides onto the (possibly newly
		# soft-locked or re-acquired) target instead of snapping.
		_focus = _focus.lerp(desired_focus, 1.0 - exp(-focus_follow * delta))
	else:
		_focus = desired_focus # free-look tracks the mouse crisply
	camera.look_at(_focus, Vector3.UP)

	# Speed FOV kick — the faster you go, the wider the view.
	var spd := Vector3(velocity.x, 0.0, velocity.z).length()
	var target_fov := base_fov + clampf((spd - 30.0) * 0.35, 0.0, 26.0)
	camera.fov = lerpf(camera.fov, target_fov, 1.0 - exp(-6.0 * delta))

	# Camera shake (damage / landing / sharp turns).
	if _shake > 0.01:
		var s := _shake * _shake * shake_strength
		camera.global_position += Vector3(randf_range(-1, 1), randf_range(-1, 1), randf_range(-1, 1)) * s
		camera.rotation += Vector3(randf_range(-1, 1), randf_range(-1, 1), randf_range(-1, 1)) * s * 0.015


func _handle_weapon_switch() -> void:
	for n in SECONDARY_NAMES.size():
		if Input.is_action_just_pressed("weapon_%d" % (n + 1)) and secondary_weapon != n:
			secondary_weapon = n
			secondary_changed.emit(secondary_weapon)


func _handle_weapons() -> void:
	var aim := _aim_point()
	if Input.is_action_pressed("fire_rifle"):
		fire_rifle(aim)
	if Input.is_action_pressed("fire_missiles"):
		# RMB fires the equipped secondary weapon (keys 1-5 switch it).
		var t: Node3D = current_target if locked else null
		fire_secondary(aim, t, secondary_weapon)


func _aim_point() -> Vector3:
	if locked and is_instance_valid(current_target):
		# Lead the target slightly for the rifle.
		var tv := Vector3.ZERO
		if current_target is CharacterBody3D:
			tv = (current_target as CharacterBody3D).velocity
		var dist: float = global_position.distance_to(current_target.global_position)
		var lead_t: float = clampf(dist / rifle_speed, 0.0, 0.5)
		return current_target.global_position + Vector3(0, 1.0, 0) + tv * lead_t
	# Free aim: project the camera forward.
	return camera.global_position - camera.global_transform.basis.z * 80.0


# --- Lock-on -----------------------------------------------------------------
func _handle_lock_input() -> void:
	if Input.is_action_just_pressed("lock_on"):
		if locked:
			_set_lock(false, null)
		else:
			var t := _nearest_enemy()
			_set_lock(t != null, t)
	if Input.is_action_just_pressed("switch_target") and locked:
		_cycle_target()


func _is_lockable(e) -> bool:
	return e is Mech and (e as Node3D).is_inside_tree() and (e as Mech).is_alive()


## The live enemy whose direction best aligns with where the camera is aiming
## (used for soft-lock while steering). Returns null if none is in front.
func _best_aligned_enemy() -> Node3D:
	var aim := -(Basis(Vector3.UP, cam_yaw) * Basis(Vector3.RIGHT, cam_pitch)).z
	var origin := global_position + Vector3(0, head_height, 0)
	var best: Node3D = null
	var best_dot := soft_lock_arc
	for e in get_tree().get_nodes_in_group("enemy"):
		if not _is_lockable(e):
			continue
		var to_e: Vector3 = (e as Node3D).global_position - origin
		if to_e.length() < 0.01:
			continue
		var d := aim.dot(to_e.normalized())
		if d > best_dot:
			best_dot = d
			best = e
	return best


func _nearest_enemy() -> Node3D:
	var best: Node3D = null
	var best_d := INF # lock on regardless of distance
	for e in get_tree().get_nodes_in_group("enemy"):
		if not _is_lockable(e):
			continue
		var d: float = global_position.distance_to((e as Node3D).global_position)
		if d < best_d:
			best_d = d
			best = e
	return best


func _cycle_target() -> void:
	var enemies := get_tree().get_nodes_in_group("enemy").filter(_is_lockable)
	if enemies.is_empty():
		_set_lock(false, null)
		return
	var idx := enemies.find(current_target)
	var next: Node3D = enemies[(idx + 1) % enemies.size()]
	_set_lock(true, next)


func _validate_target() -> void:
	# Drop the lock and re-acquire when the target dies (or is freed) so the lock
	# automatically hops to another live enemy.
	if locked and not _is_lockable(current_target):
		var t := _nearest_enemy()
		_set_lock(t != null, t)


func _set_lock(state: bool, t: Node3D) -> void:
	locked = state
	current_target = t if state else null
	lock_state_changed.emit(locked)
	target_changed.emit(current_target)
