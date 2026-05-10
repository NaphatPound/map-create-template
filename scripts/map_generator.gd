extends Node3D
class_name MapGenerator

# Procedural 3D map generator. Two modes:
#   "dungeon" — rooms + corridors carved from a grid, walled with modular pieces.
#   "outdoor" — flat terrain scattered with trees + rocks (Poisson disk).
#
# generate(params) wipes children and rebuilds the map deterministically from
# the given seed. spawn_position is updated each generate so callers can move
# the player into a valid location.

const CELL_FLOOR := 0
const CELL_WALL := 1
const CELL_DOOR := 2

# Lazy-loaded asset scenes. Keyed by short name so the generator doesn't have
# to know individual paths inline.
const PIECE_PATHS := {
	"ground": "res://assets/pieces/ground.fbx",
	"wall": "res://assets/pieces/wall.fbx",
	"wall_door": "res://assets/pieces/wall door.fbx",
	"wall_corner": "res://assets/pieces/wall corner.fbx",
	"cube": "res://assets/pieces/cube.fbx",
	"pillar": "res://assets/pieces/pillar.fbx",
	"spike": "res://assets/pieces/spike.fbx",
	"door": "res://assets/pieces/door.fbx",
}
const PROP_PATHS := {
	"rock": [
		"res://assets/props/Rock Type1 01.dae",
		"res://assets/props/Rock Type1 02.dae",
		"res://assets/props/Rock Type1 03.dae",
	],
	"tree": [
		"res://assets/props/Tree Type1 01.dae",
		"res://assets/props/Tree Type1 02.dae",
		"res://assets/props/Tree Type1 03.dae",
	],
}

var spawn_position: Vector3 = Vector3.ZERO
var last_stats: Dictionary = {}

# Optional: when set, custom user-uploaded models are mixed into the dungeon
# prop pool (alongside the built-in cube/pillar/spike primitives). Typed as
# Node here to avoid a class-name registration ordering issue at parse time;
# duck-typed access works since we only call public methods.
var custom_models_lib: Node = null

var _piece_cache: Dictionary = {}
var _rng: RandomNumberGenerator = RandomNumberGenerator.new()

func default_params() -> Dictionary:
	return {
		"mode": "dungeon",
		"seed": 12345,
		"map_width": 48,
		"map_depth": 48,
		"cell_size": 2.0,
		"room_count": 10,
		"min_room_size": 4,
		"max_room_size": 9,
		"corridor_width": 1,
		"prop_density": 0.15,
		"tree_density": 0.25,
		"rock_density": 0.10,
		"wall_height": 3.0,
	}

func generate(params: Dictionary) -> void:
	# Merge with defaults so callers can pass partial dicts.
	var p := default_params()
	for k in params.keys():
		p[k] = params[k]
	_clear_children()
	last_stats = {}
	_rng.seed = int(p.seed)
	if p.mode == "outdoor":
		_generate_outdoor(p)
	else:
		_generate_dungeon(p)
	last_stats["mode"] = p.mode
	last_stats["seed"] = p.seed

func _clear_children() -> void:
	for c in get_children():
		c.queue_free()

# ---------------------------------------------------------------------------
# Map export
# ---------------------------------------------------------------------------

func export_to_tscn(path: String) -> int:
	# Builds a clean copy of the generated map (no MapGenerator script, no
	# references to runtime-only state) and saves it as a Godot scene that
	# another project can drop in as a child node — visuals + collision intact.
	var scene := _build_clean_export_scene(true)
	_set_owner_recursive(scene, scene)
	var packed := PackedScene.new()
	var err: int = packed.pack(scene)
	if err != OK:
		scene.queue_free()
		return err
	err = ResourceSaver.save(packed, path)
	scene.queue_free()
	return err

func export_to_glb(path: String) -> int:
	# Builds a flattened scene with one MeshInstance3D per visible piece (glTF
	# doesn't support MultiMesh; each instance has to become a real node) and
	# writes it as a binary glTF file usable in Blender / Unity / Unreal / etc.
	var scene := _build_clean_export_scene(false)
	var gltf := GLTFDocument.new()
	var state := GLTFState.new()
	var err: int = gltf.append_from_scene(scene, state)
	if err != OK:
		scene.queue_free()
		return err
	err = gltf.write_to_filesystem(state, path)
	scene.queue_free()
	return err

func _build_clean_export_scene(keep_collision: bool) -> Node3D:
	# Clones the MapGenerator subtree, dropping any custom scripts and
	# expanding MultiMeshInstance3D into individual MeshInstance3D children
	# (so external tools that don't speak Godot's MultiMesh still see every
	# wall/floor tile). Resources are duplicated so the live scene isn't
	# mutated by the saved copy.
	var root := Node3D.new()
	root.name = "GeneratedMap"
	for child in get_children():
		_clone_for_export(child, root, keep_collision)
	return root

