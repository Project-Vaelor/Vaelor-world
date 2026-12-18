extends SceneTree

const CELL_SIZE := 32.0
const SRC_DIR := "res://world_src"
const OUT_RELATIVE := "src/vaelor_server/data/world"
const SERVER_DIRS := ["Vaelor-server", "vaelor_server"]
# Устаревшие пути сцен в world-проекте -> пути, которые ждёт клиент
# (Vaelor-client). Новые пропы кладутся сразу в Vaelor-assets и
# используются по пути res://assets/...; таблица оставлена для совместимости.
const CLIENT_SCENES := {
	"res://props/crate.tscn": "res://assets/crate.tscn",
	"res://props/tree/tree_birch.tscn": "res://assets/props/tree/tree_birch.tscn",
	"res://props/campfire/campfire.tscn": "res://assets/props/campfire/campfire.tscn",
}
# Допуск проверки посадки пропа относительно рельефа (метры).
const PROP_GROUND_MIN_DELTA := -0.25
const PROP_GROUND_MAX_DELTA := 1.0
const ROTATION_EPSILON := 1e-4

var _done := false
var _errors := 0
var _warnings := 0
var _seen_object_ids := {}
var _seen_npc_ids := {}

func _process(_delta: float) -> bool:
	if _done:
		return true
	_done = true
	_run()
	return true

func _run() -> void:
	var out_root := _out_root()
	var movement := _movement_config()
	var locations := {}

	for source in CLIENT_SCENES:
		var target := str(CLIENT_SCENES[source])
		if not _client_scene_exists(target):
			_error("CLIENT_SCENES: сцена '%s' для '%s' не найдена у клиента" % [target, source])

	var files: Array[String] = []
	for file in DirAccess.get_files_at(SRC_DIR):
		if file.get_extension() == "tscn":
			files.append(file)
	files.sort()
	if files.is_empty():
		_error("world_src: не найдено ни одной сцены .tscn")

	for file in files:
		var location := file.get_basename()
		var packed: PackedScene = load(SRC_DIR.path_join(file))
		if packed == null:
			_error("%s: не смог загрузить сцену" % file)
			continue
		var root := packed.instantiate()
		if not (root is Node3D):
			_error("%s: корневой узел сцены должен быть Node3D" % location)
			root.free()
			continue
		get_root().add_child(root)
		var chunks := _build_location(location, root as Node3D, movement)
		get_root().remove_child(root)
		root.free()
		if not chunks.is_empty():
			locations[location] = chunks

	var total := _count_chunks(locations)
	if _errors > 0 or _warnings > 0:
		_finish_error("Экспорт мира отменён: %d ошибок, %d предупреждений (чанки не изменены)" % [_errors, _warnings])
		return
	if locations.is_empty():
		_finish_error("Экспорт мира отменён: нет чанков для записи")
		return

	if not _write_atomic(out_root, locations):
		_finish_error("Экспорт мира отменён: не удалось записать чанки")
		return
	print("Экспорт мира завершён: %d чанков -> %s" % [total, out_root])
	quit(0)

func _finish_error(message: String) -> void:
	push_error(message)
	quit(1)

func _error(message: String) -> void:
	_errors += 1
	push_error(message)

func _warn(message: String) -> void:
	_warnings += 1
	push_warning(message)

func _out_root() -> String:
	var override := OS.get_environment("VAELOR_WORLD_OUT")
	if override != "":
		return override.simplify_path()
	var parent := ProjectSettings.globalize_path("res://").path_join("..").simplify_path()
	for server_name in SERVER_DIRS:
		var candidate := parent.path_join(server_name)
		if DirAccess.dir_exists_absolute(candidate):
			return candidate.path_join(OUT_RELATIVE)
	return parent.path_join(SERVER_DIRS[0]).path_join(OUT_RELATIVE)

