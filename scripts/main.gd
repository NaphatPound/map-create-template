extends Node3D

const CustomModelLibrary := preload("res://scripts/custom_model_library.gd")

@onready var map_generator: MapGenerator = $MapGenerator
@onready var player: CharacterBody3D = $Player
@onready var param_panel: Control = $UI/ParamPanel
@onready var hud_label: Label = $UI/HUD
@onready var ui_layer: CanvasLayer = $UI
@onready var loading_overlay: Control = $UI/LoadingOverlay
@onready var toast_label: Label = $UI/Toast
@onready var custom_models_lib: CustomModelLibrary = $CustomModelLibrary

var _params: Dictionary = {}
var _regenerating: bool = false
var _last_gen_ms: int = 0
var _toast_timer: float = 0.0

func _ready() -> void:
	loading_overlay.visible = false
	toast_label.visible = false
	param_panel.regenerate_requested.connect(_on_regenerate)
	param_panel.camera_mode_changed.connect(_on_camera_mode_selected)
	param_panel.export_requested.connect(_on_export_requested)
	param_panel.load_model_url_requested.connect(_on_load_model_url)
	param_panel.load_model_disk_requested.connect(_on_load_model_disk)
	param_panel.remove_model_requested.connect(_on_remove_model)
	var rig: Node3D = player.get_node_or_null("CameraRig")
	if rig and rig.has_signal("mode_changed"):
		rig.mode_changed.connect(_on_camera_mode_changed)
	# Hook the library into the generator and keep the panel's UI in sync.
	map_generator.custom_models_lib = custom_models_lib
	custom_models_lib.models_changed.connect(_refresh_models_ui)
	_refresh_models_ui()
	# Initial map: pull the panel's current values (defaults from SLIDER_DEFS).
	_params = param_panel.collect_params()
	_regenerate(_params)

func _process(delta: float) -> void:
	hud_label.text = "FPS: %d  |  gen: %d ms  |  %s" % [
		Engine.get_frames_per_second(),
		_last_gen_ms,
		_stats_string()
	]
	if _toast_timer > 0.0:
		_toast_timer -= delta
		if _toast_timer <= 0.0:
			toast_label.visible = false

func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("regenerate"):
		_params = param_panel.collect_params()
		_regenerate(_params)
	elif event.is_action_pressed("toggle_ui"):
		param_panel.visible = not param_panel.visible

func _on_regenerate(params: Dictionary) -> void:
	_params = params
	_regenerate(params)

func _on_camera_mode_selected(idx: int) -> void:
	# UI dropdown changed → tell the rig to switch.
	var rig: Node3D = player.get_node_or_null("CameraRig")
	if rig and rig.has_method("set_mode"):
		rig.set_mode(idx)

func _on_camera_mode_changed(idx: int) -> void:
	# Rig mode changed (could be from hotkeys 1/2/3) → keep the dropdown in sync.
	param_panel.sync_camera_mode(idx)

func _on_export_requested(format: String) -> void:
	var dt: Dictionary = Time.get_datetime_dict_from_system()
	var stem: String = "map_%04d%02d%02d_%02d%02d%02d" % [
		dt.year, dt.month, dt.day, dt.hour, dt.minute, dt.second
	]
	var rel_path: String = "exports/%s.%s" % [stem, format]
	var user_path: String = "user://" + rel_path
	DirAccess.make_dir_recursive_absolute(OS.get_user_data_dir() + "/exports")
	var err: int = OK
	if format == "tscn":
		err = map_generator.export_to_tscn(user_path)
	elif format == "glb":
		err = map_generator.export_to_glb(user_path)
	else:
		_show_toast("Unknown format: " + format)
		return
	if err != OK:
		_show_toast("Export failed: %s" % error_string(err))
		return
	# On the web build, hand the saved file to the browser as a download.
	if OS.has_feature("web"):
		var f: FileAccess = FileAccess.open(user_path, FileAccess.READ)
		if f:
			var bytes: PackedByteArray = f.get_buffer(f.get_length())
			f.close()
			JavaScriptBridge.download_buffer(bytes, "%s.%s" % [stem, format])
			_show_toast("Downloading %s.%s" % [stem, format])
			return
	_show_toast("Saved: %s" % ProjectSettings.globalize_path(user_path))

