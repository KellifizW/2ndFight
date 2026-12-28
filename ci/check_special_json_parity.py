#!/usr/bin/env python3
"""Validate JSON special-move data as the single source of truth.

Slice 2 of the special-data JSON migration deleted the
data/specials/*.tres files and the per-character MoveSet subclasses
(DAVMoveSet/DENMoveSet/WOOMoveSet). Slice 1 proved field-by-field
that data/json/{dav,den,woo}.json moves.specials carried every
effective .tres value (16 specials, 484 fields, zero diffs), so this
check no longer compares against .tres — it validates the JSON
itself and guards against the old sources creeping back:

  1. Every character has exactly its expected specials, each entry
     marked source_kind=json with active_source pointing at its own
     character JSON and no fallback_path.
  2. Each special's data has exactly the SpecialMoveData schema
     fields (data/SpecialMoveData.gd @export defaults define the
     schema; the deprecated jump_delay_frames/jump_speed pair was
     migrated into caster_* and must not reappear), with sane types
     and ranges, a move_id matching its smd_ key, and hit_phases
     matching the HitPhaseData schema.
  3. No special-move .tres remains under data/specials/ (input
     sequence resources under data/specials/inputs/ are separate),
     no per-character MoveSet subclass exists, and character scenes
     reference neither smd_* exports nor data/specials/*.tres.

Pure Python standard library; no Godot binary required.
"""

from __future__ import annotations

import json
import math
import re
import sys
from pathlib import Path
from typing import Any

ROOT = Path(__file__).resolve().parents[1]

CHARACTERS = {
    "DAV": ("characters/DAV.tscn", "data/json/dav.json"),
    "DEN": ("characters/DEN.tscn", "data/json/den.json"),
    "WOO": ("characters/WOO.tscn", "data/json/woo.json"),
    # Firen template: placeholder specials cloned from WOO (TODO real moves).
    "FIREN": ("characters/FIREN.tscn", "data/json/firen.json"),
}

EXPECTED_SPECIALS = {
    "DAV": {
        "smd_100p", "smd_dp", "smd_dpH", "smd_dpL", "smd_dpM",
        "smd_fireballH", "smd_fireballL", "smd_fireballM",
        "smd_powerkk", "smd_super",
    },
    "DEN": {"smd_fireball", "smd_hdk", "smd_spnk"},
    "WOO": {"smd_214K", "smd_623K", "smd_fireball"},
    "FIREN": {"smd_214K", "smd_623K", "smd_fireball"},
}

DEPRECATED_FIELDS = {"jump_delay_frames", "jump_speed"}
CURVE_NAMES = {"none", "accelerate", "decelerate", "three_phase"}


EXPORT_VAR_RE = re.compile(r"@export\s+var\s+(\w+)(?:\s*:\s*[\w\[\]]+)?\s*=\s*(.+)$")
ENUM_RE = re.compile(r"enum\s+(\w+)\s*\{([^}]*)\}", re.S)


def parse_variant(raw: str) -> Any:
    raw = raw.strip()
    if raw == "true":
        return True
    if raw == "false":
        return False
    if raw.startswith('"') and raw.endswith('"'):
        return json.loads(raw)
    if raw == "[]":
        return []
    try:
        return int(raw)
    except ValueError:
        pass
    try:
        return float(raw)
    except ValueError:
        pass
    raise ValueError(f"unsupported variant literal: {raw!r}")


def parse_defaults(script_rel: str = "data/SpecialMoveData.gd") -> dict[str, Any]:
    text = (ROOT / script_rel).read_text(encoding="utf-8")
    enum_values: dict[str, int] = {}
    for enum_name, body in ENUM_RE.findall(text):
        idx = 0
        for entry in body.split(","):
            entry = entry.split("#", 1)[0].strip()
            if not entry:
                continue
            if "=" in entry:
                name, value = entry.split("=", 1)
                idx = int(value.strip())
                enum_values[f"{enum_name}.{name.strip()}"] = idx
            else:
                enum_values[f"{enum_name}.{entry}"] = idx
            idx += 1
    defaults: dict[str, Any] = {}
    for line in text.splitlines():
        match = EXPORT_VAR_RE.match(line.strip())
        if not match:
            continue
        name, raw = match.group(1), match.group(2).split("#", 1)[0].strip()
        defaults[name] = enum_values[raw] if raw in enum_values else parse_variant(raw)
    return defaults