func _clone_for_export(source: Node, parent: Node3D, keep_collision: bool) -> void:
	if source is MultiMeshInstance3D:
		var src_mmi: MultiMeshInstance3D = source
		var mm := src_mmi.multimesh
		if mm == null or mm.mesh == null:
			return
		var group := Node3D.new()
		group.name = src_mmi.name
		group.transform = src_mmi.transform
		parent.add_child(group)
		var shared_mesh: Mesh = mm.mesh.duplicate(true)
		for i in range(mm.instance_count):
			var mi := MeshInstance3D.new()
			mi.mesh = shared_mesh
			mi.transform = mm.get_instance_transform(i)
			mi.name = "%s_%d" % [src_mmi.name, i]
			group.add_child(mi)
		return
	if source is StaticBody3D:
		if not keep_collision:
			# Skip the body wrapper but keep its visible mesh children.
			var holder := Node3D.new()
			holder.name = source.name
			holder.transform = (source as Node3D).transform
			parent.add_child(holder)
			for child in source.get_children():
				_clone_for_export(child, holder, keep_collision)
			return
		var body := StaticBody3D.new()
		body.name = source.name
		body.transform = (source as Node3D).transform
		parent.add_child(body)
		for child in source.get_children():
			_clone_for_export(child, body, keep_collision)
		return
	if source is CollisionShape3D:
		if not keep_collision:
			return
		var src_cs: CollisionShape3D = source
		var cs := CollisionShape3D.new()
		cs.name = src_cs.name
		cs.transform = src_cs.transform
		cs.shape = src_cs.shape.duplicate(true) if src_cs.shape else null
		parent.add_child(cs)
		return
	if source is MeshInstance3D:
		var src_mi: MeshInstance3D = source
		var mi := MeshInstance3D.new()
		mi.name = src_mi.name
		mi.transform = src_mi.transform
		mi.mesh = src_mi.mesh.duplicate(true) if src_mi.mesh else null
		if src_mi.material_override:
			mi.material_override = src_mi.material_override.duplicate(true)
		parent.add_child(mi)
		return
	if source is Node3D:
		# Generic Node3D wrapper — clone and recurse, dropping any script.
		var copy := Node3D.new()
		copy.name = source.name
		copy.transform = (source as Node3D).transform
		parent.add_child(copy)
		for child in source.get_children():
			_clone_for_export(child, copy, keep_collision)

func _set_owner_recursive(node: Node, owner: Node) -> void:
	for child in node.get_children():
		child.owner = owner
		_set_owner_recursive(child, owner)

func _load_piece(key: String) -> PackedScene:
	if _piece_cache.has(key):
		return _piece_cache[key]
	var path: String = PIECE_PATHS.get(key, "")
	if path == "" or not ResourceLoader.exists(path):
		return null
	var packed := load(path)
	_piece_cache[key] = packed
	return packed

func _spawn_piece(key: String, pos: Vector3, yaw_rad: float = 0.0, scale: float = 1.0, with_collision: bool = false) -> Node3D:
	var packed := _load_piece(key)
	if packed == null:
		return null
	var node: Node3D = packed.instantiate()
	add_child(node)
	node.position = pos
	node.rotation.y = yaw_rad
	if scale != 1.0:
		node.scale = Vector3.ONE * scale
	if with_collision:
		_add_collision_for(node, pos.y)
	return node

# Built-in dungeon prop shapes. Used instead of the FBX cube/pillar/spike
# pieces because those FBX assets ship with an off-origin MeshInstance3D
# (e.g. spike's MI is at local (14.5, 0, 3)) and a tiny native mesh that
# gets up-scaled by ~140× via the import — making it impossible to keep the
# visible geometry inside its grid cell across rotations and jitter. Using
# primitive BoxMesh nodes here puts the visual EXACTLY where the collider
# is, with a known size in world units.
const DUNGEON_PROP_SHAPES := {
	"cube":   {"size": Vector3(0.9, 0.9, 0.9), "color": Color(0.50, 0.42, 0.32)},
	"pillar": {"size": Vector3(0.45, 1.8, 0.45), "color": Color(0.60, 0.58, 0.52)},
	"spike":  {"size": Vector3(0.35, 1.0, 0.35), "color": Color(0.42, 0.40, 0.50)},
}

func _spawn_custom_dungeon_prop(model_name: String, world_x: float, world_z: float,
		yaw: float, cell_size: float) -> Dictionary:
	# Spawns a user-uploaded glTF model as a dungeon prop. The model is
	# auto-scaled to fit `cell_size * 0.7` and re-centred so its real AABB
	# centre lands on the cell — same pipeline as before, since custom models
	# can have any origin/scale.
	if custom_models_lib == null:
		return {}
	var visual: Node3D = custom_models_lib.instantiate_model(model_name)
	if visual == null:
		return {}
	add_child(visual)
	visual.rotation.y = yaw
	visual.position = Vector3.ZERO
	if not _normalize_prop(visual, Vector3(world_x, 0.0, world_z), cell_size * 0.7, 0.1):
		visual.queue_free()
		return {}
	var body: StaticBody3D = _add_collision_for(visual, 0.1)
	return {"visual": visual, "body": body}

func _spawn_door_marker(center_xz: Vector3, cell_size: float, yaw: float) -> void:
	# Decorative door slab — thin frame around the doorway. No collision.
	var mesh_inst := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = Vector3(cell_size * 0.9, 1.6, 0.12)
	mesh_inst.mesh = mesh
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.42, 0.28, 0.18)
	mat.roughness = 0.85
	mesh_inst.material_override = mat
	add_child(mesh_inst)
	mesh_inst.position = center_xz + Vector3(0, 0.9, 0)
	mesh_inst.rotation.y = yaw

