extends Node3D

@export var cam_offset := Vector3(0.0, 0.0, 30.0)
@export var cam_pitch_deg := -7.0
@export var cam_fov := 34.0
var _last_cam_offset := Vector3.INF
var _last_cam_pitch := INF

const SIDES := 18
const MESH_MAX := 42
const INITIAL_MESH_LENGTH := 80.0
const INITIAL_RADIUS := 100.0
const CAVE_LENGTH := 1000
const LOGIC_HZ := 25.0

enum State { IDLE, TOUCH, BROKEN_SHIP, CRASH, WIN }
var state := State.IDLE

var radius := INITIAL_RADIUS
var mesh_length := INITIAL_MESH_LENGTH
var frame_counter := 0
var last_dist := 0.0
var speed_sum := 0.0
var start_time_ms := 0
var broken_counter := 0.0

var ring_points: Array[PackedVector3Array] = []
var ring_centers: Array[Vector3] = []
var ring_meshes: Array[MeshInstance3D] = []
var prev_cut: PackedVector3Array

var builder_transform := Transform3D.IDENTITY
var curve_num := 0
var curve_alpha := 0.0
var curve_beta := 0.0

var ship_group: Node3D
var ship_mesh_node: Node3D
var spot_light: SpotLight3D
var camera: Camera3D
var env: Environment
var stars_sphere: MeshInstance3D

var ship_speed := 0.0
var ship_alpha := 0.0
var ship_beta := 0.0
var ship_dalpha := 0.12
var thrusting := false
static var blue_mode := false
static var show_hud := false
static var _hud_initialized := false
static var retro_fps := false
static var motion_controls := false
static var is_fullscreen := true
var _alt_enter_was := false
var _f3_was_pressed := false
var _joy_l1_was := false
var _motion_joy_id := -1
static var _motion_zero_grav := Vector3.ZERO
static var _motion_calibrated := false
var _motion_recal_frames := 0
var _f2_was_pressed := false
var _joy_start_was := false
var _joy_back_was := false
var _joy_a_was := false
var _f5_was_pressed := false
var _f4_was_pressed := false
var show_scores := false
var touch_stick := Vector2.ZERO
var touch_boost := false
var _touch_joy_idx := -1
var _touch_joy_origin := Vector2.ZERO
var _touch_base: Control
var _touch_knob: Control
var _touch_boost_btn: Control
var _top_bar: HBoxContainer
var _hud_btn_bar: HFlowContainer
var _btn_fps: Button
var _btn_motion: Button
var _btn_theme: Button
var _f1_was_pressed := false

var crash_speed := 0.0
var crash_spin := 0.0
var crash_amp := 0.0
var crash_transform := Transform3D.IDENTITY

var blocks: Array[Dictionary] = []
var hud_label: Label
var music_player: AudioStreamPlayer
var sfx_crash: AudioStreamPlayer
var sfx_graze: AudioStreamPlayer
var music_queue: Array[Dictionary] = []
var music_loops_left := 0
var thruster_left: GPUParticles3D
var thruster_right: GPUParticles3D

func _ready() -> void:
	randomize()
	process_mode = Node.PROCESS_MODE_ALWAYS
	Input.mouse_mode = Input.MOUSE_MODE_HIDDEN
	_setup_environment_and_stars()
	_setup_ship_and_camera()
	if not _hud_initialized:
		show_hud = OS.has_feature("web") or DisplayServer.is_touchscreen_available()
		_hud_initialized = true
	_setup_ui()
	_setup_touch_controls()
	_sync_hud_visibility()
	DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN if is_fullscreen else DisplayServer.WINDOW_MODE_WINDOWED)
	Engine.max_fps = 25 if retro_fps else 0
	_init_cave()
	_init_blocks()
	_setup_audio()
	_setup_thrusters()
	start_time_ms = Time.get_ticks_msec()
	_apply_color_theme()

func _setup_environment_and_stars() -> void:
	var world_env := WorldEnvironment.new()
	env = Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color.BLACK
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color8(4, 1, 0)
	env.fog_enabled = true
	env.fog_mode = Environment.FOG_MODE_EXPONENTIAL
	env.fog_light_color = Color.BLACK
	env.fog_density = 0.00055
	world_env.environment = env
	add_child(world_env)

	stars_sphere = MeshInstance3D.new()
	var sphere := SphereMesh.new()
	sphere.radius = 2500.0
	sphere.height = 5000.0
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.cull_mode = BaseMaterial3D.CULL_FRONT
	var star_img := Image.create(2048, 1024, false, Image.FORMAT_RGB8)
	star_img.fill(Color(0.012, 0.004, 0.024))
	var star_palette := [
		Color(1.0, 0.98, 1.0),
		Color(0.82, 0.62, 1.0),
		Color(1.0, 0.64, 0.86),
		Color(0.68, 0.52, 0.96),
		Color(1.0, 0.78, 0.68)
	]
	for i in range(2800):
		var sx := randi() % 2048
		var sy := randi() % 1024
		var col: Color = star_palette[randi() % star_palette.size()] * randf_range(0.45, 1.0)
		star_img.set_pixel(sx, sy, col)
		if randf() < 0.14 and sx + 1 < 2048 and sy + 1 < 1024:
			star_img.set_pixel(sx + 1, sy, col * 0.55)
			star_img.set_pixel(sx, sy + 1, col * 0.55)
	mat.albedo_texture = ImageTexture.create_from_image(star_img)
	mat.albedo_color = Color.WHITE
	mat.uv1_scale = Vector3(5.0, 3.0, 1.0)
	sphere.material = mat
	stars_sphere.mesh = sphere
	stars_sphere.visible = false
	add_child(stars_sphere)

