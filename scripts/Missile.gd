extends Area3D

## Homing missile — accelerates and steers toward an assigned target with a
## clamped turn rate, leaving a smoke trail. Self-building (no scene file).

var velocity: Vector3 = Vector3.ZERO
var damage: float = 60.0
var shooter: Node = null
var target: Node3D = null
var _color: Color = Color(0.9, 0.5, 0.7)

@export var max_speed: float = 180.0
@export var accel: float = 200.0
@export var turn_rate: float = 9.0 # radians/sec — tight enough to actually curve onto the target
@export var arming_range: float = 10.0 # within this it commits (a near-certain hit)
@export var near_pass_range: float = 45.0 # a pass this close counts as its guaranteed approach
@export var max_homing_time: float = 25.0 # safety cap so it can't chase forever
@export var lifetime: float = 80.0 # very long — can sail clear across the map
var aim_offset: Vector3 = Vector3.ZERO # per-missile target offset so the swarm fans out
var _life: float = 80.0
var _armed: bool = false # true once it has made its one close pass; then flies straight
var _prev_dist: float = 1.0e20
var _home_elapsed: float = 0.0
var _ballistic_oriented: bool = false # orient once when it goes straight, then skip look_at


func setup(_shooter: Node, _target: Node3D, _damage: float, initial_velocity: Vector3, color: Color) -> void:
	shooter = _shooter
	target = _target
	damage = _damage
	velocity = initial_velocity
	_color = color


func _ready() -> void:
	_life = lifetime
	collision_layer = 0
	collision_mask = 0
	set_collision_layer_value(4, true)
	set_collision_mask_value(1, true)
	set_collision_mask_value(2, true)
	set_collision_mask_value(3, true)
	monitoring = true
	add_to_group("missiles")

	var shape := SphereShape3D.new()
	shape.radius = 0.4
	var cs := CollisionShape3D.new()
	cs.shape = shape
	add_child(cs)

	var mi := MeshInstance3D.new()
	var body := CapsuleMesh.new()
	body.radius = 0.22
	body.height = 1.2
	mi.mesh = body
	mi.rotation.x = deg_to_rad(90.0)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = _color
	mat.metallic = 0.6
	mat.emission_enabled = true
	mat.emission = _color
	mat.emission_energy_multiplier = 4.5 # bright so it reads as a streak with bloom
	mi.material_override = mat
	add_child(mi)

	_build_tail()
	body_entered.connect(_on_body_entered)


func _build_tail() -> void:
	# A single static, glowing mesh streak behind the body (forward is -Z, so the
	# tail extends along +Z). No particle simulation — essentially free per missile.
	var tail := MeshInstance3D.new()
	var tm := CapsuleMesh.new()
	tm.radius = 0.13
	tm.height = 3.4
	tail.mesh = tm
	tail.rotation.x = deg_to_rad(90.0)
	tail.position.z = 2.0
	var mat := StandardMaterial3D.new()
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.emission_enabled = true
	mat.emission = _color.lightened(0.3)
	mat.emission_energy_multiplier = 3.0
	mat.albedo_color = Color(_color.r, _color.g, _color.b, 0.45)
	tail.material_override = mat
	add_child(tail)


func _physics_process(delta: float) -> void:
	var homing := not _armed and is_instance_valid(target) and target.is_inside_tree()
	if homing:
		_home_elapsed += delta
		var to_target := (target.global_position + Vector3(0, 1.0, 0) + aim_offset) - global_position
		var dist := to_target.length()
		if dist > 0.01:
			var desired_dir := to_target.normalized()
			var cur_dir := velocity.normalized() if velocity.length() > 0.01 else desired_dir
			var new_dir := cur_dir.slerp(desired_dir, clampf(turn_rate * delta, 0.0, 1.0))
			var speed := minf(max_speed, velocity.length() + accel * delta)
			velocity = new_dir * speed
		# Keep homing until it has guaranteed at least one genuine close pass:
		# either it gets right on top of the target, or it gets close and then
		# starts receding (an overshoot from a near pass). Only then disarm, so a
		# well-timed dodge during that pass sends it sailing straight past.
		if dist < arming_range:
			_armed = true
		elif dist < near_pass_range and dist > _prev_dist + 0.05:
			_armed = true
		elif _home_elapsed > max_homing_time:
			_armed = true # safety: never chase forever
		_prev_dist = dist
	else:
		velocity = velocity.move_toward(velocity.normalized() * max_speed, accel * delta)

	global_position += velocity * delta
	# Re-orient every frame while homing; once ballistic, orient once and skip the
	# per-frame look_at so long-lived straight-flying missiles are nearly free.
	if not _armed:
		_orient_to_velocity()
	elif not _ballistic_oriented:
		_orient_to_velocity()
		_ballistic_oriented = true

	_life -= delta
	if _life <= 0.0:
		_explode()


func _orient_to_velocity() -> void:
	if velocity.length() <= 0.01:
		return
	var ldir := velocity.normalized()
	var up := Vector3.UP if absf(ldir.dot(Vector3.UP)) < 0.99 else Vector3.FORWARD
	look_at_from_position(global_position, global_position + ldir, up)


func _on_body_entered(body: Node) -> void:
	if body == shooter:
		return
	if body is Mech:
		(body as Mech).take_damage(damage, shooter)
	_explode()


func _explode() -> void:
	if is_queued_for_deletion():
		return
	# Pooled FX — constant cost no matter how many missiles pop this frame.
	Fx.boom(global_position, Color(1.0, 0.6, 0.3), 1.0)
	queue_free()