func _door_orientation(grid: Array, cellxy: Vector2i) -> float:
	# Door slab faces along the wall it punches through. If the door cell has
	# floor neighbours on the +Z/–Z axis (corridor passes through N–S), the
	# slab's long axis lies on the X axis (yaw = 0). Otherwise rotate 90°.
	var x: int = cellxy.x
	var z: int = cellxy.y
	var has_z_neighbour := false
	if _in_grid(grid, x, z + 1) and grid[x][z + 1] != CELL_WALL:
		has_z_neighbour = true
	if _in_grid(grid, x, z - 1) and grid[x][z - 1] != CELL_WALL:
		has_z_neighbour = true
	return 0.0 if has_z_neighbour else PI * 0.5

func _spawn_dungeon_prop_primitive(kind: String, world_x: float, world_z: float,
		yaw: float, ground_y: float) -> Dictionary:
	# Returns {visual: MeshInstance3D, body: StaticBody3D} so the caller can
	# free both nodes if reachability validation rejects this placement.
	var def: Dictionary = DUNGEON_PROP_SHAPES.get(kind, {})
	if def.is_empty():
		return {}
	var size: Vector3 = def["size"]
	var color: Color = def["color"]
	var center := Vector3(world_x, ground_y + size.y * 0.5, world_z)
	var body := StaticBody3D.new()
	add_child(body)
	body.position = center
	body.rotation.y = yaw
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	body.add_child(shape)
	var mesh_inst := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = size
	mesh_inst.mesh = mesh
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.roughness = 0.85
	mesh_inst.material_override = mat
	body.add_child(mesh_inst)
	return {"visual": body, "body": body}

# AABB-based runtime collision wrapper. Most of the asset FBX/DAE files don't
# ship with collision shapes, so we compute the world-space bounding box of the
# instantiated prop's MeshInstance3D children and add a sibling StaticBody3D +
# BoxShape3D matching it. The bottom is clipped to ground_y so the collider
# rests on the floor instead of sinking into it.
func _add_collision_for(prop: Node3D, ground_y: float) -> StaticBody3D:
	var aabb: AABB = _world_aabb(prop)
	if aabb.size == Vector3.ZERO:
		return null
	if aabb.position.y < ground_y:
		var clip: float = ground_y - aabb.position.y
		aabb.position.y = ground_y
		aabb.size.y -= clip
	if aabb.size.y <= 0.05:
		return null
	var body := StaticBody3D.new()
	add_child(body)
	body.position = aabb.position + aabb.size * 0.5
	var shape := BoxShape3D.new()
	shape.size = aabb.size
	var cs := CollisionShape3D.new()
	cs.shape = shape
	body.add_child(cs)
	return body

func _normalize_prop(prop: Node3D, target_pos: Vector3, max_horizontal_size: float, ground_y: float) -> bool:
	# Repositions and (if needed) scales a freshly-spawned prop so that:
	#   - Its AABB centre in XZ matches `target_pos` (regardless of how the
	#     FBX/DAE origin was authored — many of the assets here have geometry
	#     offset metres away from the model root).
	#   - Its AABB bottom rests on `ground_y` (lifts props whose geometry
	#     sinks below the floor surface).
	#   - Its AABB horizontal extent is no larger than `max_horizontal_size`
	#     (auto-scales down so a too-big asset can't poke into adjacent cells).
	# Returns false if the prop has no measurable geometry — caller should
	# free the node in that case.
	#
	# Iterates the recentring step a few times: just-instantiated PackedScenes
	# sometimes return a stale AABB on the first read (children's
	# global_transform isn't yet propagated through the chain), and a single
	# pass would only get the prop part-way to the target. Re-reading after
	# every position change converges in 1–2 iterations regardless.
	var aabb: AABB = _world_aabb(prop)
	if aabb.size == Vector3.ZERO:
		return false
	var max_dim: float = max(aabb.size.x, aabb.size.z)
	if max_dim > max_horizontal_size and max_horizontal_size > 0.0:
		prop.scale *= max_horizontal_size / max_dim
	for i in range(4):
		aabb = _world_aabb(prop)
		if aabb.size == Vector3.ZERO:
			return false
		var current_center: Vector3 = aabb.position + aabb.size * 0.5
		var desired_center: Vector3 = Vector3(
			target_pos.x,
			ground_y + aabb.size.y * 0.5,
			target_pos.z
		)
		var delta: Vector3 = desired_center - current_center
		if delta.length() < 0.005:
			return true
		prop.position += delta
	return true

func _world_aabb(node: Node3D) -> AABB:
	var meshes: Array = []
	_collect_mesh_instances(node, meshes)
	if meshes.is_empty():
		return AABB()
	var first := true
	var combined: AABB = AABB()
	for mi in meshes:
		var local_aabb: AABB = mi.get_aabb()
		var world_aabb: AABB = mi.global_transform * local_aabb
		if first:
			combined = world_aabb
			first = false
		else:
			combined = combined.merge(world_aabb)
	return combined

func _collect_mesh_instances(node: Node, out: Array) -> void:
	if node is MeshInstance3D:
		out.append(node)
	for child in node.get_children():
		_collect_mesh_instances(child, out)

# ---------------------------------------------------------------------------
# Dungeon mode
# ---------------------------------------------------------------------------

