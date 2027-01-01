extends Node

# One-off: patches the grass shader and re-renders the tree billboards.
func _ready() -> void:
	var path := "res://shaders/grass.gdshader"
	var code := FileAccess.get_file_as_string(path)
	if not code.contains("pointed blades"):
		code = code.replace("= 0.16;", "= 0.035;").replace("void fragment() {", """void fragment() {
	if (card_mode) {
		// Cut the card into thin pointed blades of uneven height.
		float x = UV.x * 22.0;
		float tall = 0.45 + 0.55 * fract(sin(floor(x) * 91.7 + v_variant * 17.0) * 437.5);
		if (v_height > tall * (1.0 - abs(fract(x) - 0.5) * 1.5)) {
			discard;
		}
	}""")
		FileAccess.open(path, FileAccess.WRITE).store_string(code)

	var view := SubViewport.new()
	view.size = Vector2i(512, 512)
	view.transparent_bg = true
	view.own_world_3d = true
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(view)
	var camera := Camera3D.new()
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	view.add_child(camera)
	var model := MeshInstance3D.new()
	view.add_child(model)
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.vertex_color_use_as_albedo = true
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	model.material_override = mat
	for name in PropMeshes.TREES:
		if PropMeshes.billboard_texture(name) == null:
			continue
		var side := PropMeshes.billboard_size(name)
		model.mesh = PropMeshes.species(name)
		print(name, " tris ", model.mesh.surface_get_array_len(0) / 3, " box ", model.mesh.get_aabb().size)
		camera.size = side
		camera.position = Vector3(0, side * 0.5, side * 2.0)
		camera.far = side * 5.0
		for i in 3:
			await RenderingServer.frame_post_draw
		view.get_texture().get_image().save_png("res://textures/billboards/%s.png" % name)
	print("BAKED")
	get_tree().quit()
