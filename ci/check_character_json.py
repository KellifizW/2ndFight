#!/usr/bin/env python3
"""Verify integrity and source parity of extracted data/json/*.json files.

Checks:
  1. Re-running tools/extract_character_json.py produces byte-identical JSON
     (zero drift between .tscn/.tres and data/json/*.json).
  2. JSON contains no unresolved Godot parser markers (__raw__, __ref__, __type__).
  3. Every AnimationLibrary entry in DAV.tscn / DEN.tscn / WOO.tscn is present.
  4. Schema version, fps_basis, defaults, sounds, sprites, animations, moves exist.
  5. Reports any referenced res:// texture/audio paths missing on disk as warnings
     (without failing on pre-existing orphaned asset paths).
"""

from __future__ import annotations

import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "tools"))

import extract_character_json as extractor  # noqa: E402

sys.path.insert(0, str(ROOT / "ci"))
import check_special_json_parity  # noqa: E402

REQUIRED_TOP_KEYS = {
    "schema_version",
    "character_id",
    "fps_basis",
    "source_scene",
    "source_sprite_frames",
    "defaults",
    "sounds",
    "sprites",
    "animations",
    "moves",
}

FORBIDDEN_MARKERS = ('"__raw__"', '"__ref__"', '"__type__"', '"subresource_id"')


def _check_asset_exists(res_path: str | None, missing: set[str]) -> None:
    if not res_path or not isinstance(res_path, str) or not res_path.startswith("res://"):
        return
    file_path = ROOT / res_path.removeprefix("res://")
    if not file_path.is_file():
        missing.add(res_path)


def check_character(spec: dict[str, str]) -> tuple[list[str], set[str]]:
    errors: list[str] = []
    missing_assets: set[str] = set()
    out_path = ROOT / spec["output"]

    if not out_path.is_file():
        return [f"{spec['output']}: file missing"], missing_assets

    raw_text = out_path.read_text(encoding="utf-8")
    for marker in FORBIDDEN_MARKERS:
        if marker in raw_text:
            errors.append(f"{spec['output']}: contains unresolved marker {marker}")

    data = json.loads(raw_text)
    missing_keys = REQUIRED_TOP_KEYS - set(data.keys())
    if missing_keys:
        errors.append(f"{spec['output']}: missing top-level keys {sorted(missing_keys)}")

    if data.get("schema_version") != extractor.SCHEMA_VERSION:
        errors.append(
            f"{spec['output']}: schema_version {data.get('schema_version')} "
            f"!= {extractor.SCHEMA_VERSION}"
        )

    # Fresh extraction parity check
    fresh = extractor.preserve_json_events(extractor.extract_character(spec), spec)
    fresh_text = extractor.serialize_json(fresh)
    if raw_text != fresh_text:
        errors.append(
            f"{spec['output']}: out of sync with {spec['scene']}; "
            "run `python3 tools/extract_character_json.py`"
        )

    # Verify AnimationLibrary coverage
    scene_doc = extractor.parse_godot_file(ROOT / spec["scene"])
    lib_names: set[str] = set()
    for node in scene_doc["nodes"]:
        if node["__attrs__"].get("name") == "AnimationPlayer":
            lib_ref = node["__props__"].get("libraries/")
            if extractor._is_ref(lib_ref, "SubResource"):
                lib_sub = scene_doc["sub_resources"].get(lib_ref["id"])
                if lib_sub:
                    lib_names = set(lib_sub["__props__"].get("_data", {}).keys())
            break

    json_anims = set(data.get("animations", {}).keys())
    if lib_names != json_anims:
        errors.append(
            f"{spec['output']}: animation mismatch vs {spec['scene']} "
            f"(missing={sorted(lib_names - json_anims)}, extra={sorted(json_anims - lib_names)})"
        )

    # Validate box active_windows invariants
    for anim_name, anim in data.get("animations", {}).items():
        if anim.get("unmapped_tracks"):
            errors.append(
                f"{spec['output']}: animation '{anim_name}' has "
                f"{len(anim['unmapped_tracks'])} unmapped track(s)"
            )
        for box_name, box in anim.get("boxes", {}).items():
            for win in box.get("active_windows", []):
                if win["end_frame"] < win["start_frame"]:
                    errors.append(
                        f"{spec['output']}: {anim_name}.{box_name} invalid window "
                        f"{win['start_frame']}..{win['end_frame']}"
                    )

    # Collect asset path warnings
    for s_info in data.get("sounds", {}).values():
        _check_asset_exists(s_info.get("stream"), missing_assets)
    for sp_anim in data.get("sprites", {}).values():
        for fr in sp_anim.get("frames", []):
            _check_asset_exists(fr.get("texture"), missing_assets)

    # Count specials source routing
    specials = data.get("moves", {}).get("specials", {})
    embedded = sum(1 for v in specials.values() if v.get("source_kind") == "embedded")
    external = sum(1 for v in specials.values() if v.get("source_kind") == "external")
    fallback = sum(1 for v in specials.values() if v.get("source_kind") == "fallback")
    print(
        f"  {spec['id']}: {len(json_anims)} anims, "
        f"{len(data.get('sprites', {}))} sprite anims, "
        f"{len(data.get('sounds', {}))} sounds, "
        f"specials(ext={external}, emb={embedded}, fb={fallback})"
    )

    return errors, missing_assets


def main() -> int:
    all_errors: list[str] = []
    all_missing: set[str] = set()
    print("Character JSON verification:")
    for spec in extractor.CHARACTER_SPECS:
        errs, missing = check_character(spec)
        all_errors.extend(errs)
        all_missing.update(missing)

    if all_missing:
        print(f"\nWARNINGS ({len(all_missing)} missing asset path(s) referenced in source scenes):")
        for p in sorted(all_missing)[:20]:
            print(f"  - {p}")
        if len(all_missing) > 20:
            print(f"  ... and {len(all_missing) - 20} more")

    if all_errors:
        print("\nERRORS:")
        for e in all_errors:
            print(f"  - {e}")
        return 1

    print("\nOK: all character JSON files match source .tscn/.tres with zero unmapped tracks")

    # Special-data JSON migration slice 1: prove JSON carries every
    # special-move field before it becomes the single source of truth.
    # (Runs here because this script is the CI static-check entry point;
    # the scoped PAT cannot edit workflow files to add a separate step.)
    print()
    return check_special_json_parity.main()


if __name__ == "__main__":
    sys.exit(main())
