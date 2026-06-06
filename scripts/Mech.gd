extends CharacterBody3D
class_name Mech

## Shared base for every mech in the arena (player and AI alike).
## Subclasses supply the "intent" (Player from input, Enemy from its AI state
## machine) and call apply_movement() / try_quick_boost() / fire_*() — the
## physics, energy (EN) economy and weapon timing all live here so both sides
## play by identical rules.

signal died
signal health_changed(current: float, maximum: float)
signal energy_changed(current: float, maximum: float)
signal took_damage(amount: float)

const Projectile := preload("res://scripts/Projectile.gd")
const Missile := preload("res://scripts/Missile.gd")
const Shell := preload("res://scripts/Shell.gd")

# --- Tuning (exposed so the feel can be tweaked in the inspector) -------------
@export_group("Identity")
@export_enum("player", "enemy") var team: String = "player"
@export var display_name: String = "MECH"
@export var model_path: String = ""
@export var mesh_scale: float = 1.6
@export var mesh_y_offset: float = 0.0
@export var mesh_yaw_deg: float = 0.0
@export var body_color: Color = Color(0.6, 0.4, 0.9)

@export_group("Movement")
@export var max_speed: float = 28.0
@export var overed_speed: float = 70.0
@export var accel: float = 90.0
@export var ascend_speed: float = 48.0
@export var descend_speed: float = 42.0
@export var vthrust: float = 360.0
@export var gravity: float = 18.0
@export var max_fall_speed: float = 35.0
@export var turn_speed: float = 9.0

@export_group("Energy / Boost")
@export var max_energy: float = 1000.0
@export var en_regen: float = 140.0
@export var ascend_drain: float = 22.0
@export var overed_drain: float = 45.0
@export var qb_cost: float = 28.0
@export var qb_impulse: float = 210.0 # absurd burst speed
@export var qb_cooldown_time: float = 0.05
@export var qb_duration: float = 0.6 # how long the dash momentum is held

@export_group("Combat")
@export var max_health: float = 864.0 # ~3 full missile volleys (3 x 24 x 12)
@export var infinite_health: bool = false
@export var rifle_damage: float = 150.0
@export var rifle_interval: float = 0.12
@export var rifle_speed: float = 480.0
@export var missile_damage: float = 12.0
@export var missile_interval: float = 1.6
@export var missile_count: int = 24
@export var right_muzzle_offset: Vector3 = Vector3(1.4, 0.6, -1.2)
@export var left_muzzle_offset: Vector3 = Vector3(-1.4, 0.6, -1.2)

@export_group("Animation")
@export var bob_amp: float = 0.35 # hover bob height
@export var bob_speed: float = 3.0
@export var bank_factor: float = 0.012 # roll per unit lateral speed
@export var pitch_factor: float = 0.006 # nose pitch per unit forward speed
@export var max_tilt: float = 0.5 # clamp for bank/pitch (radians)
@export var recoil_kick: float = 0.35 # how hard a shot kicks the body back
@export var recoil_recover: float = 6.0 # how fast recoil settles
@export var anim_smooth: float = 10.0 # easing rate for the whole pass

# --- Runtime state -----------------------------------------------------------
var energy: float
var health: float
var mesh_pivot: Node3D
var _model: MeshInstance3D # the visual mesh (used for dash afterimages)
var _qb_cooldown: float = 0.0
var _qb_active: float = 0.0 # remaining time the dash momentum is sustained
var _qb_speed: float = 0.0 # horizontal speed to hold during the dash
var _anim_time: float = 0.0 # accumulates for the hover-bob phase
var _recoil: float = 0.0 # current firing recoil amount (0..1)
var _cur_pitch: float = 0.0 # smoothed mesh pitch
var _cur_roll: float = 0.0 # smoothed mesh roll
var _cur_bob: float = 0.0 # smoothed hover offset
var _rifle_cooldown: float = 0.0
var _missile_cooldown: float = 0.0
var _secondary_cooldown: float = 0.0 # gates the heavy-ordnance secondary weapons
var _boost_intensity: float = 0.0
var _stalled: bool = false
var _thruster_light: OmniLight3D
var _thruster_mesh: MeshInstance3D
var _alive: bool = true


