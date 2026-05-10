extends Node3D

# Switchable camera rig: TPS (third-person), FPS (first-person), Top-Down.
# The rig itself owns the yaw (rotated by mouse X). The Camera3D child owns
# pitch + offset, which are reconfigured per mode by `set_mode`.

const MODE_TPS := 0
const MODE_FPS := 1
const MODE_TOPDOWN := 2

@export var mouse_sensitivity: float = 0.0035
@export var min_pitch: float = -1.4
@export var max_pitch: float = 1.4

# Per-mode tuning. Exported so they can be tweaked in the inspector.
@export var tps_distance: float = 5.0
@export var tps_height: float = 1.6
@export var tps_pitch: float = -0.25

@export var fps_eye_height: float = 0.8

@export var topdown_height: float = 16.0
@export var topdown_offset: float = 1.5
@export var topdown_pitch: float = -1.4  # ~-80°: nearly straight down

signal mode_changed(new_mode: int)

var mode: int = MODE_TPS
var _pitch: float = 0.0  # current camera-X rotation, persisted across modes

@onready var camera: Camera3D = $Camera3D

func _ready() -> void:
	set_mode(MODE_TPS)
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED

func set_mode(new_mode: int) -> void:
	if camera == null:
		# _ready hasn't fired yet — defer the application; set_mode will be
		# re-called from _ready once the @onready binds.
		mode = new_mode
		return
	mode = new_mode
	match mode:
		MODE_TPS:
			camera.position = Vector3(0, tps_height, tps_distance)
			_pitch = tps_pitch
		MODE_FPS:
			camera.position = Vector3(0, fps_eye_height, 0)
			_pitch = 0.0
		MODE_TOPDOWN:
			camera.position = Vector3(0, topdown_height, topdown_offset)
			_pitch = topdown_pitch
	camera.rotation = Vector3(_pitch, 0, 0)
	mode_changed.emit(mode)

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		rotation.y -= event.relative.x * mouse_sensitivity
		# Top-down keeps a fixed bird's-eye angle; only yaw responds to mouse.
		if mode != MODE_TOPDOWN:
			_pitch = clamp(_pitch - event.relative.y * mouse_sensitivity, min_pitch, max_pitch)
			if camera:
				camera.rotation.x = _pitch

func _input(event: InputEvent) -> void:
	if event.is_action_pressed("toggle_capture"):
		Input.mouse_mode = (
			Input.MOUSE_MODE_VISIBLE
			if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED
			else Input.MOUSE_MODE_CAPTURED
		)
	elif event.is_action_pressed("cam_tps"):
		set_mode(MODE_TPS)
	elif event.is_action_pressed("cam_fps"):
		set_mode(MODE_FPS)
	elif event.is_action_pressed("cam_topdown"):
		set_mode(MODE_TOPDOWN)