func _generate_dungeon(p: Dictionary) -> void:
	var w: int = int(p.map_width)
	var d: int = int(p.map_depth)
	var cell: float = float(p.cell_size)
	var wall_h: float = float(p.wall_height)
	# Build wall-everywhere grid, then carve rooms + corridors.
	var grid := _make_grid(w, d, CELL_WALL)
	var rooms: Array = _place_rooms(grid, p)
	_carve_corridors(grid, rooms, int(p.corridor_width))
	_mark_doors(grid, rooms)
	# Bucket cells by type once so the spawn pass is a flat list iteration
	# instead of a grid scan with per-cell branching.
	var floor_cells: Array[Vector2i] = []
	var door_cells: Array[Vector2i] = []
	var wall_cells: Array[Vector2i] = []
	for x in range(w):
		for z in range(d):
			var c: int = grid[x][z]
			if c == CELL_FLOOR:
				floor_cells.append(Vector2i(x, z))
			elif c == CELL_DOOR:
				floor_cells.append(Vector2i(x, z))  # door tiles are also floor
				door_cells.append(Vector2i(x, z))
			elif c == CELL_WALL and _wall_borders_floor(grid, x, z, w, d):
				wall_cells.append(Vector2i(x, z))
	_spawn_floor_layer(floor_cells, w, d, cell)
	_spawn_wall_layer(wall_cells, w, d, cell, wall_h)
	# Door markers — small primitive slabs at door cells. No collision so the
	# player can walk through; the visual just shows where the corridor meets
	# the room. Oriented so the slab's long axis is across the doorway.
	for cellxy in door_cells:
		var dx: float = (cellxy.x - w * 0.5) * cell
		var dz: float = (cellxy.y - d * 0.5) * cell
		_spawn_door_marker(Vector3(dx, 0.0, dz), cell, _door_orientation(grid, cellxy))
	# Spawn point first, so the prop scatter can validate reachability against it.
	var spawn_cell: Vector2i = Vector2i(int(w / 2), int(d / 2))
	if rooms.size() > 0:
		var r: Dictionary = rooms[0]
		var cx: float = float(r.x) + float(r.w) * 0.5
		var cz: float = float(r.z) + float(r.h) * 0.5
		spawn_position = Vector3((cx - w * 0.5) * cell, 1.0, (cz - d * 0.5) * cell)
		spawn_cell = Vector2i(int(cx), int(cz))
	else:
		spawn_position = Vector3(0, 1.0, 0)
	var scatter_result: Dictionary = _scatter_dungeon_props(grid, p, spawn_cell)
	var prop_cells: Array = scatter_result.get("placed_cells", [])
	var props_skipped: int = scatter_result.get("skipped", 0)
	# Final sanity: proactive validation should make this always 0. Warn if a
	# future generator change breaks the invariant.
	var unreachable: int = _verify_reachability(grid, spawn_cell, prop_cells)
	if unreachable > 0:
		push_warning("MapGenerator: %d floor cells unreachable from spawn (placement bug)" % unreachable)
	last_stats["floors"] = floor_cells.size()
	last_stats["walls"] = wall_cells.size()
	last_stats["rooms"] = rooms.size()
	last_stats["props"] = prop_cells.size()
	last_stats["props_skipped"] = props_skipped
	last_stats["unreachable"] = unreachable
	# Final audit: every placed prop should still pass the safe-cell rule, the
	# clearance check, and have all 4 cardinal floor neighbours. Anything that
	# slips through here is a placement bug; warn loudly.
	var bad: int = 0
	for cellxy in prop_cells:
		if not _is_safe_prop_cell(grid, cellxy.x, cellxy.y, w, d):
			bad += 1
		var clr: float = _player_clearance_at(grid, cellxy.x, cellxy.y, w, d, cell, 0.0, 0.0)
		if clr < 1.0:
			bad += 1
	if bad > 0:
		push_warning("MapGenerator: %d prop placements failed final audit" % bad)
	last_stats["audit_bad"] = bad

func _spawn_floor_layer(floor_cells: Array, w: int, d: int, cell: float) -> void:
	# All visible floor tiles share one MultiMesh — single draw call regardless
	# of cell count. For collision we use one big BoxShape3D covering the full
	# grid bounds: the wall ring around carved floor blocks the player from
	# walking off, so we don't need per-tile colliders.
	if floor_cells.is_empty():
		return
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.45, 0.42, 0.38)
	mat.roughness = 0.9
	var mesh := BoxMesh.new()
	mesh.size = Vector3(cell, 0.2, cell)
	mesh.material = mat
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	mm.instance_count = floor_cells.size()
	for i in range(floor_cells.size()):
		var cellxy: Vector2i = floor_cells[i]
		var pos := Vector3(
			(cellxy.x - w * 0.5) * cell,
			0.0,
			(cellxy.y - d * 0.5) * cell
		)
		mm.set_instance_transform(i, Transform3D(Basis.IDENTITY, pos))
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	add_child(mmi)
	var body := StaticBody3D.new()
	add_child(body)
	var shape := BoxShape3D.new()
	shape.size = Vector3(w * cell, 0.2, d * cell)
	var cs := CollisionShape3D.new()
	cs.shape = shape
	cs.position = Vector3(-0.5 * cell, 0.0, -0.5 * cell)
	body.add_child(cs)