func _setup_ship_and_camera() -> void:
	ship_group = Node3D.new()
	add_child(ship_group)

	if ResourceLoader.exists("res://assets/spaceship.obj"):
		var mesh_inst := MeshInstance3D.new()
		mesh_inst.mesh = load("res://assets/spaceship.obj")
		var mat := StandardMaterial3D.new()
		mat.albedo_color = Color8(200, 40, 40)
		if ResourceLoader.exists("res://assets/ediM-480.jpg"):
			var raw_tex: Texture2D = load("res://assets/ediM-480.jpg")
			var img := raw_tex.get_image()
			img.convert(Image.FORMAT_RGB8)
			for y in range(img.get_height()):
				for x in range(img.get_width()):
					var c := img.get_pixel(x, y)
					var g := c.get_luminance()
					img.set_pixel(x, y, Color(lerpf(g, c.r, 0.22), lerpf(g, c.g, 0.22), lerpf(g, c.b, 0.22)))
			mat.albedo_texture = ImageTexture.create_from_image(img)
			mat.albedo_color = Color.WHITE
		mat.disable_ambient_light = true
		mesh_inst.material_override = mat
		mesh_inst.layers = 2
		mesh_inst.scale = Vector3.ONE * 0.05
		ship_mesh_node = mesh_inst
	else:
		var mesh_inst := MeshInstance3D.new()
		var prism := PrismMesh.new()
		prism.size = Vector3(8.0, 2.0, 12.0)
		var mat := StandardMaterial3D.new()
		mat.albedo_color = Color8(200, 40, 40)
		if ResourceLoader.exists("res://assets/ediM-480.jpg"):
			var raw_tex: Texture2D = load("res://assets/ediM-480.jpg")
			var img := raw_tex.get_image()
			img.convert(Image.FORMAT_RGB8)
			for y in range(img.get_height()):
				for x in range(img.get_width()):
					var c := img.get_pixel(x, y)
					var g := c.get_luminance()
					img.set_pixel(x, y, Color(lerpf(g, c.r, 0.22), lerpf(g, c.g, 0.22), lerpf(g, c.b, 0.22)))
			mat.albedo_texture = ImageTexture.create_from_image(img)
			mat.albedo_color = Color.WHITE
		prism.material = mat
		mesh_inst.mesh = prism
		mesh_inst.rotation_degrees.x = -90.0
		ship_mesh_node = mesh_inst

	ship_mesh_node.position = Vector3(0, -4.0, 0)
	ship_group.add_child(ship_mesh_node)

	spot_light = SpotLight3D.new()
	spot_light.position = Vector3(0, -1.0, 2.0)
	spot_light.light_color = Color8(255, 255, 130)
	spot_light.light_energy = 185.0
	spot_light.light_cull_mask = 1
	spot_light.spot_range = 2500.0
	spot_light.spot_angle = 50.0
	spot_light.spot_angle_attenuation = 2.6
	spot_light.spot_attenuation = 0.25
	ship_group.add_child(spot_light)

	var ship_light := OmniLight3D.new()
	ship_light.position = Vector3(0, 2.0, 8.0)
	ship_light.light_color = Color.WHITE
	ship_light.light_energy = 12.5
	ship_light.light_cull_mask = 2
	ship_light.omni_range = 30.0
	ship_group.add_child(ship_light)

	var cave_fill_light := OmniLight3D.new()
	cave_fill_light.position = Vector3(0, 0.0, 30.0)
	cave_fill_light.light_color = Color8(255, 175, 65)
	cave_fill_light.light_energy = 22.0
	cave_fill_light.omni_range = 120.0
	cave_fill_light.omni_attenuation = 1.8
	cave_fill_light.light_cull_mask = 5
	ship_group.add_child(cave_fill_light)

	camera = Camera3D.new()
	camera.fov = cam_fov
	camera.far = 4000.0
	camera.position = Vector3(0, 4.0, 20.0)
	add_child(camera)

func _setup_ui() -> void:
	var canvas := CanvasLayer.new()
	add_child(canvas)
	hud_label = Label.new()
	hud_label.position = Vector2(24, 24)
	hud_label.add_theme_font_size_override("font_size", 22)
	hud_label.add_theme_constant_override("outline_size", 4)
	hud_label.add_theme_color_override("font_outline_color", Color.BLACK)

	_hud_btn_bar = HFlowContainer.new()
	_hud_btn_bar.position = Vector2(18, 54)
	_hud_btn_bar.custom_minimum_size = Vector2(680, 0)
	_hud_btn_bar.add_theme_constant_override("h_separation", 12)
	_hud_btn_bar.add_theme_constant_override("v_separation", 10)
	_hud_btn_bar.process_mode = Node.PROCESS_MODE_ALWAYS
	hud_label.add_child(_hud_btn_bar)

	var btn_hide := Button.new()
	btn_hide.text = "[F1] Hide HUD"
	btn_hide.focus_mode = Control.FOCUS_NONE
	btn_hide.pressed.connect(func():
		show_hud = false
		_sync_hud_visibility()
	)
	_hud_btn_bar.add_child(btn_hide)

	_btn_fps = Button.new()
	_btn_fps.focus_mode = Control.FOCUS_NONE
	_btn_fps.pressed.connect(func():
		retro_fps = not retro_fps
		Engine.max_fps = 25 if retro_fps else 0
	)
	_hud_btn_bar.add_child(_btn_fps)

	_btn_motion = Button.new()
	_btn_motion.focus_mode = Control.FOCUS_NONE
	_btn_motion.pressed.connect(func():
		motion_controls = not motion_controls
		if motion_controls:
			_motion_calibrated = false
			_motion_recal_frames = 3
	)
	_hud_btn_bar.add_child(_btn_motion)

	var btn_scores := Button.new()
	btn_scores.text = "[F4] High Scores"
	btn_scores.focus_mode = Control.FOCUS_NONE
	btn_scores.pressed.connect(func():
		_toggle_high_scores()
	)
	_hud_btn_bar.add_child(btn_scores)

	_btn_theme = Button.new()
	_btn_theme.focus_mode = Control.FOCUS_NONE
	_btn_theme.pressed.connect(func():
		blue_mode = not blue_mode
		_apply_color_theme()
	)
	_hud_btn_bar.add_child(_btn_theme)

	var btn_fs := Button.new()
	btn_fs.text = "[Alt+Enter] Fullscreen"
	btn_fs.focus_mode = Control.FOCUS_NONE
	btn_fs.pressed.connect(func():
		is_fullscreen = DisplayServer.window_get_mode() != DisplayServer.WINDOW_MODE_FULLSCREEN
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN if is_fullscreen else DisplayServer.WINDOW_MODE_WINDOWED)
	)
	_hud_btn_bar.add_child(btn_fs)
	for b in _hud_btn_bar.get_children():
		if b is Button:
			b.custom_minimum_size = Vector2(0, 54)
			b.add_theme_font_size_override("font_size", 20)
	canvas.add_child(hud_label)

func _init_cave() -> void:
	ring_points.resize(MESH_MAX)
	ring_centers.resize(MESH_MAX)
	ring_meshes.resize(MESH_MAX)

	prev_cut = PackedVector3Array()
	for i in range(SIDES):
		var a := (i + 1) * 2.0 * PI / SIDES
		var x := radius * cos(a)
		var y := radius * sin(a)
		var z := -mesh_length * ((i + 1) % 2) / 2.0
		prev_cut.append(Vector3(x, y, z))

	builder_transform = Transform3D.IDENTITY.translated(Vector3(0, 0, -MESH_MAX * mesh_length))

	var cave_shader := Shader.new()
	cave_shader.code = """
shader_type spatial;
render_mode unshaded, cull_disabled;
uniform bool blue_mode = false;
void fragment() {
	float ndv = clamp(abs(dot(normalize(NORMAL), normalize(VIEW))), 0.0, 1.0);
	float dist = length(VERTEX);
	float fog = smoothstep(2350.0, 650.0, dist);
	float dither = fract(sin(dot(floor(FRAGCOORD.xy), vec2(12.9898, 78.233))) * 43758.5453) * 0.03;
	float dist_boost = clamp((dist - 120.0) / 1100.0, 0.0, 0.38) * smoothstep(0.26, 0.52, ndv);
	float lum = clamp(pow(ndv, 1.05) * 1.32 + dist_boost + dither, 0.0, 1.0);
	vec3 dark_col = blue_mode ? vec3(0.02, 0.06, 0.22) : vec3(0.16, 0.04, 0.0);
	vec3 mid_col  = blue_mode ? vec3(0.02, 0.24, 0.95) : vec3(0.95, 0.16, 0.0);
	vec3 high_col = blue_mode ? vec3(0.22, 0.68, 1.00) : vec3(1.00, 0.52, 0.01);
	vec3 col = mix(dark_col, mid_col, smoothstep(0.12, 0.58, lum));
	col = mix(col, high_col, smoothstep(0.52, 0.78, lum));
	float vig = clamp(1.30 - length(SCREEN_UV - 0.5) * 1.45, 0.05, 1.0);
	vec3 final_col = col * fog * vig;
	if (OUTPUT_IS_SRGB) {
		final_col = pow(max(final_col, vec3(0.0)), vec3(0.4545));
	}
	ALBEDO = final_col;
}
"""
	for i in range(MESH_MAX):
		var mi := MeshInstance3D.new()
		var mat := ShaderMaterial.new()
		mat.shader = cave_shader
		mat.set_shader_parameter("blue_mode", blue_mode)
		mi.material_override = mat
		add_child(mi)
		ring_meshes[i] = mi
		_build_cave_section(i, -(i + 1) * mesh_length, true)