func _ready() -> void:
	energy = max_energy
	health = max_health
	_setup_physics_layers()
	_build_collision()
	_build_mesh()
	_build_thruster()
	add_to_group("mechs")
	add_to_group(team)
	health_changed.emit(health, max_health)
	energy_changed.emit(energy, max_energy)


# --- Procedural visual animation --------------------------------------------
# Runs every rendered frame and only writes to mesh_pivot's local transform, so
# it never touches body yaw, the camera, or weapon muzzles (aim stays exact).
# Subclasses override _physics_process (not _process), so this runs for both.
func _process(delta: float) -> void:
	if mesh_pivot == null:
		return
	_anim_time += delta

	# Velocity in body-local space: x = lateral (strafe), z = forward (−z fwd).
	var local_v := global_transform.basis.inverse() * velocity
	var lat := local_v.x
	var fwd := local_v.z
	var h_speed := Vector2(velocity.x, velocity.z).length()

	# Bank into strafes; nose down/up with forward/back motion.
	var target_roll := clampf(-lat * bank_factor, -max_tilt, max_tilt)
	var target_pitch := clampf(fwd * pitch_factor, -max_tilt, max_tilt)

	# Hover bob — strongest while hovering slowly in the air, gone on the ground.
	var target_bob := 0.0
	if not is_on_floor():
		var calm := clampf(1.0 - h_speed / 40.0, 0.0, 1.0)
		target_bob = sin(_anim_time * bob_speed) * bob_amp * calm

	# Recoil decays over time; adds a nose-up kick and a small backward shove.
	_recoil = maxf(0.0, _recoil - delta * recoil_recover)
	var recoil_pitch := -_recoil * recoil_kick
	var recoil_z := _recoil * recoil_kick

	# Ease everything so motion is smooth, then commit to mesh_pivot.
	var t := clampf(anim_smooth * delta, 0.0, 1.0)
	_cur_pitch = lerpf(_cur_pitch, target_pitch, t)
	_cur_roll = lerpf(_cur_roll, target_roll, t)
	_cur_bob = lerpf(_cur_bob, target_bob, t)
	mesh_pivot.rotation = Vector3(_cur_pitch + recoil_pitch, deg_to_rad(mesh_yaw_deg), _cur_roll)
	mesh_pivot.position = Vector3(0.0, mesh_y_offset + _cur_bob, recoil_z)


func _setup_physics_layers() -> void:
	# Mechs only collide with the world (layer 1) for movement; projectiles use
	# Area3D detection so the two mechs never physically block each other.
	collision_layer = 0
	collision_mask = 0
	set_collision_layer_value(1, false)
	set_collision_mask_value(1, true) # detect world geometry
	if team == "player":
		set_collision_layer_value(2, true)
	else:
		set_collision_layer_value(3, true)


func _build_collision() -> void:
	if get_node_or_null("Collision") != null:
		return
	var shape := CapsuleShape3D.new()
	shape.radius = 1.2
	shape.height = 4.2
	var cs := CollisionShape3D.new()
	cs.name = "Collision"
	cs.shape = shape
	add_child(cs)


func _build_mesh() -> void:
	# If a scene already provides MeshPivot/Model, use them; otherwise build.
	mesh_pivot = get_node_or_null("MeshPivot")
	if mesh_pivot != null:
		_model = mesh_pivot.get_node_or_null("Model")
		if _model != null:
			if _model.mesh == null and model_path != "":
				var pm = load(model_path)
				if pm is Mesh:
					_model.mesh = pm
			if _model.mesh != null:
				_apply_pbr_to_surfaces(_model, _model.mesh)
		return

	mesh_pivot = Node3D.new()
	mesh_pivot.name = "MeshPivot"
	add_child(mesh_pivot)
	mesh_pivot.position.y = mesh_y_offset
	mesh_pivot.rotation.y = deg_to_rad(mesh_yaw_deg)
	mesh_pivot.scale = Vector3.ONE * mesh_scale

	var mi := MeshInstance3D.new()
	mi.name = "Model"
	var loaded = load(model_path) if model_path != "" else null
	if loaded is Mesh:
		mi.mesh = loaded
		_apply_pbr_to_surfaces(mi, loaded)
	else:
		# Fallback so the game still runs if the OBJ fails to import.
		push_warning("Mech '%s' could not load mesh '%s' — using placeholder box." % [display_name, model_path])
		var box := BoxMesh.new()
		box.size = Vector3(1.6, 2.6, 1.2)
		mi.mesh = box
		mi.material_override = Look.metal(body_color)
	mesh_pivot.add_child(mi)
	_model = mi


