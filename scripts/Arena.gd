extends Node3D

## Builds the whole arena at runtime: lighting + sky, ground, cover, the player
## and the AI enemy, and the HUD. Also handles enemy respawn so the duel is
## endless sparring.

const PlayerScene := preload("res://scenes/Player.tscn")
const EnemyScript := preload("res://scripts/Enemy.gd")
const HudScript := preload("res://scripts/HUD.gd")
const GameOverScript := preload("res://scripts/GameOver.gd")

const PLAYER_MODEL := "res://Mech concept/model.obj"
const ENEMY_MODEL := "res://Sentinel Mech/model.obj"
const ARENA_HALF := 2600.0 # ground extends this far in each direction
const BUILDING_RADIUS := 900.0 # buildings only inside this radius; outside = open plains
const PLAYER_SPAWN := Vector3(0, 4, 160)
const SPAWN_CLEARANCE := 130.0 # keep buildings this far from each spawn point
const ENEMY_COUNT := 6 # always keep this many enemies alive
const ENEMY_RING_RADIUS := 360.0 # enemies spawn on a ring around the center
const ENEMY_SPAWN_Y := 45.0

var player: Mech
var enemies: Array[Mech] = []
var _ended: bool = false
var hud: Node


func _ready() -> void:
	Engine.time_scale = 1.0 # reset after a slow-mo restart
	_build_environment()
	_build_ground()
	_build_cover()
	_spawn_player()
	_spawn_enemies()
	_build_hud()


func _build_environment() -> void:
	var we := WorldEnvironment.new()
	var env := Environment.new()

	# --- Sky: real golden-hour HDRI (falls back to a warm procedural sky) -----
	env.background_mode = Environment.BG_SKY
	var sky := Sky.new()
	if Look.hdri != null:
		var pm := PanoramaSkyMaterial.new()
		pm.panorama = Look.hdri
		pm.energy_multiplier = 1.0
		sky.sky_material = pm
	else:
		var sm := ProceduralSkyMaterial.new()
		sm.sky_top_color = Color(0.30, 0.42, 0.62)
		sm.sky_horizon_color = Color(0.95, 0.66, 0.42)
		sm.ground_bottom_color = Color(0.18, 0.13, 0.10)
		sm.ground_horizon_color = Color(0.70, 0.50, 0.35)
		sm.sun_angle_max = 8.0
		sky.sky_material = sm
	env.sky = sky
	sky.radiance_size = Sky.RADIANCE_SIZE_256

	# Image-based lighting from the sky (ambient + reflections).
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 1.0
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY

	# --- Tonemap / exposure ---------------------------------------------------
	env.tonemap_mode = Environment.TONE_MAPPER_AGX
	env.tonemap_white = 6.0
	var cam_attr := CameraAttributesPractical.new()
	cam_attr.auto_exposure_enabled = true
	cam_attr.auto_exposure_scale = 0.4
	we.camera_attributes = cam_attr

	# --- Max-fidelity post stack ---------------------------------------------
	env.sdfgi_enabled = true # real-time GI bounce from the warm sun
	env.sdfgi_cascades = 4
	env.sdfgi_min_cell_size = 0.4
	env.ssao_enabled = true
	env.ssao_radius = 2.0
	env.ssao_intensity = 2.5
	env.ssil_enabled = true
	env.ssr_enabled = true
	env.ssr_max_steps = 48

	# Atmospheric volumetric fog → haze + god-rays from the low sun.
	env.volumetric_fog_enabled = true
	env.volumetric_fog_density = 0.0006 # minimal haze
	env.volumetric_fog_albedo = Color(0.9, 0.7, 0.55)
	env.volumetric_fog_emission = Color(0.0, 0.0, 0.0)
	env.volumetric_fog_gi_inject = 0.0 # no god-rays / light shafts
	env.volumetric_fog_length = 512.0

	# Subtle HDR bloom — only genuinely bright things (sun, thrusters, fire).
	env.glow_enabled = true
	env.glow_intensity = 0.5
	env.glow_bloom = 0.05
	env.glow_hdr_threshold = 1.1

	we.environment = env
	add_child(we)

	# --- Low golden sun -------------------------------------------------------
	var sun := DirectionalLight3D.new()
	sun.rotation = Vector3(deg_to_rad(-14.0), deg_to_rad(35.0), 0.0)
	sun.light_color = Color(1.0, 0.78, 0.52)
	sun.light_energy = 2.6
	sun.light_angular_distance = 1.2 # soft penumbra
	sun.shadow_enabled = true
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	sun.directional_shadow_max_distance = 600.0
	sun.shadow_blur = 1.5
	sun.sky_mode = DirectionalLight3D.SKY_MODE_LIGHT_ONLY
	add_child(sun)