func _movement_config() -> Dictionary:
	var cfg := {
		"speed": 5.0,
		"jump_velocity": 4.5,
		"ground_acceleration": 14.0,
		"air_acceleration": 3.0,
		"turn_speed": 12.0,
		"gravity": float(ProjectSettings.get_setting("physics/3d/default_gravity", 9.8)),
	}
	for key in ["speed", "jump_velocity", "ground_acceleration", "air_acceleration", "turn_speed"]:
		cfg[key] = float(ProjectSettings.get_setting("vaelor/movement/" + key, cfg[key]))
	return cfg

func _build_location(location: String, root: Node3D, movement: Dictionary) -> Dictionary:
	var terrain := root.find_child("Terrain", true, false) as Node3D
	if terrain == null:
		_error("%s: нет узла Terrain" % location)
		return {}

	var cells := {}
	_collect_terrain(location, terrain, cells)
	if cells.is_empty():
		_error("%s: не удалось определить клетки рельефа" % location)
		return {}

	var props_by_cell := {}
	var objects_by_cell := {}
	var props_node := root.find_child("Props", true, false)
	if props_node:
		_collect_props(location, props_node, cells, props_by_cell, objects_by_cell)

	var npcs_by_cell := {}
	var npcs_node := root.find_child("NPCs", true, false)
	if npcs_node:
		for child in npcs_node.get_children():
			if child is Node3D:
				_add_npc(location, child as Node3D, cells, npcs_by_cell)
			else:
				_warn("%s: NPCs/%s не является Node3D — пропуск" % [location, child.name])

	var spawns_by_cell := {}
	var spawns_node := root.find_child("Spawns", true, false)
	if spawns_node:
		for child in spawns_node.get_children():
			if child is Marker3D:
				var pos: Vector3 = (child as Node3D).global_position
				var cell := _cell_of(pos)
				if cells.has(cell):
					_append_to(spawns_by_cell, cell, _vec(pos))
				else:
					_warn("%s: спавн %s вне чанков" % [location, child.name])
			elif child is Node3D:
				_warn("%s: Spawns/%s не Marker3D — пропуск" % [location, child.name])

	var chunks := {}
	for cell in cells:
		chunks[cell] = {
			"location": location,
			"cell": [cell.x, cell.y],
			"size": CELL_SIZE,
			"terrain": cells[cell]["terrain"],
			"movement": movement,
			"spawns": spawns_by_cell.get(cell, []),
			"props": props_by_cell.get(cell, []),
			"objects": objects_by_cell.get(cell, []),
			"npcs": npcs_by_cell.get(cell, []),
		}
	print("%s: %d чанков" % [location, chunks.size()])
	return chunks

func _collect_terrain(location: String, terrain: Node3D, cells: Dictionary) -> void:
	if terrain.has_meta("heightmap"):
		_collect_heightmap(location, terrain, cells)
		return

	var found := false
	for node in terrain.find_children("*", "CollisionShape3D", true, false):
		var cs := node as CollisionShape3D
		if cs.shape is BoxShape3D:
			if cs.disabled:
				continue
			found = true
			_collect_flat(location, terrain, cs, cells)
	if not found:
		_error("%s: Terrain: не найден включённый BoxShape3D и нет metadata/heightmap" % location)

