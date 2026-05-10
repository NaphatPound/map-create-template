extends Control

# Right-side parameter panel. Sliders + spinboxes + mode selector.
# Emits regenerate_requested(params: Dictionary) when user clicks Regenerate.

signal regenerate_requested(params: Dictionary)
signal camera_mode_changed(mode: int)
signal export_requested(format: String)
signal load_model_url_requested(url: String)
signal load_model_disk_requested()
signal remove_model_requested(model_name: String)

const SLIDER_DEFS := [
	# label, key, min, max, step, default
	["Map Width",       "map_width",       16, 128, 1,    48],
	["Map Depth",       "map_depth",       16, 128, 1,    48],
	["Cell Size",       "cell_size",       1.0, 4.0, 0.1, 2.0],
	["Room Count",      "room_count",      3,  30,  1,    10],
	["Min Room Size",   "min_room_size",   3,  10,  1,    4],
	["Max Room Size",   "max_room_size",   4,  20,  1,    9],
	["Corridor Width",  "corridor_width",  1,  3,   1,    1],
	["Prop Density",    "prop_density",    0.0, 1.0, 0.01, 0.15],
	["Tree Density",    "tree_density",    0.0, 1.0, 0.01, 0.25],
	["Rock Density",    "rock_density",    0.0, 1.0, 0.01, 0.10],
	["Wall Height",     "wall_height",     1.5, 6.0, 0.1, 3.0],
]

var _sliders: Dictionary = {}  # key -> {slider, value_label}
var _mode_button: OptionButton
var _seed_spin: SpinBox
var _camera_button: OptionButton
var _custom_models_list: VBoxContainer
var _model_url_input: LineEdit

func _ready() -> void:
	_build()

func _build() -> void:
	# Outer panel: a translucent ColorRect background + VBox of controls.
	custom_minimum_size = Vector2(280, 0)
	mouse_filter = Control.MOUSE_FILTER_STOP
	var bg := ColorRect.new()
	bg.color = Color(0, 0, 0, 0.55)
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(bg)

	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override("margin_left", 12)
	margin.add_theme_constant_override("margin_right", 12)
	margin.add_theme_constant_override("margin_top", 12)
	margin.add_theme_constant_override("margin_bottom", 12)
	add_child(margin)

	var scroll := ScrollContainer.new()
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	margin.add_child(scroll)

	var vbox := VBoxContainer.new()
	vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	vbox.add_theme_constant_override("separation", 8)
	scroll.add_child(vbox)

	var title := Label.new()
	title.text = "Map Generator"
	title.add_theme_font_size_override("font_size", 18)
	vbox.add_child(title)

	var hint := Label.new()
	hint.text = "Tab: UI · R: regen · Esc: cursor · 1/2/3: camera"
	hint.add_theme_font_size_override("font_size", 11)
	hint.modulate = Color(1, 1, 1, 0.7)
	vbox.add_child(hint)

	# Camera selector — top of the panel because it controls how the user
	# sees everything else.
	var cam_row := HBoxContainer.new()
	vbox.add_child(cam_row)
	var cam_label := Label.new()
	cam_label.text = "Camera"
	cam_label.custom_minimum_size = Vector2(110, 0)
	cam_row.add_child(cam_label)
	_camera_button = OptionButton.new()
	_camera_button.add_item("TPS (3rd)", 0)
	_camera_button.add_item("FPS (1st)", 1)
	_camera_button.add_item("Top-Down", 2)
	_camera_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_camera_button.item_selected.connect(_on_camera_selected)
	cam_row.add_child(_camera_button)

	# Map mode selector (Dungeon / Outdoor)
	var mode_row := HBoxContainer.new()
	vbox.add_child(mode_row)
	var mode_label := Label.new()
	mode_label.text = "Map"
	mode_label.custom_minimum_size = Vector2(110, 0)
	mode_row.add_child(mode_label)
	_mode_button = OptionButton.new()
	_mode_button.add_item("Dungeon", 0)
	_mode_button.add_item("Outdoor", 1)
	_mode_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	mode_row.add_child(_mode_button)

	# Seed
	var seed_row := HBoxContainer.new()
	vbox.add_child(seed_row)
	var seed_label := Label.new()
	seed_label.text = "Seed"
	seed_label.custom_minimum_size = Vector2(110, 0)
	seed_row.add_child(seed_label)
	_seed_spin = SpinBox.new()
	_seed_spin.min_value = 0
	_seed_spin.max_value = 2147483647
	_seed_spin.step = 1
	_seed_spin.value = 12345
	_seed_spin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	seed_row.add_child(_seed_spin)
	var rand_btn := Button.new()
	rand_btn.text = "Rand"
	rand_btn.pressed.connect(_on_random_seed)
	seed_row.add_child(rand_btn)

	# Sliders
	for def in SLIDER_DEFS:
		var label_text: String = def[0]
		var key: String = def[1]
		var smin: float = float(def[2])
		var smax: float = float(def[3])
		var sstep: float = float(def[4])
		var sdef: float = float(def[5])

		var row := VBoxContainer.new()
		row.add_theme_constant_override("separation", 2)
		vbox.add_child(row)
		var head := HBoxContainer.new()
		row.add_child(head)
		var name_label := Label.new()
		name_label.text = label_text
		name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		head.add_child(name_label)
		var value_label := Label.new()
		value_label.text = _format_value(sdef, sstep)
		value_label.modulate = Color(0.85, 0.95, 1.0)
		head.add_child(value_label)
		var slider := HSlider.new()
		slider.min_value = smin
		slider.max_value = smax
		slider.step = sstep
		slider.value = sdef
		slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(slider)
		# Capture by value for the lambda — avoid the inner reference changing
		# on the next loop iteration.
		var captured_step := sstep
		slider.value_changed.connect(func(v): value_label.text = _format_value(v, captured_step))
		_sliders[key] = {"slider": slider, "label": value_label, "step": sstep}

	# Regenerate button
	var regen := Button.new()
	regen.text = "Regenerate"
	regen.custom_minimum_size = Vector2(0, 36)
	regen.pressed.connect(_on_regenerate)
	vbox.add_child(regen)

	# Export buttons
	var export_label := Label.new()
	export_label.text = "Export current map:"
	export_label.add_theme_font_size_override("font_size", 12)
	export_label.modulate = Color(1, 1, 1, 0.8)
	vbox.add_child(export_label)
	var export_row := HBoxContainer.new()
	vbox.add_child(export_row)
	var btn_tscn := Button.new()
	btn_tscn.text = ".tscn (Godot)"
	btn_tscn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	btn_tscn.pressed.connect(func(): export_requested.emit("tscn"))
	export_row.add_child(btn_tscn)
	var btn_glb := Button.new()
	btn_glb.text = ".glb (universal)"
	btn_glb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	btn_glb.pressed.connect(func(): export_requested.emit("glb"))
	export_row.add_child(btn_glb)

	# Custom models section
	var sep := HSeparator.new()
	vbox.add_child(sep)
	var cm_label := Label.new()
	cm_label.text = "Custom models (.glb / .gltf):"
	cm_label.add_theme_font_size_override("font_size", 12)
	cm_label.modulate = Color(1, 1, 1, 0.8)
	vbox.add_child(cm_label)
	var cm_hint := Label.new()
	cm_hint.text = "Loaded models join the dungeon prop pool."
	cm_hint.add_theme_font_size_override("font_size", 10)
	cm_hint.modulate = Color(1, 1, 1, 0.55)
	vbox.add_child(cm_hint)
	var url_row := HBoxContainer.new()
	vbox.add_child(url_row)
	_model_url_input = LineEdit.new()
	_model_url_input.placeholder_text = "https://… .glb"
	_model_url_input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	url_row.add_child(_model_url_input)
	var btn_url := Button.new()
	btn_url.text = "Add"
	btn_url.pressed.connect(_on_add_model_url_pressed)
	url_row.add_child(btn_url)
	if not OS.has_feature("web"):
		var btn_disk := Button.new()
		btn_disk.text = "Add from disk…"
		btn_disk.pressed.connect(func(): load_model_disk_requested.emit())
		vbox.add_child(btn_disk)
	_custom_models_list = VBoxContainer.new()
	_custom_models_list.add_theme_constant_override("separation", 2)
	vbox.add_child(_custom_models_list)