func _spawn_wall_layer(wall_cells: Array, w: int, d: int, cell: float, height: float) -> void:
	# Visual: one MultiMeshInstance3D, one box per wall cell.
	# Collision: greedy-merge along X — for each row we emit one BoxShape3D per
	# run of consecutive wall cells. Drops the collider count from hundreds to
	# typically 30–80 for a default dungeon.
	if wall_cells.is_empty():
		return
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.35, 0.32, 0.30)
	mat.roughness = 0.85
	var mesh := BoxMesh.new()
	mesh.size = Vector3(cell, height, cell)
	mesh.material = mat
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	mm.instance_count = wall_cells.size()
	for i in range(wall_cells.size()):
		var cellxy: Vector2i = wall_cells[i]
		var pos := Vector3(
			(cellxy.x - w * 0.5) * cell,
			height * 0.5,
			(cellxy.y - d * 0.5) * cell
		)
		mm.set_instance_transform(i, Transform3D(Basis.IDENTITY, pos))
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	add_child(mmi)
	var is_wall: Array = []
	for x in range(w):
		var col := []
		col.resize(d)
		col.fill(false)
		is_wall.append(col)
	for cellxy in wall_cells:
		is_wall[cellxy.x][cellxy.y] = true
	var body := StaticBody3D.new()
	add_child(body)
	var run_count := 0
	for z in range(d):
		var x := 0
		while x < w:
			if not is_wall[x][z]:
				x += 1
				continue
			var run_start: int = x
			while x < w and is_wall[x][z]:
				x += 1
			var run_len: int = x - run_start
			var box := BoxShape3D.new()
			box.size = Vector3(run_len * cell, height, cell)
			var cs := CollisionShape3D.new()
			cs.shape = box
			cs.position = Vector3(
				(run_start + (run_len - 1) * 0.5 - w * 0.5) * cell,
				height * 0.5,
				(z - d * 0.5) * cell
			)
			body.add_child(cs)
			run_count += 1
	last_stats["wall_runs"] = run_count

func _make_grid(w: int, d: int, fill: int) -> Array:
	var g := []
	for x in range(w):
		var col := []
		col.resize(d)
		col.fill(fill)
		g.append(col)
	return g

func _place_rooms(grid: Array, p: Dictionary) -> Array:
	var w: int = int(p.map_width)
	var d: int = int(p.map_depth)
	var min_s: int = int(p.min_room_size)
	var max_s: int = int(p.max_room_size)
	var target: int = int(p.room_count)
	var rooms: Array = []
	var attempts := 0
	var max_attempts := target * 20
	while rooms.size() < target and attempts < max_attempts:
		attempts += 1
		var rw := _rng.randi_range(min_s, max_s)
		var rh := _rng.randi_range(min_s, max_s)
		var rx := _rng.randi_range(1, max(1, w - rw - 2))
		var rz := _rng.randi_range(1, max(1, d - rh - 2))
		var candidate := {"x": rx, "z": rz, "w": rw, "h": rh}
		if _room_overlaps(rooms, candidate):
			continue
		_carve_room(grid, candidate)
		rooms.append(candidate)
	return rooms

func _room_overlaps(rooms: Array, c: Dictionary) -> bool:
	for r in rooms:
		# Treat rooms as overlapping if their AABBs touch (1-cell gap required).
		if c.x <= r.x + r.w and c.x + c.w >= r.x \
		and c.z <= r.z + r.h and c.z + c.h >= r.z:
			return true
	return false

func _carve_room(grid: Array, r: Dictionary) -> void:
	for x in range(r.x, r.x + r.w):
		for z in range(r.z, r.z + r.h):
			grid[x][z] = CELL_FLOOR

func _carve_corridors(grid: Array, rooms: Array, width: int) -> void:
	if rooms.size() < 2:
		return
	# Simple chain: connect room[i] to room[i+1] with an L-shaped corridor.
	for i in range(rooms.size() - 1):
		var a: Dictionary = rooms[i]
		var b: Dictionary = rooms[i + 1]
		var ax: int = int(a.x) + int(a.w) / 2
		var az: int = int(a.z) + int(a.h) / 2
		var bx: int = int(b.x) + int(b.w) / 2
		var bz: int = int(b.z) + int(b.h) / 2
		_carve_horizontal(grid, ax, bx, az, width)
		_carve_vertical(grid, az, bz, bx, width)

func _carve_horizontal(grid: Array, x1: int, x2: int, z: int, width: int) -> void:
	var lo: int = mini(x1, x2)
	var hi: int = maxi(x1, x2)
	for x in range(lo, hi + 1):
		for dz in range(-width / 2, width - width / 2):
			var zz: int = z + dz
			if _in_grid(grid, x, zz):
				grid[x][zz] = CELL_FLOOR

func _carve_vertical(grid: Array, z1: int, z2: int, x: int, width: int) -> void:
	var lo: int = mini(z1, z2)
	var hi: int = maxi(z1, z2)
	for z in range(lo, hi + 1):
		for dx in range(-width / 2, width - width / 2):
			var xx: int = x + dx
			if _in_grid(grid, xx, z):
				grid[xx][z] = CELL_FLOOR

func _in_grid(grid: Array, x: int, z: int) -> bool:
	if x < 0 or x >= grid.size():
		return false
	if z < 0 or z >= grid[0].size():
		return false
	return true