func _collect_flat(location: String, terrain: Node3D, cs: CollisionShape3D, cells: Dictionary) -> void:
	if cs.shape == null:
		_error("%s: Terrain: у CollisionShape3D %s нет shape" % [location, cs.name])
		return
	var shape := cs.shape as BoxShape3D
	var xf := cs.global_transform
	if not _is_axis_aligned(xf.basis):
		_error("%s: Terrain/%s: повёрнутый BoxShape3D не поддерживается (нужен axis-aligned бокс)" % [location, terrain.get_path_to(cs)])
		return
	var s := shape.size
	for component in [s.x, s.y, s.z]:
		if component <= 0.0 or not is_finite(component):
			_error("%s: Terrain/%s: некорректный размер BoxShape3D" % [location, terrain.get_path_to(cs)])
			return

	# AABB бокса с учётом поворота на угол, кратный 90°, и масштаба.
	var half := Vector3(
		(absf(xf.basis.x.x) * s.x + absf(xf.basis.y.x) * s.y + absf(xf.basis.z.x) * s.z) * 0.5,
		(absf(xf.basis.x.y) * s.x + absf(xf.basis.y.y) * s.y + absf(xf.basis.z.y) * s.z) * 0.5,
		(absf(xf.basis.x.z) * s.x + absf(xf.basis.y.z) * s.y + absf(xf.basis.z.z) * s.z) * 0.5
	)
	var size := half * 2.0
	if absf(size.x / CELL_SIZE - roundf(size.x / CELL_SIZE)) > ROTATION_EPSILON \
			or absf(size.z / CELL_SIZE - roundf(size.z / CELL_SIZE)) > ROTATION_EPSILON:
		_warn("%s: Terrain/%s: размер плоской земли %.2fx%.2f не кратен %.0f м" % [location, terrain.get_path_to(cs), size.x, size.z, CELL_SIZE])

	var center := xf.origin
	var top: float = center.y + half.y
	var min_x: float = center.x - half.x
	var max_x: float = center.x + half.x
	var min_z: float = center.z - half.z
	var max_z: float = center.z + half.z

	var cx0 := int(floor(min_x / CELL_SIZE))
	var cx1 := int(ceil(max_x / CELL_SIZE)) - 1
	var cz0 := int(floor(min_z / CELL_SIZE))
	var cz1 := int(ceil(max_z / CELL_SIZE)) - 1
	for cx in range(cx0, cx1 + 1):
		for cz in range(cz0, cz1 + 1):
			var x0 := cx * CELL_SIZE
			var z0 := cz * CELL_SIZE
			if x0 + 0.01 < min_x or x0 + CELL_SIZE - 0.01 > max_x \
					or z0 + 0.01 < min_z or z0 + CELL_SIZE - 0.01 > max_z:
				_warn("%s: плоская земля покрывает клетку %d,%d не полностью — пропуск" % [location, cx, cz])
				continue
			var cell := Vector2i(cx, cz)
			if cells.has(cell):
				var old_top: float = float(cells[cell]["terrain"].get("ground_y", 0.0))
				if absf(old_top - top) > 0.001:
					_warn("%s: клетка %d,%d покрыта несколькими боксами Terrain с разной высотой (%.3f и %.3f)" % [location, cx, cz, old_top, top])
				continue
			cells[cell] = {"terrain": {"type": "flat", "ground_y": top}}

