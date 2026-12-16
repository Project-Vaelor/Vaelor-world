extends SceneTree

const CELL_SIZE := 32.0
const SRC_DIR := "res://world_src"
const OUT_RELATIVE := "src/vaelor_server/data/world"
const SERVER_DIRS := ["Vaelor-server", "vaelor_server"]
# Пути сцен в world-проекте -> пути, которые ждёт клиент (Vaelor-client).
const CLIENT_SCENES := {
	"res://props/crate.tscn": "res://assets/crate.tscn",
	"res://props/tree/tree_birch.tscn": "res://assets/props/tree/tree_birch.tscn",
	"res://props/campfire/campfire.tscn": "res://assets/props/campfire/campfire.tscn",
}

var _done := false

func _process(_delta: float) -> bool:
	if _done:
		return true
	_done = true
	_run()
	return true

func _run() -> void:
	var out_root := _out_root()
	DirAccess.make_dir_recursive_absolute(out_root)
	var movement := _movement_config()

	var total := 0
	for file in DirAccess.get_files_at(SRC_DIR):
		if file.get_extension() != "tscn":
			continue
		var location := file.get_basename()
		var packed: PackedScene = load(SRC_DIR.path_join(file))
		if packed == null:
			push_error("Не смог загрузить сцену: %s" % file)
			continue
		var root := packed.instantiate()
		get_root().add_child(root)
		total += _export_location(root, location, out_root, movement)
		root.queue_free()

	print("Экспорт мира завершён: %d чанков -> %s" % [total, out_root])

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

