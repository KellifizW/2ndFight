#!/usr/bin/env python3
"""Prove character JSON carries every special-move field the .tres sources do.

Slice 1 of the special-data JSON migration: before JSON becomes the single
source of truth (and the .tres files / per-character MoveSet subclasses are
deleted), this check compares, field by field, the effective value of every
special move as the game resolves it today against the copy stored in
data/json/{dav,den,woo}.json under moves.specials.<smd>.data.

Effective value resolution mirrors MoveSet._load_smd:
  1. a scene-assigned smd_* export wins over the script fallback path;
  2. fields absent from the .tres take SpecialMoveData.gd @export defaults;
  3. an empty move_id is inferred from the fallback filename
     (dav_dpM.tres -> dpM).

Every .tres under data/specials/ must be accounted for: either it is the
active source of a JSON special, or it is listed in KNOWN_ORPHANS with a
reason.  An unaccounted .tres fails the check so a future special cannot
silently exist only outside JSON.

Pure Python standard library; no Godot binary required.
"""

from __future__ import annotations

import json
import re
import sys
from pathlib import Path
from typing import Any

ROOT = Path(__file__).resolve().parents[1]

CHARACTERS = {
    "DAV": ("characters/DAV.tscn", "scripts/combat/movesets/DAVMoveSet.gd", "data/json/dav.json"),
    "DEN": ("characters/DEN.tscn", "scripts/combat/movesets/DENMoveSet.gd", "data/json/den.json"),
    "WOO": ("characters/WOO.tscn", "scripts/combat/movesets/WOOMoveSet.gd", "data/json/woo.json"),
}

# .tres files that are not the active source of any JSON special.  Each entry
# needs a reason; slice 2 deletes these together with the other .tres files.
KNOWN_ORPHANS = {
    "data/specials/dav_fireball.tres": (
        "legacy generic DAV fireball; superseded by dav_fireballL/M/H, only "
        "referenced by the unused InitializeSpecialMovesResources migration "
        "helper, not loaded by DAVMoveSet or any scene"
    ),
}

EXPORT_VAR_RE = re.compile(r"@export\s+var\s+(\w+)(?:\s*:\s*[\w\[\]]+)?\s*=\s*(.+)$")
ENUM_RE = re.compile(r"enum\s+(\w+)\s*\{([^}]*)\}", re.S)
LOAD_SMD_RE = re.compile(r'_load_smd\(\s*(smd_[A-Za-z0-9_]+)\s*,\s*"([^"]+)"\s*\)')
PAIR_RE = re.compile(r'\[\s*(smd_[A-Za-z0-9_]+)\s*,\s*"([^"]+)"\s*\]')
EXT_RESOURCE_RE = re.compile(r'^\[ext_resource\b.*?\bpath="([^"]+)".*?\bid="([^"]+)"')
ASSIGNMENT_RE = re.compile(r'^(smd_[A-Za-z0-9_]+)\s*=\s*ExtResource\("([^"]+)"\)$')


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


SUB_RESOURCE_RE = re.compile(r'^\[sub_resource\b.*?\bid="([^"]+)"')
SUB_REF_RE = re.compile(r'SubResource\("([^"]+)"\)')


def parse_tres(path: Path) -> dict[str, Any]:
    """Return the [resource] properties of a SpecialMoveData .tres.

    hit_phases sub-resources are inlined as dicts with HitPhaseData defaults
    applied, matching the JSON representation.
    """
    sections: dict[str, dict[str, Any]] = {"resource": {}}
    current = None
    for line in path.read_text(encoding="utf-8").splitlines():
        line = line.strip()
        if line.startswith("["):
            if line == "[resource]":
                current = "resource"
            else:
                match = SUB_RESOURCE_RE.match(line)
                current = match.group(1) if match else None
                if current:
                    sections[current] = {}
            continue
        if current is None or "=" not in line:
            continue
        name, raw = line.split("=", 1)
        name = name.strip()
        if name in ("script", "metadata/_custom_type_script"):
            continue
        if name == "hit_phases":
            sections[current][name] = SUB_REF_RE.findall(raw)
        else:
            sections[current][name] = parse_variant(raw)
    props = sections["resource"]
    if isinstance(props.get("hit_phases"), list):
        phase_defaults = parse_defaults("data/HitPhaseData.gd")
        phases = []
        for sub_id in props["hit_phases"]:
            phase = dict(phase_defaults)
            phase.update(sections.get(sub_id, {}))
            phases.append(phase)
        props["hit_phases"] = phases
    return props