func _collect_heightmap(location: String, terrain: Node3D, cells: Dictionary) -> void:
	var png_path: String = str(terrain.get_meta("heightmap"))
	var height_scale: float = float(terrain.get_meta("height_scale", 4.0))
	var base_y: float = float(terrain.get_meta("base_y", 0.0))
	var step: float = float(terrain.get_meta("step", 1.0))
	if png_path == "":
		_error("%s: Terrain: пустой metadata/heightmap" % location)
		return
	if not is_finite(height_scale) or not is_finite(base_y):
		_error("%s: Terrain: некорректные height_scale/base_y" % location)
		return
	if not is_finite(step) or step <= 0.0:
		_error("%s: Terrain: шаг heightmap должен быть положительным (step=%.3f)" % [location, step])
		return
	var per_cell: int = int(roundf(CELL_SIZE / step))
	if per_cell < 1 or absf(per_cell * step - CELL_SIZE) > ROTATION_EPSILON:
		_error("%s: Terrain: шаг heightmap %.3f должен делить размер клетки %.0f м" % [location, step, CELL_SIZE])
		return

	var abs_path := ProjectSettings.globalize_path(png_path)
	if not FileAccess.file_exists(abs_path):
		_error("%s: Terrain: heightmap не найден: %s" % [location, png_path])
		return
	var img := Image.load_from_file(abs_path)
	if img == null or img.is_empty():
		_error("%s: Terrain: не смог загрузить heightmap: %s" % [location, png_path])
		return

	var w := img.get_width()
	var h := img.get_height()
	if w < per_cell + 1 or h < per_cell + 1:
		_error("%s: Terrain: heightmap %dx%d меньше одной клетки (%d сэмплов)" % [location, w, h, per_cell + 1])
		return

	var origin := Vector2(terrain.global_position.x, terrain.global_position.z)
	if not is_finite(origin.x) or not is_finite(origin.y):
		_error("%s: Terrain: некорректная позиция origin heightmap" % location)
		return

	var heights := PackedFloat32Array()
	heights.resize(w * h)
	for j in h:
		for i in w:
			var value := base_y + img.get_pixel(i, j).r * height_scale
			if not is_finite(value):
				_error("%s: Terrain: heightmap содержит некорректную высоту в (%d,%d)" % [location, i, j])
				return
			heights[j * w + i] = value

	var max_x: float = origin.x + (w - 1) * step
	var max_z: float = origin.y + (h - 1) * step
	for cx in range(int(floor(origin.x / CELL_SIZE)), int(ceil(max_x / CELL_SIZE))):
		for cz in range(int(floor(origin.y / CELL_SIZE)), int(ceil(max_z / CELL_SIZE))):
			var i0: int = int(roundf((cx * CELL_SIZE - origin.x) / step))
			var j0: int = int(roundf((cz * CELL_SIZE - origin.y) / step))
			if i0 < 0 or j0 < 0 or i0 + per_cell >= w or j0 + per_cell >= h:
				_warn("%s: heightmap не покрывает клетку %d,%d — пропуск" % [location, cx, cz])
				continue
			var cell_heights: Array = []
			for j in per_cell + 1:
				for i in per_cell + 1:
					cell_heights.append(heights[(j0 + j) * w + (i0 + i)])
			var cell := Vector2i(cx, cz)
			cells[cell] = {"terrain": {
				"type": "heightmap",
				"samples": [per_cell + 1, per_cell + 1],
				"step": step,
				"origin": [cx * CELL_SIZE, cz * CELL_SIZE],
				"heights": cell_heights,
			}}

func _collect_props(location: String, node: Node, cells: Dictionary, props_by_cell: Dictionary, objects_by_cell: Dictionary) -> void:
	for child in node.get_children():
		if not (child is Node3D):
			continue
		if not child.scene_file_path.is_empty():
			_add_entity(location, child as Node3D, cells, props_by_cell, objects_by_cell)
		else:
			_collect_props(location, child, cells, props_by_cell, objects_by_cell)
			if not _has_scene_descendant(child):
				_warn("%s: Props/%s — Node3D без инстансов сцен (проп должен быть инстансом PackedScene)" % [location, node.get_path_to(child)])

func _has_scene_descendant(node: Node) -> bool:
	for child in node.get_children():
		if child is Node3D and not child.scene_file_path.is_empty():
			return true
		if _has_scene_descendant(child):
			return true
	return false

func _resolve_client_scene_path(location: String, node: Node3D, source_path: String) -> String:
	var mapped := str(CLIENT_SCENES.get(source_path, source_path))
	if not mapped.begins_with("res://"):
		_error("%s: проп %s: некорректный путь сцены '%s'" % [location, node.name, mapped])
		return ""
	if not CLIENT_SCENES.has(source_path) and source_path.begins_with("res://props/"):
		_error("%s: проп %s: сцены '%s' нет в CLIENT_SCENES и она не находится в res://assets/" % [location, node.name, source_path])
		return ""
	if not _client_scene_exists(mapped):
		_error("%s: проп %s: сцена '%s' не найдена у клиента" % [location, node.name, mapped])
		return ""
	return mapped