func _mark_doors(grid: Array, rooms: Array) -> void:
	# Promote a floor cell to "door" where a corridor enters a room — i.e. a
	# floor cell on a room's perimeter that has a floor neighbor outside the
	# room.
	for r in rooms:
		var rx: int = int(r.x)
		var rz: int = int(r.z)
		var rw: int = int(r.w)
		var rh: int = int(r.h)
		for x in range(rx, rx + rw):
			for z in range(rz, rz + rh):
				var on_edge: bool = (x == rx or x == rx + rw - 1
					or z == rz or z == rz + rh - 1)
				if not on_edge:
					continue
				if grid[x][z] != CELL_FLOOR:
					continue
				if _has_outside_floor_neighbor(grid, x, z, r):
					grid[x][z] = CELL_DOOR

func _has_outside_floor_neighbor(grid: Array, x: int, z: int, r: Dictionary) -> bool:
	var rx: int = int(r.x)
	var rz: int = int(r.z)
	var rw: int = int(r.w)
	var rh: int = int(r.h)
	for off in [Vector2i(1,0), Vector2i(-1,0), Vector2i(0,1), Vector2i(0,-1)]:
		var nx: int = x + off.x
		var nz: int = z + off.y
		if not _in_grid(grid, nx, nz):
			continue
		var inside: bool = nx >= rx and nx < rx + rw and nz >= rz and nz < rz + rh
		if inside:
			continue
		if grid[nx][nz] == CELL_FLOOR:
			return true
	return false

func _wall_borders_floor(grid: Array, x: int, z: int, w: int, d: int) -> bool:
	for dx in range(-1, 2):
		for dz in range(-1, 2):
			if dx == 0 and dz == 0:
				continue
			var nx := x + dx
			var nz := z + dz
			if nx < 0 or nx >= w or nz < 0 or nz >= d:
				continue
			var c: int = grid[nx][nz]
			if c == CELL_FLOOR or c == CELL_DOOR:
				return true
	return false

func _scatter_dungeon_props(grid: Array, p: Dictionary, spawn_cell: Vector2i) -> Dictionary:
	# Proactive placement: for each candidate cell that passes the safe-cell
	# rule and the density roll, run a flood-fill assuming this prop is also
	# blocked. If any floor cell would become unreachable from spawn, skip the
	# prop. Otherwise commit it and proceed. Final layout is reachability-clean
	# without needing a post-hoc removal pass — and far fewer rolls go to
	# waste than the "place everything then remove blockers" approach.
	var placed_cells: Array[Vector2i] = []
	var skipped: int = 0
	var density: float = float(p.prop_density)
	if density <= 0.0:
		return {"placed_cells": placed_cells, "skipped": 0}
	var w: int = grid.size()
	var d: int = grid[0].size()
	var cell: float = float(p.cell_size)
	var prop_keys := ["cube", "pillar", "spike"]
	# Reduced jitter (was 0.3) — the safe-cell rule leaves at most a 1-cell
	# buffer to walls, so big jitter could push a prop's AABB into the adjacent
	# wall.
	var jitter: float = 0.15
	var blocked_running: Array = []
	# Player capsule radius is 0.4m; we need clearance for the prop AND the
	# player going around it, so require ≥ player_radius + prop_half + 0.1m
	# safety from the prop centre to any rendered wall surface.
	var player_radius: float = 0.5
	# Custom user-uploaded models are mixed into the prop pool. The pool is
	# kept stable for the duration of one generate() so the seed reproduces
	# the same pick sequence.
	var custom_names: Array = []
	if custom_models_lib != null:
		custom_names = custom_models_lib.get_names()
	var pool: Array = prop_keys + custom_names
	for x in range(w):
		for z in range(d):
			if grid[x][z] != CELL_FLOOR:
				continue
			if not _is_safe_prop_cell(grid, x, z, w, d):
				continue
			if _rng.randf() > density:
				continue
			var jitter_x: float = _rng.randf_range(-jitter, jitter)
			var jitter_z: float = _rng.randf_range(-jitter, jitter)
			# Geometric standability check: the chosen world position must be
			# far enough from every rendered wall that a player capsule can fit
			# alongside the prop.
			var prop_kind_max_half: float = 0.45  # cube half-size
			var clearance: float = _player_clearance_at(
				grid, x, z, w, d, cell, jitter_x, jitter_z)
			if clearance < player_radius + prop_kind_max_half + 0.05:
				skipped += 1
				continue
			# Proactive validation. Tentatively add this cell to the blocked
			# set and run BFS; rollback if it would isolate any floor cell.
			blocked_running.append(Vector2i(x, z))
			if _verify_reachability(grid, spawn_cell, blocked_running) > 0:
				blocked_running.pop_back()
				skipped += 1
				continue
			var world_x: float = (x - w * 0.5) * cell + jitter_x
			var world_z: float = (z - d * 0.5) * cell + jitter_z
			var key: String = pool[_rng.randi_range(0, pool.size() - 1)]
			var yaw: float = _rng.randf_range(0, TAU)
			var spawn_data: Dictionary
			if DUNGEON_PROP_SHAPES.has(key):
				spawn_data = _spawn_dungeon_prop_primitive(
					key, world_x, world_z, yaw, 0.1)
			else:
				spawn_data = _spawn_custom_dungeon_prop(
					key, world_x, world_z, yaw, cell)
			if spawn_data.is_empty():
				blocked_running.pop_back()
				continue
			placed_cells.append(Vector2i(x, z))
	return {"placed_cells": placed_cells, "skipped": skipped}