func _build_cave_section(idx: int, fixed_z: float, use_fixed_z: bool) -> void:
	radius *= 0.9994
	mesh_length *= 0.9998
	var next_cut := PackedVector3Array()

	for i in range(SIDES):
		var a := (i + 1) * 2.0 * PI / SIDES
		var x := radius * cos(a)
		var y := radius * sin(a)
		var rand_vec := Vector3(randf_range(-1, 1), randf_range(-1, 1), randf_range(-1, 1)).normalized() * randf()
		if use_fixed_z:
			next_cut.append(Vector3(x, y, fixed_z) + (radius * rand_vec / 4.8))
		else:
			next_cut.append((builder_transform * Vector3(x, y, 0.0)) + (radius * rand_vec / 4.8))

	ring_centers[idx] = Vector3(0, 0, fixed_z) if use_fixed_z else builder_transform.origin

	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for n in range(SIDES):
		var n_next := (n + 1) % SIDES
		var a0 := prev_cut[n]
		var b0 := next_cut[n]
		var a1 := prev_cut[n_next]
		var b1 := next_cut[n_next]

		var n1 := (b0 - a0).cross(a1 - a0).normalized()
		st.set_normal(n1); st.add_vertex(a0)
		st.set_normal(n1); st.add_vertex(a1)
		st.set_normal(n1); st.add_vertex(b0)

		var n2 := (b1 - b0).cross(a1 - b0).normalized()
		st.set_normal(n2); st.add_vertex(b0)
		st.set_normal(n2); st.add_vertex(a1)
		st.set_normal(n2); st.add_vertex(b1)
	ring_meshes[idx].mesh = st.commit()
	prev_cut = next_cut

func _init_blocks() -> void:
	var stone_mesh := SphereMesh.new()
	stone_mesh.radius = 22.0
	stone_mesh.height = 44.0
	stone_mesh.radial_segments = 5
	stone_mesh.rings = 3

	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color8(220, 80, 30)
	mat.emission_enabled = false
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_PER_VERTEX
	mat.roughness = 0.85
	mat.metallic_specular = 0.1
	if ResourceLoader.exists("res://assets/ediM-427.jpg"):
		mat.albedo_texture = load("res://assets/ediM-427.jpg")
		mat.albedo_color = Color8(185, 80, 50)

	for i in range(5):
		var mi := MeshInstance3D.new()
		mi.mesh = stone_mesh
		mi.material_override = mat
		var z := 2000.0 + randf() * 3200.0
		mi.position = Vector3(randf_range(-50, 50), randf_range(-50, 50), -z)
		add_child(mi)
		blocks.append({
			"node": mi,
			"dalpha": deg_to_rad(randf_range(-5.0, 5.0)),
			"dbeta": deg_to_rad(randf_range(-5.0, 5.0)),
			"counter": (z / 10.0) + 250.0
		})

func _move_cave_builder(dist: float) -> void:
	curve_num -= 1
	if curve_num <= 0:
		curve_num = 1 + randi() % 12
		curve_alpha = 0.0
		curve_beta = 0.0
		if randi() % 3 == 0:
			curve_alpha = deg_to_rad((randi() % 11 - 5) / 2.0)
		if randi() % 3 == 0:
			curve_beta = deg_to_rad((randi() % 11 - 5) / 2.0)
	builder_transform = builder_transform.rotated_local(Vector3.RIGHT, curve_alpha)
	builder_transform = builder_transform.rotated_local(Vector3.UP, curve_beta)
	builder_transform = builder_transform.translated_local(Vector3(0, 0, -dist))

func _closest_point_on_tunnel(pos: Vector3) -> Vector3:
	var n := (frame_counter + 2) % MESH_MAX
	var m := (frame_counter + 3) % MESH_MAX
	var b := ring_centers[n]
	var c := ring_centers[m]
	var ek := c - b
	if ek.length_squared() == 0.0:
		return pos
	var e := ek.normalized()
	var u := pos - b
	return b + u.dot(e) * e