## Convert the OBJ's flat per-surface MTL colours into painted-metal PBR, keeping
## each surface's colour (blue player / red enemy / accents) but adding metallic,
## a realistic roughness/normal detail, and a glow on bright accent parts.
func _apply_pbr_to_surfaces(mi: MeshInstance3D, mesh: Mesh) -> void:
	for s in mesh.get_surface_count():
		var albedo := body_color
		var src := mesh.surface_get_material(s)
		if src is BaseMaterial3D:
			albedo = (src as BaseMaterial3D).albedo_color
		# Treat vivid/bright surfaces as glowing accents (lights, optics).
		var accent := albedo.get_luminance() > 0.55 or maxf(maxf(albedo.r, albedo.g), albedo.b) > 0.85
		mi.set_surface_override_material(s, Look.metal(albedo, accent))


func _build_thruster() -> void:
	# Glowing back thruster that brightens with boost usage. Use scene-provided
	# nodes when present, otherwise build them.
	_thruster_light = get_node_or_null("ThrusterLight")
	if _thruster_light == null:
		_thruster_light = OmniLight3D.new()
		_thruster_light.name = "ThrusterLight"
		_thruster_light.light_color = Color(0.3, 0.7, 1.0)
		_thruster_light.omni_range = 8.0
		_thruster_light.light_energy = 0.0
		_thruster_light.position = Vector3(0.0, 0.6, 1.6)
		add_child(_thruster_light)

	_thruster_mesh = get_node_or_null("ThrusterGlow")
	if _thruster_mesh == null:
		_thruster_mesh = MeshInstance3D.new()
		_thruster_mesh.name = "ThrusterGlow"
		var sm := SphereMesh.new()
		sm.radius = 0.5
		sm.height = 1.0
		_thruster_mesh.mesh = sm
		_thruster_mesh.position = Vector3(0.0, 0.6, 1.7)
		_thruster_mesh.scale = Vector3.ZERO
		add_child(_thruster_mesh)

	# Ensure the emissive glow material (kept in code so the scene stays simple).
	if _thruster_mesh.material_override == null:
		var mat := StandardMaterial3D.new()
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.emission_enabled = true
		mat.emission = Color(0.4, 0.8, 1.0)
		mat.emission_energy_multiplier = 4.0
		mat.albedo_color = Color(0.4, 0.8, 1.0)
		_thruster_mesh.material_override = mat


# --- Per-frame timers (call once per physics frame, from apply_movement) ------
func _tick(delta: float) -> void:
	_qb_cooldown = maxf(0.0, _qb_cooldown - delta)
	_qb_active = maxf(0.0, _qb_active - delta)
	_rifle_cooldown = maxf(0.0, _rifle_cooldown - delta)
	_missile_cooldown = maxf(0.0, _missile_cooldown - delta)
	_secondary_cooldown = maxf(0.0, _secondary_cooldown - delta)
	_boost_intensity = maxf(0.0, _boost_intensity - delta * 3.0)
	if _stalled and energy >= max_energy * 0.3:
		_stalled = false
	if _thruster_light:
		_thruster_light.light_energy = lerpf(_thruster_light.light_energy, _boost_intensity * 4.0, 0.3)
	if _thruster_mesh:
		var s := 0.4 + _boost_intensity * 1.2
		_thruster_mesh.scale = _thruster_mesh.scale.lerp(Vector3.ONE * s, 0.3)


