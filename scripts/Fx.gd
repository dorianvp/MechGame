extends Node

## Pooled transient FX singleton (autoload "Fx").
##
## Instead of every missile/bullet/explosion allocating its own GPUParticles3D
## and OmniLight3D (which floods the GPU and times out the Metal fence under
## heavy spam), we pre-create a small fixed pool of burst emitters and flash
## lights and reuse them round-robin. Cost is constant no matter how many FX are
## requested per frame.

const BURST_POOL := 16
const LIGHT_POOL := 16
const SMOKE_POOL := 12
const MAX_GHOSTS := 10 # cap on simultaneous dash afterimages

# Glowing fading silhouette (the Dragon-Ball afterimage). Bright fresnel rim,
# additive, fades out via `fade` (1 → 0).
const GHOST_SHADER := """
shader_type spatial;
render_mode unshaded, blend_add, cull_disabled, depth_draw_never;
uniform vec3 ghost_color : source_color = vec3(0.5, 0.85, 1.0);
uniform float fade = 1.0;
void fragment() {
	float fres = pow(1.0 - abs(dot(normalize(NORMAL), normalize(VIEW))), 2.5);
	float glow = (0.3 + fres * 1.8) * fade;
	ALBEDO = ghost_color * 2.2;
	ALPHA = clamp(glow, 0.0, 1.0);
}
"""

# Expanding ring shockwave on a quad (scaled up by a tween). Additive annulus.
const SHOCK_SHADER := """
shader_type spatial;
render_mode unshaded, blend_add, cull_disabled, depth_draw_never;
uniform vec3 ring_color : source_color = vec3(0.6, 0.9, 1.0);
uniform float fade = 1.0;
void fragment() {
	float d = length(UV - vec2(0.5)) * 2.0;
	float ring = smoothstep(0.55, 0.80, d) - smoothstep(0.84, 0.99, d);
	ALBEDO = ring_color * 2.6;
	ALPHA = clamp(ring, 0.0, 1.0) * fade;
}
"""

var _bursts: Array[GPUParticles3D] = []
var _burst_idx: int = 0
var _smokes: Array[GPUParticles3D] = []
var _smoke_idx: int = 0
var _lights: Array[OmniLight3D] = []
var _light_tweens: Array[Tween] = []
var _light_idx: int = 0
var _ghost_shader: Shader
var _shock_shader: Shader
var _ghosts: int = 0


func _ready() -> void:
	# Persist across the scene (autoloads already do) and build the pools.
	for i in BURST_POOL:
		_bursts.append(_make_burst())
	for i in SMOKE_POOL:
		_smokes.append(_make_smoke())
	for i in LIGHT_POOL:
		var l := OmniLight3D.new()
		l.light_energy = 0.0
		l.omni_range = 8.0
		add_child(l)
		_lights.append(l)
		_light_tweens.append(null)
	_ghost_shader = Shader.new()
	_ghost_shader.code = GHOST_SHADER
	_shock_shader = Shader.new()
	_shock_shader.code = SHOCK_SHADER


func _gradient(c0: Color, c1: Color, c2: Color) -> GradientTexture1D:
	var g := Gradient.new()
	g.offsets = PackedFloat32Array([0.0, 0.5, 1.0])
	g.colors = PackedColorArray([c0, c1, c2])
	var gt := GradientTexture1D.new()
	gt.gradient = g
	return gt


func _make_burst() -> GPUParticles3D:
	# Hot fireball: bright HDR core fading to dark embers, buoyant then falling.
	var p := GPUParticles3D.new()
	p.amount = 20
	p.lifetime = 0.7
	p.one_shot = true
	p.explosiveness = 0.92
	p.emitting = false
	p.local_coords = false
	var pm := ParticleProcessMaterial.new()
	pm.direction = Vector3(0, 1, 0)
	pm.spread = 180.0
	pm.initial_velocity_min = 6.0
	pm.initial_velocity_max = 18.0
	pm.gravity = Vector3(0, -3.0, 0)
	pm.damping_min = 4.0
	pm.damping_max = 9.0
	pm.scale_min = 0.4
	pm.scale_max = 1.3
	pm.color_ramp = _gradient(Color(1.6, 1.3, 0.6), Color(1.2, 0.4, 0.1), Color(0.15, 0.06, 0.04))
	p.process_material = pm
	var dm := StandardMaterial3D.new()
	dm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	dm.emission_enabled = true
	dm.emission = Color(1.0, 0.6, 0.25)
	dm.emission_energy_multiplier = 5.0 # HDR so it blooms
	dm.albedo_color = Color(1.0, 0.6, 0.25)
	dm.vertex_color_use_as_albedo = true
	var s := SphereMesh.new()
	s.radius = 0.34
	s.height = 0.68
	p.draw_pass_1 = s
	p.material_override = dm
	add_child(p)
	return p


func _make_smoke() -> GPUParticles3D:
	# Dark, lit smoke that billows upward and dissipates (alpha fade via ramp).
	var p := GPUParticles3D.new()
	p.amount = 16
	p.lifetime = 2.0
	p.one_shot = true
	p.explosiveness = 0.55
	p.emitting = false
	p.local_coords = false
	var pm := ParticleProcessMaterial.new()
	pm.direction = Vector3(0, 1, 0)
	pm.spread = 55.0
	pm.initial_velocity_min = 2.0
	pm.initial_velocity_max = 7.0
	pm.gravity = Vector3(0, 1.5, 0) # buoyant rise
	pm.damping_min = 1.0
	pm.damping_max = 3.0
	pm.scale_min = 1.6
	pm.scale_max = 4.0
	pm.color_ramp = _gradient(
		Color(0.32, 0.28, 0.25, 0.55), Color(0.16, 0.15, 0.14, 0.4), Color(0.1, 0.1, 0.1, 0.0))
	p.process_material = pm
	var dm := StandardMaterial3D.new()
	dm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	dm.albedo_color = Color(1, 1, 1, 1)
	dm.vertex_color_use_as_albedo = true
	dm.roughness = 1.0
	var s := SphereMesh.new()
	s.radius = 0.6
	s.height = 1.2
	p.draw_pass_1 = s
	p.material_override = dm
	add_child(p)
	return p