def scene_assignments(scene_rel: str) -> dict[str, str]:
    lines = (ROOT / scene_rel).read_text(encoding="utf-8").splitlines()
    ext_resources: dict[str, str] = {}
    for line in lines:
        match = EXT_RESOURCE_RE.match(line)
        if match:
            ext_resources[match.group(2)] = match.group(1)
    assignments: dict[str, str] = {}
    in_moveset = False
    for line in lines:
        if line.startswith('[node name="MoveSet"'):
            in_moveset = True
            continue
        if line.startswith("[node "):
            in_moveset = False
        if in_moveset:
            match = ASSIGNMENT_RE.match(line.strip())
            if match and match.group(2) in ext_resources:
                assignments[match.group(1)] = ext_resources[match.group(2)]
    return assignments


def script_fallbacks(script_rel: str) -> dict[str, str]:
    text = (ROOT / script_rel).read_text(encoding="utf-8")
    fallbacks: dict[str, str] = {}
    for pattern in (LOAD_SMD_RE, PAIR_RE):
        for export_name, fallback in pattern.findall(text):
            fallbacks[export_name] = fallback
    return fallbacks


def values_equal(a: Any, b: Any) -> bool:
    if isinstance(a, bool) or isinstance(b, bool):
        return a is b
    if isinstance(a, (int, float)) and isinstance(b, (int, float)):
        return float(a) == float(b)
    if isinstance(a, list) and isinstance(b, list):
        return len(a) == len(b) and all(values_equal(x, y) for x, y in zip(a, b))
    if isinstance(a, dict) and isinstance(b, dict):
        return set(a) == set(b) and all(values_equal(a[k], b[k]) for k in a)
    return a == b


def main() -> int:
    defaults = parse_defaults()
    errors: list[str] = []
    accounted: set[str] = set()
    compared = 0
    field_count = 0

    print("Special-move .tres vs JSON field parity:")
    for char_id, (scene_rel, script_rel, json_rel) in CHARACTERS.items():
        fallbacks = script_fallbacks(script_rel)
        assignments = scene_assignments(scene_rel)
        specials = json.loads((ROOT / json_rel).read_text(encoding="utf-8"))["moves"]["specials"]

        for export_name in sorted(set(fallbacks) | set(specials)):
            label = f"{char_id} {export_name}"
            if export_name not in fallbacks:
                errors.append(f"{label}: in JSON but no _load_smd fallback in {script_rel}")
                continue
            if export_name not in specials:
                errors.append(f"{label}: loaded by {script_rel} but missing from {json_rel}")
                continue

            fallback = fallbacks[export_name]
            active = assignments.get(export_name, fallback)
            accounted.add(active.removeprefix("res://"))
            accounted.add(fallback.removeprefix("res://"))

            entry = specials[export_name]
            if entry.get("active_source") != active:
                errors.append(
                    f"{label}: JSON active_source {entry.get('active_source')!r} "
                    f"!= resolved source {active!r}"
                )
            if entry.get("fallback_path") != fallback:
                errors.append(
                    f"{label}: JSON fallback_path {entry.get('fallback_path')!r} "
                    f"!= script fallback {fallback!r}"
                )

            tres_path = ROOT / active.removeprefix("res://")
            if not tres_path.is_file():
                errors.append(f"{label}: active source missing on disk: {active}")
                continue
            effective = dict(defaults)
            effective.update(parse_tres(tres_path))
            if effective.get("move_id") == "":
                stem = Path(fallback).stem
                effective["move_id"] = stem.split("_", 1)[1] if "_" in stem else stem

            json_data = entry.get("data", {})
            diffs: list[str] = []
            for field in sorted(set(effective) | set(json_data)):
                field_count += 1
                if field not in json_data:
                    diffs.append(f"{field}: missing in JSON (.tres effective {effective[field]!r})")
                elif field not in effective:
                    diffs.append(f"{field}: only in JSON ({json_data[field]!r}), not a SpecialMoveData field")
                elif not values_equal(effective[field], json_data[field]):
                    diffs.append(
                        f"{field}: .tres effective {effective[field]!r} != JSON {json_data[field]!r}"
                    )
            compared += 1
            if diffs:
                errors.extend(f"{label}: {diff}" for diff in diffs)
                print(f"  {label} -> {active}: {len(diffs)} field diff(s)")
            else:
                print(f"  {label} -> {active}: {len(effective)} fields identical")

    for tres in sorted((ROOT / "data/specials").glob("*.tres")):
        rel = tres.relative_to(ROOT).as_posix()
        if rel in accounted:
            continue
        if rel in KNOWN_ORPHANS:
            print(f"  orphan {rel}: {KNOWN_ORPHANS[rel]}")
        else:
            errors.append(f"{rel}: .tres not accounted for by any JSON special or KNOWN_ORPHANS")

    if errors:
        print("\nERRORS:")
        for error in errors:
            print(f"  - {error}")
        return 1
    print(
        f"\nOK: {compared} specials, {field_count} field comparisons identical; "
        f"{len(KNOWN_ORPHANS)} known orphan .tres documented. "
        "JSON carries every special-move field."
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