func _process(delta: float) -> void:
	if OS.has_feature("web") and music_player and music_player.stream and not music_player.playing and not get_tree().paused and not show_scores and (state == State.IDLE or state == State.BROKEN_SHIP):
		_play_next_web_music()
	var f1_now := Input.is_key_pressed(KEY_F1)
	if f1_now and not _f1_was_pressed:
		show_hud = not show_hud
		_sync_hud_visibility()
	DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN if is_fullscreen else DisplayServer.WINDOW_MODE_WINDOWED)
	Engine.max_fps = 25 if retro_fps else 0
	_f1_was_pressed = f1_now

	var f2_now := Input.is_key_pressed(KEY_F2)
	if f2_now and not _f2_was_pressed:
		retro_fps = not retro_fps
		Engine.max_fps = 25 if retro_fps else 0
	_f2_was_pressed = f2_now

	var cur_jid := Input.get_connected_joypads()[0] if Input.get_connected_joypads().size() > 0 else -1
	if cur_jid != _motion_joy_id:
		_motion_joy_id = cur_jid
		if _motion_joy_id >= 0 and Input.has_joy_motion_sensors(_motion_joy_id):
			Input.set_joy_motion_sensors_enabled(_motion_joy_id, true)
			_motion_recal_frames = 3

	var f3_now := Input.is_key_pressed(KEY_F3)
	var joy_l1 := cur_jid >= 0 and Input.is_joy_button_pressed(cur_jid, JOY_BUTTON_LEFT_SHOULDER)
	if (f3_now and not _f3_was_pressed) or (joy_l1 and not _joy_l1_was):
		motion_controls = not motion_controls
		if motion_controls:
			_motion_calibrated = false
			_motion_recal_frames = 3
	_f3_was_pressed = f3_now
	_joy_l1_was = joy_l1

	var f4_now := Input.is_key_pressed(KEY_F4)
	if f4_now and not _f4_was_pressed and (state == State.IDLE or state == State.BROKEN_SHIP):
		show_scores = not show_scores
		get_tree().paused = show_scores
		if music_player:
			music_player.stream_paused = show_scores
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE if show_scores else Input.MOUSE_MODE_HIDDEN
		if show_scores:
			hud_label.visible = true
			hud_label.anchor_left = 0.0
			hud_label.anchor_right = 1.0
			hud_label.anchor_top = 0.0
			hud_label.anchor_bottom = 1.0
			hud_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			hud_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
			hud_label.add_theme_font_size_override("font_size", 32)
			var top5 := _load_high_scores()
			var body := _format_leaderboard(top5) if top5.size() > 0 else "--- TOP 5 HIGH SCORES ---\n\nNo scores recorded yet!"
			hud_label.text = "%s\n\nPress F4 or Esc to resume" % body
		else:
			hud_label.anchor_left = 0.0
			hud_label.anchor_right = 0.0
			hud_label.anchor_top = 0.0
			hud_label.anchor_bottom = 0.0
			hud_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
			hud_label.vertical_alignment = VERTICAL_ALIGNMENT_TOP
			hud_label.add_theme_font_size_override("font_size", 22)
			hud_label.visible = show_hud
	_f4_was_pressed = f4_now

	var f5_now := Input.is_key_pressed(KEY_F5)
	if f5_now and not _f5_was_pressed:
		blue_mode = not blue_mode
		_apply_color_theme()
	_f5_was_pressed = f5_now

	var alt_enter_now := Input.is_key_pressed(KEY_ALT) and (Input.is_key_pressed(KEY_ENTER) or Input.is_key_pressed(KEY_KP_ENTER))
	if alt_enter_now and not _alt_enter_was:
		is_fullscreen = DisplayServer.window_get_mode() != DisplayServer.WINDOW_MODE_FULLSCREEN
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN if is_fullscreen else DisplayServer.WINDOW_MODE_WINDOWED)
	_alt_enter_was = alt_enter_now
	var joy_id := Input.get_connected_joypads()[0] if Input.get_connected_joypads().size() > 0 else -1
	var joy_back := joy_id >= 0 and Input.is_joy_button_pressed(joy_id, JOY_BUTTON_BACK)
	if joy_back and not _joy_back_was:
		show_hud = not show_hud
		_sync_hud_visibility()
	DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN if is_fullscreen else DisplayServer.WINDOW_MODE_WINDOWED)
	_joy_back_was = joy_back

	var joy_start := joy_id >= 0 and Input.is_joy_button_pressed(joy_id, JOY_BUTTON_START)
	var pause_pressed := Input.is_action_just_pressed("ui_cancel") or (joy_start and not _joy_start_was)
	_joy_start_was = joy_start
	if pause_pressed:
		if show_scores:
			show_scores = false
			get_tree().paused = false
			if music_player:
				music_player.stream_paused = false
			Input.mouse_mode = Input.MOUSE_MODE_HIDDEN
			hud_label.anchor_left = 0.0
			hud_label.anchor_right = 0.0
			hud_label.anchor_top = 0.0
			hud_label.anchor_bottom = 0.0
			hud_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
			hud_label.vertical_alignment = VERTICAL_ALIGNMENT_TOP
			hud_label.add_theme_font_size_override("font_size", 22)
			hud_label.visible = show_hud
			return
		get_tree().paused = not get_tree().paused
		if music_player:
			music_player.stream_paused = get_tree().paused
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE if get_tree().paused else Input.MOUSE_MODE_HIDDEN
		hud_label.visible = true if get_tree().paused else show_hud
		if get_tree().paused:
			hud_label.text = "PAUSED\nPress Esc or Start to resume"
		return
	if get_tree().paused:
		_update_camera(0.016)
		return
	var step := delta * LOGIC_HZ
	var joy_a := joy_id >= 0 and Input.is_joy_button_pressed(joy_id, JOY_BUTTON_A)
	var restart_pressed := Input.is_action_just_pressed("ui_accept") or (joy_a and not _joy_a_was)
	_joy_a_was = joy_a
	if restart_pressed and (state == State.CRASH or state == State.WIN):
		get_tree().reload_current_scene()
		return

	_update_ship(step)
	_update_blocks(step)
	_update_tunnel_and_collisions(step)
	_update_camera(step)
	if stars_sphere and stars_sphere.visible:
		stars_sphere.global_position = ship_group.global_position