func _build_ground() -> void:
	var body := StaticBody3D.new()
	body.name = "Ground"
	add_child(body)

	var col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(ARENA_HALF * 2.0, 2.0, ARENA_HALF * 2.0)
	col.shape = box
	col.position = Vector3(0, -1.0, 0)
	body.add_child(col)

	var mi := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(ARENA_HALF * 2.0, ARENA_HALF * 2.0)
	# More subdivisions so triplanar/normal detail and SDFGI read across the plane.
	plane.subdivide_width = 16
	plane.subdivide_depth = 16
	mi.mesh = plane
	# Realistic rocky-terrain PBR (triplanar — no UVs needed). The neon grid is
	# gone; the surrounding terrain is just real ground now.
	mi.material_override = Look.ground_mat
	body.add_child(mi)


func _build_cover() -> void:
	# Tall structures scattered across the whole arena (golden-angle spiral for
	# an even spread) — cover and landmarks to maneuver around in the big space.
	var count := 80
	var golden := 2.399963229728653 # golden angle (radians)
	for i in count:
		var angle := float(i) * golden
		# Densest near the center, thinning out, and stopping at BUILDING_RADIUS
		# so the surrounding terrain opens into empty plains.
		var radius := 90.0 + sqrt(float(i) / float(count)) * (BUILDING_RADIUS - 120.0)
		var h := 30.0 + float(i % 6) * 28.0
		var w := 18.0 + float((i + 2) % 5) * 14.0
		var pos := Vector3(cos(angle) * radius, h * 0.5, sin(angle) * radius)
		# Keep spawn points clear so no mech spawns inside a building.
		if _spawn_blocked(Vector2(pos.x, pos.z)):
			continue
		var body := StaticBody3D.new()
		body.add_to_group("cover") # enemies use these to hide
		add_child(body)
		body.position = pos
		var col := CollisionShape3D.new()
		var shape := BoxShape3D.new()
		shape.size = Vector3(w, h, w)
		col.shape = shape
		body.add_child(col)
		var mi := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = Vector3(w, h, w)
		mi.mesh = bm
		# Realistic concrete (shared triplanar PBR material — the neon glow is gone).
		mi.material_override = Look.building_mat
		body.add_child(mi)


func _spawn_player() -> void:
	# Instanced from the editable scene (model, camera, collision, thrusters are
	# defined in scenes/Player.tscn; the scripts just configure/animate them).
	player = PlayerScene.instantiate() as Mech
	player.position = PLAYER_SPAWN
	add_child(player)
	player.died.connect(_on_player_died)


func _enemy_spawn_point(i: int) -> Vector3:
	var ang := TAU * float(i) / float(ENEMY_COUNT)
	return Vector3(cos(ang) * ENEMY_RING_RADIUS, ENEMY_SPAWN_Y, sin(ang) * ENEMY_RING_RADIUS)


func _spawn_blocked(flat: Vector2) -> bool:
	if flat.distance_to(Vector2(PLAYER_SPAWN.x, PLAYER_SPAWN.z)) < SPAWN_CLEARANCE:
		return true
	for i in ENEMY_COUNT:
		var p := _enemy_spawn_point(i)
		if flat.distance_to(Vector2(p.x, p.z)) < SPAWN_CLEARANCE:
			return true
	return false


func _spawn_enemies() -> void:
	for i in ENEMY_COUNT:
		enemies.append(_make_enemy(i))


func _make_enemy(i: int) -> Mech:
	var e: Mech = EnemyScript.new()
	e.name = "Enemy%d" % i
	e.model_path = ENEMY_MODEL
	e.display_name = "SENTINEL-%d" % (i + 1)
	e.body_color = Color(1.0, 0.45, 0.55)
	e.mesh_scale = 1.6
	# Spread personalities across the roster (each enemy a distinct archetype).
	e.set("archetype", i % EnemyScript.ARCHETYPES)
	e.position = _enemy_spawn_point(i)
	add_child(e)
	e.died.connect(_on_enemy_died.bind(e))
	return e


func _build_hud() -> void:
	hud = HudScript.new()
	hud.name = "HUD"
	add_child(hud)
	hud.set_player(player)


func _on_enemy_died(_e: Mech) -> void:
	# No respawns — clearing all six is victory.
	if _ended:
		return
	for m in enemies:
		if is_instance_valid(m) and m.is_alive():
			return # still some left
	_end_level(true)


func _on_player_died() -> void:
	_end_level(false)


func _end_level(win: bool) -> void:
	if _ended:
		return
	_ended = true
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	Engine.time_scale = 0.25 # slow motion instead of a hard freeze
	var over = GameOverScript.new()
	add_child(over)
	over.show_result(win)
