extends CanvasLayer

## In-game HUD: energy (EN) gauge, boost-ready light, target health bar,
## lock-on reticle + off-screen target arrow, crosshair and a speed/altitude
## readout. Built entirely in code and driven by polling the player each frame.

const ACCENT := Color(0.45, 0.85, 1.0)
const WARN := Color(1.0, 0.35, 0.35)
const ENEMY_COL := Color(1.0, 0.45, 0.55)
const WEAPON_NAMES := ["MISSILES", "CLUSTER", "RAILGUN", "MORTAR", "FLAK"]
const MinimapScript := preload("res://scripts/Minimap.gd")

const VIGNETTE_SHADER := """
shader_type canvas_item;
uniform float intensity = 0.0;
void fragment() {
	float v = smoothstep(0.25, 0.72, length(UV - vec2(0.5)) * 1.3);
	COLOR = vec4(0.95, 0.06, 0.06, v * intensity);
}
"""

const SPEEDLINES_SHADER := """
shader_type canvas_item;
uniform float intensity = 0.0;
void fragment() {
	vec2 d = UV - vec2(0.5);
	float ang = atan(d.y, d.x);
	float r = length(d);
	float lines = pow(abs(sin(ang * 80.0 + sin(TIME * 9.0 + r * 22.0) * 2.0)), 20.0);
	float edge = smoothstep(0.30, 0.5, r);
	COLOR = vec4(1.0, 1.0, 1.0, lines * edge * intensity * 0.22);
}
"""

var player: Mech = null
var _minimap: Control = null
var _vignette: ColorRect = null
var _speedlines: ColorRect = null
var _dmg_flash: float = 0.0

var _root: Control
var _en_fill: ColorRect
var _en_label: Label
var _boost_light: ColorRect
var _hp_panel: Control
var _hp_fill: ColorRect
var _hp_name: Label
var _crosshair: Control
var _reticle: Panel
var _arrow: Label
var _readout: Label
var _hint: Label
var _weapon_items: Array[Label] = []
var _player_hp_fill: ColorRect
var _player_hp_label: Label
var _enemies_label: Label


func _ready() -> void:
	_root = Control.new()
	_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_root)
	_build_overlays()
	_build_energy()
	_build_target_health()
	_build_crosshair()
	_build_reticle()
	_build_readout()
	_build_weapons()
	_build_minimap()
	_build_hints()


func _build_minimap() -> void:
	_minimap = MinimapScript.new()
	_minimap.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	_minimap.offset_left = -568
	_minimap.offset_right = -28
	_minimap.offset_top = 28
	_minimap.offset_bottom = 568 # 540x540 radar, top-right
	_minimap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(_minimap)


func _build_weapons() -> void:
	var hbox := HBoxContainer.new()
	hbox.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	hbox.alignment = BoxContainer.ALIGNMENT_CENTER
	hbox.add_theme_constant_override("separation", 16)
	hbox.offset_top = -120
	hbox.offset_bottom = -98
	hbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(hbox)
	for i in WEAPON_NAMES.size():
		var l := Label.new()
		l.text = "%d %s" % [i + 1, WEAPON_NAMES[i]]
		l.add_theme_font_size_override("font_size", 15)
		l.add_theme_color_override("font_color", Color(0.5, 0.5, 0.55))
		hbox.add_child(l)
		_weapon_items.append(l)


func _build_overlays() -> void:
	# Full-screen shader overlays (behind the widgets): speed lines + damage red.
	_speedlines = _shader_rect(SPEEDLINES_SHADER)
	_root.add_child(_speedlines)
	_vignette = _shader_rect(VIGNETTE_SHADER)
	_root.add_child(_vignette)


func _shader_rect(code: String) -> ColorRect:
	var rect := ColorRect.new()
	rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var sh := Shader.new()
	sh.code = code
	var mat := ShaderMaterial.new()
	mat.shader = sh
	rect.material = mat
	return rect


