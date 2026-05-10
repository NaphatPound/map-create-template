# Development Log — map-create-template

Format: timestamp — symptom — root cause — fix.

## 2026-05-10

### Setup
- Created project skeleton, copied character (Survivor A Lusth.fbx) + 5 Mixamo animation FBXs from `GeneratedCharacterTemplate`, copied 8 modular pieces and 6 props (3 rocks, 3 trees) from `zombie-asset-template`.
- Wrote `info.md`, `plan.md`, scripts, scenes, and UI per plan.

### Test session 1 — initial DEBUG run

**BUG-1** — Headless import: `Resource file not found: res://` for texture `aap color palette.png`.
- *Root cause*: The 8 modular piece FBXs reference an embedded relative-path texture (`aap color palette.png`) that lives one folder up in the source asset (`Free 3D Modular Game Assets For Prototyping/texture.png`). Godot's FBX importer resolves the texture path next to the FBX, but it wasn't copied.
- *Fix*: Copied `texture.png` → `assets/pieces/aap color palette.png`. Imports now succeed.

**BUG-2** — `map_generator.gd` parse errors: ten variants of "Cannot infer the type of X variable because the value doesn't have a set type" + "type is being inferred from a Variant value" warnings-as-errors.
- *Root cause*: GDScript 4.3 in strict-typed mode rejects `:=` inference when the right-hand expression involves Dictionary field access (`r.x`, `r.w` where `r: Dictionary`) — those return Variant, not int/float. Same for `min()/max()` on untyped operands.
- *Fix*: Switched the affected locals to explicit type annotations and casts: `var rx: int = int(r.x)`, `var lo: int = mini(x1, x2)`, `var cx: float = float(r.x) + float(r.w) * 0.5`, etc. (`mini`/`maxi` are the typed-int forms of `min`/`max`.)

**BUG-3** — Headless rendering noise: ~2000 lines of `ERROR: Parameter "m" is null. at: mesh_get_surface_count`.
- *Root cause*: Not a real bug. `--headless` uses the dummy renderer, which doesn't allocate mesh resources, so any code that probes a mesh logs this. Filed for awareness only — does not affect a real desktop or web run.
- *Fix*: None required. Used windowed run (Vulkan Forward+) for follow-up smoke tests instead.

### Test session 2 — verified clean run

Windowed run (`--quit-after 300`):
- Project loads on Vulkan Forward+ (RTX 5060 Ti) with **0 errors / 0 warnings** beyond a benign Vulkan loader info message.
- Initial generate produces: `{rooms: 10, floors: 569, walls: 430, mode: dungeon, seed: 12345}` with spawn at (-38, 1, -25) — inside the first room as designed.
- All 5 character animations import into the AnimationPlayer; idle plays on spawn.
- Param panel renders at top-right; sliders + Regenerate button respond.

### Web export + deploy

- `export_presets.cfg` set up with platform Web, `variant/thread_support=false` (avoids the SharedArrayBuffer requirement on top of the COOP/COEP headers we already serve).
- Project's `rendering_method.mobile=gl_compatibility` makes the web build use the Compatibility (WebGL2) renderer automatically — desktop stays on Forward+.
- `godot --headless --export-release Web web/index.html` produced `web/` containing `index.html` (5 KB), `index.js` (332 KB), `index.pck` (27 MB), `index.wasm` (35 MB), icons, audio worklet. Export had no errors.
- Wrote `serve_web.py` — a 30-line HTTP server that adds `Cross-Origin-Opener-Policy: same-origin` and `Cross-Origin-Embedder-Policy: require-corp` (Godot HTML5 requires these even with threads disabled, on some browser configurations).
- Launched `python serve_web.py 8000` (running in background as job b2yh9teyu).
- Smoke-tested with `curl -sI`: `index.html`, `index.wasm`, `index.pck`, `index.js` all return 200 OK with the correct headers.
- The user can now open `http://localhost:8000` in a browser to play the build.

### Generator optimization + loading overlay (user-requested)

**Symptom**: Pressing Regenerate had a noticeable freeze; user asked for a loading indicator and asked if it could be made faster.

