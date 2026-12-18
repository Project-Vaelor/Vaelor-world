extends SceneTree

## Рисует top-down SVG-превью экспортированных чанков локации:
## рельеф, пропы/объекты, NPC с путями, спавны и подсветку отсутствующих сцен.
## Запуск:
##   godot --headless --path . --script res://tools/preview_map.gd -- \
##       --chunks /tmp/chunks --out preview [--location valley] [--assets assets]

const CELL_SIZE := 32.0
const PADDING := 24.0
const LEGEND_WIDTH := 300.0
const MAP_MAX_SIZE := 1080.0

var _done := false

func _process(_delta: float) -> bool:
	if _done:
		return true
	_done = true
	_run()
	return true

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var chunks_dir := ""
	var out_dir := ProjectSettings.globalize_path("res://").path_join("preview")
	var only_location := ""
	var assets_dir := ProjectSettings.globalize_path("res://").path_join("assets")
	var i := 0
	while i < args.size():
		match args[i]:
			"--chunks":
				i += 1
				if i < args.size():
					chunks_dir = args[i]
			"--out":
				i += 1
				if i < args.size():
					out_dir = args[i]
			"--location":
				i += 1
				if i < args.size():
					only_location = args[i]
			"--assets-dir":
				i += 1
				if i < args.size():
					assets_dir = args[i]
			_:
				push_error("Неизвестный аргумент preview_map.gd: %s" % args[i])
		i += 1
	if chunks_dir == "":
		push_error("Укажите каталог чанков: --chunks <dir>")
		quit(1)
		return
	if not chunks_dir.begins_with("/"):
		chunks_dir = ProjectSettings.globalize_path("res://").path_join(chunks_dir).simplify_path()
	if not out_dir.begins_with("/"):
		out_dir = ProjectSettings.globalize_path("res://").path_join(out_dir).simplify_path()
	if not assets_dir.begins_with("/"):
		assets_dir = ProjectSettings.globalize_path("res://").path_join(assets_dir).simplify_path()
	if not DirAccess.dir_exists_absolute(chunks_dir):
		push_error("Каталог чанков не найден: %s" % chunks_dir)
		quit(1)
		return
	DirAccess.make_dir_recursive_absolute(out_dir)

	var locations: Array[String] = []
	for location in DirAccess.get_directories_at(chunks_dir):
		if only_location == "" or location == only_location:
			locations.append(location)
	locations.sort()
	if locations.is_empty():
		push_error("В %s нет локаций для превью" % chunks_dir)
		quit(1)
		return

	for location in locations:
		var chunks := _load_location(chunks_dir.path_join(location))
		if chunks.is_empty():
			push_warning("%s: нет чанков — пропуск" % location)
			continue
		var svg := _build_svg(location, chunks.values(), assets_dir)
		var output := out_dir.path_join(location + ".svg")
		var file := FileAccess.open(output, FileAccess.WRITE)
		if file == null:
			push_error("Не смог записать %s" % output)
			continue
		file.store_string(svg)
		file.close()
		print("Превью: %s" % output)
	quit(0)

func _load_location(dir_path: String) -> Dictionary:
	var chunks := {}
	for filename in DirAccess.get_files_at(dir_path):
		if filename.get_extension() != "json":
			continue
		var raw := FileAccess.get_file_as_string(dir_path.path_join(filename))
		var parsed = JSON.parse_string(raw)
		if typeof(parsed) != TYPE_DICTIONARY:
			push_warning("%s: не смог разобрать JSON" % dir_path.path_join(filename))
			continue
		var cell_raw: Array = parsed.get("cell", [0, 0])
		var cell := Vector2i(int(cell_raw[0]), int(cell_raw[1]))
		chunks[cell] = parsed
	return chunks