func _update_ship(step: float) -> void:
	match state:
		State.IDLE, State.BROKEN_SHIP:
			ship_alpha *= pow(0.95, step)
			ship_beta *= pow(0.90, step)
			var k := 0.1 * step
			var jid := Input.get_connected_joypads()[0] if Input.get_connected_joypads().size() > 0 else -1
			var stick_x := 0.0
			var stick_y := 0.0
			if jid >= 0:
				var raw_x := Input.get_joy_axis(jid, JOY_AXIS_LEFT_X)
				var raw_y := Input.get_joy_axis(jid, JOY_AXIS_LEFT_Y)
				if absf(raw_x) > 0.15:
					stick_x = signf(raw_x) * ((absf(raw_x) - 0.15) / 0.85)
				if absf(raw_y) > 0.15:
					stick_y = signf(raw_y) * ((absf(raw_y) - 0.15) / 0.85)
				if Input.is_joy_button_pressed(jid, JOY_BUTTON_DPAD_LEFT):
					stick_x = -1.0
				elif Input.is_joy_button_pressed(jid, JOY_BUTTON_DPAD_RIGHT):
					stick_x = 1.0
				if Input.is_joy_button_pressed(jid, JOY_BUTTON_DPAD_UP):
					stick_y = -1.0
				elif Input.is_joy_button_pressed(jid, JOY_BUTTON_DPAD_DOWN):
					stick_y = 1.0
				if motion_controls and Input.has_joy_motion_sensors(jid):
					var grav := Input.get_joy_gravity(jid)
					if grav.length_squared() < 0.1:
						grav = Input.get_joy_accelerometer(jid)
					if _motion_recal_frames > 0:
						_motion_recal_frames -= 1
					elif not _motion_calibrated and grav.length_squared() > 0.1:
						_motion_zero_grav = grav
						_motion_calibrated = true
					var delta_g := grav - _motion_zero_grav
					var gyro := Input.get_joy_gyroscope(jid)
					var tilt_x := clampf(delta_g.x / 3.6, -1.0, 1.0)
					var tilt_y := clampf(delta_g.z / 3.4, -1.0, 1.0)
					var dz := 0.14
					if absf(tilt_x) > dz:
						var nx := signf(tilt_x) * pow((absf(tilt_x) - dz) / (1.0 - dz), 1.5)
						stick_x = clampf(stick_x + nx * 0.85 - gyro.z * 0.02, -1.0, 1.0)
					if absf(tilt_y) > dz:
						var ny := signf(tilt_y) * pow((absf(tilt_y) - dz) / (1.0 - dz), 1.5)
						stick_y = clampf(stick_y + ny * 0.85 + gyro.x * 0.02, -1.0, 1.0)

			if Input.is_key_pressed(KEY_LEFT) or Input.is_key_pressed(KEY_A) or Input.is_key_pressed(KEY_S):
				ship_alpha += (ship_dalpha + 0.02) * step
			elif Input.is_key_pressed(KEY_RIGHT) or Input.is_key_pressed(KEY_D) or Input.is_key_pressed(KEY_F):
				ship_alpha -= (ship_dalpha + 0.02) * step
			elif stick_x != 0.0 or touch_stick.x != 0.0:
				ship_alpha -= clampf(stick_x + touch_stick.x, -1.0, 1.0) * (ship_dalpha + 0.02) * step
			else:
				ship_dalpha = 0.12

			if Input.is_key_pressed(KEY_DOWN) or Input.is_key_pressed(KEY_E):
				ship_beta += k
			elif Input.is_key_pressed(KEY_UP) or Input.is_key_pressed(KEY_W):
				ship_beta -= k
			elif stick_y != 0.0 or touch_stick.y != 0.0:
				ship_beta += clampf(stick_y + touch_stick.y, -1.0, 1.0) * k

			ship_speed = min(ship_speed, 60.0)
			if ship_speed < 15.0:
				ship_speed += 0.5 * step

			var joy_boost := jid >= 0 and (Input.get_joy_axis(jid, JOY_AXIS_TRIGGER_RIGHT) > 0.25 or Input.is_joy_button_pressed(jid, JOY_BUTTON_A) or Input.is_joy_button_pressed(jid, JOY_BUTTON_RIGHT_SHOULDER))
			if state == State.IDLE and (Input.is_key_pressed(KEY_SHIFT) or joy_boost or touch_boost):
				ship_speed += 0.4 * step
				thrusting = true
				_set_thruster_mode(true, false)
			else:
				thrusting = false
				if state == State.IDLE:
					_set_thruster_mode(false, false)
				ship_speed = maxf(15.0, ship_speed * pow(0.985, step))

			if state == State.BROKEN_SHIP:
				broken_counter += step
				var shake := maxf(0.0, 3.0 - (broken_counter * 3.0 / 50.0))
				ship_group.position += Vector3(randf_range(-1, 1), randf_range(-1, 1), randf_range(-1, 1)) * shake * step
				if broken_counter >= 50.0:
					state = State.IDLE

		State.TOUCH:
			if sfx_graze and sfx_graze.stream:
				sfx_graze.play()
			_set_thruster_mode(true, true)
			var cv := _closest_point_on_tunnel(ship_group.position)
			ship_group.position = (0.3 * cv) + (0.7 * ship_group.position) + Vector3(0, 0, 1.0)
			broken_counter = 0.0
			state = State.BROKEN_SHIP

		State.CRASH:
			ship_speed *= pow(0.7, step)
			if ship_speed < 0.01:
				ship_speed = 0.0
			return

	if ship_mesh_node:
		ship_mesh_node.rotation_degrees.x = lerpf(ship_mesh_node.rotation_degrees.x, ship_beta * 18.0, 1.0 - pow(0.75, step))
		ship_mesh_node.rotation_degrees.z = lerpf(ship_mesh_node.rotation_degrees.z, ship_alpha * 14.0, 1.0 - pow(0.75, step))
	ship_group.rotate_object_local(Vector3.RIGHT, deg_to_rad(2.0 * ship_beta * step))
	ship_group.rotate_object_local(Vector3.UP, deg_to_rad(0.5 * ship_alpha * step))
	ship_group.rotate_object_local(Vector3.BACK, deg_to_rad(5.0 * ship_alpha * step))
	ship_group.translate_object_local(Vector3(0, 0, -ship_speed * step))

func _update_blocks(step: float) -> void:
	for b in blocks:
		var node: MeshInstance3D = b["node"]
		b["counter"] -= step
		if b["counter"] < 0.0:
			var rand_off := Vector3(randf_range(-1, 1), randf_range(-1, 1), randf_range(-1, 1)).normalized() * randf()
			node.position = builder_transform.origin + (0.55 * radius * rand_off)
			b["counter"] = (MESH_MAX * 10.0) + 80.0
		node.rotate_x(b["dalpha"] * step)
		node.rotate_y(b["dbeta"] * step)

		if state == State.IDLE or state == State.BROKEN_SHIP:
			var ship_center := ship_group.to_global(Vector3(0, -2.5, 0))
			var d := node.position.distance_to(ship_center)
			if d < 13.5:
				_trigger_crash()
			elif d < 16.5 and state == State.IDLE:
				state = State.TOUCH

func _update_tunnel_and_collisions(step: float) -> void:
	if state != State.IDLE and state != State.BROKEN_SHIP:
		return

	var n := (frame_counter + 2) % MESH_MAX
	var m := (frame_counter + 3) % MESH_MAX
	var b := ring_centers[n]
	var c := ring_centers[m]
	var a := ship_group.position
	var dist := ((a - b).cross(c - b)).length() / maxf(0.001, (b - c).length())

	if frame_counter >= CAVE_LENGTH + 35:
		var fps := Engine.get_frames_per_second()
		var pct := 100
		var score := maxi(10, int(speed_sum * 2.0) + int((minf(fps, 60.0) - 20.0) * 25.0) * pct / 100)
		hud_label.visible = true
		hud_label.visible = true
		hud_label.anchor_left = 0.0
		hud_label.anchor_right = 1.0
		hud_label.anchor_top = 0.0
		hud_label.anchor_bottom = 1.0
		hud_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		hud_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		var res := _record_score(score, 100, true)
		var banner := "★ NEW HIGH SCORE! ★\n" if res["is_new_best"] else ""
		hud_label.add_theme_font_size_override("font_size", 32)
		hud_label.text = "CAVE ESCAPED!\n%s\nFINAL SCORE: %d\n\n%s\n\nPress Enter or (A) to play again" % [banner, score, _format_leaderboard(res["top5"])]
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
		state = State.WIN
		return

	if frame_counter <= CAVE_LENGTH + MESH_MAX - 4:
		if dist >= radius * 0.99:
			_trigger_crash()
			return
		elif dist > radius * 0.93 and last_dist <= radius * 0.93 and state == State.IDLE:
			state = State.TOUCH

	var dist1 := b.distance_to(a)
	var dist2 := c.distance_to(a)
	if not ((dist1 + dist2) > mesh_length and dist1 < dist2):
		frame_counter += 1
		speed_sum += maxf(0.0, ship_speed - 15.0) * 0.08
		var fnum := (frame_counter - 1) % MESH_MAX
		if frame_counter == CAVE_LENGTH:
			_build_cave_section(fnum, 0.0, false)
			stars_sphere.visible = true
			stars_sphere.global_position = ship_group.global_position
			env.fog_enabled = false
		elif frame_counter < CAVE_LENGTH:
			_move_cave_builder(mesh_length)
			_build_cave_section(fnum, 0.0, false)

	last_dist = dist
	var pct := clampi(int(frame_counter * 100.0 / CAVE_LENGTH), 0, 100)
	var live_fps := Engine.get_frames_per_second()
	var live_score := maxi(10, int(speed_sum * 2.0) + int((minf(live_fps, 60.0) - 20.0) * 25.0) * pct / 100)
	var best_now := maxi(live_score, _get_best_score())
	hud_label.text = "Score: %d   Best: %d   Progress: %d%%   Speed: %d   FPS: %d%s" % [
		live_score, best_now, pct, roundi(ship_speed), live_fps,
		"   [BOOST]" if thrusting else ""
	]
	if _btn_fps:
		_btn_fps.text = "[F2] Retro FPS (25): %s" % ("ON" if retro_fps else "OFF")
	if _btn_motion:
		_btn_motion.text = "[F3 / L1] Motion: %s" % ("ON" if motion_controls else "OFF")
	if _btn_theme:
		_btn_theme.text = "[F5] %s" % ("Orange Theme" if blue_mode else "Blue Theme")
	if _hud_btn_bar:
		_hud_btn_bar.visible = show_hud and state != State.CRASH and state != State.WIN and not get_tree().paused and not show_scores