func _client_scene_exists(path: String) -> bool:
	var local_abs := ProjectSettings.globalize_path(path)
	if not FileAccess.file_exists(local_abs):
		return false
	var client_dir := _client_dir()
	if client_dir != "":
		var client_abs := client_dir.path_join(path.trim_prefix("res://"))
		if not FileAccess.file_exists(client_abs):
			return false
	return true

func _client_dir() -> String:
	var override := OS.get_environment("VAELOR_CLIENT_DIR")
	if override != "":
		return override.simplify_path() if DirAccess.dir_exists_absolute(override.simplify_path()) else ""
	var parent := ProjectSettings.globalize_path("res://").path_join("..").simplify_path()
	var candidate := parent.path_join("Vaelor-client")
	if DirAccess.dir_exists_absolute(candidate):
		return candidate
	return ""

func _add_entity(location: String, node: Node3D, cells: Dictionary, props_by_cell: Dictionary, objects_by_cell: Dictionary) -> void:
	var scene_path := _resolve_client_scene_path(location, node, node.scene_file_path)
	if scene_path == "":
		return
	var pos: Vector3 = node.global_position
	var cell := _cell_of(pos)
	if not cells.has(cell):
		_warn("%s: проп %s вне чанков — пропуск" % [location, node.name])
		return
	if not is_finite(pos.x) or not is_finite(pos.y) or not is_finite(pos.z):
		_error("%s: проп %s: некорректная позиция" % [location, node.name])
		return
	_check_prop_grounding(location, node, cells, cell, pos)

	var colliders := _collect_colliders(location, node)
	var entry := {
		"scene": scene_path,
		"pos": _vec(pos),
		"rot": [node.global_rotation.x, node.global_rotation.y, node.global_rotation.z],
		"colliders": colliders,
	}
	if node.has_meta("object_id"):
		var object_id := str(node.get_meta("object_id"))
		if object_id == "":
			_error("%s: проп %s: пустой metadata/object_id" % [location, node.name])
			return
		if _seen_object_ids.has(object_id):
			_error("%s: проп %s: object_id '%s' уже используется в %s" % [location, node.name, object_id, _seen_object_ids[object_id]])
			return
		_seen_object_ids[object_id] = "%s/%s" % [location, node.name]
		entry["id"] = object_id
		entry["active"] = true
		_append_to(objects_by_cell, cell, entry)
	else:
		_append_to(props_by_cell, cell, entry)

func _check_prop_grounding(location: String, node: Node3D, cells: Dictionary, cell: Vector2i, pos: Vector3) -> void:
	var terrain: Dictionary = cells[cell]["terrain"]
	var ground := _terrain_height(terrain, pos.x, pos.z)
	if is_nan(ground):
		return
	var delta := pos.y - ground
	if delta < PROP_GROUND_MIN_DELTA:
		_warn("%s: проп %s утоплен в рельеф на %.2f м" % [location, node.name, -delta])
	elif delta > PROP_GROUND_MAX_DELTA:
		_warn("%s: проп %s висит над рельефом на %.2f м" % [location, node.name, delta])

func _terrain_height(terrain: Dictionary, x: float, z: float) -> float:
	var type_name := str(terrain.get("type", "flat"))
	if type_name == "flat":
		return float(terrain.get("ground_y", 0.0))
	var samples: Array = terrain.get("samples", [])
	if samples.size() < 2:
		return NAN
	var w := int(samples[0])
	var h := int(samples[1])
	var step := float(terrain.get("step", 1.0))
	var origin: Array = terrain.get("origin", [])
	var heights: Array = terrain.get("heights", [])
	if w < 2 or h < 2 or step <= 0.0 or origin.size() < 2 or heights.size() < w * h:
		return NAN
	var fx := (x - float(origin[0])) / step
	var fz := (z - float(origin[1])) / step
	if fx < 0.0 or fz < 0.0 or fx > float(w - 1) or fz > float(h - 1):
		return NAN
	var ix := mini(int(fx), w - 2)
	var iz := mini(int(fz), h - 2)
	var tx := fx - float(ix)
	var tz := fz - float(iz)
	var i := iz * w + ix
	var h00 := float(heights[i])
	var h10 := float(heights[i + 1])
	var h01 := float(heights[i + w])
	var h11 := float(heights[i + w + 1])
	var top := h00 + (h10 - h00) * tx
	var bottom := h01 + (h11 - h01) * tx
	return top + (bottom - top) * tz

