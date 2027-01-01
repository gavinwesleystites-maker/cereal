class_name Player
extends CharacterBody3D

## First-person explorer.
##
## Movement, look and interaction only. Pausing is owned by the HUD, which runs
## while the tree is paused, so this node simply stops receiving input and stops
## moving when the game is paused.

@export_group("Movement")
## Walking speed in metres per second.
@export var walk_speed := 1.2
## Multiplier applied while the sprint action is held. A float, because it is
## chosen between the two speeds in the fly branch below.
@export var sprint_multiplier := 4.0
@export var jump_velocity := 5.0
## Speed of the free-fly mode, toggled with the toggle_fly action.
@export var fly_speed := 24.0
@export_group("Look")
## Degrees per pixel of mouse travel, before the player's preference scaling.
@export var base_sensitivity := 0.12
@export_range(10.0, 89.0) var max_pitch := 89.0
@export_group("Interaction")
@export var interact_reach := 3.0
@export_group("Ground feel")
## Vertical travel of the camera at a walk, in metres. Bob eases back to the
## neutral point when the player stops rather than parking mid-step.
@export var bob_amount := 0.045
## Running increases the bob's vertical range, not its frequency.
@export_range(1.0, 3.0, 0.1) var sprint_bob_multiplier := 2.0
@export var bob_speed := 8.5
## How hard the ground pushes the camera down when the feet land, per metre per
## second of fall. Without it a landing reads as the world dropping instead.
@export var landing_dip := 0.03
## How much a slope changes speed. 0 ignores slopes; 0.55 makes a 30 degree
## climb noticeably slower than the flat and the same slope downhill quicker.
@export_range(0.0, 1.5, 0.05) var slope_influence := 0.55
## Metres travelled between footsteps, so the rhythm follows speed rather than
## frame rate.
@export var footstep_stride := 2.1
## Footstep clips by surface: "grass", "dirt", "sand", "rock", "snow", "water".
## Nothing ships with the project, so steps are silent by default and the
## footstep signal is what a caller hangs sound or dust off.
@export var footstep_sounds: Dictionary = {}

## A step has landed on [param surface], one of "grass", "dirt", "sand", "rock",
## "snow" or "water".
signal footstep(surface: String)

const GameState := preload("res://scripts/core/game_state.gd")

@onready var _camera: Camera3D = get_node_or_null("Camera3D")
@onready var _interact_ray: RayCast3D = get_node_or_null("Camera3D/RayCast3D")

var is_flying := false
## What the player is standing on, named the way the ground shader paints it.
var surface := "grass"
var _pitch := 0.0
var _terrain: WorldTerrain
var _steps: AudioStreamPlayer3D
## The camera's resting height, so bob and landing are offsets from it.
var _camera_height := 0.0
var _bob_time := 0.0
var _land_dip := 0.0
var _stride := 0.0
var _was_grounded := false


func _ready() -> void:
	add_to_group("player")
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	if _interact_ray != null:
		_interact_ray.target_position = Vector3(0.0, 0.0, -interact_reach)
	_build_body()
	# Traversal. The snap keeps the feet on the ground over the terrace steps of
	# a steep hillside instead of leaving it in hops, and a shallow minimum slide
	# angle lets the body slide along a chunk seam rather than catching on it.
	floor_snap_length = 0.3
	floor_max_angle = deg_to_rad(52.0)
	wall_min_slide_angle = deg_to_rad(8.0)
	if _camera != null:
		_camera_height = _camera.position.y
	_steps = AudioStreamPlayer3D.new()
	_steps.name = "Footsteps"
	_steps.unit_size = 1.6
	add_child(_steps)
	_apply_preferences()


