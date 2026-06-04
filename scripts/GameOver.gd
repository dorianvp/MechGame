extends CanvasLayer

## Win/lose overlay shown when the level ends. Built in code (no scene file).
## The game runs in slow motion behind it (not paused); this overlay blurs +
## dims that slowed scene and waits for the restart key.

const BLUR_SHADER := """
shader_type canvas_item;
uniform sampler2D screen_tex : hint_screen_texture, filter_linear;
uniform float blur = 8.0;
uniform float dim = 0.4;
void fragment() {
	vec2 ps = SCREEN_PIXEL_SIZE * blur;
	vec3 c = texture(screen_tex, SCREEN_UV).rgb;
	c += texture(screen_tex, SCREEN_UV + vec2(ps.x, 0.0)).rgb;
	c += texture(screen_tex, SCREEN_UV + vec2(-ps.x, 0.0)).rgb;
	c += texture(screen_tex, SCREEN_UV + vec2(0.0, ps.y)).rgb;
	c += texture(screen_tex, SCREEN_UV + vec2(0.0, -ps.y)).rgb;
	c += texture(screen_tex, SCREEN_UV + vec2(ps.x, ps.y)).rgb;
	c += texture(screen_tex, SCREEN_UV + vec2(-ps.x, ps.y)).rgb;
	c += texture(screen_tex, SCREEN_UV + vec2(ps.x, -ps.y)).rgb;
	c += texture(screen_tex, SCREEN_UV + vec2(-ps.x, -ps.y)).rgb;
	c /= 9.0;
	COLOR = vec4(c * (1.0 - dim), 1.0);
}
"""


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	layer = 100


func show_result(win: bool) -> void:
	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root)

	# Blur + dim the (slow-motion) scene behind the text.
	var blur := ColorRect.new()
	blur.set_anchors_preset(Control.PRESET_FULL_RECT)
	blur.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var sh := Shader.new()
	sh.code = BLUR_SHADER
	var mat := ShaderMaterial.new()
	mat.shader = sh
	blur.material = mat
	root.add_child(blur)

	var title := Label.new()
	title.text = "MISSION COMPLETE" if win else "MISSION FAILED"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 64)
	title.add_theme_color_override("font_color",
		Color(1.0, 0.85, 0.35) if win else Color(1.0, 0.3, 0.3))
	title.set_anchors_preset(Control.PRESET_CENTER)
	title.offset_left = -500
	title.offset_right = 500
	title.offset_top = -70
	title.offset_bottom = -6
	root.add_child(title)

	var sub := Label.new()
	sub.text = "Press R to restart"
	sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	sub.add_theme_font_size_override("font_size", 24)
	sub.add_theme_color_override("font_color", Color(0.9, 0.9, 0.95))
	sub.set_anchors_preset(Control.PRESET_CENTER)
	sub.offset_left = -500
	sub.offset_right = 500
	sub.offset_top = 16
	sub.offset_bottom = 48
	root.add_child(sub)


func _unhandled_input(event: InputEvent) -> void:
	if not (event is InputEventKey):
		return
	var k := event as InputEventKey
	if k.pressed and not k.echo and k.physical_keycode == KEY_R:
		Engine.time_scale = 1.0
		get_tree().reload_current_scene()
