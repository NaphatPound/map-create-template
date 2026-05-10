extends Node

const CONFIG_PATH := "res://character_config.json"

var config: Dictionary = {}

@onready var model_container: Node3D = get_parent().get_node("ModelContainer")
@onready var animation_player: AnimationPlayer = null

func _ready() -> void:
	_load_config()
	_instantiate_model()
	_resolve_animation_player()
	_import_animation_files()
	_play_idle()

func _load_config() -> void:
	if not FileAccess.file_exists(CONFIG_PATH):
		push_warning("character_config.json missing — running with defaults")
		return
	var f := FileAccess.open(CONFIG_PATH, FileAccess.READ)
	var raw := f.get_as_text()
	f.close()
	var parsed = JSON.parse_string(raw)
	if typeof(parsed) == TYPE_DICTIONARY:
		config = parsed
	else:
		push_warning("character_config.json is not a JSON object — using defaults")

func _instantiate_model() -> void:
	var model_path: String = config.get("model_path", "res://assets/models/character.glb")
	if not ResourceLoader.exists(model_path):
		push_warning("Model not found at %s" % model_path)
		return
	var packed := load(model_path)
	if packed == null:
		return
	var instance: Node3D = packed.instantiate() if packed is PackedScene else null
	if instance:
		model_container.add_child(instance)

func _resolve_animation_player() -> void:
	for child in model_container.get_children():
		var found := child.find_child("AnimationPlayer", true, false)
		if found is AnimationPlayer:
			animation_player = found
			return

func _import_animation_files() -> void:
	if animation_player == null:
		return
	var files: Array = config.get("animation_files", [])
	if files.is_empty():
		return
	var target_lib: AnimationLibrary
	if animation_player.has_animation_library(""):
		target_lib = animation_player.get_animation_library("")
	else:
		target_lib = AnimationLibrary.new()
		animation_player.add_animation_library("", target_lib)
	for raw in files:
		var path := String(raw)
		if not ResourceLoader.exists(path):
			push_warning("Animation file not found: %s" % path)
			continue
		var packed := load(path)
		if not (packed is PackedScene):
			continue
		var donor: Node = packed.instantiate()
		var donor_player: AnimationPlayer = donor.find_child("AnimationPlayer", true, false)
		if donor_player == null:
			donor.queue_free()
			continue
		var stem := path.get_file().get_basename()
		for lib_name in donor_player.get_animation_library_list():
			var lib: AnimationLibrary = donor_player.get_animation_library(lib_name)
			var anim_names := lib.get_animation_list()
			for anim_name in anim_names:
				var target_name: String = stem if anim_names.size() == 1 else "%s_%s" % [stem, anim_name]
				if not target_lib.has_animation(target_name):
					target_lib.add_animation(target_name, lib.get_animation(anim_name).duplicate())
		donor.queue_free()

func _play_idle() -> void:
	if animation_player == null:
		return
	var idle_name: String = config.get("animations", {}).get("idle", "")
	if idle_name != "" and animation_player.has_animation(idle_name):
		animation_player.play(idle_name)

func get_animation_player() -> AnimationPlayer:
	return animation_player

func get_hitboxes() -> Array:
	return config.get("hitboxes", [])

func get_animation_for_role(role: String) -> String:
	var anims: Dictionary = config.get("animations", {})
	return anims.get(role, "")

func play_role(role: String, blend_time: float = 0.15) -> bool:
	if animation_player == null:
		return false
	var anim_name := get_animation_for_role(role)
	if anim_name == "":
		return false
	if not animation_player.has_animation(anim_name):
		return false
	if animation_player.current_animation == anim_name and animation_player.is_playing():
		return true
	animation_player.play(anim_name, blend_time)
	return true

func is_playing_role(role: String) -> bool:
	var anim_name := get_animation_for_role(role)
	if anim_name == "" or animation_player == null:
		return false
	return animation_player.current_animation == anim_name and animation_player.is_playing()