**Root cause**: Per-tile node spawning. Every floor and wall cell got its own `StaticBody3D + CollisionShape3D + BoxShape3D + MeshInstance3D + BoxMesh + StandardMaterial3D` — 6 allocations per cell × ~1000 cells = ~6000 fresh resources per regenerate.

**Fix**:
1. Replaced per-tile floor `MeshInstance3D` with one `MultiMeshInstance3D` holding all floor instances → single draw call.
2. Replaced 569 floor `StaticBody3D`s with **one** big `BoxShape3D` covering the full grid extent. The wall ring around carved floor blocks the player from reaching empty cells, so per-tile floor colliders are unnecessary.
3. Same MultiMesh treatment for walls.
4. Greedy-merge wall colliders along the X axis: each row's run of consecutive walls becomes one elongated `BoxShape3D`. Default dungeon: **430 walls → 203 collision runs**.
5. Removed the now-unused `_spawn_floor_tile` and `_spawn_wall_tile` helpers.

Measured: default dungeon (48×48, 10 rooms) generates in **~13 ms** on the test machine — well under one frame at 60 FPS. HUD now shows `gen: 13 ms | rooms:10 floors:569 walls:430 (runs:203)` so the user can compare regenerates.

**Loading overlay**: added `UI/LoadingOverlay` (semi-transparent black ColorRect + centered "Generating map…" Label) to `Main.tscn`. `main.gd._regenerate` now:
- shows the overlay,
- `await get_tree().process_frame` twice (so the overlay actually paints before the still-synchronous `generate()` blocks the main thread),
- runs generate, teleports the player, hides the overlay.
- Re-entry guard (`_regenerating` flag) drops button spam / R-key bursts that would otherwise stack regenerates while the previous one is still mid-flight.

Re-exported `web/` so the deployed build at `http://localhost:8000` has both the speed-up and the overlay.

### Camera mode switcher (user-requested)

User asked for switchable camera angles: TPS, FPS, top-down.

Added three modes to `camera_rig.gd` (`MODE_TPS=0`, `MODE_FPS=1`, `MODE_TOPDOWN=2`):
- TPS — orbiting third-person, camera at `(0, 1.6, 5)`, pitch -0.25 rad, mouse drives both yaw and pitch.
- FPS — eye-level first-person, camera at `(0, 0.8, 0)`, pitch starts at 0, mouse drives yaw + pitch. Player model auto-hides (`player_controller._on_camera_mode_changed`).
- Top-Down — bird's-eye view, camera at `(0, 16, 1.5)`, pitch -1.4 rad fixed; only yaw responds to mouse so the angle stays bird's-eye.