func _is_safe_prop_cell(grid: Array, x: int, z: int, w: int, d: int) -> bool:
	# A cell is safe to host a solid prop iff every one of its 4 cardinal
	# neighbours is a floor cell (not wall, not door, not out-of-grid). This
	# "interior cell" rule:
	#   - excludes corridor cells (which have exactly 2 floor neighbours),
	#   - leaves a 1-cell buffer to any wall, so the prop's bounding-box
	#     collision can't poke into a wall — even when the asset's footprint
	#     is most of a cell wide,
	#   - excludes the cell facing a door (which has the door as a neighbour),
	#     so the entrance vestibule of every room stays clear.
	for off in [Vector2i(1,0), Vector2i(-1,0), Vector2i(0,1), Vector2i(0,-1)]:
		var nx: int = x + off.x
		var nz: int = z + off.y
		if not _in_grid(grid, nx, nz):
			return false
		if grid[nx][nz] != CELL_FLOOR:
			return false
	return true

func _player_clearance_at(grid: Array, cell_x: int, cell_z: int, w: int, d: int,
		cell_size: float, jitter_x: float, jitter_z: float) -> float:
	# Returns the distance from the prop's actual world position (cell centre +
	# jitter) to the nearest rendered wall surface. Caller compares it against
	# `player_radius + safety_margin` to decide if a prop can go here without
	# blocking the player from being able to walk past it.
	#
	# Pure geometry — searches the 5×5 grid neighbourhood around the cell, picks
	# every wall cell that has a rendered collider (`_wall_borders_floor`),
	# computes point-to-AABB distance, and returns the minimum. Treats the grid
	# boundary as a wall too.
	var prop_world_x: float = (cell_x - w * 0.5) * cell_size + jitter_x
	var prop_world_z: float = (cell_z - d * 0.5) * cell_size + jitter_z
	var box_half: float = cell_size * 0.5
	var nearest: float = INF
	for dx in range(-2, 3):
		for dz in range(-2, 3):
			if dx == 0 and dz == 0:
				continue
			var nx: int = cell_x + dx
			var nz: int = cell_z + dz
			var is_blocking := false
			if not _in_grid(grid, nx, nz):
				is_blocking = true  # off-grid acts as wall
			elif grid[nx][nz] == CELL_WALL and _wall_borders_floor(grid, nx, nz, w, d):
				is_blocking = true
			if not is_blocking:
				continue
			var wall_world_x: float = (nx - w * 0.5) * cell_size
			var wall_world_z: float = (nz - d * 0.5) * cell_size
			var dx_clear: float = max(absf(prop_world_x - wall_world_x) - box_half, 0.0)
			var dz_clear: float = max(absf(prop_world_z - wall_world_z) - box_half, 0.0)
			var dist: float = sqrt(dx_clear * dx_clear + dz_clear * dz_clear)
			nearest = min(nearest, dist)
	return nearest


func _verify_reachability(grid: Array, spawn_cell: Vector2i, blocked_cells: Array) -> int:
	# BFS from spawn over floor/door cells, treating cells in `blocked_cells`
	# as walls. Returns the number of floor cells unreachable from spawn (0 if
	# the placement preserved full reachability). The blocked cells themselves
	# don't count as "unreachable" — they're the obstacles, by design.
	var w: int = grid.size()
	var d: int = grid[0].size()
	var visited: Array = []
	for x in range(w):
		var col := []
		col.resize(d)
		col.fill(false)
		visited.append(col)
	var blocked: Dictionary = {}
	for pc in blocked_cells:
		blocked[pc] = true
	var queue: Array = []
	if _in_grid(grid, spawn_cell.x, spawn_cell.y):
		visited[spawn_cell.x][spawn_cell.y] = true
		queue.append(spawn_cell)
	while not queue.is_empty():
		var cur: Vector2i = queue.pop_front()
		for off in [Vector2i(1,0), Vector2i(-1,0), Vector2i(0,1), Vector2i(0,-1)]:
			var nx: int = cur.x + off.x
			var nz: int = cur.y + off.y
			if not _in_grid(grid, nx, nz):
				continue
			if visited[nx][nz]:
				continue
			var c: int = grid[nx][nz]
			if c != CELL_FLOOR and c != CELL_DOOR:
				continue
			if blocked.has(Vector2i(nx, nz)):
				continue
			visited[nx][nz] = true
			queue.append(Vector2i(nx, nz))
	var unreachable := 0
	for x in range(w):
		for z in range(d):
			var c: int = grid[x][z]
			if (c == CELL_FLOOR or c == CELL_DOOR) and not visited[x][z] and not blocked.has(Vector2i(x, z)):
				unreachable += 1
	return unreachable

# ---------------------------------------------------------------------------
# Outdoor mode
# ---------------------------------------------------------------------------