func _trigger_crash() -> void:
	state = State.CRASH
	if music_player:
		music_player.stop()
	if sfx_crash and sfx_crash.stream:
		sfx_crash.play()
	if thruster_left: thruster_left.emitting = false
	if thruster_right: thruster_right.emitting = false
	crash_speed = 0.9 * ship_speed
	crash_spin = deg_to_rad(randi() % 7 - 3)
	crash_amp = deg_to_rad(crash_speed / 4.0)
	crash_transform = ship_group.global_transform
	spot_light.light_energy = 1.0
	var pct := clampi(int(frame_counter * 100.0 / CAVE_LENGTH), 0, 99)
	var fps := Engine.get_frames_per_second()
	var score := maxi(10, int(speed_sum * 2.0) + int((minf(fps, 60.0) - 20.0) * 25.0) * pct / 100)
	hud_label.visible = true
	hud_label.anchor_left = 0.0
	hud_label.anchor_right = 1.0
	hud_label.anchor_top = 0.0
	hud_label.anchor_bottom = 1.0
	hud_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	hud_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	var res := _record_score(score, pct, false)
	var banner := "★ NEW HIGH SCORE! ★\n" if res["is_new_best"] else ""
	hud_label.add_theme_font_size_override("font_size", 32)
	hud_label.text = "SHIP DESTROYED!\n%s\nSCORE: %d  (Progress: %d%%)\n\n%s\n\nPress Enter or (A) to try again" % [banner, score, pct, _format_leaderboard(res["top5"])]
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE

func _update_camera(step: float) -> void:
	if not camera:
		return
	camera.fov = cam_fov
	if state == State.CRASH:
		var offset := Vector3(sin(Time.get_ticks_msec() * 0.002) * 50.0, 12.0, cos(Time.get_ticks_msec() * 0.002) * 50.0)
		camera.global_position = ship_group.global_position + offset
		camera.look_at(ship_group.global_position, Vector3.UP)
	else:
		var target := ship_group.global_transform
		var desired_basis := target.basis.rotated(target.basis.x.normalized(), deg_to_rad(cam_pitch_deg)).orthonormalized()
		var desired_pos := target.origin + desired_basis * cam_offset
		if get_tree().paused:
			if cam_offset != _last_cam_offset or cam_pitch_deg != _last_cam_pitch:
				_last_cam_offset = cam_offset
				_last_cam_pitch = cam_pitch_deg
				camera.global_basis = desired_basis
				camera.global_position = desired_pos
		else:
			camera.global_position = camera.global_position.lerp(desired_pos, 1.0 - pow(0.15, step))
			camera.global_basis = camera.global_basis.orthonormalized().slerp(desired_basis, 1.0 - pow(0.90, step))
		var cam_center := _closest_point_on_tunnel(camera.global_position)
		var cam_off := camera.global_position - cam_center
		if cam_off.length() > radius * 0.88:
			camera.global_position = cam_center + cam_off.normalized() * (radius * 0.88)

func _setup_audio() -> void:
	sfx_crash = AudioStreamPlayer.new()
	if ResourceLoader.exists("res://assets/audio/snd-439.wav"):
		sfx_crash.stream = load("res://assets/audio/snd-439.wav")
	add_child(sfx_crash)

	sfx_graze = AudioStreamPlayer.new()
	if ResourceLoader.exists("res://assets/audio/snd-445.wav"):
		sfx_graze.stream = load("res://assets/audio/snd-445.wav")
	add_child(sfx_graze)

	music_player = AudioStreamPlayer.new()
	music_player.volume_db = -3.0
	add_child(music_player)

	# Pre-concatenate MovieScript 2 - music.ls queue into a single gapless AudioStreamWAV (eliminates finished-signal gaps)
	var queue_spec: Array[Dictionary] = [{"path": "res://assets/audio/snd-451.wav", "loops": 1}]
	var loop_paths := [
		"res://assets/audio/snd-457.wav",
		"res://assets/audio/snd-463.wav",
		"res://assets/audio/snd-469.wav",
		"res://assets/audio/snd-475.wav"
	]
	for lp in loop_paths:
		queue_spec.append({"path": lp, "loops": 4})
	for i in range(40):
		queue_spec.append({"path": loop_paths[randi() % 4], "loops": 4})
		if randi() % 25 == 0:
			queue_spec.append({"path": "res://assets/audio/snd-451.wav", "loops": 1})
			queue_spec.append({"path": loop_paths[0], "loops": 4})
	queue_spec.append({"path": "res://assets/audio/snd-485.wav", "loops": 16})

	if OS.has_feature("web"):
		music_queue = queue_spec
		music_player.finished.connect(_play_next_web_music)
		_load_next_web_stem()
		return

	var cache := {}
	var combined := PackedByteArray()
	for item in queue_spec:
		var path: String = item["path"]
		if not cache.has(path) and ResourceLoader.exists(path):
			var wav := load(path) as AudioStreamWAV
			if wav and wav.data.size() > 0:
				for _once in range(1):
					var pcm := wav.data.duplicate()
					var total_samples := pcm.size() / 2
					var ramp := mini(352, total_samples / 4)
					for r in range(ramp):
						var w := 0.5 * (1.0 - cos(PI * float(r) / float(ramp)))
						pcm.encode_s16(r * 2, int(pcm.decode_s16(r * 2) * w))
						var end_idx := (total_samples - 1 - r) * 2
						pcm.encode_s16(end_idx, int(pcm.decode_s16(end_idx) * w))
					if path != "res://assets/audio/snd-451.wav" and path != "res://assets/audio/snd-485.wav":
						var target_bytes := 88200 * 2
						if pcm.size() > target_bytes:
							pcm = pcm.slice(0, target_bytes)
							for r in range(ramp):
								var w := 0.5 * (1.0 - cos(PI * float(r) / float(ramp)))
								var end_idx := (88200 - 1 - r) * 2
								pcm.encode_s16(end_idx, int(pcm.decode_s16(end_idx) * w))
						elif pcm.size() < target_bytes:
							var pad := PackedByteArray()
							pad.resize(target_bytes - pcm.size())
							pcm.append_array(pad)
					cache[path] = pcm

		if cache.has(path):
			var chunk: PackedByteArray = cache[path]
			for _l in range(item["loops"]):
				combined.append_array(chunk)

	if combined.size() > 0:
		var gapless := AudioStreamWAV.new()
		gapless.format = AudioStreamWAV.FORMAT_16_BITS
		gapless.mix_rate = 44100
		gapless.stereo = false
		gapless.loop_mode = AudioStreamWAV.LOOP_FORWARD
		gapless.loop_begin = 0
		gapless.loop_end = combined.size() / 2
		gapless.data = combined
		music_player.stream = gapless
		music_player.play()