func _build_svg(location: String, chunks: Array, assets_dir: String) -> String:
	var min_cx := INF
	var max_cx := -INF
	var min_cz := INF
	var max_cz := -INF
	for chunk in chunks:
		var cell: Array = chunk.get("cell", [0, 0])
		min_cx = minf(min_cx, float(cell[0]))
		max_cx = maxf(max_cx, float(cell[0]))
		min_cz = minf(min_cz, float(cell[1]))
		max_cz = maxf(max_cz, float(cell[1]))
	var origin_x: float = min_cx * CELL_SIZE
	var origin_z: float = min_cz * CELL_SIZE
	var world_w: float = (max_cx - min_cx + 1.0) * CELL_SIZE
	var world_h: float = (max_cz - min_cz + 1.0) * CELL_SIZE
	var scale: float = clampf(MAP_MAX_SIZE / maxf(world_w, world_h), 3.0, 16.0)
	var map_w: float = world_w * scale
	var map_h: float = world_h * scale
	var total_w: float = map_w + PADDING * 2.0 + LEGEND_WIDTH
	var total_h: float = maxf(map_h + PADDING * 2.0, 360.0)

	var min_h := INF
	var max_h := -INF
	for chunk in chunks:
		var terrain: Dictionary = chunk.get("terrain", {})
		if str(terrain.get("type", "flat")) == "flat":
			var gy := float(terrain.get("ground_y", 0.0))
			min_h = minf(min_h, gy)
			max_h = maxf(max_h, gy)
		else:
			for h in terrain.get("heights", []):
				min_h = minf(min_h, float(h))
				max_h = maxf(max_h, float(h))
	if not is_finite(min_h) or absf(max_h - min_h) < 0.001:
		min_h = 0.0
		max_h = maxf(max_h, 1.0)

	var svg := PackedStringArray()
	svg.append('<?xml version="1.0" encoding="UTF-8"?>')
	svg.append('<svg xmlns="http://www.w3.org/2000/svg" width="%d" height="%d" viewBox="0 0 %d %d">' % [
		int(total_w), int(total_h), int(total_w), int(total_h)
	])
	svg.append('<rect width="100%" height="100%" fill="#101214"/>')
	svg.append('<g id="map">')

	var missing_scenes := {}
	var prop_counts := {}
	var object_count := 0
	var npc_count := 0
	var spawn_count := 0

	# Рельеф.
	for chunk in chunks:
		var cell: Array = chunk.get("cell", [0, 0])
		var cell_x: float = float(cell[0]) * CELL_SIZE
		var cell_z: float = float(cell[1]) * CELL_SIZE
		var terrain: Dictionary = chunk.get("terrain", {})
		if str(terrain.get("type", "flat")) == "flat":
			var gy := float(terrain.get("ground_y", 0.0))
			var color := Color(0.29, 0.41, 0.29).lerp(Color(0.42, 0.45, 0.28), clampf((gy - min_h) / maxf(0.001, max_h - min_h), 0.0, 1.0))
			_svg_rect(svg, _wx(cell_x, origin_x, scale), _wz(cell_z, origin_z, scale), CELL_SIZE * scale, CELL_SIZE * scale, color.to_html(false), "#27352a")
		else:
			var sub := 16
			for sj in sub:
				for si in sub:
					var x0 := cell_x + float(si) * CELL_SIZE / float(sub)
					var z0 := cell_z + float(sj) * CELL_SIZE / float(sub)
					var h := _terrain_height(terrain, x0 + CELL_SIZE / float(sub) * 0.5, z0 + CELL_SIZE / float(sub) * 0.5)
					if is_nan(h):
						h = min_h
					var t := clampf((h - min_h) / maxf(0.001, max_h - min_h), 0.0, 1.0)
					var color := Color(0.13, 0.24, 0.16).lerp(Color(0.68, 0.61, 0.42), t)
					_svg_rect(svg, _wx(x0, origin_x, scale), _wz(z0, origin_z, scale), CELL_SIZE * scale / float(sub) + 0.5, CELL_SIZE * scale / float(sub) + 0.5, color.to_html(false), "")
		svg.append('<text x="%.1f" y="%.1f" fill="#7a8a7a" font-family="monospace" font-size="10">%d,%d</text>' % [
			_wx(cell_x, origin_x, scale) + 4.0, _wz(cell_z, origin_z, scale) + 12.0, int(cell[0]), int(cell[1])
		])

	# Сетка клеток.
	for cx in range(int(min_cx), int(max_cx) + 1):
		for cz in range(int(min_cz), int(max_cz) + 1):
			_svg_rect(svg, _wx(float(cx) * CELL_SIZE, origin_x, scale), _wz(float(cz) * CELL_SIZE, origin_z, scale),
				CELL_SIZE * scale, CELL_SIZE * scale, "none", "#4b5560")

	# Пропы, объекты, NPC, спавны.
	for chunk in chunks:
		for item in chunk.get("props", []):
			var scene := str(item.get("scene", ""))
			var pos_arr: Array = item.get("pos", [0, 0, 0])
			var x := float(pos_arr[0])
			var z := float(pos_arr[2])
			var exists := _scene_exists(assets_dir, scene)
			if not exists:
				missing_scenes[scene] = true
			prop_counts[scene] = int(prop_counts.get(scene, 0)) + 1
			var px := _wx(x, origin_x, scale)
			var py := _wz(z, origin_z, scale)
			var color := _scene_color(scene) if exists else "#ff1744"
			var title := "%s\npos: %.2f, %.2f, %.2f\nscene: %s%s" % [
				"проп", x, float(pos_arr[1]), z, scene, "" if exists else "\nСЦЕНА НЕ НАЙДЕНА"
			]
			svg.append('<g><title>%s</title>' % _esc(title))
			if exists:
				svg.append('<circle cx="%.1f" cy="%.1f" r="4.2" fill="%s" stroke="#000" stroke-width="0.8"/>' % [px, py, color])
			else:
				svg.append('<path d="M%.1f %.1f L%.1f %.1f M%.1f %.1f L%.1f %.1f" stroke="#ff1744" stroke-width="2.5"/>' % [
					px - 5.0, py - 5.0, px + 5.0, py + 5.0, px - 5.0, py + 5.0, px + 5.0, py - 5.0
				])
			svg.append('</g>')
		for item in chunk.get("objects", []):
			object_count += 1
			var scene := str(item.get("scene", ""))
			var pos_arr: Array = item.get("pos", [0, 0, 0])
			var x := float(pos_arr[0])
			var y := float(pos_arr[1])
			var z := float(pos_arr[2])
			var exists := _scene_exists(assets_dir, scene)
			if not exists:
				missing_scenes[scene] = true
			var px := _wx(x, origin_x, scale)
			var py := _wz(z, origin_z, scale)
			var color := "#ffd54f" if exists else "#ff1744"
			var title := "объект %s\npos: %.2f, %.2f, %.2f\nscene: %s\nactive: %s" % [
				str(item.get("id", "?")), x, y, z, scene, str(item.get("active", true))
			]
			svg.append('<g><title>%s</title>' % _esc(title))
			svg.append('<path d="M%.1f %.1f L%.1f %.1f L%.1f %.1f L%.1f %.1f Z" fill="%s" stroke="#000" stroke-width="0.8"/>' % [
				px, py - 7.0, px + 7.0, py, px, py + 7.0, px - 7.0, py, color
			])
			svg.append('<text x="%.1f" y="%.1f" fill="#ffe082" font-family="monospace" font-size="11">%s</text>' % [
				px + 9.0, py + 4.0, _esc(str(item.get("id", "?")))
			])
			svg.append('</g>')
		for item in chunk.get("npcs", []):
			npc_count += 1
			var pos_arr: Array = item.get("pos", [0, 0, 0])
			var scene := str(item.get("scene", ""))
			var exists := scene == "" or _scene_exists(assets_dir, scene)
			if not exists:
				missing_scenes[scene] = true
			var path: Array = item.get("path", [])
			if path.size() >= 2:
				var points := PackedStringArray()
				for point in path:
					var parr: Array = point
					points.append("%.1f,%.1f" % [_wx(float(parr[0]), origin_x, scale), _wz(float(parr[2]), origin_z, scale)])
				var closed := path.size() >= 2 and _same_point(path[0], path[path.size() - 1])
				var stroke := "#66bb6a" if closed else "#26c6da"
				var dash := "" if closed else ' stroke-dasharray="5 3"'
				svg.append('<polyline points="%s" fill="none" stroke="%s" stroke-width="1.8"%s/>' % [
					" ".join(points), stroke, dash
				])
			var px := _wx(float(pos_arr[0]), origin_x, scale)
			var py := _wz(float(pos_arr[2]), origin_z, scale)
			var color := "#26c6da" if exists else "#ff1744"
			var title := "NPC %s\npos: %.2f, %.2f, %.2f\nmodel: %s\nточек пути: %d" % [
				str(item.get("id", "?")), float(pos_arr[0]), float(pos_arr[1]), float(pos_arr[2]),
				scene if scene != "" else "(не задана)", path.size()
			]
			svg.append('<g><title>%s</title>' % _esc(title))
			svg.append('<circle cx="%.1f" cy="%.1f" r="6" fill="%s" stroke="#002b30" stroke-width="1.5"/>' % [px, py, color])
			svg.append('<text x="%.1f" y="%.1f" fill="#80deea" font-family="monospace" font-size="11">%s</text>' % [
				px + 8.0, py - 8.0, _esc(str(item.get("id", "?")))
			])
			svg.append('</g>')
		for spawn in chunk.get("spawns", []):
			spawn_count += 1
			var pos_arr: Array = spawn
			var x := float(pos_arr[0])
			var y := float(pos_arr[1])
			var z := float(pos_arr[2])
			var px := _wx(x, origin_x, scale)
			var py := _wz(z, origin_z, scale)
			svg.append('<g><title>%s</title>' % _esc("спавн\npos: %.2f, %.2f, %.2f" % [x, y, z]))
			svg.append('<path d="M%.1f %.1f L%.1f %.1f L%.1f %.1f Z" fill="#eceff1" stroke="#000" stroke-width="0.8"/>' % [
				px, py - 6.0, px + 6.0, py + 5.0, px - 6.0, py + 5.0
			])
			svg.append('</g>')

	svg.append('</g>')

	# Легенда.
	var lx := map_w + PADDING * 2.0
	svg.append('<g id="legend" font-family="monospace" font-size="11" fill="#d7dde2">')
	svg.append('<rect x="%.1f" y="%.1f" width="%.1f" height="%.1f" fill="#181b1f" stroke="#3c444c"/>' % [
		lx - 8.0, PADDING - 8.0, LEGEND_WIDTH - 8.0, total_h - PADDING * 2.0 + 8.0
	])
	var ly := PADDING + 12.0
	svg.append('<text x="%.1f" y="%.1f" font-size="16" fill="#fff">%s</text>' % [lx, ly, _esc(location)])
	ly += 20.0
	svg.append('<text x="%.1f" y="%.1f">чанков: %d, клетка %.0f м</text>' % [lx, ly, chunks.size(), CELL_SIZE])
	ly += 16.0
	svg.append('<text x="%.1f" y="%.1f">высота: %.2f..%.2f м</text>' % [lx, ly, min_h, max_h])
	ly += 22.0
	svg.append('<text x="%.1f" y="%.1f" fill="#80deea">NPC: %d</text>' % [lx, ly, npc_count])
	ly += 16.0
	svg.append('<text x="%.1f" y="%.1f" fill="#ffe082">объектов: %d</text>' % [lx, ly, object_count])
	ly += 16.0
	svg.append('<text x="%.1f" y="%.1f" fill="#eceff1">спавнов: %d</text>' % [lx, ly, spawn_count])
	ly += 20.0
	svg.append('<text x="%.1f" y="%.1f" fill="#a5d6a7">Пропы:</text>' % [lx, ly])
	ly += 15.0
	var scenes := prop_counts.keys()
	scenes.sort()
	for scene in scenes:
		if ly > total_h - PADDING - 16.0:
			break
		var color := _scene_color(str(scene))
		svg.append('<circle cx="%.1f" cy="%.1f" r="4" fill="%s"/>' % [lx + 5.0, ly - 4.0, color])
		svg.append('<text x="%.1f" y="%.1f">%s × %d</text>' % [
			lx + 15.0, ly, _esc(str(scene).get_file()), int(prop_counts[scene])
		])
		ly += 15.0
	if not missing_scenes.is_empty():
		ly = minf(ly + 8.0, total_h - PADDING - 16.0)
		svg.append('<text x="%.1f" y="%.1f" fill="#ff5252">Нет сцен:</text>' % [lx, ly])
		ly += 15.0
		for scene in missing_scenes:
			if ly > total_h - PADDING:
				break
			svg.append('<text x="%.1f" y="%.1f" fill="#ff5252">%s</text>' % [lx, ly, _esc(str(scene))])
			ly += 15.0
	svg.append('</g>')
	svg.append('</svg>')
	return "\n".join(svg) + "\n"

