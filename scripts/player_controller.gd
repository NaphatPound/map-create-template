extends CharacterBody3D

const SPEED_WALK := 3.0
const SPEED_RUN := 6.0
const JUMP_VELOCITY := 5.5
const GRAVITY := 18.0
const MOVEMENT_EPSILON := 0.05
const TURN_RATE := 12.0

@onready var data_loader: Node = $DataLoader
@onready var combat_manager: Node = $CombatManager
@onready var model_container: Node3D = $ModelContainer
@onready var camera_rig: Node3D = $CameraRig

var is_attacking: bool = false
var _was_on_floor: bool = true

func _ready() -> void:
	if camera_rig and camera_rig.has_signal("mode_changed"):
		camera_rig.mode_changed.connect(_on_camera_mode_changed)

func _on_camera_mode_changed(new_mode: int) -> void:
	# In FPS the camera sits at eye height inside the model. Hide the model so
	# the player isn't staring at the inside of their own skull. TPS / top-down
	# show it normally.
	if model_container:
		model_container.visible = (new_mode != 1)  # camera_rig.MODE_FPS == 1

func _physics_process(delta: float) -> void:
	var pre_on_floor := is_on_floor()
	if not pre_on_floor:
		velocity.y -= GRAVITY * delta

	var jumped := false
	if Input.is_action_just_pressed("jump") and pre_on_floor:
		velocity.y = JUMP_VELOCITY
		jumped = true

	var input_dir := Input.get_vector("move_left", "move_right", "move_forward", "move_back")
	# Move relative to camera yaw so WASD is screen-relative.
	var yaw := camera_rig.rotation.y if camera_rig else 0.0
	var forward := Vector3(-sin(yaw), 0, -cos(yaw))
	var right := Vector3(cos(yaw), 0, -sin(yaw))
	var direction := (right * input_dir.x + forward * -input_dir.y).normalized()
	var is_running := Input.is_action_pressed("run")
	var speed := SPEED_RUN if is_running else SPEED_WALK

	if direction.length() > 0.0:
		velocity.x = direction.x * speed
		velocity.z = direction.z * speed
		# Mixamo rigs face +Z; rotate model to face the move direction.
		var target_yaw := atan2(direction.x, direction.z)
		model_container.rotation.y = lerp_angle(
			model_container.rotation.y, target_yaw, TURN_RATE * delta
		)
	else:
		velocity.x = move_toward(velocity.x, 0, speed)
		velocity.z = move_toward(velocity.z, 0, speed)

	if Input.is_action_just_pressed("attack") and not is_attacking:
		var attack_anim: String = data_loader.get_animation_for_role("attack_1")
		if attack_anim != "":
			is_attacking = true
			combat_manager.start_attack(attack_anim)

	move_and_slide()
	var post_on_floor := is_on_floor()
	_update_animation_state(post_on_floor, direction, is_running, jumped)
	_was_on_floor = post_on_floor

func _update_animation_state(on_floor: bool, direction: Vector3, is_running: bool, jumped: bool) -> void:
	if is_attacking:
		return
	if not on_floor:
		if jumped or not _was_on_floor:
			data_loader.play_role("jump")
		return
	var planar_speed := Vector2(velocity.x, velocity.z).length()
	var moving := direction.length() > 0.0 and planar_speed > MOVEMENT_EPSILON
	if moving:
		var role := "run" if is_running else "walk"
		if not data_loader.play_role(role):
			var fallback := "walk" if role == "run" else "run"
			if not data_loader.play_role(fallback):
				data_loader.play_role("idle")
	else:
		data_loader.play_role("idle")

func teleport_to(pos: Vector3) -> void:
	global_position = pos
	velocity = Vector3.ZERO