func _generate_outdoor(p: Dictionary) -> void:
	var w: int = int(p.map_width)
	var d: int = int(p.map_depth)
	var cell: float = float(p.cell_size)
	var size_x := w * cell
	var size_z := d * cell
	# Single big ground patch.
	var body := StaticBody3D.new()
	add_child(body)
	body.position = Vector3.ZERO
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(size_x, 0.4, size_z)
	shape.shape = box
	body.add_child(shape)
	var mesh_inst := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = Vector3(size_x, 0.4, size_z)
	mesh_inst.mesh = mesh
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.30, 0.42, 0.25)
	mat.roughness = 0.95
	mesh_inst.material_override = mat
	body.add_child(mesh_inst)
	# Trees + rocks via Poisson-disk-ish sampling (uniform with min spacing).
	var tree_count := _scatter_props(
		"tree", float(p.tree_density), size_x, size_z, 2.5)
	var rock_count := _scatter_props(
		"rock", float(p.rock_density), size_x, size_z, 1.5)
	spawn_position = Vector3(0, 1.0, 0)
	last_stats["trees"] = tree_count
	last_stats["rocks"] = rock_count

func _scatter_props(kind: String, density: float, size_x: float,
		size_z: float, min_spacing: float) -> int:
	if density <= 0.0:
		return 0
	var paths: Array = PROP_PATHS.get(kind, [])
	if paths.is_empty():
		return 0
	var area := size_x * size_z
	var target := int(area * density * 0.05)  # density 1.0 ~= 5% density of cells
	var placed: Array = []
	var spawned := 0
	var max_attempts := target * 8
	for i in range(max_attempts):
		if spawned >= target:
			break
		var x := _rng.randf_range(-size_x * 0.5 + 1.0, size_x * 0.5 - 1.0)
		var z := _rng.randf_range(-size_z * 0.5 + 1.0, size_z * 0.5 - 1.0)
		# Skip too-close-to-spawn so the player doesn't get embedded.
		if Vector2(x, z).length() < 3.0:
			continue
		var ok := true
		for prev in placed:
			if Vector2(x - prev.x, z - prev.y).length() < min_spacing:
				ok = false
				break
		if not ok:
			continue
		var s: float = _rng.randf_range(0.7, 1.3)
		var yaw: float = _rng.randf_range(0, TAU)
		# Reject if the prop's footprint would extend past the ground edge.
		# Trees and rocks use known primitive sizes so we can check up-front.
		var half_footprint: float = (1.2 if kind == "tree" else 0.7) * s
		var half_x: float = size_x * 0.5
		var half_z: float = size_z * 0.5
		if abs(x) + half_footprint > half_x or abs(z) + half_footprint > half_z:
			continue
		placed.append(Vector2(x, z))
		if kind == "tree":
			_spawn_tree_primitive(Vector3(x, 0.2, z), yaw, s)
		else:
			_spawn_rock_primitive(Vector3(x, 0.2, z), yaw, s)
		spawned += 1
	return spawned

func _spawn_tree_primitive(base_pos: Vector3, yaw: float, scale: float) -> void:
	var trunk_h: float = 4.0 * scale
	var trunk_r: float = 0.18 * scale
	var canopy_r: float = 1.1 * scale
	var body := StaticBody3D.new()
	add_child(body)
	body.position = base_pos
	body.rotation.y = yaw
	# Collision: trunk only (player can walk under canopy).
	var shape := CollisionShape3D.new()
	var cyl := CylinderShape3D.new()
	cyl.radius = trunk_r
	cyl.height = trunk_h
	shape.shape = cyl
	shape.position = Vector3(0, trunk_h * 0.5, 0)
	body.add_child(shape)
	# Trunk visual.
	var trunk_mi := MeshInstance3D.new()
	var trunk_mesh := CylinderMesh.new()
	trunk_mesh.top_radius = trunk_r * 0.85
	trunk_mesh.bottom_radius = trunk_r
	trunk_mesh.height = trunk_h
	trunk_mi.mesh = trunk_mesh
	var trunk_mat := StandardMaterial3D.new()
	trunk_mat.albedo_color = Color(0.32, 0.20, 0.10)
	trunk_mat.roughness = 0.95
	trunk_mi.material_override = trunk_mat
	trunk_mi.position = Vector3(0, trunk_h * 0.5, 0)
	body.add_child(trunk_mi)
	# Canopy visual (sphere on top, no collision).
	var canopy_mi := MeshInstance3D.new()
	var canopy_mesh := SphereMesh.new()
	canopy_mesh.radius = canopy_r
	canopy_mesh.height = canopy_r * 1.8
	canopy_mi.mesh = canopy_mesh
	var canopy_mat := StandardMaterial3D.new()
	canopy_mat.albedo_color = Color(0.20, 0.45, 0.18)
	canopy_mat.roughness = 0.9
	canopy_mi.material_override = canopy_mat
	canopy_mi.position = Vector3(0, trunk_h + canopy_r * 0.4, 0)
	body.add_child(canopy_mi)

func _spawn_rock_primitive(base_pos: Vector3, yaw: float, scale: float) -> void:
	var size := Vector3(1.2, 0.8, 1.0) * scale
	var body := StaticBody3D.new()
	add_child(body)
	body.position = base_pos + Vector3(0, size.y * 0.5, 0)
	body.rotation.y = yaw
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	body.add_child(shape)
	var mi := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = size
	mi.mesh = mesh
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.45, 0.42, 0.40)
	mat.roughness = 0.95
	mi.material_override = mat
	body.add_child(mi)