func _show_toast(text: String) -> void:
	toast_label.text = text
	toast_label.visible = true
	_toast_timer = 4.0

func _refresh_models_ui() -> void:
	param_panel.refresh_custom_models(custom_models_lib.get_names())

func _on_load_model_url(url: String) -> void:
	# Fetches a remote glb/gltf via HTTPRequest, then hands the bytes to the
	# library. Works on web and desktop.
	var http := HTTPRequest.new()
	add_child(http)
	http.request_completed.connect(func(result: int, code: int, _h, body: PackedByteArray):
		http.queue_free()
		if result != HTTPRequest.RESULT_SUCCESS:
			_show_toast("Download failed (result %d)" % result)
			return
		if code != 200:
			_show_toast("Download failed (HTTP %d)" % code)
			return
		var stem: String = url.get_file().get_basename()
		if stem == "":
			stem = "model_%d" % Time.get_ticks_msec()
		if custom_models_lib.add_from_buffer(stem, body):
			_show_toast("Added: " + stem)
		else:
			_show_toast("Could not load %s as glTF" % stem)
	)
	var err: int = http.request(url)
	if err != OK:
		http.queue_free()
		_show_toast("HTTP request failed: %d" % err)

func _on_load_model_disk() -> void:
	# Desktop file picker — only wired up when running natively.
	var dlg := FileDialog.new()
	dlg.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	dlg.access = FileDialog.ACCESS_FILESYSTEM
	dlg.add_filter("*.glb,*.gltf", "glTF models")
	add_child(dlg)
	dlg.popup_centered_ratio(0.6)
	dlg.file_selected.connect(func(path: String):
		var f: FileAccess = FileAccess.open(path, FileAccess.READ)
		if f == null:
			_show_toast("Could not open " + path)
			dlg.queue_free()
			return
		var bytes: PackedByteArray = f.get_buffer(f.get_length())
		f.close()
		var stem: String = path.get_file().get_basename()
		if custom_models_lib.add_from_buffer(stem, bytes):
			_show_toast("Added: " + stem)
		else:
			_show_toast("Could not load %s as glTF" % stem)
		dlg.queue_free()
	)
	dlg.canceled.connect(func(): dlg.queue_free())

func _on_remove_model(model_name: String) -> void:
	custom_models_lib.remove(model_name)
	_show_toast("Removed: " + model_name)

func _regenerate(params: Dictionary) -> void:
	# Guard against re-entry (panel button + R key + initial _ready can stack
	# up). Drops new requests while a regenerate is mid-flight.
	if _regenerating:
		return
	_regenerating = true
	loading_overlay.visible = true
	# Yield two frames so the overlay actually paints to the screen before
	# the (still synchronous) generate() call blocks the main thread.
	await get_tree().process_frame
	await get_tree().process_frame
	var t0 := Time.get_ticks_msec()
	map_generator.generate(params)
	_last_gen_ms = Time.get_ticks_msec() - t0
	if player and player.has_method("teleport_to"):
		player.teleport_to(map_generator.spawn_position)
	loading_overlay.visible = false
	_regenerating = false

func _stats_string() -> String:
	var s := map_generator.last_stats
	if s.is_empty():
		return ""
	if s.get("mode", "") == "outdoor":
		return "Outdoor  trees:%d  rocks:%d  seed:%d" % [
			s.get("trees", 0), s.get("rocks", 0), s.get("seed", 0)]
	var unreachable: int = s.get("unreachable", 0)
	var unreach_str: String = "  unreachable:%d" % unreachable if unreachable > 0 else ""
	return "Dungeon  rooms:%d  floors:%d  walls:%d  props:%d  seed:%d%s" % [
		s.get("rooms", 0), s.get("floors", 0), s.get("walls", 0),
		s.get("props", 0), s.get("seed", 0), unreach_str]
