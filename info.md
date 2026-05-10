# Map Create Template — 3D Auto Map / Room Generation

## Concept
A Godot 4.3 3D template that **procedurally generates explorable maps and rooms** at runtime from adjustable parameters. The user can tweak generator settings (room count, size, corridor density, prop density, biome, seed, etc.) from an in-game UI, regenerate instantly, and walk a third-person character through the result. The generator is reusable as a drop-in for any 3D game that needs auto-built levels (roguelikes, dungeon crawlers, survival, training grounds).

## Goals
- **Parameter-driven** — every meaningful generator knob is editable at runtime, not hardcoded.
- **Deterministic** — same seed + same parameters always produces the same map.
- **Asset-based** — map is built from real 3D modular pieces (walls, floors, doors, props), not raw boxes.
- **Playable immediately** — a third-person character spawns into the map, can walk/run/jump and explore.
- **Web-ready** — exports cleanly to HTML5 and runs from a localhost server.

## Generation Algorithm
A two-mode generator selectable from the UI:

### Mode A — Dungeon (Rooms + Corridors)
Classic BSP / random-walk hybrid:
1. Pick N rectangular rooms (random positions on a grid, sized within `min/max_room_size`).
2. Reject rooms that overlap (with a minimum gap).
3. Connect every room to its nearest neighbour with L-shaped corridors (Manhattan path).
4. Carve floor cells, then place wall pieces around the perimeter of each carved cell.
5. Place doorways where corridors meet rooms.
6. Scatter props (cubes, pillars, spikes) inside rooms based on density param.

### Mode B — Outdoor (Open terrain + structures)
1. Generate a flat ground patch at the chosen size.
2. Place trees and rocks via Poisson disk sampling at density param.
3. Optionally drop a few "ruin" rooms (small wall clusters) for cover.

## Adjustable Parameters
| Param            | Range          | Default | Mode  |
|------------------|----------------|---------|-------|
| `seed`           | 0..2^31        | random  | both  |
| `mode`           | Dungeon/Outdoor | Dungeon | —     |
| `map_width`      | 16..128 cells  | 48      | both  |
| `map_depth`      | 16..128 cells  | 48      | both  |
| `cell_size`      | 1.0..4.0 m     | 2.0     | both  |
| `room_count`     | 3..30          | 10      | A     |
| `min_room_size`  | 3..10          | 4       | A     |
| `max_room_size`  | 4..20          | 9       | A     |
| `corridor_width` | 1..3           | 1       | A     |
| `prop_density`   | 0.0..1.0       | 0.15    | A     |
| `tree_density`   | 0.0..1.0       | 0.25    | B     |
| `rock_density`   | 0.0..1.0       | 0.10    | B     |
| `wall_height`    | 1.5..6.0 m     | 3.0     | A     |

## Assets Used
- **Character model**: `G:\game-godot-template\zombie-asset-template\model\zombie\Survivor A Lusth.fbx` (Mixamo rig, fits with the Universal Animation Library).
- **Character animations**: `Idle.fbx`, `Walking.fbx`, `Fast Run.fbx`, `Jumping.fbx` from `C:\Users\napha\Downloads\GeneratedCharacterTemplate\assets\animations\`.
- **Modular pieces** (walls, floors, doors, pillars, stairs, spikes): `G:\game-godot-template\zombie-asset-template\Free 3D Modular Game Assets For Prototyping\Pieces\`.
- **Props (outdoor)**: rocks from `zombie-asset-template\rock\Models\`, trees from `zombie-asset-template\tree\Models\`.

## Character Controller
Reuse the proven controller from `C:\Users\napha\Downloads\GeneratedCharacterTemplate`:
- `player_controller.gd` — WASD move, Shift run, Space jump, LMB attack, model yaw correction for Mixamo rigs.
- `data_loader.gd` — config-driven model + animation loading from `character_config.json`.
- `combat_manager.gd` — hitbox/attack timing system.
- Input map: `move_forward/back/left/right`, `jump`, `run`, `attack`.
- Adds: free-look third-person camera (mouse), free `regenerate` action (R key) to re-roll the map.

## Scene Structure
```
Main (Node3D)
├── WorldEnvironment
├── DirectionalLight3D
├── MapGenerator (Node3D)         # holds spawned tiles, rebuilt on regenerate
├── Player (CharacterBody3D)      # from GeneratedCharacterTemplate
│   ├── ModelContainer            # holds Survivor model
│   ├── DataLoader
│   ├── CombatManager
│   └── CameraRig (Node3D)        # mouse-orbit pivot
│       └── Camera3D
└── UI (CanvasLayer)
    └── ParamPanel                # sliders + Regenerate + Mode tabs
```

## Out of Scope (template ships without)
- Enemies / AI
- Save/load of generated maps
- Multiplayer
- Lighting bake (uses dynamic lighting only — needed for HTML5 export anyway)

## Deployment
- Editor + DEBUG: `godot --debug --path map-create-template`
- Web export: HTML5 preset writes to `web/`, served on `http://localhost:8000` via `python -m http.server`.