func set_player(p: Mech) -> void:
	player = p
	if _minimap:
		_minimap.set("player", p)
	if is_instance_valid(p):
		p.took_damage.connect(_on_player_damaged)


func _on_player_damaged(amount: float) -> void:
	_dmg_flash = minf(_dmg_flash + clampf(amount / 150.0, 0.18, 0.9), 1.0)


# --- Builders ----------------------------------------------------------------
func _panel_style(border: Color, bg_a: float = 0.35) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = Color(0, 0, 0, bg_a)
	s.border_color = border
	s.set_border_width_all(2)
	s.set_corner_radius_all(3)
	return s


func _build_energy() -> void:
	var box := Panel.new()
	box.add_theme_stylebox_override("panel", _panel_style(ACCENT))
	box.position = Vector2(28, -64)
	box.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	box.size = Vector2(320, 26)
	box.offset_top = -64
	box.offset_left = 28
	box.offset_right = 28 + 320
	box.offset_bottom = -38
	_root.add_child(box)

	_en_fill = ColorRect.new()
	_en_fill.color = ACCENT
	_en_fill.position = Vector2(3, 3)
	_en_fill.size = Vector2(314, 20)
	box.add_child(_en_fill)

	_en_label = Label.new()
	_en_label.text = "EN"
	_en_label.add_theme_color_override("font_color", Color.WHITE)
	_en_label.add_theme_font_size_override("font_size", 14)
	_en_label.position = Vector2(8, 2)
	box.add_child(_en_label)

	_boost_light = ColorRect.new()
	_boost_light.color = ACCENT
	_boost_light.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	_boost_light.offset_left = 356
	_boost_light.offset_right = 356 + 14
	_boost_light.offset_top = -60
	_boost_light.offset_bottom = -42
	_root.add_child(_boost_light)


func _build_target_health() -> void:
	_hp_panel = Panel.new()
	(_hp_panel as Panel).add_theme_stylebox_override("panel", _panel_style(ENEMY_COL))
	_hp_panel.set_anchors_preset(Control.PRESET_CENTER_TOP)
	_hp_panel.offset_left = -200
	_hp_panel.offset_right = 200
	_hp_panel.offset_top = 28
	_hp_panel.offset_bottom = 54
	_root.add_child(_hp_panel)

	_hp_fill = ColorRect.new()
	_hp_fill.color = ENEMY_COL
	_hp_fill.position = Vector2(3, 3)
	_hp_fill.size = Vector2(394, 20)
	_hp_panel.add_child(_hp_fill)

	_hp_name = Label.new()
	_hp_name.add_theme_color_override("font_color", Color.WHITE)
	_hp_name.add_theme_font_size_override("font_size", 14)
	_hp_name.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_hp_name.set_anchors_preset(Control.PRESET_TOP_WIDE)
	_hp_name.position = Vector2(0, 3)
	_hp_panel.add_child(_hp_name)
	_hp_panel.visible = false


func _build_crosshair() -> void:
	_crosshair = Control.new()
	_crosshair.set_anchors_preset(Control.PRESET_CENTER)
	_root.add_child(_crosshair)
	for r in [
		Rect2(-10, -1, 8, 2), Rect2(2, -1, 8, 2),
		Rect2(-1, -10, 2, 8), Rect2(-1, 2, 2, 8),
	]:
		var c := ColorRect.new()
		c.color = Color(1, 1, 1, 0.7)
		c.position = r.position
		c.size = r.size
		_crosshair.add_child(c)


func _build_reticle() -> void:
	_reticle = Panel.new()
	var s := StyleBoxFlat.new()
	s.bg_color = Color(0, 0, 0, 0)
	s.draw_center = false
	s.border_color = WARN
	s.set_border_width_all(3)
	_reticle.add_theme_stylebox_override("panel", s)
	_reticle.size = Vector2(72, 72)
	_reticle.visible = false
	_root.add_child(_reticle)

	_arrow = Label.new()
	_arrow.text = "▲"
	_arrow.add_theme_color_override("font_color", WARN)
	_arrow.add_theme_font_size_override("font_size", 28)
	_arrow.visible = false
	_root.add_child(_arrow)