func _add_npc(location: String, node: Node3D, cells: Dictionary, npcs_by_cell: Dictionary) -> void:
	var pos: Vector3 = node.global_position
	if not is_finite(pos.x) or not is_finite(pos.y) or not is_finite(pos.z):
		_error("%s: NPC %s: некорректная позиция" % [location, node.name])
		return
	var cell := _cell_of(pos)
	if not cells.has(cell):
		_warn("%s: NPC %s вне чанков — пропуск" % [location, node.name])
		return

	var npc_id := str(node.get_meta("npc_id", node.name))
	if npc_id == "":
		_error("%s: NPC %s: пустой metadata/npc_id" % [location, node.name])
		return
	if _seen_npc_ids.has(npc_id):
		_error("%s: NPC %s: npc_id '%s' уже используется в %s" % [location, node.name, npc_id, _seen_npc_ids[npc_id]])
		return
	_seen_npc_ids[npc_id] = "%s/%s" % [location, node.name]

	var model := str(node.get_meta("model", ""))
	if model != "":
		if not model.begins_with("res://"):
			_error("%s: NPC %s: некорректный путь модели '%s'" % [location, node.name, model])
		elif not _client_scene_exists(model):
			_error("%s: NPC %s: сцена модели '%s' не найдена у клиента" % [location, node.name, model])

	var path: Array = []
	var markers := 0
	for child in node.get_children():
		if child is Marker3D:
			markers += 1
			path.append(_vec((child as Marker3D).global_position))
	if markers == 1:
		_warn("%s: NPC %s: одна точка пути — path не экспортируется" % [location, node.name])

	var entry := {"id": npc_id, "pos": _vec(pos), "scene": model}
	if path.size() >= 2:
		entry["path"] = path
	_append_to(npcs_by_cell, cell, entry)

func _collect_colliders(location: String, node: Node) -> Array:
	var out: Array = []
	for child in node.find_children("*", "CollisionShape3D", true, false):
		var cs := child as CollisionShape3D
		if cs.disabled:
			continue
		var collider := _shape_to_collider(location, node, cs)
		if not collider.is_empty():
			out.append(collider)
	return out

