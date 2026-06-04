extends Node

## Shared "look" singleton (autoload "Look").
##
## Loads the CC0 PBR texture sets ONCE and exposes ready-made triplanar
## StandardMaterial3Ds so the ground, buildings and 7 mechs don't each reload
## textures. Triplanar means no UVs are needed (the mech OBJs may lack them).
## If a texture is missing (failed import), the material gracefully falls back
## to a plain PBR colour.

const TEX := "res://assets/textures/"
const HDRI_PATH := "res://assets/hdri/spruit_sunrise_4k.hdr"

var ground_mat: StandardMaterial3D
var building_mat: StandardMaterial3D
var hdri: Texture2D

# Shared mech metal-detail maps (albedo stays each mech's own colour).
var _metal_nor: Texture2D
var _metal_rough: Texture2D


func _ready() -> void:
	hdri = _tex(HDRI_PATH)
	_metal_nor = _tex(TEX + "metal_plate_nor_gl_2k.jpg")
	_metal_rough = _tex(TEX + "metal_plate_rough_2k.jpg")
	ground_mat = _build_ground_mat()
	building_mat = _build_building_mat()


func _tex(path: String) -> Texture2D:
	var r = load(path) if ResourceLoader.exists(path) else null
	return r if r is Texture2D else null


func _build_ground_mat() -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(0.62, 0.55, 0.45)
	m.albedo_texture = _tex(TEX + "rocky_terrain_02_diff_2k.jpg")
	var nor := _tex(TEX + "rocky_terrain_02_nor_gl_2k.jpg")
	if nor:
		m.normal_enabled = true
		m.normal_texture = nor
		m.normal_scale = 1.2
	var rough := _tex(TEX + "rocky_terrain_02_rough_2k.jpg")
	if rough:
		m.roughness_texture = rough
	var ao := _tex(TEX + "rocky_terrain_02_ao_2k.jpg")
	if ao:
		m.ao_enabled = true
		m.ao_texture = ao
	m.metallic = 0.0
	m.roughness = 1.0
	# World-space triplanar so it tiles seamlessly across the huge ground plane.
	m.uv1_triplanar = true
	m.uv1_world_triplanar = true
	m.uv1_scale = Vector3(0.06, 0.06, 0.06)
	return m


func _build_building_mat() -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(0.72, 0.71, 0.68)
	m.albedo_texture = _tex(TEX + "concrete_wall_008_diff_2k.jpg")
	var nor := _tex(TEX + "concrete_wall_008_nor_gl_2k.jpg")
	if nor:
		m.normal_enabled = true
		m.normal_texture = nor
		m.normal_scale = 1.0
	var rough := _tex(TEX + "concrete_wall_008_rough_2k.jpg")
	if rough:
		m.roughness_texture = rough
	m.metallic = 0.0
	m.roughness = 1.0
	m.uv1_triplanar = true
	m.uv1_world_triplanar = true
	m.uv1_scale = Vector3(0.05, 0.05, 0.05)
	return m


## A painted-metal PBR material tinted to `albedo`, with the shared metal detail
## maps applied via OBJECT-LOCAL triplanar (so the detail moves with the mech,
## no texture swimming). `emissive` lightly self-illuminates bright accent parts.
func metal(albedo: Color, emissive: bool = false) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = albedo
	m.metallic = 0.85
	m.metallic_specular = 0.6
	m.roughness = 0.55
	if _metal_rough:
		m.roughness_texture = _metal_rough
	if _metal_nor:
		m.normal_enabled = true
		m.normal_texture = _metal_nor
		m.normal_scale = 0.8
	# Local triplanar detail (mech has no reliable UVs and it moves).
	m.uv1_triplanar = true
	m.uv1_world_triplanar = false
	m.uv1_scale = Vector3(0.6, 0.6, 0.6)
	if emissive:
		m.emission_enabled = true
		m.emission = albedo
		m.emission_energy_multiplier = 2.0
	return m
