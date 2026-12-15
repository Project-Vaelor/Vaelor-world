extends Node3D

## Костёр: процедурное пламя на GPUParticles3D + мерцающий источник света.
## Всё настраивается из инспектора, но работает и без правок в сцене.

@export_group("Пламя")
@export var flame_amount: int = 28
@export var flame_lifetime: float = 1.2
@export var flame_size: float = 0.55
@export var emission_radius: float = 0.18

@export_group("Свет")
@export var light_energy: float = 2.2

@onready var fire_particles: GPUParticles3D = $FireParticles
@onready var fire_light: OmniLight3D = get_node_or_null("FireLight") as OmniLight3D

var _flicker_time: float = 0.0

func _ready() -> void:
	_setup_particles()
	_setup_light()

func _process(delta: float) -> void:
	if fire_light == null:
		return

	_flicker_time += delta
	var _noise := sin(_flicker_time * 9.3) * 0.5 + sin(_flicker_time * 21.7) * 0.3 + sin(_flicker_time * 3.1) * 0.2
	fire_light.light_energy = light_energy * (1.0 + _noise * 0.22)
	fire_light.omni_range = 6.5 + _noise * 0.4

func _setup_particles() -> void:
	if fire_particles == null:
		return

	fire_particles.process_material = _create_process_material()
	fire_particles.draw_pass_1 = _create_flame_mesh()

	fire_particles.amount = maxi(1, flame_amount)
	fire_particles.lifetime = maxf(0.1, flame_lifetime)
	fire_particles.preprocess = 1.0
	fire_particles.randomness = 0.35
	# Без корректного AABB частицы отсекаются, как только выходят за (0, 0, 0, 1, 1, 1).
	fire_particles.visibility_aabb = AABB(Vector3(-1.5, -0.5, -1.5), Vector3(3.0, 4.0, 3.0))
	fire_particles.emitting = true

func _setup_light() -> void:
	if fire_light == null:
		return

	fire_light.light_energy = light_energy
	fire_light.omni_range = 6.5

func _create_process_material() -> ParticleProcessMaterial:
	var material := ParticleProcessMaterial.new()

	material.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	material.emission_sphere_radius = emission_radius
	material.direction = Vector3.UP
	material.spread = 9.0
	material.initial_velocity_min = 0.9
	material.initial_velocity_max = 1.8
	material.gravity = Vector3(0.0, 1.6, 0.0)
	material.damping_min = 0.2
	material.damping_max = 0.6
	material.angle_min = -180.0
	material.angle_max = 180.0
	material.scale_min = 0.45
	material.scale_max = 0.95
	material.scale_curve = _create_scale_curve()
	material.color = Color.WHITE
	material.color_ramp = _create_color_ramp()

	return material

func _create_scale_curve() -> CurveTexture:
	var curve := Curve.new()
	curve.add_point(Vector2(0.0, 0.35))
	curve.add_point(Vector2(0.35, 1.0))
	curve.add_point(Vector2(1.0, 0.0))

	var texture := CurveTexture.new()
	texture.curve = curve
	return texture

func _create_color_ramp() -> GradientTexture1D:
	var gradient := Gradient.new()
	gradient.set_color(0, Color(1.0, 0.62, 0.18, 1.0))
	gradient.set_color(1, Color(0.25, 0.04, 0.0, 0.0))
	gradient.add_point(0.25, Color(1.0, 0.42, 0.05, 0.9))
	gradient.add_point(0.6, Color(0.85, 0.16, 0.01, 0.5))

	var texture := GradientTexture1D.new()
	texture.gradient = gradient
	return texture

func _create_flame_mesh() -> QuadMesh:
	var mesh := QuadMesh.new()
	# slightly elongated quad makes the flame taller than it is wide
	mesh.size = Vector2(flame_size * 0.75, flame_size * 1.25)
	mesh.material = _create_flame_material()
	return mesh

func _create_flame_material() -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	material.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	material.billboard_keep_scale = true
	material.vertex_color_use_as_albedo = true
	material.albedo_texture = _create_soft_texture()
	material.disable_receive_shadows = true
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	return material

func _create_soft_texture() -> GradientTexture2D:
	var gradient := Gradient.new()
	gradient.set_color(0, Color(1.0, 1.0, 1.0, 1.0))
	gradient.set_color(1, Color(1.0, 1.0, 1.0, 0.0))

	var texture := GradientTexture2D.new()
	texture.gradient = gradient
	texture.width = 64
	texture.height = 64
	texture.fill = GradientTexture2D.FILL_RADIAL
	texture.fill_from = Vector2(0.5, 0.5)
	texture.fill_to = Vector2(1.0, 0.5)
	return texture
