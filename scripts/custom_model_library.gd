extends Node
class_name CustomModelLibrary

# Holds .glb / .gltf models the user has uploaded at runtime so the map
# generator can use them as props alongside the built-in primitive shapes.
#
# Models are persisted to `user://custom_models/` so they survive a restart.
# On the web build that directory is backed by IndexedDB; on desktop it lives
# under the platform-standard app-data folder.

const STORE_DIR := "user://custom_models/"

signal models_changed()

# name -> Node3D template (a parsed glTF scene the generator will duplicate)
var _models: Dictionary = {}

func _ready() -> void:
	_ensure_dir()
	_load_persisted()

func _ensure_dir() -> void:
	if not DirAccess.dir_exists_absolute(STORE_DIR):
		DirAccess.make_dir_recursive_absolute(STORE_DIR)

func _load_persisted() -> void:
	var dir := DirAccess.open(STORE_DIR)
	if dir == null:
		return
	dir.list_dir_begin()
	var fname := dir.get_next()
	while fname != "":
		if not dir.current_is_dir() and (fname.ends_with(".glb") or fname.ends_with(".gltf")):
			var path := STORE_DIR + fname
			var f := FileAccess.open(path, FileAccess.READ)
			if f:
				var bytes := f.get_buffer(f.get_length())
				f.close()
				_load_bytes(fname.get_basename(), bytes, false)
		fname = dir.get_next()
	dir.list_dir_end()

func add_from_buffer(model_name: String, bytes: PackedByteArray) -> bool:
	# Loads a glTF/GLB blob, stashes the parsed scene, and writes the bytes to
	# the persistence directory so the next launch picks the model up again.
	var ok := _load_bytes(model_name, bytes, true)
	if ok:
		models_changed.emit()
	return ok

func _load_bytes(model_name: String, bytes: PackedByteArray, persist: bool) -> bool:
	if bytes.is_empty():
		return false
	var gltf := GLTFDocument.new()
	var state := GLTFState.new()
	var err: int = gltf.append_from_buffer(bytes, "", state)
	if err != OK:
		push_warning("CustomModelLibrary: append_from_buffer failed for %s err=%d" % [model_name, err])
		return false
	var scene_root: Node = gltf.generate_scene(state)
	if scene_root == null or not (scene_root is Node3D):
		if scene_root:
			scene_root.queue_free()
		push_warning("CustomModelLibrary: generate_scene returned non-Node3D for %s" % model_name)
		return false
	# Discard previous instance with the same name to keep the dictionary tidy.
	if _models.has(model_name):
		var prev: Node = _models[model_name]
		if is_instance_valid(prev):
			prev.queue_free()
	_models[model_name] = scene_root
	if persist:
		_ensure_dir()
		var path := STORE_DIR + model_name + ".glb"
		var f := FileAccess.open(path, FileAccess.WRITE)
		if f:
			f.store_buffer(bytes)
			f.close()
	return true

func remove(model_name: String) -> void:
	if not _models.has(model_name):
		return
	var node: Node = _models[model_name]
	if is_instance_valid(node):
		node.queue_free()
	_models.erase(model_name)
	# Best-effort cleanup of the persisted file. We only clean up the .glb
	# variant since we always rewrite as .glb in _load_bytes.
	var path := STORE_DIR + model_name + ".glb"
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	models_changed.emit()

func get_names() -> Array:
	return _models.keys()

func instantiate_model(model_name: String) -> Node3D:
	# Returns a fresh duplicate of the named model, or null if absent. Caller
	# owns the returned node and is responsible for adding it to the tree.
	var template: Node = _models.get(model_name, null)
	if template == null or not (template is Node3D):
		return null
	return (template as Node3D).duplicate()