## Fire a one-shot smoke puff at a world position (pooled).
func smoke(pos: Vector3, scale: float = 1.0) -> void:
	var p := _smokes[_smoke_idx]
	_smoke_idx = (_smoke_idx + 1) % _smokes.size()
	p.global_position = pos
	var pm := p.process_material as ParticleProcessMaterial
	pm.scale_min = 1.6 * scale
	pm.scale_max = 4.0 * scale
	p.restart()
	p.emitting = true


## Fire a one-shot particle burst at a world position. `color` tints it,
## `scale` grows the spread/size. Reuses a pooled emitter (no allocation).
func burst(pos: Vector3, color: Color = Color(1.0, 0.55, 0.18), scale: float = 1.0) -> void:
	var p := _bursts[_burst_idx]
	_burst_idx = (_burst_idx + 1) % _bursts.size()
	p.global_position = pos
	# Retint / resize this firing via the shared materials.
	var pm := p.process_material as ParticleProcessMaterial
	pm.initial_velocity_min = 5.0 * scale
	pm.initial_velocity_max = 14.0 * scale
	pm.scale_min = 0.3 * scale
	pm.scale_max = 1.0 * scale
	var dm := p.material_override as StandardMaterial3D
	dm.emission = color
	dm.albedo_color = color
	p.restart()
	p.emitting = true


## Flash a pooled light at a world position that fades out over `time`.
func flash(pos: Vector3, color: Color, energy: float = 4.0, rng: float = 8.0, time: float = 0.25) -> void:
	var i := _light_idx
	_light_idx = (_light_idx + 1) % _lights.size()
	var l := _lights[i]
	if _light_tweens[i] != null and _light_tweens[i].is_valid():
		_light_tweens[i].kill()
	l.global_position = pos
	l.light_color = color
	l.omni_range = rng
	l.light_energy = energy
	var t := create_tween()
	t.tween_property(l, "light_energy", 0.0, time)
	_light_tweens[i] = t


## Full explosion: fireball + rising smoke + a warm flash (all pooled).
func boom(pos: Vector3, color: Color, scale: float = 1.0, light_energy: float = 5.0, rng: float = 9.0) -> void:
	burst(pos, color, scale)
	smoke(pos, scale)
	flash(pos, Color(1.0, 0.6, 0.3), light_energy, rng, 0.35)


## Dragon-Ball-style dash burst: a glowing afterimage of the mech, an expanding
## shockwave ring punched along the dash, an energy spark burst and a flash.
func dash(xform: Transform3D, mesh: Mesh, dir: Vector3, color: Color) -> void:
	burst(xform.origin, color, 1.4)
	flash(xform.origin, color, 5.0, 13.0, 0.3)
	_spawn_shock(xform.origin, dir, color)
	if mesh != null and _ghosts < MAX_GHOSTS:
		_spawn_ghost(xform, mesh, color)


func _spawn_ghost(xform: Transform3D, mesh: Mesh, color: Color) -> void:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var mat := ShaderMaterial.new()
	mat.shader = _ghost_shader
	mat.set_shader_parameter("ghost_color", color)
	mat.set_shader_parameter("fade", 1.0)
	mi.material_override = mat
	get_tree().current_scene.add_child(mi)
	mi.global_transform = xform
	_ghosts += 1
	var t := mi.create_tween()
	t.tween_method(func(v: float): mat.set_shader_parameter("fade", v), 1.0, 0.0, 0.4)
	t.tween_callback(_free_ghost.bind(mi))


func _free_ghost(mi: MeshInstance3D) -> void:
	_ghosts = maxi(0, _ghosts - 1)
	if is_instance_valid(mi):
		mi.queue_free()


## Landing impact: a flat dust ring + dust puff + a little debris.
func land(pos: Vector3, scale: float = 1.0) -> void:
	var dust := Color(0.72, 0.62, 0.5)
	_spawn_shock(pos, Vector3.UP, dust) # horizontal ground ring
	smoke(pos, scale)
	burst(pos, dust, scale * 0.6)


func _spawn_shock(origin: Vector3, dir: Vector3, color: Color) -> void:
	var mi := MeshInstance3D.new()
	var quad := QuadMesh.new()
	quad.size = Vector2(2.0, 2.0)
	mi.mesh = quad
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var mat := ShaderMaterial.new()
	mat.shader = _shock_shader
	mat.set_shader_parameter("ring_color", color)
	mat.set_shader_parameter("fade", 1.0)
	mi.material_override = mat
	get_tree().current_scene.add_child(mi)
	# Face the ring perpendicular to the dash direction (you burst through it).
	var d := dir if dir.length() > 0.01 else Vector3.FORWARD
	var up := Vector3.UP if absf(d.dot(Vector3.UP)) < 0.99 else Vector3.FORWARD
	mi.look_at_from_position(origin, origin + d, up)
	mi.scale = Vector3.ONE
	var t := mi.create_tween()
	t.set_parallel(true)
	t.tween_property(mi, "scale", Vector3.ONE * 14.0, 0.45)
	t.tween_method(func(v: float): mat.set_shader_parameter("fade", v), 1.0, 0.0, 0.45)
	t.chain().tween_callback(mi.queue_free)