func _play_next_music() -> void:
	if music_queue.is_empty():
		return
	var item: Dictionary = music_queue.pop_front()
	if ResourceLoader.exists(item["path"]):
		music_player.stream = load(item["path"])
		music_loops_left = item["loops"] - 1
		music_player.play()

func _on_music_finished() -> void:
	if state == State.CRASH:
		return
	if music_loops_left > 0:
		music_loops_left -= 1
		music_player.play()
	else:
		_play_next_music()

func _setup_thrusters() -> void:
	thruster_left = _create_emitter(Vector3(-54.0, -4.4, 88.0))
	thruster_right = _create_emitter(Vector3(54.0, -4.4, 88.0))
	ship_mesh_node.add_child(thruster_left)
	ship_mesh_node.add_child(thruster_right)

func _create_emitter(pos: Vector3) -> GPUParticles3D:
	var p := GPUParticles3D.new()
	p.local_coords = true
	p.position = pos
	p.amount = 65
	p.lifetime = 0.34
	var pm := ParticleProcessMaterial.new()
	pm.direction = Vector3(0, -0.18, 1).normalized()
	pm.spread = 3.0
	pm.initial_velocity_min = 840.0
	pm.initial_velocity_max = 1040.0
	pm.gravity = Vector3.ZERO
	pm.scale_min = 0.75
	pm.scale_max = 1.65

	var fade_grad := Gradient.new()
	fade_grad.colors = PackedColorArray([Color(1, 1, 1, 0.38), Color(0.85, 0.95, 1.0, 0.16), Color(0.7, 0.9, 1.0, 0.0)])
	fade_grad.offsets = PackedFloat32Array([0.0, 0.45, 1.0])
	var fade_tex := GradientTexture1D.new()
	fade_tex.gradient = fade_grad
	pm.color_ramp = fade_tex
	p.process_material = pm

	var rad_tex: Texture2D = load("res://assets/thruster.png")

	var quad := QuadMesh.new()
	quad.size = Vector2(1.5, 1.5)
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.blend_mode = BaseMaterial3D.BLEND_MODE_MIX
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	mat.vertex_color_use_as_albedo = true
	mat.albedo_texture = rad_tex
	quad.material = mat
	p.draw_pass_1 = quad
	return p

func _set_thruster_mode(boost: bool, smoke: bool) -> void:
	for t in [thruster_left, thruster_right]:
		if not t: continue
		var pm: ParticleProcessMaterial = t.process_material
		var mat: StandardMaterial3D = t.draw_pass_1.material
		if smoke:
			mat.blend_mode = BaseMaterial3D.BLEND_MODE_MIX
			pm.color = Color(0.15, 0.15, 0.15, 0.85)
			t.lifetime = 0.35
		elif boost:
			mat.blend_mode = BaseMaterial3D.BLEND_MODE_MIX
			pm.color = Color(1.0, 1.0, 1.0, 1.0)
			t.lifetime = 0.36
		else:
			mat.blend_mode = BaseMaterial3D.BLEND_MODE_MIX
			pm.color = Color(1.0, 1.0, 1.0, 1.0)
			t.lifetime = 0.30

func _apply_color_theme() -> void:
	if env:
		env.ambient_light_color = Color8(0, 4, 14) if blue_mode else Color8(4, 1, 0)
	for mi in ring_meshes:
		if mi and mi.material_override and mi.material_override is ShaderMaterial:
			mi.material_override.set_shader_parameter("blue_mode", blue_mode)
	for b in blocks:
		var node: MeshInstance3D = b["node"]
		if node and node.material_override:
			var bmat: StandardMaterial3D = node.material_override
			bmat.albedo_color = Color8(40, 140, 255) if blue_mode else Color8(185, 80, 50)
			bmat.emission_enabled = false
	if ship_mesh_node and ship_mesh_node is MeshInstance3D and ship_mesh_node.material_override:
		var smat: StandardMaterial3D = ship_mesh_node.material_override
		smat.albedo_color = Color8(170, 205, 255) if blue_mode else Color8(255, 205, 160)
	if ship_group:
		for child in ship_group.get_children():
			if child is SpotLight3D:
				child.light_color = Color8(140, 245, 255) if blue_mode else Color8(255, 255, 130)
			elif child is OmniLight3D and child.light_cull_mask == 1:
				child.light_color = Color8(55, 165, 255) if blue_mode else Color8(255, 175, 65)
	for jid in Input.get_connected_joypads():
		if Input.has_joy_light(jid):
			Input.set_joy_light(jid, Color8(20, 130, 255) if blue_mode else Color8(255, 95, 10))

func _load_high_scores() -> Array:
	var cfg := ConfigFile.new()
	if cfg.load("user://highscores.cfg") == OK:
		var arr = cfg.get_value("scores", "top5", [])
		if arr is Array:
			return arr
	return []

func _get_best_score() -> int:
	var arr := _load_high_scores()
	if arr.size() > 0 and arr[0] is Dictionary:
		return int(arr[0].get("score", 0))
	return 0

func _record_score(new_score: int, pct: int, escaped: bool) -> Dictionary:
	var prev_best := _get_best_score()
	var arr := _load_high_scores()
	var tag := "ESCAPED" if escaped else ("%d%%" % pct)
	if motion_controls:
		tag += " [MOTION]"
	arr.append({"score": new_score, "tag": tag})
	arr.sort_custom(func(a, b): return int(a.get("score", 0)) > int(b.get("score", 0)))
	if arr.size() > 5:
		arr.resize(5)
	var cfg := ConfigFile.new()
	cfg.set_value("scores", "top5", arr)
	cfg.save("user://highscores.cfg")
	return {"is_new_best": new_score > prev_best, "top5": arr}

func _format_leaderboard(top5: Array) -> String:
	var lines := PackedStringArray(["--- TOP 5 HIGH SCORES ---"])
	for i in range(top5.size()):
		var entry: Dictionary = top5[i]
		lines.append("%d. %d  (%s)" % [i + 1, int(entry.get("score", 0)), str(entry.get("tag", ""))])
	return "\n".join(lines)