def is_number(value: Any) -> bool:
    return isinstance(value, (int, float)) and not isinstance(value, bool) \
        and math.isfinite(float(value))


def check_special(char_id: str, export_name: str, entry: Any,
                  schema: dict[str, Any], phase_schema: dict[str, Any],
                  animations: set[str]) -> list[str]:
    label = f"{char_id} {export_name}"
    errors: list[str] = []
    if not isinstance(entry, dict):
        return [f"{label}: entry is not an object"]
    if entry.get("source_kind") != "json":
        errors.append(f"{label}: source_kind {entry.get('source_kind')!r} != 'json'")
    expected_source = f"res://data/json/{char_id.lower()}.json"
    if entry.get("active_source") != expected_source:
        errors.append(
            f"{label}: active_source {entry.get('active_source')!r} != {expected_source!r}")
    if "fallback_path" in entry:
        errors.append(f"{label}: fallback_path must be gone (JSON is the only source)")

    data = entry.get("data")
    if not isinstance(data, dict):
        return errors + [f"{label}: data is not an object"]

    for field in sorted(DEPRECATED_FIELDS & set(data)):
        errors.append(f"{label}: deprecated field {field} reappeared; use caster_*")
    missing = set(schema) - set(data)
    extra = set(data) - set(schema)
    if missing:
        errors.append(f"{label}: missing schema fields {sorted(missing)}")
    if extra:
        errors.append(f"{label}: unknown fields {sorted(extra)}")

    move_id = data.get("move_id")
    if move_id != export_name.removeprefix("smd_"):
        errors.append(f"{label}: move_id {move_id!r} does not match smd_ key")
    # Generic DAV dp has no clip of its own (dpL/M/H do); it is the
    # start_dp fallback entry and pure resolves duration from data.
    if isinstance(move_id, str) and move_id not in animations and move_id != "dp":
        errors.append(f"{label}: move_id {move_id!r} has no animation clip")
    requirement = data.get("character_requirement")
    if requirement not in ("*", char_id):
        errors.append(f"{label}: character_requirement {requirement!r} not '*' or {char_id!r}")

    for field, default in schema.items():
        if field not in data:
            continue
        value = data[field]
        if isinstance(default, bool):
            if not isinstance(value, bool):
                errors.append(f"{label}.{field}: expected bool, got {value!r}")
        elif isinstance(default, int):
            # acceleration_curve is an enum int in most entries and a
            # curve-name string in a few (dp/super); both are read.
            if field == "acceleration_curve" and isinstance(value, str):
                pass
            elif not isinstance(value, int) or isinstance(value, bool):
                errors.append(f"{label}.{field}: expected int, got {value!r}")
        elif isinstance(default, float):
            if not is_number(value):
                errors.append(f"{label}.{field}: expected finite number, got {value!r}")
        elif isinstance(default, str):
            if not isinstance(value, str):
                errors.append(f"{label}.{field}: expected string, got {value!r}")

    for field in ("duration_frames", "movement_duration_frames",
                  "trajectory_delay_frames", "caster_jump_delay_frames",
                  "hitstun_frames", "blockstun_frames"):
        if isinstance(data.get(field), int) and data[field] < 0:
            errors.append(f"{label}.{field}: negative frame count {data[field]}")
    # Ratios only drive the three_phase curve; other curves carry
    # legacy junk there (powerkk deceleration_ratio=150) that no
    # reader consumes, so range-check only when three_phase.
    curve = data.get("acceleration_curve")
    if curve in ("three_phase", 3):
        for field in ("stationary_ratio", "acceleration_ratio", "deceleration_ratio"):
            if is_number(data.get(field)) and not 0.0 <= float(data[field]) <= 1.0:
                errors.append(f"{label}.{field}: ratio out of [0,1]: {data[field]}")
    if isinstance(curve, str):
        if curve not in CURVE_NAMES:
            errors.append(f"{label}.acceleration_curve: unknown curve {curve!r}")
    elif isinstance(curve, int) and not 0 <= curve < len(CURVE_NAMES):
        errors.append(f"{label}.acceleration_curve: enum out of range {curve}")

    phases = data.get("hit_phases")
    if not isinstance(phases, list):
        errors.append(f"{label}.hit_phases: expected list")
    else:
        if bool(data.get("is_multi_hit")) != bool(phases):
            errors.append(
                f"{label}: is_multi_hit={data.get('is_multi_hit')} but "
                f"{len(phases)} hit_phases")
        last_frame = -1
        for idx, phase in enumerate(phases):
            plabel = f"{label}.hit_phases[{idx}]"
            if not isinstance(phase, dict):
                errors.append(f"{plabel}: not an object")
                continue
            if set(phase) != set(phase_schema):
                errors.append(
                    f"{plabel}: fields {sorted(phase)} != schema {sorted(phase_schema)}")
            frame = phase.get("frame")
            if not isinstance(frame, int) or isinstance(frame, bool) or frame < 0:
                errors.append(f"{plabel}.frame: expected non-negative int, got {frame!r}")
            elif frame <= last_frame:
                errors.append(f"{plabel}.frame: not strictly increasing ({frame} after {last_frame})")
            else:
                last_frame = frame
    return errors


