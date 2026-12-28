# Engine-Agnostic Character Data (`data/json/`)

Stage 3 extraction output generated deterministically from Godot `.tscn`/`.tres`
sources by [`tools/extract_character_json.py`](../../tools/extract_character_json.py).

## Files

- `dav.json` — DAV (49 animations, 44 sprite animations, 23 sounds, 10 specials)
- `den.json` — DEN (44 animations, 48 sprite animations, 22 sounds, 3 specials)
- `woo.json` — WOO (44 animations, 38 sprite animations, 13 sounds, 3 specials)
- `firen.json` — FIREN template (44 animations, 38 sprite animations, 13 sounds, 3 specials; placeholder data cloned from WOO, see `docs/FIREN_TEMPLATE.md`)

## Commands

```bash
# Regenerate JSON from .tscn/.tres
python3 tools/extract_character_json.py

# Check parity (CI-safe, exits non-zero on drift)
python3 ci/check_character_json.py
```

## Schema (`schema_version: 1`)

Each `<char>.json` file is completely self-contained (includes GDScript
`@export` default values omitted by Godot's text serializer):

| Key | Description |
|---|---|
| `schema_version` | Integer schema version (`1`) |
| `character_id` | `"DAV"`, `"DEN"`, `"WOO"`, or `"FIREN"` |
| `fps_basis` | `{ "logic_fps": 60, "physics_fps": 120 }` |
| `source_scene` | Original Godot `.tscn` path (traceability) |
| `source_sprite_frames` | Original Godot `SpriteFrames` `.tres` path |
| `defaults` | Base transforms & shapes for `boxes`, `animated_sprite`, `sprite2d` |
| `sounds` | Audio player key → `{ stream, volume_db?, pitch_scale? }` |
| `sprites` | Sprite animation name → `{ loop, speed_fps, frame_count, frames: [{ texture, region, duration }] }` |
| `animations` | Map of animation name → frame summary, boxes, sprite timeline, events, VFX tracks |
| `moves` | Complete `normals` (with inlined `AttackMovement`), `throws`, and `specials` (with `source_kind` and `differs_from_fallback`) |

### `animations.<name>`

- `length_seconds`, `length_logic_frames` (60 FPS), `step_seconds`, `loop_mode` (`"none" | "linear" | "pingpong"`)
- `frame_summary`: `{ total_frames, source_box?, startup_frames?, active_frames?, first_active_frame?, last_active_frame?, recovery_frames?, window_count? }`
- `boxes.<box_name>` (`hitbox`, `hurtbox`, `attack_hurtbox`, `proximitybox`, `pushbox`, `throw_hit`, `throw_hurt`):
  - `active_windows`: merged `[start_frame, end_frame)` intervals in 60 FPS logic frames with `position` and `size`
  - `timeline`: resolved box state at every change timestamp (`active`, `disabled`, `position`, `size`, `shape_id`)
  - `tracks`: raw keyframe tracks (`disabled`, `shape`, `shape:size`, `position`)
- `sprite_timeline`: combined `AnimatedSprite2D` animation + frame keyframes with resolved `texture` and `region`
- `sprite_tracks`: raw `animated_sprite` and `sprite2d` keyframe tracks (`offset`, `scale`, `rotation`, `flip_h`, `frame_coords`, etc.)
- `events`: method-track events (`_open_cancel_window`, `_close_cancel_window`, `_spawn_fireball`, `throw_release`) with `time_seconds`, `logic_frame`, `method`, `args`
- `vfx_tracks` (optional): `spawnfire/ball` and `spawnfire/tail` keyframes

## Notes for Stage 3 Migration

- JSON is the runtime source for boxes, sprites, events, sounds, and DAV
  spawnfire VFX. Extractor parity still holds because deleted scene tracks
  and stripped audio stream bindings are preserved from the committed JSON.
- [`scripts/core/CharacterJsonData.gd`](../../scripts/core/CharacterJsonData.gd)
  is the read-only loader used by those runtime drives. AnimationTree still
  owns the combat clock.
- Notice all 12 embedded `SpecialMoveData` subresources currently report
  `differs_from_fallback: true`, preserving the exact runtime values alongside
  `fallback_data` for future reconciliation.
