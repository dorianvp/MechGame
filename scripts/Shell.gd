extends Area3D

## Explosive ordnance shell — used by the Mortar, Flak Cannon and Cluster Bombs.
## Self-building (no scene). Detonates on contact, on proximity to a non-shooter
## mech, or when its fuse expires. On detonation it either splits into bomblets
## (cluster) or deals area-of-effect damage and spawns a pooled explosion.

var velocity: Vector3 = Vector3.ZERO
var grav: Vector3 = Vector3.ZERO # custom fall accel (named to avoid Area3D.gravity)
var shooter: Node = null
var fuse: float = 3.0
var blast_radius: float = 8.0
var blast_damage: float = 120.0
var cluster_count: int = 0
var mesh_scale: float = 1.0
var _color: Color = Color(1.0, 0.6, 0.2)
var _detonated: bool = false


func setup(_shooter: Node, _velocity: Vector3, _gravity: Vector3, _fuse: float,
		_radius: float, _damage: float, color: Color, scale: float = 1.0, clusters: int = 0) -> void:
	shooter = _shooter
	velocity = _velocity
	grav = _gravity
	fuse = _fuse
	blast_radius = _radius
	blast_damage = _damage
	_color = color
	mesh_scale = scale
	cluster_count = clusters


func _ready() -> void:
	collision_layer = 0
	collision_mask = 0
	set_collision_layer_value(4, true)
	set_collision_mask_value(1, true)
	set_collision_mask_value(2, true)
	set_collision_mask_value(3, true)
	monitoring = true

	var shape := SphereShape3D.new()
	shape.radius = 0.5 * mesh_scale
	var cs := CollisionShape3D.new()
	cs.shape = shape
	add_child(cs)

	var mi := MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = 0.4 * mesh_scale
	sm.height = 0.8 * mesh_scale
	mi.mesh = sm
	var mat := StandardMaterial3D.new()
	mat.albedo_color = _color.darkened(0.3)
	mat.metallic = 0.7
	mat.roughness = 0.4
	mat.emission_enabled = true
	mat.emission = _color
	mat.emission_energy_multiplier = 1.5
	mi.material_override = mat
	add_child(mi)

	body_entered.connect(_on_body_entered)


func _physics_process(delta: float) -> void:
	velocity += grav * delta
	global_position += velocity * delta
	fuse -= delta

	# Proximity fuse: detonate near any enemy mech (not the shooter).
	var prox := blast_radius * 0.6
	for m in get_tree().get_nodes_in_group("mechs"):
		if m == shooter or not (m is Mech) or not (m as Mech).is_alive():
			continue
		if global_position.distance_to((m as Node3D).global_position) < prox:
			_detonate()
			return

	if fuse <= 0.0:
		_detonate()


func _on_body_entered(body: Node) -> void:
	if body == shooter:
		return
	_detonate()


func _detonate() -> void:
	if _detonated:
		return
	_detonated = true

	if cluster_count > 0:
		# Split into scattering bomblets instead of a single blast.
		for i in cluster_count:
			var dir := Vector3(randf_range(-1.0, 1.0), randf_range(0.2, 1.0), randf_range(-1.0, 1.0)).normalized()
			var b = get_script().new() # dynamic: a fresh Shell bomblet
			b.setup(shooter, dir * randf_range(14.0, 26.0), Vector3(0, -22.0, 0),
				randf_range(0.5, 1.1), blast_radius, blast_damage, _color, 0.7, 0)
			get_tree().current_scene.add_child(b)
			b.global_position = global_position
		Fx.flash(global_position, _color, 4.0, 8.0, 0.2)
		queue_free()
		return

	# Area damage to every non-shooter mech inside the blast.
	for m in get_tree().get_nodes_in_group("mechs"):
		if m == shooter or not (m is Mech) or not (m as Mech).is_alive():
			continue
		var d: float = global_position.distance_to((m as Node3D).global_position)
		if d <= blast_radius:
			var falloff: float = clampf(1.0 - d / blast_radius, 0.25, 1.0)
			(m as Mech).take_damage(blast_damage * falloff, shooter)

	Fx.boom(global_position, _color, mesh_scale * (blast_radius / 8.0), 6.0 * mesh_scale, blast_radius * 1.3)
	queue_free()