func _shape_to_collider(location: String, prop: Node3D, cs: CollisionShape3D) -> Dictionary:
	var shape := cs.shape
	if shape == null:
		_warn("%s: проп %s: CollisionShape3D %s без shape — пропуск" % [location, prop.name, cs.name])
		return {}
	var xf: Transform3D = cs.global_transform
	var center: Vector3 = xf.origin
	var scl: Vector3 = xf.basis.get_scale()

	if shape is BoxShape3D:
		if not _is_axis_aligned(xf.basis):
			_warn("%s: проп %s: BoxShape3D %s повёрнут на произвольный угол — пропуск (нужен axis-aligned box)" % [location, prop.name, cs.name])
			return {}
		var box := shape as BoxShape3D
		var s := box.size
		var size := Vector3(
			absf(xf.basis.x.x) * s.x + absf(xf.basis.y.x) * s.y + absf(xf.basis.z.x) * s.z,
			absf(xf.basis.x.y) * s.x + absf(xf.basis.y.y) * s.y + absf(xf.basis.z.y) * s.z,
			absf(xf.basis.x.z) * s.x + absf(xf.basis.y.z) * s.y + absf(xf.basis.z.z) * s.z
		)
		if absf(size.x) <= 0.0 or absf(size.y) <= 0.0 or absf(size.z) <= 0.0:
			_warn("%s: проп %s: BoxShape3D %s имеет нулевой размер — пропуск" % [location, prop.name, cs.name])
			return {}
		return {"type": "box", "center": _vec(center), "size": [absf(size.x), absf(size.y), absf(size.z)]}
	if shape is CylinderShape3D:
		if not _is_vertical(xf.basis):
			_warn("%s: проп %s: CylinderShape3D %s наклонён — пропуск (цилиндр должен стоять вертикально)" % [location, prop.name, cs.name])
			return {}
		var c := shape as CylinderShape3D
		return {
			"type": "cylinder",
			"center": _vec(center),
			"radius": c.radius * maxf(absf(scl.x), absf(scl.z)),
			"height": c.height * absf(scl.y),
		}
	if shape is SphereShape3D:
		var sp := shape as SphereShape3D
		var r: float = sp.radius * maxf(maxf(absf(scl.x), absf(scl.y)), absf(scl.z))
		return {"type": "cylinder", "center": _vec(center), "radius": r, "height": r * 2.0}
	if shape is CapsuleShape3D:
		if not _is_vertical(xf.basis):
			_warn("%s: проп %s: CapsuleShape3D %s наклонён — пропуск (капсула должна стоять вертикально)" % [location, prop.name, cs.name])
			return {}
		var cap := shape as CapsuleShape3D
		return {
			"type": "cylinder",
			"center": _vec(center),
			"radius": cap.radius * maxf(absf(scl.x), absf(scl.z)),
			"height": cap.height * absf(scl.y),
		}
	_warn("%s: проп %s: неподдерживаемая форма коллайдера %s — пропуск" % [location, prop.name, shape.get_class()])
	return {}

func _is_axis_aligned(basis: Basis) -> bool:
	var b := basis.orthonormalized()
	for col in [b.x, b.y, b.z]:
		var values := [absf(col.x), absf(col.y), absf(col.z)]
		var max_value := maxf(values[0], maxf(values[1], values[2]))
		if absf(max_value - 1.0) > ROTATION_EPSILON:
			return false
		var ones := 0
		for v in values:
			if absf(v) > ROTATION_EPSILON:
				ones += 1
				if absf(v - 1.0) > ROTATION_EPSILON:
					return false
		if ones != 1:
			return false
	return true

func _is_vertical(basis: Basis) -> bool:
	var axis_y := basis.orthonormalized().y
	return absf(absf(axis_y.y) - 1.0) <= ROTATION_EPSILON

func _cell_of(pos: Vector3) -> Vector2i:
	return Vector2i(int(floor(pos.x / CELL_SIZE)), int(floor(pos.z / CELL_SIZE)))

func _vec(v: Vector3) -> Array:
	return [v.x, v.y, v.z]

func _append_to(d: Dictionary, key, value) -> void:
	if not d.has(key):
		d[key] = []
	d[key].append(value)

func _count_chunks(locations: Dictionary) -> int:
	var total := 0
	for location in locations:
		total += (locations[location] as Dictionary).size()
	return total

