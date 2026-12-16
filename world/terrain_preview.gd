@tool
extends Node3D

const TerrainMesh = preload("res://world/terrain_mesh.gd")
const GROUND_COLOR := Color(0.309804, 0.427451, 0.309804)
const CELL_SIZE := 32.0
const GRID_COLOR := Color(1.0, 0.75, 0.2)

var _preview: MeshInstance3D
var _grid: MeshInstance3D
var _signature := ""
var _timer := 0.0

func _ready() -> void:
	if not Engine.is_editor_hint():
		set_process(false)
		return
	_rebuild()

func _process(delta: float) -> void:
	_timer += delta
	if _timer < 0.5:
		return
	_timer = 0.0
	_rebuild()

func _rebuild() -> void:
	if not has_meta("heightmap"):
		return
	var png_path := str(get_meta("heightmap"))
	var abs_path := ProjectSettings.globalize_path(png_path)
	if not FileAccess.file_exists(abs_path):
		return

	var height_scale := float(get_meta("height_scale", 4.0))
	var base_y := float(get_meta("base_y", 0.0))
	var step := float(get_meta("step", 1.0))
	var signature := "%s|%s|%s|%s|%s" % [abs_path, FileAccess.get_modified_time(abs_path), height_scale, base_y, step]
	if signature == _signature:
		return
	_signature = signature

	var img := Image.load_from_file(abs_path)
	if img == null:
		return

	var w := img.get_width()
	var hgt := img.get_height()
	var heights := PackedFloat32Array()
	heights.resize(w * hgt)
	for j in hgt:
		for i in w:
			heights[j * w + i] = base_y + img.get_pixel(i, j).r * height_scale

	if _preview == null:
		_preview = MeshInstance3D.new()
		_preview.name = "TerrainPreview"
		add_child(_preview)

	var mat := StandardMaterial3D.new()
	mat.albedo_color = GROUND_COLOR
	mat.roughness = 0.9
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_preview.material_override = mat
	_preview.mesh = TerrainMesh.build(heights, w, hgt, step)

	_build_grid(heights, w, hgt, step)

func _build_grid(heights: PackedFloat32Array, w: int, hgt: int, step: float) -> void:
	if _grid == null:
		_grid = MeshInstance3D.new()
		_grid.name = "TerrainGrid"
		add_child(_grid)

	var gmat := StandardMaterial3D.new()
	gmat.albedo_color = GRID_COLOR
	gmat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_grid.material_override = gmat

	var im := ImmediateMesh.new()
	im.surface_begin(Mesh.PRIMITIVE_LINES)

	var wx0 := global_position.x
	var wz0 := global_position.z
	var wx1 := wx0 + float(w - 1) * step
	var wz1 := wz0 + float(hgt - 1) * step

	var x := ceilf(wx0 / CELL_SIZE) * CELL_SIZE
	while x <= wx1 + 0.001:
		var i: int = clampi(int(round((x - wx0) / step)), 0, w - 1)
		for j in hgt - 1:
			im.surface_add_vertex(Vector3((x - wx0), heights[j * w + i] + 0.05, j * step))
			im.surface_add_vertex(Vector3((x - wx0), heights[(j + 1) * w + i] + 0.05, (j + 1) * step))
		x += CELL_SIZE

	var z := ceilf(wz0 / CELL_SIZE) * CELL_SIZE
	while z <= wz1 + 0.001:
		var j2: int = clampi(int(round((z - wz0) / step)), 0, hgt - 1)
		for i2 in w - 1:
			im.surface_add_vertex(Vector3(i2 * step, heights[j2 * w + i2] + 0.05, z - wz0))
			im.surface_add_vertex(Vector3((i2 + 1) * step, heights[j2 * w + i2 + 1] + 0.05, z - wz0))
		z += CELL_SIZE

	im.surface_end()
	_grid.mesh = im