func _build_readout() -> void:
	_readout = Label.new()
	_readout.add_theme_color_override("font_color", ACCENT)
	_readout.add_theme_font_size_override("font_size", 16)
	_readout.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	_readout.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_readout.offset_left = -260
	_readout.offset_right = -24
	_readout.offset_top = -78
	_readout.offset_bottom = -24
	_root.add_child(_readout)

	# Player health bar (above the EN gauge).
	var hp_box := Panel.new()
	hp_box.add_theme_stylebox_override("panel", _panel_style(Color(0.5, 1.0, 0.6)))
	hp_box.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	hp_box.offset_left = 28
	hp_box.offset_right = 28 + 320
	hp_box.offset_top = -98
	hp_box.offset_bottom = -72
	_root.add_child(hp_box)

	_player_hp_fill = ColorRect.new()
	_player_hp_fill.color = Color(0.4, 1.0, 0.5)
	_player_hp_fill.position = Vector2(3, 3)
	_player_hp_fill.size = Vector2(314, 20)
	hp_box.add_child(_player_hp_fill)

	_player_hp_label = Label.new()
	_player_hp_label.add_theme_color_override("font_color", Color.WHITE)
	_player_hp_label.add_theme_font_size_override("font_size", 13)
	_player_hp_label.position = Vector2(8, 4)
	hp_box.add_child(_player_hp_label)

	# Enemies-remaining counter (top-left).
	_enemies_label = Label.new()
	_enemies_label.add_theme_color_override("font_color", ENEMY_COL)
	_enemies_label.add_theme_font_size_override("font_size", 20)
	_enemies_label.set_anchors_preset(Control.PRESET_TOP_LEFT)
	_enemies_label.offset_left = 28
	_enemies_label.offset_top = 24
	_root.add_child(_enemies_label)


func _build_hints() -> void:
	_hint = Label.new()
	_hint.text = "WASD move  ·  Mouse aim  ·  Space ascend  ·  Ctrl descend  ·  Shift Quick-Boost  ·  Alt Overed-Boost  ·  LMB rifle  ·  RMB missiles  ·  Tab lock-on  ·  Q switch"
	_hint.add_theme_color_override("font_color", Color(1, 1, 1, 0.5))
	_hint.add_theme_font_size_override("font_size", 13)
	_hint.set_anchors_preset(Control.PRESET_TOP_WIDE)
	_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_hint.offset_top = 6
	_root.add_child(_hint)


# --- Per-frame update --------------------------------------------------------
func _process(delta: float) -> void:
	if not is_instance_valid(player):
		return
	_update_energy()
	_update_target()
	_update_weapons()
	_update_player_hp()
	_update_enemies()
	_update_overlays(delta)


func _update_overlays(delta: float) -> void:
	_dmg_flash = maxf(0.0, _dmg_flash - delta * 1.6)
	# Persistent pulsing red when health is low, plus the damage flash.
	var ratio: float = clampf(player.health / player.max_health, 0.0, 1.0)
	var low := 0.0
	if ratio < 0.3:
		low = (0.3 - ratio) / 0.3 * (0.35 + 0.15 * sin(float(Time.get_ticks_msec()) * 0.008))
	_vignette.material.set_shader_parameter("intensity", maxf(_dmg_flash, low))

	var spd: float = Vector3(player.velocity.x, 0.0, player.velocity.z).length()
	_speedlines.material.set_shader_parameter("intensity", clampf((spd - 55.0) / 90.0, 0.0, 0.8))


func _update_player_hp() -> void:
	var ratio: float = clampf(player.health / player.max_health, 0.0, 1.0)
	_player_hp_fill.size.x = 314.0 * ratio
	# Green → amber → red as health drops.
	var col := Color(0.4, 1.0, 0.5)
	if ratio < 0.3:
		col = Color(1.0, 0.3, 0.3)
	elif ratio < 0.6:
		col = Color(1.0, 0.8, 0.3)
	_player_hp_fill.color = col
	_player_hp_label.text = "ARMOR  %d / %d" % [int(ceil(player.health)), int(player.max_health)]


