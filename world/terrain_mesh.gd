extends RefCounted

static func build(heights: PackedFloat32Array, w: int, hgt: int, step: float) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for j in hgt:
		for i in w:
			var hl := heights[j * w + maxi(i - 1, 0)]
			var hr := heights[j * w + mini(i + 1, w - 1)]
			var hu := heights[maxi(j - 1, 0) * w + i]
			var hd := heights[mini(j + 1, hgt - 1) * w + i]
			var normal := Vector3(-(hr - hl) / (2.0 * step), 1.0, -(hd - hu) / (2.0 * step))
			st.set_normal(normal.normalized())
			st.set_uv(Vector2(float(i) / float(w - 1), float(j) / float(hgt - 1)))
			st.add_vertex(Vector3(i * step, heights[j * w + i], j * step))
	for j in hgt - 1:
		for i in w - 1:
			var a := j * w + i
			var b := a + 1
			var c := a + w
			var d := c + 1
			st.add_index(a)
			st.add_index(b)
			st.add_index(c)
			st.add_index(b)
			st.add_index(d)
			st.add_index(c)
	return st.commit()