func _wx(x: float, origin_x: float, scale: float) -> float:
	return PADDING + (x - origin_x) * scale

func _wz(z: float, origin_z: float, scale: float) -> float:
	return PADDING + (z - origin_z) * scale

func _svg_rect(out: PackedStringArray, x: float, y: float, w: float, h: float, fill: String, stroke: String) -> void:
	var stroke_attr := ' stroke="%s" stroke-width="1"' % stroke if stroke != "" else ""
	out.append('<rect x="%.1f" y="%.1f" width="%.1f" height="%.1f" fill="%s"%s/>' % [x, y, w, h, fill, stroke_attr])

func _terrain_height(terrain: Dictionary, x: float, z: float) -> float:
	if str(terrain.get("type", "flat")) == "flat":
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

func _scene_exists(assets_dir: String, path: String) -> bool:
	if path == "":
		return true
	if not path.begins_with("res://assets/"):
		return false
	return FileAccess.file_exists(assets_dir.path_join(path.trim_prefix("res://assets/")))

func _scene_color(scene: String) -> String:
	var file := scene.get_file()
	if file.contains("tree"):
		return "#66bb6a"
	if file.contains("crate"):
		return "#ffa726"
	if file.contains("campfire"):
		return "#ff7043"
	return "#b0bec5"

func _same_point(a: Variant, b: Variant) -> bool:
	if typeof(a) != TYPE_ARRAY or typeof(b) != TYPE_ARRAY or a.size() < 3 or b.size() < 3:
		return false
	return absf(float(a[0]) - float(b[0])) < 1e-4 \
		and absf(float(a[1]) - float(b[1])) < 1e-4 \
		and absf(float(a[2]) - float(b[2])) < 1e-4

func _esc(value: String) -> String:
	return value.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;").replace('"', "&quot;")