# --- Movement ----------------------------------------------------------------
## wish_dir: horizontal (y≈0) world-space desired direction, length 0..1.
func apply_movement(wish_dir: Vector3, want_ascend: bool, want_descend: bool, want_overed: bool, delta: float) -> void:
	_tick(delta)
	var on_floor := is_on_floor()
	var can_boost := energy > 0.0 and not _stalled
	var drain := 0.0

	# Horizontal.
	var overed_active := want_overed and can_boost and wish_dir.length() > 0.1
	var cur_h := Vector3(velocity.x, 0.0, velocity.z)
	var speed := overed_speed if overed_active else max_speed
	var move_dir := Vector3(wish_dir.x, 0.0, wish_dir.z)
	if _qb_active > 0.0:
		# Sustain the Quick-Boost momentum: hold the dash speed and keep going in
		# the current direction if there's no steering input.
		speed = maxf(speed, _qb_speed)
		if move_dir.length() < 0.05:
			move_dir = cur_h
	var desired := move_dir.limit_length(1.0) * speed
	# Steer faster mid-dash so the boost still feels responsive.
	var steer_rate := accel * (2.0 if _qb_active > 0.0 else 1.0)
	cur_h = cur_h.move_toward(desired, steer_rate * delta)
	velocity.x = cur_h.x
	velocity.z = cur_h.z
	if overed_active:
		drain += overed_drain
		_boost_intensity = 1.0

	# Vertical.
	if want_ascend and can_boost:
		velocity.y = move_toward(velocity.y, ascend_speed, vthrust * delta)
		drain += ascend_drain
		_boost_intensity = maxf(_boost_intensity, 0.85)
	elif want_descend:
		velocity.y = move_toward(velocity.y, -descend_speed, vthrust * delta)
	else:
		if on_floor:
			velocity.y = maxf(velocity.y, -0.5)
		else:
			velocity.y = move_toward(velocity.y, -max_fall_speed, gravity * delta)

	# Energy economy.
	if drain > 0.0:
		energy = maxf(0.0, energy - drain * delta)
		if energy <= 0.0:
			_stalled = true
	else:
		energy = minf(max_energy, energy + en_regen * delta)
	energy_changed.emit(energy, max_energy)

	move_and_slide()


func try_quick_boost(dir: Vector3) -> bool:
	if _qb_cooldown > 0.0 or energy < qb_cost or _stalled:
		return false
	energy -= qb_cost
	_qb_cooldown = qb_cooldown_time
	var d := dir
	if d.length() < 0.05:
		d = -global_transform.basis.z # dash forward if no input
	d = d.normalized()
	velocity += d * qb_impulse
	# Hold the resulting horizontal momentum for qb_duration so the dash lasts.
	_qb_active = qb_duration
	_qb_speed = Vector3(velocity.x, 0.0, velocity.z).length()
	_boost_intensity = 1.0
	_spawn_boost_fx(d)
	energy_changed.emit(energy, max_energy)
	return true


func _spawn_boost_fx(dir: Vector3) -> void:
	# Dragon-Ball-style dash: afterimage of the mech + shockwave ring + aura.
	var fx_color := Color(0.6, 0.9, 1.0)
	var mesh: Mesh = _model.mesh if _model != null else null
	var xform: Transform3D = _model.global_transform if _model != null else global_transform
	var d := dir.normalized() if dir.length() > 0.01 else -global_transform.basis.z
	Fx.dash(xform, mesh, d, fx_color)


## Smoothly rotate the visual body (mesh + thruster) to face a world direction.
func face_direction(dir: Vector3, delta: float) -> void:
	var flat := Vector3(dir.x, 0.0, dir.z)
	if flat.length() < 0.05:
		return
	var target_yaw := atan2(-flat.x, -flat.z)
	rotation.y = lerp_angle(rotation.y, target_yaw, clampf(turn_speed * delta, 0.0, 1.0))


# --- Weapons -----------------------------------------------------------------
func _muzzle_world(offset: Vector3) -> Vector3:
	return global_transform * offset


func fire_rifle(aim_point: Vector3) -> void:
	if _rifle_cooldown > 0.0 or not _alive:
		return
	_rifle_cooldown = rifle_interval
	_recoil = 1.0 # kick the body back on each shot
	var origin := _muzzle_world(right_muzzle_offset)
	var dir := (aim_point - origin)
	if dir.length() < 0.01:
		dir = -global_transform.basis.z
	dir = dir.normalized()
	var p := Projectile.new()
	p.setup(self, dir * rifle_speed, rifle_damage, body_color)
	get_tree().current_scene.add_child(p)
	p.global_position = origin
	_muzzle_flash(origin)