func _write_atomic(out_root: String, locations: Dictionary) -> bool:
	var parent := out_root.get_base_dir()
	if parent == "":
		parent = "."
	if DirAccess.make_dir_recursive_absolute(parent) != OK and not DirAccess.dir_exists_absolute(parent):
		_error("Не смог создать каталог для экспорта: %s" % parent)
		return false
	var suffix := str(OS.get_process_id())
	var tmp_root := parent.path_join(".vaelor-world-export-%s" % suffix)
	if DirAccess.dir_exists_absolute(tmp_root):
		_remove_dir_recursive(tmp_root)
	if DirAccess.make_dir_recursive_absolute(tmp_root) != OK:
		_error("Не смог создать временный каталог экспорта: %s" % tmp_root)
		return false

	var written := 0
	for location in locations:
		var chunks: Dictionary = locations[location]
		var out_dir := tmp_root.path_join(str(location))
		if DirAccess.make_dir_recursive_absolute(out_dir) != OK:
			_error("Не смог создать каталог %s" % out_dir)
			_remove_dir_recursive(tmp_root)
			return false
		for cell in chunks:
			var path := out_dir.path_join("%d_%d.json" % [cell.x, cell.y])
			var file := FileAccess.open(path, FileAccess.WRITE)
			if file == null:
				_error("Не смог записать %s" % path)
				_remove_dir_recursive(tmp_root)
				return false
			file.store_string(JSON.stringify(chunks[cell]) + "\n")
			file.close()
			written += 1
	if written == 0:
		_error("Экспорт не записал ни одного чанка")
		_remove_dir_recursive(tmp_root)
		return false

	if not DirAccess.dir_exists_absolute(out_root):
		if DirAccess.make_dir_recursive_absolute(out_root) != OK:
			_error("Не смог создать каталог %s" % out_root)
			_remove_dir_recursive(tmp_root)
			return false

	# Заменяем каталоги локаций по одному; старые чанки не трогаем до успеха записи.
	var swapped: Array = []
	for location in locations:
		var target := out_root.path_join(str(location))
		var source := tmp_root.path_join(str(location))
		var backup := parent.path_join(".vaelor-world-old-%s-%s" % [suffix, str(location)])
		if DirAccess.dir_exists_absolute(backup):
			_remove_dir_recursive(backup)
		var had_old := DirAccess.dir_exists_absolute(target)
		if had_old:
			var err := DirAccess.rename_absolute(target, backup)
			if err != OK:
				_error("Не смог заменить каталог локации %s (rename: %d)" % [target, err])
				_rollback_swaps(swapped)
				_remove_dir_recursive(tmp_root)
				return false
		var move_err := DirAccess.rename_absolute(source, target)
		if move_err != OK:
			_error("Не смог перенести чанки локации %s (rename: %d)" % [target, move_err])
			if had_old:
				DirAccess.rename_absolute(backup, target)
			_rollback_swaps(swapped)
			_remove_dir_recursive(tmp_root)
			return false
		swapped.append({"target": target, "backup": backup, "had_old": had_old})

	# Все локации успешно заменены — теперь можно удалить резервные копии.
	for item in swapped:
		if bool(item["had_old"]):
			_remove_dir_recursive(str(item["backup"]))

	# Удаляем каталоги локаций, которых больше нет в world_src.
	var d := DirAccess.open(out_root)
	if d != null:
		d.list_dir_begin()
		var entry := d.get_next()
		while entry != "":
			if entry != "." and entry != ".." and not entry.begins_with(".") and d.current_is_dir():
				if not locations.has(entry):
					var stale := out_root.path_join(entry)
					_remove_dir_recursive(stale)
					print("Удалена устаревшая локация: %s" % entry)
			entry = d.get_next()
		d.list_dir_end()

	_remove_dir_recursive(tmp_root)
	return true

func _rollback_swaps(swapped: Array) -> void:
	for item in swapped:
		var target: String = item["target"]
		var backup: String = item["backup"]
		_remove_dir_recursive(target)
		if bool(item["had_old"]) and DirAccess.dir_exists_absolute(backup):
			DirAccess.rename_absolute(backup, target)

func _remove_dir_recursive(path: String) -> void:
	if not DirAccess.dir_exists_absolute(path):
		return
	var d := DirAccess.open(path)
	if d == null:
		return
	d.list_dir_begin()
	var entry := d.get_next()
	while entry != "":
		if entry != "." and entry != "..":
			var full := path.path_join(entry)
			if d.current_is_dir():
				_remove_dir_recursive(full)
			else:
				DirAccess.remove_absolute(full)
		entry = d.get_next()
	d.list_dir_end()
	DirAccess.remove_absolute(path)