def main() -> int:
    schema = parse_defaults("data/SpecialMoveData.gd")
    phase_schema = parse_defaults("data/HitPhaseData.gd")
    errors: list[str] = []
    compared = 0

    print("Special-move JSON schema/integrity (JSON is the single source):")
    for char_id, (scene_rel, json_rel) in CHARACTERS.items():
        doc = json.loads((ROOT / json_rel).read_text(encoding="utf-8"))
        specials = doc.get("moves", {}).get("specials", {})
        animations = set(doc.get("animations", {}).keys())
        expected = EXPECTED_SPECIALS[char_id]
        if set(specials) != expected:
            errors.append(
                f"{char_id}: specials {sorted(specials)} != expected {sorted(expected)}")
        for export_name in sorted(specials):
            errs = check_special(char_id, export_name, specials[export_name],
                                 schema, phase_schema, animations)
            errors.extend(errs)
            compared += 1
            print(f"  {char_id} {export_name}: "
                  f"{len(schema)} schema fields, source=json"
                  + (f", {len(errs)} error(s)" if errs else ""))

        scene_text = (ROOT / scene_rel).read_text(encoding="utf-8")
        if "data/specials/" in scene_text:
            errors.append(f"{scene_rel}: still references data/specials/ resources")
        if "smd_" in scene_text:
            errors.append(f"{scene_rel}: still carries smd_* exports")
        for subclass in ("DAVMoveSet", "DENMoveSet", "WOOMoveSet"):
            if subclass in scene_text:
                errors.append(f"{scene_rel}: still references {subclass}")
        if "scripts/combat/movesets/MoveSet.gd" not in scene_text:
            errors.append(f"{scene_rel}: MoveSet node does not use base MoveSet.gd")

    for tres in sorted((ROOT / "data/specials").glob("*.tres")):
        errors.append(
            f"{tres.relative_to(ROOT).as_posix()}: special .tres must not exist; "
            "JSON moves.specials is the single source")
    for subclass in ("DAVMoveSet", "DENMoveSet", "WOOMoveSet"):
        if (ROOT / f"scripts/combat/movesets/{subclass}.gd").exists():
            errors.append(f"scripts/combat/movesets/{subclass}.gd: subclass must be deleted")

    if errors:
        print("\nERRORS:")
        for error in errors:
            print(f"  - {error}")
        return 1
    print(
        f"\nOK: {compared} specials validated against the "
        f"{len(schema)}-field schema; no .tres/subclass second source remains."
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