func _setup_touch_controls() -> void:
	if not (OS.has_feature("web") or DisplayServer.is_touchscreen_available()):
		return
	var canvas := hud_label.get_parent()
	var overlay := Control.new()
	overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	overlay.process_mode = Node.PROCESS_MODE_ALWAYS
	canvas.add_child(overlay)

	_touch_base = Control.new()
	_touch_base.size = Vector2(150, 150)
	_touch_base.position = Vector2(48, get_viewport().get_visible_rect().size.y - 198)
	_touch_base.modulate = Color(1, 1, 1, 0.28)
	_touch_base.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_touch_base.draw.connect(func():
		_touch_base.draw_arc(Vector2(75, 75), 70.0, 0.0, TAU, 48, Color.WHITE, 3.0)
	)
	overlay.add_child(_touch_base)

	_touch_knob = Control.new()
	_touch_knob.size = Vector2(56, 56)
	_touch_knob.position = Vector2(47, 47)
	_touch_knob.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_touch_knob.draw.connect(func():
		_touch_knob.draw_circle(Vector2(28, 28), 26.0, Color(1, 1, 1, 0.75))
	)
	_touch_base.add_child(_touch_knob)

	_touch_boost_btn = Control.new()
	_touch_boost_btn.size = Vector2(210, 210)
	_touch_boost_btn.anchor_left = 1.0
	_touch_boost_btn.anchor_right = 1.0
	_touch_boost_btn.anchor_top = 1.0
	_touch_boost_btn.anchor_bottom = 1.0
	_touch_boost_btn.offset_left = -246
	_touch_boost_btn.offset_right = -36
	_touch_boost_btn.offset_top = -246
	_touch_boost_btn.offset_bottom = -36
	_touch_boost_btn.modulate = Color(1, 1, 1, 0.4)
	_touch_boost_btn.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_touch_boost_btn.draw.connect(func():
		_touch_boost_btn.draw_circle(Vector2(105, 105), 100.0, Color(0.2, 0.75, 1.0, 0.45))
		_touch_boost_btn.draw_arc(Vector2(105, 105), 100.0, 0.0, TAU, 48, Color.WHITE, 4.0)
	)
	var b_lbl := Label.new()
	b_lbl.text = "BOOST"
	b_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	b_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	b_lbl.set_anchors_preset(Control.PRESET_FULL_RECT)
	b_lbl.add_theme_font_size_override("font_size", 28)
	_touch_boost_btn.add_child(b_lbl)
	overlay.add_child(_touch_boost_btn)

	_top_bar = HBoxContainer.new()
	_top_bar.anchor_left = 1.0
	_top_bar.anchor_right = 1.0
	_top_bar.offset_left = -310
	_top_bar.offset_right = -18
	_top_bar.offset_top = 18
	_top_bar.offset_bottom = 84
	_top_bar.add_theme_constant_override("separation", 14)
	overlay.add_child(_top_bar)

	var hud_btn := Button.new()
	hud_btn.text = "HUD"
	hud_btn.custom_minimum_size = Vector2(132, 64)
	hud_btn.add_theme_font_size_override("font_size", 22)
	hud_btn.pressed.connect(func():
		show_hud = not show_hud
		_sync_hud_visibility()
	)
	_top_bar.add_child(hud_btn)

	var pause_btn := Button.new()
	pause_btn.text = "PAUSE"
	pause_btn.custom_minimum_size = Vector2(146, 64)
	pause_btn.add_theme_font_size_override("font_size", 22)
	pause_btn.pressed.connect(func():
		get_tree().paused = not get_tree().paused
		if music_player:
			music_player.stream_paused = get_tree().paused
		hud_label.visible = true if get_tree().paused else show_hud
		if get_tree().paused:
			hud_label.text = "PAUSED\nTap PAUSE to resume"
	)
	_top_bar.add_child(pause_btn)

func _input(event: InputEvent) -> void:
	if not (OS.has_feature("web") or DisplayServer.is_touchscreen_available()):
		return
	if event is InputEventScreenTouch:
		if event.pressed and (state == State.CRASH or state == State.WIN):
			get_tree().reload_current_scene()
			return
		var vw := get_viewport().get_visible_rect().size.x
		if event.pressed and not show_hud and event.position.x >= vw - 330.0 and event.position.y <= 110.0:
			show_hud = true
			_sync_hud_visibility()
			return
		if event.pressed:
			if event.position.x < vw * 0.55 and _touch_joy_idx == -1:
				_touch_joy_idx = event.index
				_touch_joy_origin = event.position
				if _touch_base:
					_touch_base.position = event.position - Vector2(75, 75)
					_touch_base.modulate.a = 0.65
			elif event.position.x >= vw * 0.55 and event.position.y > 80.0:
				touch_boost = true
				if _touch_boost_btn:
					_touch_boost_btn.modulate.a = 0.8
		else:
			if event.index == _touch_joy_idx:
				_touch_joy_idx = -1
				touch_stick = Vector2.ZERO
				if _touch_knob:
					_touch_knob.position = Vector2(47, 47)
				if _touch_base:
					_touch_base.modulate.a = 0.28
			elif event.position.x >= vw * 0.55:
				touch_boost = false
				if _touch_boost_btn:
					_touch_boost_btn.modulate.a = 0.35
	elif event is InputEventScreenDrag and event.index == _touch_joy_idx:
		var delta_v: Vector2 = event.position - _touch_joy_origin
		var clamped := delta_v.limit_length(65.0)
		touch_stick = clamped / 65.0
		if _touch_knob:
			_touch_knob.position = Vector2(47, 47) + clamped

func _sync_hud_visibility() -> void:
	if hud_label:
		hud_label.visible = show_hud or get_tree().paused or state == State.CRASH or state == State.WIN or show_scores
	if _hud_btn_bar:
		_hud_btn_bar.visible = show_hud and state != State.CRASH and state != State.WIN and not get_tree().paused and not show_scores
	if _touch_base:
		_touch_base.visible = show_hud
	if _touch_boost_btn:
		_touch_boost_btn.visible = show_hud
	if _top_bar:
		_top_bar.visible = show_hud or get_tree().paused

func _toggle_high_scores() -> void:
	if state != State.IDLE and state != State.BROKEN_SHIP:
		return
	show_scores = not show_scores
	get_tree().paused = show_scores
	if music_player:
		music_player.stream_paused = show_scores
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE if show_scores else Input.MOUSE_MODE_HIDDEN
	if show_scores:
		hud_label.visible = true
		if _hud_btn_bar:
			_hud_btn_bar.visible = false
		hud_label.anchor_left = 0.0
		hud_label.anchor_right = 1.0
		hud_label.anchor_top = 0.0
		hud_label.anchor_bottom = 1.0
		hud_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		hud_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		hud_label.add_theme_font_size_override("font_size", 32)
		var top5 := _load_high_scores()
		var body := _format_leaderboard(top5) if top5.size() > 0 else "--- TOP 5 HIGH SCORES ---\n\nNo scores recorded yet!"
		hud_label.text = "%s\n\nPress F4 or Esc to resume" % body
	else:
		hud_label.anchor_left = 0.0
		hud_label.anchor_right = 0.0
		hud_label.anchor_top = 0.0
		hud_label.anchor_bottom = 0.0
		hud_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
		hud_label.vertical_alignment = VERTICAL_ALIGNMENT_TOP
		hud_label.add_theme_font_size_override("font_size", 22)
		_sync_hud_visibility()

func _load_next_web_stem() -> void:
	if music_loops_left <= 0:
		if music_queue.is_empty():
			return
		var next_item: Dictionary = music_queue.pop_front()
		var st := load(str(next_item["path"])) as AudioStreamWAV
		if st:
			st.loop_mode = AudioStreamWAV.LOOP_DISABLED
			music_player.stream = st
		music_loops_left = int(next_item["loops"])

func _play_next_web_music() -> void:
	_load_next_web_stem()
	if music_player.stream:
		music_loops_left -= 1
		music_player.play()