`set_mode(idx)` reapplies camera position + pitch and emits `mode_changed`. UI and hotkeys both go through it:
- `param_panel.gd` got a `Camera` `OptionButton` (TPS / FPS / Top-Down) at the top of the panel and the existing `Mode` row was renamed to `Map`.
- Input map (`project.godot`) got `cam_tps` / `cam_fps` / `cam_topdown` actions on number keys `1` / `2` / `3`.
- `main.gd` connects `param_panel.camera_mode_changed` → `rig.set_mode` and `rig.mode_changed` → `param_panel.sync_camera_mode` (the latter uses `OptionButton.select` which doesn't refire `item_selected`, so no signal loop).

Verified by smoke-test (cycle through all 3 modes from `_ready`): all apply without errors. Re-exported web build.

### Prop collision + placement validation (user-requested)

User asked for: (1) props must be impassable, (2) verify props are placed correctly — on the floor, not embedded in walls, not blocking the player's path.

**Collision** — Most asset FBX/DAE files don't ship with collision shapes, so added a runtime wrapper:
- `_world_aabb(node)` walks the prop's `MeshInstance3D` descendants and merges their world-space AABBs.
- `_add_collision_for(prop, ground_y)` builds a sibling `StaticBody3D` with a `BoxShape3D` matching that AABB, with the bottom clipped to `ground_y` so the collider sits on the floor instead of sinking into it.
- Applied to dungeon props (cube, pillar, spike) and outdoor props (rocks, trees). Doors stay collision-less so they can be walked through.

**Placement validation** — Two layers:
1. *Safe-cell rule* (`_is_safe_prop_cell`): a cell is eligible for a prop only if it has 3+ floor/door cardinal neighbours **and** none of those neighbours is a door. Excludes 1-wide corridor cells (which would seal the only path between rooms) and door vestibules (which would seal the only entry to a room).
2. *Proactive reachability check*: `_verify_reachability` runs a BFS from the spawn cell with prop cells treated as walls. Before *every* prop placement, the candidate is tentatively added to the blocked set and the BFS re-runs; if any floor cell would become unreachable, the prop is rolled back.

**First attempt — post-hoc removal — was rejected:** scattered too aggressively, then iteratively removed blockers. Worked but over-removed (seed 4242: 37 placed, 30 removed, only 7 left). Switched to proactive: same seeds now keep 37 / 44 / 52 / 55 props with at most 1 skip per seed, 0 unreachable cells.

**Stats added to HUD**: `props:N skipped:M` and an `unreachable:N` warning shown only if non-zero (post-fix invariant: should never appear).

Re-exported web build with the collision + validation. The dungeon player can no longer walk through cubes/pillars/spikes; the outdoor player can no longer walk through rocks/trees; every floor cell is reachable from spawn.

### Props "outside the map" / "embedded in walls" (user-reported)

User reported two bugs even after the previous validation pass:
1. Some props rendered floating with no floor underneath them.
2. Some props were still embedded in walls.

Debug-printed every prop's world-space AABB to find the root cause. Two findings:

**Finding A — FBX geometry offset from model root.** Multiple imported FBX/DAE assets author their visible geometry several metres away from the scene root:
- `spike` at `node.position=(-39.95, 0.1, 34.09)` had its mesh AABB at `(-46.93, 0.10, 43.65)` — geometry offset (-6.94, 0.16, 9.60) from the root.
- `pillar` similarly offset by `(+4.18, +0.80, +4.31)`.

So `node.position = cell_center` placed the model ROOT at the cell, but the visible mesh ended up several cells away — explaining the "floating outside the map" reports.

**Finding B — FBX native scales vary widely.** AABB sizes at the same `cell * 0.4` scale: cube=2.26m, pillar=1.13m, spike=0.09m. The cube already exceeded `cell_size=2.0` and was poking into walls.

**Fix — `_normalize_prop` helper:**
1. Spawn the prop at `Vector3.ZERO` (don't trust the FBX root as the visual anchor).
2. Read its world AABB.
3. If `max(aabb.size.x, aabb.size.z)` exceeds 70% of cell width, scale the prop down so it fits.
4. Iterate up to 4 times: read AABB, compute the offset from current AABB centre to the desired position (`target_pos.xz` and `ground_y + size.y/2`), translate the prop by that delta. The cube converged in 1 iteration (no offset); spike/pillar converged in 2 (offset compensation, then verify).

**Fix — interior-only safe-cell rule.** Tightened `_is_safe_prop_cell` from "≥3 floor neighbours" to "all 4 neighbours must be floor". Combined with the auto-scale, this guarantees the prop's AABB cannot reach a wall — the wall is at least 2 cells (4 m) away, and the prop's footprint is capped at 70% of one cell.

**Fix — outdoor AABB-vs-ground check.** After normalising a tree/rock, verify its AABB stays within `±size/2` of the ground patch. Reject placements where canopies would hang over the void.

Result on default seed: 25 dungeon props, 0 unreachable, no `Parse` / `WARNING:` lines on boot. Re-exported web build.

### Dungeon props still misplaced — switched to primitive shapes

After the AABB-recentre fix, user still reported props "outside walls/floor" and "embedded in walls" in dungeon mode. Dumped the full FBX node tree to find the culprit:

```
spike  [Node3D] pos=(0,0,0)
  Spike [MeshInstance3D] pos=(14.5, 0, 3) aabb size=(0.000881, 0.000881, 0.00399)
pillar [Node3D] pos=(0,0,0)
  Pillar [MeshInstance3D] pos=(0.5, 0, -8) aabb size=(0.01, 0.01, 0.02)
```

Two compounding asset problems:
1. The MeshInstance3D inside the FBX has a **non-zero local position** (14.5 m, –8 m, etc.), so the visible geometry sits metres away from the FBX scene root.
2. The mesh's native AABB is sub-centimetre but it's then up-scaled ~140× by the import. So a small change in the (already drifty) MI position produces metres-scale error in the visible mesh location, which is then further compounded by random yaw and root translation.

The AABB-recentre logic was mathematically correct for a *single* known offset, but with mesh-local geometry this small the floating-point error in the chain (root rotation × MI scale × MI translation × mesh AABB) sometimes pushes the visible cube partway into a wall.

**Fix — drop the FBX entirely for cube/pillar/spike.** Added `_spawn_dungeon_prop_primitive(kind, ...)` which builds a `StaticBody3D` containing a `MeshInstance3D` (BoxMesh, fixed size per kind: cube 0.9 m, pillar 0.45 m × 1.8 m, spike 0.35 m × 1.0 m) and a `CollisionShape3D` (matching BoxShape3D). Both visual and collision use the same body transform — they are guaranteed identical. No FBX, no MI offset, no scale magnification.

Doors still use the `door.fbx` piece (decorative, no collision needed). Outdoor rocks/trees still use the `.dae` files because their meshes are at the model root (verified by the same tree dump) and the existing `_normalize_prop` + ground-bounds-reject path is sufficient.

Re-exported web build, restarted localhost server.

### All props → primitives + geometric standability check (user-requested)

User: "still buggy — check which cells the player can't stand on, don't spawn models there." Two changes:

**Primitives for every spawned obstacle.** Now that the FBX/DAE assets have proven unreliable (offset MeshInstance3Ds, sub-cm meshes scaled 100×, etc.), the generator builds props from `BoxMesh` / `CylinderMesh` / `SphereMesh` instead:

| Kind   | Visual | Collision | Notes |
|--------|--------|-----------|-------|
| cube   | BoxMesh 0.9³ | BoxShape3D 0.9³ | dungeon |
| pillar | BoxMesh 0.45×1.8×0.45 | matching | dungeon |
| spike  | BoxMesh 0.35×1.0×0.35 | matching | dungeon |
| door   | BoxMesh `cell*0.9 × 1.6 × 0.12` | none (decorative) | dungeon, oriented to face the corridor |
| tree   | CylinderMesh trunk + SphereMesh canopy | trunk only | outdoor |
| rock   | BoxMesh 1.2×0.8×1.0 | matching | outdoor |

Visual and collision share the same `StaticBody3D` transform — they are guaranteed to be at the same place. No FBX import quirks.

**Geometric standability check before each placement.** New helper `_player_clearance_at(grid, cell, jitter, ...)` returns the distance from the prop's actual world position (cell centre + jitter) to the nearest rendered wall surface. It does point-to-AABB distance against every wall cell within a 5×5 grid neighbourhood, plus the grid boundary. Placement requires `clearance ≥ player_radius (0.5) + prop_half (0.45) + 0.05 m safety`. So a candidate cell only spawns a prop if the player capsule provably fits beside it.

**Final audit.** After scattering, every placed cell is re-checked against `_is_safe_prop_cell` and `_player_clearance_at(..., jitter=0)`. Failures bump `audit_bad`; HUD and stats expose this so a regression would be immediately visible. Five-seed smoke test (dungeon mode, default params): `audit_bad=0` and `unreachable=0` for every seed.

**Outdoor bounds.** Trees/rocks are now rejected up-front when their footprint (canopy radius for trees, half-extent for rocks) would extend past the ground patch — no more leaves hanging over the void.

Re-exported web build (pck 27 558 976 bytes, 07:52 UTC). Restarted localhost server (job `bfez67028`).

### Map export to .tscn / .glb (user-requested)

User wanted the generated map exportable so other Godot projects (or external 3D tools — Blender, Unity, Unreal, Maya …) can use it.

Two export paths added to `MapGenerator`:

- **`export_to_tscn(path)`** — clones the live scene tree, drops the `MapGenerator` script and any other runtime-only references, expands `MultiMeshInstance3D` floors and walls into individual `MeshInstance3D` nodes, duplicates resources (so the saved scene doesn't share state with the live one), assigns owners, packs as a `PackedScene`, and saves via `ResourceSaver`. The result is a self-contained `.tscn` another Godot project can drop in as a child node — visuals **and** collision intact.

- **`export_to_glb(path)`** — same clone, but with `keep_collision=false` (visuals only — collision shapes don't translate to glTF). Then `GLTFDocument.append_from_scene(scene, state)` + `GLTFDocument.write_to_filesystem(state, path)` writes a binary glTF that Blender / Unity / Unreal / Three.js / etc. can all import.

Smoke-tested both: tscn=281 KB, glb=2.6 MB on the default-seed dungeon, no errors.

UI: two buttons added to the bottom of the param panel (`.tscn (Godot)` and `.glb (universal)`). They emit `export_requested(format)` from `param_panel.gd`; `main.gd` handles it by:
- Building a timestamped filename (`map_YYYYMMDD_HHMMSS.{tscn,glb}`).
- Saving to `user://exports/`.
- On the **web** build (`OS.has_feature("web")`), reading the file back into bytes and handing it to `JavaScriptBridge.download_buffer(...)` so the browser saves it to the user's downloads folder.
- On **desktop**, just reporting the absolute path via a new on-screen `Toast` label that fades after 4 s.

The user's app data path (where `user://` resolves on Windows desktop) is `%APPDATA%/Godot/app_userdata/MapCreateTemplate/exports/`.

Re-exported web build (pck 27 564 304 bytes, 08:05 UTC). Restarted localhost server (job `bcy06nerb`).

### Custom model library (user-requested)

User wants to add their own .glb / .gltf models into the prop pool.

New `scripts/custom_model_library.gd` (`CustomModelLibrary`, extends `Node`):
- `add_from_buffer(name, bytes)` — parses glTF via `GLTFDocument.append_from_buffer` → `generate_scene`, stashes the resulting `Node3D` template in a `name → Node3D` dictionary, persists the bytes to `user://custom_models/<name>.glb`.
- `instantiate_model(name)` — returns a fresh `Node3D.duplicate()` of the template for each placement.
- `remove(name)` — frees the template, deletes the persisted file, emits `models_changed`.
- `_load_persisted()` runs in `_ready` to repopulate the library from disk on launch.

Wired into `Main.tscn` as a sibling of `MapGenerator`. `main.gd` sets `map_generator.custom_models_lib = $CustomModelLibrary` on boot and listens to `models_changed` so the UI list stays in sync.

Generator integration (`map_generator.gd`):
- `_scatter_dungeon_props` now builds its prop pool as `["cube","pillar","spike"] + custom_models_lib.get_names()`.
- For each placement, picks a key from that combined pool. If the key is one of the built-in primitives, calls `_spawn_dungeon_prop_primitive` (BoxMesh as before). Otherwise calls the new `_spawn_custom_dungeon_prop`, which instantiates the user model, runs `_normalize_prop` (auto-scales it to fit `cell * 0.7` and re-centres on the AABB), and wraps it with an AABB-based `StaticBody3D` collider via `_add_collision_for`.

UI (`ui/param_panel.gd`):
- New "Custom models (.glb / .gltf)" section at the bottom of the panel.
- URL input + "Add" button — emits `load_model_url_requested(url)`.
- "Add from disk…" button (hidden on web) — emits `load_model_disk_requested`.
- Live list of loaded models with an `X` remove button — emits `remove_model_requested(name)`.
- `refresh_custom_models(names)` rebuilds the list when the library changes.

Signal handling (`main.gd`):
- URL: spawns an `HTTPRequest`, fetches the bytes, hands them to `add_from_buffer`. Works on both web and desktop.
- Disk: opens a `FileDialog` (filter `*.glb,*.gltf`), reads bytes, hands them to `add_from_buffer`.
- Remove: forwards to `library.remove(name)`.

Smoke-test: loaded `Mannequin_F.glb` via `add_from_buffer`, regenerated the dungeon — 25 props placed with the mannequin in the pool, `unreachable=0`, `audit_bad=0`. After removing, the library was empty as expected.

The persisted folder on Windows desktop is `%APPDATA%/Godot/app_userdata/MapCreateTemplate/custom_models/`. On the web build it lives in IndexedDB and survives page reloads in the same browser profile.

Re-exported web build (pck 27 572 304 bytes, 08:14 UTC). Restarted localhost server (job `bqijk5onz`).