## Hidden stand-in for the body: four vertices, with no normals, UVs, colours or
## material, to keep its memory cost as small as a solid mesh allows.
func _build_body() -> void:
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = PackedVector3Array([
		Vector3(-0.3, -0.9, 0.2), Vector3(0.3, -0.9, 0.2),
		Vector3(0.0, -0.9, -0.3), Vector3(0.0, 0.9, 0.0),
	])
	arrays[Mesh.ARRAY_INDEX] = PackedInt32Array([0, 1, 2, 1, 0, 3, 2, 1, 3, 0, 2, 3])
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var body := MeshInstance3D.new()
	body.name = "Body"
	body.mesh = mesh
	body.visible = false
	add_child(body)


## Reads the field of view from the preferences. Called every physics frame
## rather than on a change signal, because the value is a single float and the
## comparison costs less than keeping a subscription alive across scenes.
func _apply_preferences() -> void:
	if _camera != null and not is_equal_approx(_camera.fov, GameState.field_of_view):
		_camera.fov = GameState.field_of_view


func _input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		var motion := event as InputEventMouseMotion
		var sensitivity := base_sensitivity * (GameState.mouse_sensitivity / 0.1)
		rotate_y(-motion.relative.x * sensitivity)
		_pitch -= motion.relative.y * sensitivity * (-1.0 if GameState.invert_y else 1.0)
		_pitch = clampf(_pitch, deg_to_rad(-max_pitch), deg_to_rad(max_pitch))
		if _camera != null:
			_camera.rotation.x = _pitch
	elif event.is_action_pressed("toggle_fly"):
		is_flying = not is_flying
		velocity.y = 0.0
	elif event is InputEventMouseButton and event.pressed and Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
		# Clicking back into the window recaptures the mouse.
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func _physics_process(delta: float) -> void:
	_apply_preferences()
	# The speed the feet arrive at has to be read before move_and_slide settles
	# the body onto the ground and zeroes it.
	var falling := velocity.y
	var speed := walk_speed
	if Input.is_action_pressed("sprint"):
		speed *= sprint_multiplier
	speed = _ground_speed(speed)

	var input_dir := Input.get_vector("move_left", "move_right", "move_forward", "move_back")

	if is_flying:
		speed = fly_speed * (sprint_multiplier if Input.is_action_pressed("sprint") else 1.0)
		var vertical := Input.get_axis("move_back", "jump")
		# In fly mode the pitch is ignored, so W climbs towards wherever you look.
		var look := -_camera.global_transform.basis.z if _camera != null else -global_transform.basis.z
		var direction := (look * input_dir.y * -1.0 + global_transform.basis.x * input_dir.x).normalized()
		velocity = direction * speed + Vector3.UP * vertical * speed
	else:
		if not is_on_floor():
			velocity += get_gravity() * delta
		elif Input.is_action_just_pressed("jump"):
			velocity.y = jump_velocity

		var direction := (global_transform.basis * Vector3(input_dir.x, 0.0, input_dir.y)).normalized()
		if direction:
			velocity.x = direction.x * speed
			velocity.z = direction.z * speed
		else:
			velocity.x = move_toward(velocity.x, 0.0, speed)
			velocity.z = move_toward(velocity.z, 0.0, speed)

	move_and_slide()
	_ground_feedback(delta, falling)
	_try_interact()


## Slopes change how fast the ground lets the player travel: uphill is slower and
## downhill quicker, and flat ground is unchanged.
##
## The floor normal is what decides, not the terrain's own gradient, so this
## follows the surface the body is actually standing on - including the step it
## just climbed, which the terrain function knows nothing about.
func _ground_speed(base: float) -> float:
	if is_flying or not is_on_floor() or slope_influence <= 0.0:
		return base
	var normal := get_floor_normal()
	# On a height field the floor normal leans downhill, so its horizontal part
	# points down the fall line and its length is the sine of the slope angle.
	var downhill := Vector2(normal.x, normal.z)
	var travel := Vector2(velocity.x, velocity.z)
	if downhill.length_squared() < 0.0001 or travel.length_squared() < 0.0001:
		return base
	var along := downhill.normalized().dot(travel.normalized())
	return base * clampf(1.0 + along * slope_influence * downhill.length(), 0.45, 1.35)