func fire_missiles(target: Node3D) -> void:
	if _missile_cooldown > 0.0 or not _alive:
		return
	_missile_cooldown = missile_interval
	_recoil = 1.6 # one big lurch for the whole volley
	var base := _muzzle_world(left_muzzle_offset)
	var fwd := -global_transform.basis.z
	for i in missile_count:
		# Scatter spawn points around the launcher so the swarm bursts outward.
		var origin := base + global_transform.basis * Vector3(randf_range(-2.0, 2.0), randf_range(-0.8, 2.4), randf_range(-1.0, 1.0))
		var m := Missile.new()
		# Burst out in genuinely varied directions (not one forward stream) so the
		# swarm fans wide and then curves in from different angles.
		var rand_dir := Vector3(randf_range(-1.0, 1.0), randf_range(-0.2, 1.0), randf_range(-1.0, 1.0)).normalized()
		var launch := (fwd * 0.5 + rand_dir).normalized() * randf_range(22.0, 42.0)
		m.setup(self, target, missile_damage, launch, body_color)
		# Each missile aims at a slightly different point so they don't all funnel
		# into one line and miss together.
		m.aim_offset = Vector3(randf_range(-2.5, 2.5), randf_range(-1.5, 1.5), randf_range(-2.5, 2.5))
		get_tree().current_scene.add_child(m)
		m.global_position = origin
	_muzzle_flash(_muzzle_world(left_muzzle_offset))


# --- Secondary heavy-ordnance weapons (player wheel, keys 1-5) ---------------
## weapon: 0 Missiles · 1 Cluster · 2 Railgun · 3 Mortar · 4 Flak.
func fire_secondary(aim_point: Vector3, target: Node3D, weapon: int) -> void:
	if not _alive:
		return
	match weapon:
		0:
			fire_missiles(target) # uses its own fast cooldown
		1:
			if _secondary_cooldown > 0.0:
				return
			_secondary_cooldown = 1.0
			_fire_cluster(aim_point)
		2:
			if _secondary_cooldown > 0.0:
				return
			_secondary_cooldown = 1.3
			_fire_railgun(aim_point, target)
		3:
			if _secondary_cooldown > 0.0:
				return
			_secondary_cooldown = 1.2
			_fire_mortar(aim_point, target)
		4:
			if _secondary_cooldown > 0.0:
				return
			_secondary_cooldown = 0.5
			_fire_flak(aim_point)


func _secondary_dir(aim_point: Vector3, origin: Vector3) -> Vector3:
	var dir := aim_point - origin
	if dir.length() < 0.01:
		return -global_transform.basis.z
	return dir.normalized()


func _fire_cluster(aim_point: Vector3) -> void:
	_recoil = 1.4
	var origin := _muzzle_world(left_muzzle_offset)
	var dir := _secondary_dir(aim_point, origin)
	var sh := Shell.new()
	# Lobbed forward; splits into 6 bomblets (150 AoE each) on detonation.
	sh.setup(self, dir * 75.0 + Vector3.UP * 8.0, Vector3(0, -18.0, 0), 1.4, 11.0, 150.0,
		Color(1.0, 0.55, 0.2), 1.2, 6)
	get_tree().current_scene.add_child(sh)
	sh.global_position = origin
	_muzzle_flash(origin)


func _fire_railgun(aim_point: Vector3, target: Node3D) -> void:
	_recoil = 1.8
	var col := Color(0.65, 0.9, 1.0)
	var origin := _muzzle_world(left_muzzle_offset)
	# Extra accurate: lock straight onto the target's center; else use the aim ray.
	var dir: Vector3
	if is_instance_valid(target):
		dir = (target.global_position + Vector3(0, 1.0, 0) - origin).normalized()
	else:
		dir = _secondary_dir(aim_point, origin)

	const MAX_LEN := 3000.0
	const BEAM_RADIUS := 2.5
	const DAMAGE := 700.0

	# Stop the beam at the first wall (world layer 1); mechs don't block it.
	var end_len := MAX_LEN
	var space := get_world_3d().direct_space_state
	var q := PhysicsRayQueryParameters3D.create(origin, origin + dir * MAX_LEN)
	q.collision_mask = 1
	var hit := space.intersect_ray(q)
	if hit:
		end_len = origin.distance_to(hit.position)

	# Damage every mech whose center lies within the beam cylinder (pierces all).
	for m in get_tree().get_nodes_in_group("mechs"):
		if m == self or not (m is Mech) or not (m as Mech).is_alive():
			continue
		var center: Vector3 = (m as Node3D).global_position + Vector3(0, 1.0, 0)
		var along := (center - origin).dot(dir)
		if along < 0.0 or along > end_len:
			continue
		if (center - (origin + dir * along)).length() <= BEAM_RADIUS + 1.4:
			(m as Mech).take_damage(DAMAGE, self)
			Fx.boom(center, col, 0.8, 4.0, 6.0)

	_spawn_beam(origin, dir, end_len, col)
	Fx.flash(origin, Color(0.8, 0.95, 1.0), 7.0, 10.0, 0.12)