func _update_enemies() -> void:
	var n := 0
	for e in get_tree().get_nodes_in_group("enemy"):
		if e is Mech and (e as Mech).is_alive():
			n += 1
	_enemies_label.text = "ENEMIES  %d / %d" % [n, get_tree().get_nodes_in_group("enemy").size()]


func _update_weapons() -> void:
	var active: int = player.get("secondary_weapon")
	var ready: bool = player.get("_secondary_cooldown") <= 0.0
	for i in _weapon_items.size():
		var l := _weapon_items[i]
		if i == active:
			l.add_theme_color_override("font_color", ACCENT if ready else WARN)
			l.text = "▸%d %s" % [i + 1, WEAPON_NAMES[i]]
		else:
			l.add_theme_color_override("font_color", Color(0.5, 0.5, 0.55))
			l.text = "%d %s" % [i + 1, WEAPON_NAMES[i]]


func _update_energy() -> void:
	var ratio: float = clampf(player.energy / player.max_energy, 0.0, 1.0)
	_en_fill.size.x = 314.0 * ratio
	var stalled: bool = player.get("_stalled")
	_en_fill.color = WARN if stalled else ACCENT
	var qb_ready: bool = player.get("_qb_cooldown") <= 0.0 and not stalled and player.energy >= player.qb_cost
	_boost_light.color = ACCENT if qb_ready else Color(0.25, 0.25, 0.3)


func _update_target() -> void:
	var cam: Camera3D = player.get("camera")
	var target: Node3D = player.get("current_target")
	var locked: bool = player.get("locked")

	# Speed / altitude readout.
	var spd: float = Vector3(player.velocity.x, 0, player.velocity.z).length()
	_readout.text = "SPD %4.0f\nALT %5.1f\nVSP %+5.1f" % [spd, player.global_position.y, player.velocity.y]

	if not locked or not is_instance_valid(target) or cam == null:
		_reticle.visible = false
		_arrow.visible = false
		_hp_panel.visible = false
		return

	# Target health bar.
	_hp_panel.visible = true
	if target is Mech:
		var tm := target as Mech
		_hp_name.text = "%s   %d%%" % [tm.display_name, int(round(100.0 * tm.health / tm.max_health))]
		_hp_fill.size.x = 394.0 * clampf(tm.health / tm.max_health, 0.0, 1.0)

	# Reticle / off-screen arrow.
	var world: Vector3 = target.global_position + Vector3(0, 1.0, 0)
	var behind: bool = cam.is_position_behind(world)
	var vp: Vector2 = _root.size
	if behind:
		_reticle.visible = false
		_show_arrow(cam, world, vp, true)
	else:
		var sp: Vector2 = cam.unproject_position(world)
		if sp.x < 0 or sp.y < 0 or sp.x > vp.x or sp.y > vp.y:
			_reticle.visible = false
			_show_arrow(cam, world, vp, false, sp)
		else:
			_arrow.visible = false
			_reticle.visible = true
			_reticle.position = sp - _reticle.size * 0.5


func _show_arrow(cam: Camera3D, world: Vector3, vp: Vector2, behind: bool, sp: Vector2 = Vector2.ZERO) -> void:
	var center := vp * 0.5
	var dir: Vector2
	if behind:
		# Project direction onto screen plane via camera basis.
		var local: Vector3 = cam.global_transform.affine_inverse() * world
		dir = Vector2(local.x, local.y * -1.0)
		if dir.length() < 0.01:
			dir = Vector2(0, 1)
		dir = dir.normalized()
	else:
		dir = (sp - center)
		if dir.length() < 0.01:
			dir = Vector2(0, -1)
		dir = dir.normalized()
	var edge := center + dir * (minf(vp.x, vp.y) * 0.42)
	_arrow.visible = true
	_arrow.position = edge - Vector2(14, 14)
	_arrow.rotation = dir.angle() + PI * 0.5