## Bob, landing and footsteps. All presentation: the camera offset never reaches
## the body's collision, and the surface is only ever read.
func _ground_feedback(delta: float, falling_speed: float) -> void:
	if _camera == null:
		return
	if _terrain == null:
		_terrain = _find_terrain()
	var grounded := is_on_floor() and not is_flying
	var travel := Vector2(velocity.x, velocity.z).length()

	if grounded:
		surface = _detect_surface()
		# A step lands every so many metres rather than every so many frames, so
		# the rhythm follows the player's speed instead of the frame rate.
		_stride += travel * delta
		if travel > 0.3 and _stride >= footstep_stride:
			_stride = fmod(_stride, footstep_stride)
			_step()
	if grounded and not _was_grounded:
		_land_dip = clampf(falling_speed * landing_dip, -0.22, 0.0)
	_was_grounded = grounded

	var bob := 0.0
	if grounded and travel > 0.25:
		var pace := clampf(travel / maxf(walk_speed, 0.01), 0.0, 3.5)
		_bob_time += delta * bob_speed * minf(pace, 1.0)
		var sprint_bob: float = lerpf(1.0, sprint_bob_multiplier, clampf((pace - 1.0) / maxf(sprint_multiplier - 1.0, 0.01), 0.0, 1.0))
		bob = sin(_bob_time) * bob_amount * minf(pace, 1.0) * sprint_bob
	else:
		# Ease the phase to the neutral point rather than freezing the camera
		# wherever the last step left it, and leave the height alone in the air.
		_bob_time = lerpf(_bob_time, roundf(_bob_time / PI) * PI, clampf(delta * 8.0, 0.0, 1.0))
	_land_dip = move_toward(_land_dip, 0.0, delta * 1.6)
	_camera.position.y = _camera_height + bob + _land_dip


## One step: play the clip for this surface if one is set, and announce it.
func _step() -> void:
	var stream: AudioStream = footstep_sounds.get(surface)
	if stream != null and _steps != null:
		_steps.stream = stream
		# A little pitch scatter, so a long walk is not one click repeated.
		_steps.pitch_scale = randf_range(0.92, 1.08)
		_steps.play()
	footstep.emit(surface)


## What the player is standing on, named the way the ground shader paints it.
func _detect_surface() -> String:
	if _terrain == null:
		return "grass"
	var p := global_position
	if p.y < _terrain.water_level + 0.4:
		return "water"
	var h := _terrain.height(p.x, p.z)
	if h > _terrain.settings.snow_line:
		return "snow"
	var slope := _terrain.slope(p.x, p.z)
	if _terrain.is_grass_ground(p.x, p.z, h, slope):
		return "grass"
	# Otherwise name it after whichever ground texture has the strongest claim,
	# which is what the player can see under their feet.
	var weights := _terrain.ground_weights(p.x, p.z, h, slope)
	if weights.b >= weights.r and weights.b >= weights.g:
		return "sand"
	if weights.r >= weights.g:
		return "dirt"
	return "rock"


## The terrain of the world the player stands in, found by walking up the tree.
##
## Resolved lazily rather than in _ready: a parent's _ready runs after its
## children's, so the world has not built its terrain when this node is ready.
func _find_terrain() -> WorldTerrain:
	var node: Node = get_parent()
	while node != null:
		if node is WildernessWorld:
			return (node as WildernessWorld).terrain
		node = node.get_parent()
	return null


func _try_interact() -> void:
	if _interact_ray == null or not _interact_ray.is_colliding():
		return
	if not Input.is_action_pressed("interact"):
		return
	var target := _interact_ray.get_collider() as Node
	while target != null and not target.has_method("interact"):
		target = target.get_parent()
	if target != null:
		target.call("interact")


## Where the player is looking, for the map and anything that needs a heading.
func look_direction() -> Vector3:
	if _camera != null:
		return -_camera.global_transform.basis.z
	return -global_transform.basis.z