func _spawn_beam(origin: Vector3, dir: Vector3, length: float, col: Color) -> void:
	var beam := MeshInstance3D.new()
	var cyl := CylinderMesh.new()
	cyl.top_radius = 0.16
	cyl.bottom_radius = 0.16
	cyl.height = length
	beam.mesh = cyl
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.emission_enabled = true
	mat.emission = col.lightened(0.4)
	mat.emission_energy_multiplier = 8.0
	mat.albedo_color = col
	beam.material_override = mat
	get_tree().current_scene.add_child(beam)
	# Build a basis whose Y axis (the cylinder's length) runs along the beam.
	var up := Vector3.UP if absf(dir.dot(Vector3.UP)) < 0.99 else Vector3.FORWARD
	var bx := dir.cross(up).normalized()
	var bz := bx.cross(dir).normalized()
	var mid := origin + dir * (length * 0.5)
	beam.global_transform = Transform3D(Basis(bx, dir, bz), mid)
	# Fade out quickly, then free.
	var t := beam.create_tween()
	t.tween_property(beam, "scale", Vector3(0.05, 0.05, 1.0), 0.14)
	t.parallel().tween_property(mat, "emission_energy_multiplier", 0.0, 0.14)
	t.tween_callback(beam.queue_free)


func _fire_mortar(aim_point: Vector3, target: Node3D) -> void:
	_recoil = 2.0
	var origin := _muzzle_world(left_muzzle_offset)
	var goal := target.global_position if is_instance_valid(target) else aim_point
	var flat := Vector3(goal.x - origin.x, 0.0, goal.z - origin.z)
	var horiz := flat.normalized() * 58.0 if flat.length() > 0.01 else -global_transform.basis.z * 58.0
	var sh := Shell.new()
	# High arc + big blast; proximity fuse makes it land on a moving target.
	sh.setup(self, horiz + Vector3.UP * 34.0, Vector3(0, -30.0, 0), 5.0, 22.0, 520.0,
		Color(1.0, 0.5, 0.15), 1.7, 0)
	get_tree().current_scene.add_child(sh)
	sh.global_position = origin
	_muzzle_flash(origin)


func _fire_flak(aim_point: Vector3) -> void:
	_recoil = 1.2
	var origin := _muzzle_world(left_muzzle_offset)
	var dir := _secondary_dir(aim_point, origin)
	for i in 8:
		var spread := Vector3(randf_range(-1.0, 1.0), randf_range(-1.0, 1.0), randf_range(-1.0, 1.0)) * 0.17
		var v := (dir + spread).normalized() * randf_range(85.0, 115.0)
		var sh := Shell.new()
		sh.setup(self, v, Vector3.ZERO, 0.85, 6.0, 120.0, Color(1.0, 0.7, 0.2), 0.6, 0)
		get_tree().current_scene.add_child(sh)
		sh.global_position = origin
	_muzzle_flash(origin)


func _muzzle_flash(pos: Vector3) -> void:
	# Pooled flash — the machine gun fires fast, so this must not allocate.
	Fx.flash(pos, body_color.lightened(0.4), 3.0, 6.0, 0.08)


# --- Damage / death ----------------------------------------------------------
func is_alive() -> bool:
	return _alive


func take_damage(amount: float, _from: Node = null) -> void:
	if not _alive:
		return
	if infinite_health:
		# Player is immortal: flash but never lose health.
		return
	health = maxf(0.0, health - amount)
	health_changed.emit(health, max_health)
	took_damage.emit(amount)
	if health <= 0.0:
		die()


func die() -> void:
	if not _alive:
		return
	_alive = false
	spawn_explosion(global_position, 3.0)
	died.emit()


func spawn_explosion(pos: Vector3, scale_mul: float = 1.0) -> void:
	# Pooled big boom for mech death.
	Fx.boom(pos, Color(1.0, 0.6, 0.2), scale_mul, 8.0 * scale_mul, 14.0 * scale_mul)