func _export_location(root: Node3D, location: String, out_root: String, movement: Dictionary) -> int:
	var terrain := root.find_child("Terrain", true, false) as Node3D
	if terrain == null:
		push_warning("%s: нет узла Terrain" % location)
		return 0

	var cells := {}
	_collect_terrain(terrain, cells)
	if cells.is_empty():
		push_warning("%s: не удалось определить клетки" % location)
		return 0

	var props_by_cell := {}
	var objects_by_cell := {}
	var props_node := root.find_child("Props", true, false)
	if props_node:
		_collect_props(props_node, cells, props_by_cell, objects_by_cell)

	var npcs_by_cell := {}
	var npcs_node := root.find_child("NPCs", true, false)
	if npcs_node:
		for child in npcs_node.get_children():
			if child is Node3D:
				_add_npc(child as Node3D, cells, npcs_by_cell)

	var spawns_by_cell := {}
	var spawns_node := root.find_child("Spawns", true, false)
	if spawns_node:
		for child in spawns_node.get_children():
			if child is Node3D:
				var pos: Vector3 = (child as Node3D).global_position
				var cell := _cell_of(pos)
				if cells.has(cell):
					_append_to(spawns_by_cell, cell, _vec(pos))
				else:
					push_warning("%s: спавн %s вне чанков" % [location, child.name])

	var out_dir := out_root.path_join(location)
	DirAccess.make_dir_recursive_absolute(out_dir)
	for old in DirAccess.get_files_at(out_dir):
		if old.get_extension() == "json":
			DirAccess.remove_absolute(out_dir.path_join(old))

	var count := 0
	for cell in cells:
		var chunk := {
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
		var path := out_dir.path_join("%d_%d.json" % [cell.x, cell.y])
		var file := FileAccess.open(path, FileAccess.WRITE)
		if file == null:
			push_error("Не смог записать %s" % path)
			continue
		file.store_string(JSON.stringify(chunk))
		file.close()
		count += 1

	print("%s: %d чанков" % [location, count])
	return count

func _collect_terrain(terrain: Node3D, cells: Dictionary) -> void:
	if terrain.has_meta("heightmap"):
		_collect_heightmap(terrain, cells)
		return

	for node in terrain.find_children("*", "CollisionShape3D", true, false):
		var cs := node as CollisionShape3D
		if cs.shape is BoxShape3D:
			_collect_flat(cs, cells)
			return
	push_warning("Terrain: не найден BoxShape3D и нет metadata/heightmap")

func _collect_flat(cs: CollisionShape3D, cells: Dictionary) -> void:
	var xf: Transform3D = cs.global_transform
	var scl: Vector3 = xf.basis.get_scale()
	var size: Vector3 = (cs.shape as BoxShape3D).size * scl
	var center: Vector3 = xf.origin
	var top: float = center.y + absf(size.y) * 0.5
	var min_x: float = center.x - absf(size.x) * 0.5
	var max_x: float = center.x + absf(size.x) * 0.5
	var min_z: float = center.z - absf(size.z) * 0.5
	var max_z: float = center.z + absf(size.z) * 0.5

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
				push_warning("Плоская земля покрывает клетку %d,%d не полностью — пропуск" % [cx, cz])
				continue
			cells[Vector2i(cx, cz)] = {"terrain": {"type": "flat", "ground_y": top}}

func _collect_heightmap(terrain: Node3D, cells: Dictionary) -> void:
	var png_path: String = str(terrain.get_meta("heightmap"))
	var height_scale: float = float(terrain.get_meta("height_scale", 4.0))
	var base_y: float = float(terrain.get_meta("base_y", 0.0))
	var step: float = float(terrain.get_meta("step", 1.0))

	var img := Image.load_from_file(ProjectSettings.globalize_path(png_path))
	if img == null:
		push_error("Не смог загрузить heightmap: %s" % png_path)
		return

	var w := img.get_width()
	var h := img.get_height()
	var origin := Vector2(terrain.global_position.x, terrain.global_position.z)

	var heights := PackedFloat32Array()
	heights.resize(w * h)
	for j in h:
		for i in w:
			heights[j * w + i] = base_y + img.get_pixel(i, j).r * height_scale

	var per_cell: int = int(round(CELL_SIZE / step))
	var max_x: float = origin.x + (w - 1) * step
	var max_z: float = origin.y + (h - 1) * step
	for cx in range(int(floor(origin.x / CELL_SIZE)), int(ceil(max_x / CELL_SIZE))):
		for cz in range(int(floor(origin.y / CELL_SIZE)), int(ceil(max_z / CELL_SIZE))):
			var i0: int = int(round((cx * CELL_SIZE - origin.x) / step))
			var j0: int = int(round((cz * CELL_SIZE - origin.y) / step))
			if i0 < 0 or j0 < 0 or i0 + per_cell >= w or j0 + per_cell >= h:
				push_warning("heightmap не покрывает клетку %d,%d — пропуск" % [cx, cz])
				continue
			var cell_heights: Array = []
			for j in per_cell + 1:
				for i in per_cell + 1:
					cell_heights.append(heights[(j0 + j) * w + (i0 + i)])
			cells[Vector2i(cx, cz)] = {"terrain": {
				"type": "heightmap",
				"samples": [per_cell + 1, per_cell + 1],
				"step": step,
				"origin": [cx * CELL_SIZE, cz * CELL_SIZE],
				"heights": cell_heights,
			}}

func _collect_props(node: Node, cells: Dictionary, props_by_cell: Dictionary, objects_by_cell: Dictionary) -> void:
	for child in node.get_children():
		if not (child is Node3D):
			continue
		if not child.scene_file_path.is_empty():
			_add_entity(child as Node3D, cells, props_by_cell, objects_by_cell)
		else:
			_collect_props(child, cells, props_by_cell, objects_by_cell)

func _client_scene_path(path: String) -> String:
	return str(CLIENT_SCENES.get(path, path))

func _add_entity(node: Node3D, cells: Dictionary, props_by_cell: Dictionary, objects_by_cell: Dictionary) -> void:
	var scene_path := _client_scene_path(node.scene_file_path)
	var pos: Vector3 = node.global_position
	var cell := _cell_of(pos)
	if not cells.has(cell):
		push_warning("Проп %s вне чанков — пропуск" % node.name)
		return

	var entry := {
		"scene": scene_path,
		"pos": _vec(pos),
		"rot": [node.global_rotation.x, node.global_rotation.y, node.global_rotation.z],
		"colliders": _collect_colliders(node),
	}
	if node.has_meta("object_id"):
		entry["id"] = str(node.get_meta("object_id"))
		entry["active"] = true
		_append_to(objects_by_cell, cell, entry)
	else:
		_append_to(props_by_cell, cell, entry)

func _add_npc(node: Node3D, cells: Dictionary, npcs_by_cell: Dictionary) -> void:
	var pos: Vector3 = node.global_position
	var cell := _cell_of(pos)
	if not cells.has(cell):
		push_warning("NPC %s вне чанков — пропуск" % node.name)
		return

	var npc_id := str(node.get_meta("npc_id", node.name))
	var path: Array = []
	for child in node.get_children():
		if child is Marker3D:
			path.append(_vec((child as Marker3D).global_position))

	var entry := {"id": npc_id, "pos": _vec(pos), "scene": str(node.get_meta("model", ""))}
	if path.size() >= 2:
		entry["path"] = path
	_append_to(npcs_by_cell, cell, entry)

func _collect_colliders(node: Node) -> Array:
	var out: Array = []
	for child in node.find_children("*", "CollisionShape3D", true, false):
		var collider := _shape_to_collider(child as CollisionShape3D)
		if not collider.is_empty():
			out.append(collider)
	return out

func _shape_to_collider(cs: CollisionShape3D) -> Dictionary:
	var shape := cs.shape
	if shape == null:
		return {}
	var xf: Transform3D = cs.global_transform
	var scl: Vector3 = xf.basis.get_scale()
	var center: Vector3 = xf.origin

	if shape is BoxShape3D:
		var s: Vector3 = (shape as BoxShape3D).size * scl
		return {"type": "box", "center": _vec(center), "size": [absf(s.x), absf(s.y), absf(s.z)]}
	if shape is CylinderShape3D:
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
		var cap := shape as CapsuleShape3D
		return {
			"type": "cylinder",
			"center": _vec(center),
			"radius": cap.radius * maxf(absf(scl.x), absf(scl.z)),
			"height": cap.height * absf(scl.y),
		}
	push_warning("Неподдерживаемая форма коллайдера: %s" % shape.get_class())
	return {}

func _cell_of(pos: Vector3) -> Vector2i:
	return Vector2i(int(floor(pos.x / CELL_SIZE)), int(floor(pos.z / CELL_SIZE)))

func _vec(v: Vector3) -> Array:
	return [v.x, v.y, v.z]

func _append_to(d: Dictionary, key, value) -> void:
	if not d.has(key):
		d[key] = []
	d[key].append(value)
