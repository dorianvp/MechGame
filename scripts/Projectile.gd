extends Area3D

## Rifle round — straight-line energy bolt. Built entirely in code so no scene
## file is needed; spawn with Projectile.new(), call setup(), then add_child.

var velocity: Vector3 = Vector3.ZERO
var damage: float = 20.0
var shooter: Node = null
var pierce: bool = false # railgun: pass through mechs instead of despawning
var _hit: Dictionary = {} # mech instance ids already damaged (avoid re-hitting)
var _life: float = 5.0


func setup(_shooter: Node, _velocity: Vector3, _damage: float, color: Color, _pierce: bool = false) -> void:
	shooter = _shooter
	velocity = _velocity
	damage = _damage
	_color = color
	pierce = _pierce


var _color: Color = Color(0.6, 0.8, 1.0)


func _ready() -> void:
	# Layer 4 (projectile); detect world(1) + player(2) + enemy(3).
	collision_layer = 0
	collision_mask = 0
	set_collision_layer_value(4, true)
	set_collision_mask_value(1, true)
	set_collision_mask_value(2, true)
	set_collision_mask_value(3, true)
	monitoring = true

	var shape := SphereShape3D.new()
	shape.radius = 0.35
	var cs := CollisionShape3D.new()
	cs.shape = shape
	add_child(cs)

	var mi := MeshInstance3D.new()
	var cap := CapsuleMesh.new()
	cap.radius = 0.18
	cap.height = 1.4
	mi.mesh = cap
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.emission_enabled = true
	mat.emission = _color.lightened(0.5)
	mat.emission_energy_multiplier = 5.0
	mat.albedo_color = _color
	mi.material_override = mat
	# Point the capsule along travel direction (capsule long axis is +Y).
	if velocity.length() > 0.01:
		mi.rotation.x = deg_to_rad(90.0)
	add_child(mi)

	# Orient whole bolt toward travel direction.
	if velocity.length() > 0.01:
		var ldir := velocity.normalized()
		var up := Vector3.UP if absf(ldir.dot(Vector3.UP)) < 0.99 else Vector3.FORWARD
		look_at_from_position(global_position, global_position + ldir, up)

	body_entered.connect(_on_body_entered)


func _physics_process(delta: float) -> void:
	global_position += velocity * delta
	_life -= delta
	if _life <= 0.0:
		queue_free()


func _on_body_entered(body: Node) -> void:
	if body == shooter:
		return
	if body is Mech:
		var id := body.get_instance_id()
		if _hit.has(id):
			return # already damaged this mech (piercing)
		_hit[id] = true
		(body as Mech).take_damage(damage, shooter)
		if pierce:
			return # keep flying through
	_impact()


func _impact() -> void:
	if is_queued_for_deletion():
		return
	# Pooled spark flash (no per-impact allocation).
	Fx.flash(global_position, _color.lightened(0.4), 2.5, 4.0, 0.12)
	queue_free()