func _on_add_model_url_pressed() -> void:
	var url: String = _model_url_input.text.strip_edges()
	if url == "":
		return
	load_model_url_requested.emit(url)
	_model_url_input.text = ""

func refresh_custom_models(names: Array) -> void:
	# Called by main.gd whenever the library's contents change.
	for child in _custom_models_list.get_children():
		_custom_models_list.remove_child(child)
		child.queue_free()
	if names.is_empty():
		var empty := Label.new()
		empty.text = "(no custom models yet)"
		empty.add_theme_font_size_override("font_size", 10)
		empty.modulate = Color(1, 1, 1, 0.45)
		_custom_models_list.add_child(empty)
		return
	for n in names:
		var captured_name: String = String(n)
		var row := HBoxContainer.new()
		_custom_models_list.add_child(row)
		var lbl := Label.new()
		lbl.text = "• " + captured_name
		lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(lbl)
		var btn := Button.new()
		btn.text = "X"
		btn.tooltip_text = "Remove"
		btn.pressed.connect(func(): remove_model_requested.emit(captured_name))
		row.add_child(btn)

func _format_value(v: float, step: float) -> String:
	if step >= 1.0:
		return str(int(round(v)))
	return "%.2f" % v

func _on_random_seed() -> void:
	_seed_spin.value = randi() % 2147483647

func _on_regenerate() -> void:
	regenerate_requested.emit(collect_params())

func _on_camera_selected(idx: int) -> void:
	camera_mode_changed.emit(idx)

func sync_camera_mode(idx: int) -> void:
	# Called when the camera mode is changed via hotkey so the OptionButton
	# reflects the actual state. .select() doesn't fire item_selected, so this
	# can't loop back into _on_camera_selected.
	if _camera_button:
		_camera_button.select(idx)

func collect_params() -> Dictionary:
	var p := {
		"mode": "dungeon" if _mode_button.selected == 0 else "outdoor",
		"seed": int(_seed_spin.value),
	}
	for key in _sliders.keys():
		var entry: Dictionary = _sliders[key]
		var slider: HSlider = entry["slider"]
		var step: float = entry["step"]
		# Integer-valued sliders return ints; float sliders stay float.
		if step >= 1.0:
			p[key] = int(round(slider.value))
		else:
			p[key] = slider.value
	return p
