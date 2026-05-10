# Implementation Plan — map-create-template

Driven from `info.md`. Tasks are ordered; each is small enough to verify before moving on.

## Phase 0 — Project skeleton
- **0.1** Create Godot 4.3 project at `G:\game-godot-template\map-create-template\` (`project.godot`, `.godot/`).
- **0.2** Configure `[application]` (name, main scene), `[input]` (move/run/jump/attack/regenerate/toggle_ui/mouse_capture), `[rendering]` (Forward+, MSAA off for web), `[display]` (1280×720 windowed).
- **0.3** Create folder layout: `assets/models/`, `assets/animations/`, `assets/pieces/`, `assets/props/`, `scenes/`, `scripts/`, `ui/`.

## Phase 1 — Asset import
- **1.1** Copy character model `Survivor A Lusth.fbx` → `assets/models/`.
- **1.2** Copy 5 animation FBXs from GeneratedCharacterTemplate → `assets/animations/`.
- **1.3** Copy needed modular pieces from `zombie-asset-template/Free 3D Modular Game Assets For Prototyping/Pieces/`:
  - Floor: `ground.fbx`
  - Walls: `wall.fbx`, `wall door.fbx`, `wall corner.fbx`
  - Props: `cube.fbx`, `pillar.fbx`, `spike.fbx`, `door.fbx`
- **1.4** Copy 2–3 rocks (`Rock Type1 01.dae`..`03.dae`) and 2–3 trees (`Tree Type1 01.dae`..`03.dae`) → `assets/props/`.
- **1.5** Verify `.import` files generate on first Godot open.

## Phase 2 — Character integration
- **2.1** Port `player_controller.gd`, `data_loader.gd`, `combat_manager.gd` from GeneratedCharacterTemplate to `scripts/`.
- **2.2** Author `character_config.json` pointing to `Survivor A Lusth.fbx` and the 5 animation files. Use the same animation role names (`idle`, `walk`, `run`, `jump`, `attack_1`).
- **2.3** Build `scenes/Player.tscn`: `CharacterBody3D` + `CollisionShape3D` (capsule) + `ModelContainer` + `DataLoader` + `CombatManager` + `CameraRig` (pivot) + `Camera3D`.
- **2.4** Add a `camera_rig.gd` for mouse-orbit third-person camera (yaw on rig, pitch on camera child, configurable distance, clamp pitch ±70°). Toggle mouse capture with Escape / right-click.

## Phase 3 — Map generator core
- **3.1** Define `MapParams` resource (or plain Dictionary): all params from info.md table with defaults.
- **3.2** `scripts/map_generator.gd` — `Node3D` with:
  - `params: Dictionary`
  - `generate(params)` — clears children, dispatches by `params.mode`.
  - Internal RNG seeded from `params.seed`; same seed → same layout.
- **3.3** Dungeon mode (Mode A):
  - `_generate_dungeon(params)`:
    1. Allocate `width × depth` 2D grid initialized to `WALL`.
    2. Try to place `room_count` rooms within `min/max_room_size` using rejection sampling (with 1-cell gap).
    3. Connect rooms with L-shaped corridors of `corridor_width`.
    4. Mark border cells of carved rooms/corridors as `WALL`, internal as `FLOOR`.
    5. Mark `DOOR` cells where corridor meets room boundary.
  - `_spawn_pieces(grid, params)` — instance modular pieces at `cell_size` spacing. Floor everywhere on `FLOOR`/`DOOR`; wall on `WALL` adjacent to floor; door piece on `DOOR`. Use `MultiMeshInstance3D` for floor and wall to keep draw calls down.
  - Seed-driven prop scatter on FLOOR cells based on `prop_density`.
- **3.4** Outdoor mode (Mode B):
  - Single ground plane at `map_width*cell_size × map_depth*cell_size`.
  - Poisson-disk sampler to place trees / rocks at given densities.
  - Optionally place 1–2 small "ruin" wall clusters.
- **3.5** Spawn point: pick the centre of the first generated room (Mode A) or `(0, 0)` (Mode B). Move the Player there on each regenerate so they don't fall through the world.

## Phase 4 — UI
- **4.1** `ui/param_panel.tscn` — `Control` anchored top-right with: Mode `OptionButton`, sliders for every numeric param (with value labels), `seed` `SpinBox` + "Random" button, `Regenerate` button.
- **4.2** `ui/param_panel.gd` — emits `regenerate_requested(params)`. Sliders read live; defaults from `info.md` table.
- **4.3** Toggle UI visibility with **Tab**. Hide cursor while in-game; show on UI / Escape.
- **4.4** On-screen HUD: tiny label showing FPS + cell count + room count after each generate.

## Phase 5 — Main scene wiring
- **5.1** `scenes/Main.tscn`: WorldEnvironment, DirectionalLight, `MapGenerator` instance, `Player`, `UI` CanvasLayer.
- **5.2** `scripts/main.gd`:
  - Connect `ParamPanel.regenerate_requested` to `MapGenerator.generate` and to `_reset_player_to_spawn`.
  - On `_ready`, call `generate` once with default params.
  - Handle `regenerate` input action (R key) as a shortcut.

## Phase 6 — DEBUG run + iterate
- **6.1** Run `Godot_v4.3-stable_win64.exe --path . --debug` from the project folder.
- **6.2** Verify in this order: project opens without import errors → main scene loads → character spawns and animates → map visible → UI sliders affect map → regenerate works → no crashes during free-walking for 60 seconds.
- **6.3** Log every bug + fix in `logs.md` with timestamp, symptom, root cause, fix.

## Phase 7 — Web export + deploy
- **7.1** Add HTML5 export preset to `export_presets.cfg` (Forward+ doesn't support web; switch render method to **Compatibility** for the web preset only — leaves desktop on Forward+).
- **7.2** Export to `web/index.html` (`godot --headless --export-release Web web/index.html`).
- **7.3** Serve with `python -m http.server 8000` from `web/` (Godot HTML5 needs COOP/COEP headers — use a tiny Python server script `serve_web.py` that adds them).
- **7.4** Open `http://localhost:8000` and verify: loads, plays, character moves, map regenerates from sliders.
- **7.5** Log web-specific bugs (shader compatibility, audio context, threading) to `logs.md`.

## Phase 8 — Test pass
- **8.1** Manual smoke test checklist:
  - [ ] Same seed → identical map (regenerate twice with same seed, eyeball compare).
  - [ ] Slider extremes don't crash (room_count=3 and =30; map=16 and =128).
  - [ ] Mode toggle Dungeon ↔ Outdoor works without leaks.
  - [ ] Player can't fall through floor / get stuck in walls.
  - [ ] Web build matches desktop visually (modulo Compatibility renderer).
- **8.2** Record results + any new bugs in `logs.md`.

## File checklist (final)
```
map-create-template/
├── info.md
├── plan.md
├── logs.md
├── project.godot
├── character_config.json
├── export_presets.cfg
├── serve_web.py
├── assets/
│   ├── animations/  (5 fbx)
│   ├── models/      (Survivor A Lusth.fbx)
│   ├── pieces/      (8 fbx)
│   └── props/       (rocks + trees)
├── scenes/
│   ├── Main.tscn
│   └── Player.tscn
├── scripts/
│   ├── main.gd
│   ├── camera_rig.gd
│   ├── combat_manager.gd
│   ├── data_loader.gd
│   ├── map_generator.gd
│   └── player_controller.gd
├── ui/
│   ├── param_panel.tscn
│   └── param_panel.gd
└── web/
    └── index.html (+ pck/wasm/js)
```
