#!/usr/bin/env python3
"""Extract engine-agnostic character JSON from Godot .tscn/.tres files (Stage 3).

Reads:
  - characters/DAV.tscn, characters/DEN.tscn, characters/WOO.tscn
  - their referenced SpriteFrames (.tres)
  - their referenced AttackData (.tres), ThrowData (embedded or .tres),
    and SpecialMoveData (both scene-assigned smd_* and fallback .tres)

Writes deterministic, sorted-key JSON files to:
  - data/json/dav.json
  - data/json/den.json
  - data/json/woo.json

Usage:
  python3 tools/extract_character_json.py          # regenerate JSON files
  python3 tools/extract_character_json.py --check  # fail if JSON differs from disk

Pure Python standard library; no Godot binary required.
"""

from __future__ import annotations

import argparse
import json
import re
import sys
from pathlib import Path
from typing import Any

ROOT = Path(__file__).resolve().parents[1]
OUTPUT_DIR = ROOT / "data" / "json"

SCHEMA_VERSION = 1
LOGIC_FPS = 60
PHYSICS_FPS = 120

CHARACTER_SPECS = [
    {
        "id": "DAV",
        "scene": "characters/DAV.tscn",
        "moveset_script": "scripts/combat/movesets/DAVMoveSet.gd",
        "output": "data/json/dav.json",
    },
    {
        "id": "DEN",
        "scene": "characters/DEN.tscn",
        "moveset_script": "scripts/combat/movesets/DENMoveSet.gd",
        "output": "data/json/den.json",
    },
    {
        "id": "WOO",
        "scene": "characters/WOO.tscn",
        "moveset_script": "scripts/combat/movesets/WOOMoveSet.gd",
        "output": "data/json/woo.json",
    },
]

# Canonical engine-agnostic box names -> Godot NodePath prefixes
BOX_NODE_PATHS = {
    "hitbox": "Hitbox/HitShape",
    "hurtbox": "Hurtbox/HurtShape",
    "attack_hurtbox": "Hurtbox/AttackHurtShape",
    "proximitybox": "Proximitybox/ProxShape",
    "pushbox": "Pushbox",
    "throw_hit": "ThrowBox/ThrowHit",
    "throw_hurt": "ThrowBox/ThrowHurt",
}

BOX_PATH_TO_NAME = {v: k for k, v in BOX_NODE_PATHS.items()}

LOOP_MODE_NAMES = {
    0: "none",
    1: "linear",
    2: "pingpong",
}

UPDATE_MODE_NAMES = {
    0: "continuous",
    1: "discrete",
    2: "capture",
}


# ---------------------------------------------------------------------------
# Minimal Godot .tscn / .tres variant parser
# ---------------------------------------------------------------------------

class VariantParser:
    """Recursive-descent parser for Godot 4 text resource values."""

    def __init__(self, text: str) -> None:
        self.text = text
        self.n = len(text)
        self.pos = 0

    def skip_ws(self) -> None:
        while self.pos < self.n and self.text[self.pos] in " \t\r\n":
            self.pos += 1

    def peek(self) -> str:
        self.skip_ws()
        return self.text[self.pos] if self.pos < self.n else ""

    def consume(self, expected: str) -> None:
        self.skip_ws()
        if not self.text.startswith(expected, self.pos):
            snippet = self.text[max(0, self.pos - 20): self.pos + 30]
            raise ValueError(f"Expected {expected!r} at {self.pos}, got {snippet!r}")
        self.pos += len(expected)

    def parse(self) -> Any:
        self.skip_ws()
        if self.pos >= self.n:
            return None
        ch = self.text[self.pos]

        if ch == '"':
            return self.parse_string()
        if ch == '&' and self.pos + 1 < self.n and self.text[self.pos + 1] == '"':
            self.pos += 1
            return self.parse_string()
        if ch == '[':
            return self.parse_array()
        if ch == '{':
            return self.parse_dict()
        if ch in '-+0123456789':
            return self.parse_number()

        # Identifier / constructor / keyword
        m = re.match(r'[A-Za-z_][A-Za-z0-9_]*', self.text[self.pos:])
        if not m:
            snippet = self.text[max(0, self.pos - 20): self.pos + 30]
            raise ValueError(f"Unexpected token at {self.pos}: {snippet!r}")
        ident = m.group(0)
        self.pos += len(ident)

        if ident == "true":
            return True
        if ident == "false":
            return False
        if ident == "null":
            return None

        self.skip_ws()
        if self.pos < self.n and self.text[self.pos] == '(':
            args = self.parse_call_args()
            return self._build_constructor(ident, args)

        return ident

    def parse_string(self) -> str:
        self.consume('"')
        out: list[str] = []
        while self.pos < self.n:
            ch = self.text[self.pos]
            self.pos += 1
            if ch == '"':
                return "".join(out)
            if ch == '\\' and self.pos < self.n:
                esc = self.text[self.pos]
                self.pos += 1
                mapping = {'n': '\n', 'r': '\r', 't': '\t', '\\': '\\', '"': '"'}
                out.append(mapping.get(esc, esc))
            else:
                out.append(ch)
        raise ValueError("Unterminated string")

    def parse_number(self) -> int | float:
        m = re.match(r'[-+]?(?:\d+\.\d*|\.\d+|\d+)(?:[eE][-+]?\d+)?', self.text[self.pos:])
        if not m:
            raise ValueError(f"Invalid number at {self.pos}")
        raw = m.group(0)
        self.pos += len(raw)
        if '.' in raw or 'e' in raw or 'E' in raw:
            return float(raw)
        return int(raw)

    def parse_array(self) -> list[Any]:
        self.consume('[')
        items: list[Any] = []
        while True:
            self.skip_ws()
            if self.pos < self.n and self.text[self.pos] == ']':
                self.pos += 1
                return items
            items.append(self.parse())
            self.skip_ws()
            if self.pos < self.n and self.text[self.pos] == ',':
                self.pos += 1
            elif self.pos < self.n and self.text[self.pos] == ']':
                self.pos += 1
                return items
            else:
                snippet = self.text[max(0, self.pos - 20): self.pos + 30]
                raise ValueError(f"Expected ',' or ']' at {self.pos}, got {snippet!r}")

    def parse_dict(self) -> dict[str, Any]:
        self.consume('{')
        result: dict[str, Any] = {}
        while True:
            self.skip_ws()
            if self.pos < self.n and self.text[self.pos] == '}':
                self.pos += 1
                return result
            key = self.parse()
            self.consume(':')
            val = self.parse()
            result[str(key)] = val
            self.skip_ws()
            if self.pos < self.n and self.text[self.pos] == ',':
                self.pos += 1
            elif self.pos < self.n and self.text[self.pos] == '}':
                self.pos += 1
                return result
            else:
                snippet = self.text[max(0, self.pos - 20): self.pos + 30]
                raise ValueError(f"Expected ',' or '}}' at {self.pos}, got {snippet!r}")

    def parse_call_args(self) -> list[Any]:
        self.consume('(')
        args: list[Any] = []
        while True:
            self.skip_ws()
            if self.pos < self.n and self.text[self.pos] == ')':
                self.pos += 1
                return args
            args.append(self.parse())
            self.skip_ws()
            if self.pos < self.n and self.text[self.pos] == ',':
                self.pos += 1
            elif self.pos < self.n and self.text[self.pos] == ')':
                self.pos += 1
                return args
            else:
                snippet = self.text[max(0, self.pos - 20): self.pos + 30]
                raise ValueError(f"Expected ',' or ')' at {self.pos}, got {snippet!r}")

    def _build_constructor(self, ident: str, args: list[Any]) -> Any:
        if ident in ("SubResource", "ExtResource"):
            return {"__ref__": ident, "id": args[0]}
        if ident == "NodePath":
            return args[0]
        if ident in ("Vector2", "Vector2i", "Vector3", "Vector3i"):
            return args
        if ident in ("Rect2", "Rect2i"):
            return {"x": args[0], "y": args[1], "w": args[2], "h": args[3]}
        if ident == "Color":
            return args
        if ident in ("PackedFloat32Array", "PackedFloat64Array", "PackedInt32Array", "PackedInt64Array", "PackedStringArray"):
            return args
        if ident == "PackedVector2Array":
            return [[args[i], args[i + 1]] for i in range(0, len(args), 2)]
        if ident == "Array":
            # Typed array e.g. Array[ExtResource("...")]([...])
            if self.pos < self.n and self.text[self.pos] == '(':
                # handled by outer caller only if bracket syntax; fallback below
                pass
            return args[0] if len(args) == 1 and isinstance(args[0], list) else args
        return {"__type__": ident, "args": args}


def parse_variant(raw: str) -> Any:
    raw = raw.strip()
    # Handle Godot 4 typed array literal: Array[SomeType]([...])
    m = re.match(r'^Array\[[^\]]*\]\((.*)\)$', raw, re.S)
    if m:
        return VariantParser(m.group(1)).parse()
    return VariantParser(raw).parse()


# ---------------------------------------------------------------------------
# Godot .tscn / .tres section parser
# ---------------------------------------------------------------------------

SECTION_HEADER_RE = re.compile(r'^\[([a-z_]+)(?:\s+(.*))?\]$')
ATTR_RE = re.compile(r'([A-Za-z_][A-Za-z0-9_]*)="([^"]*)"|([A-Za-z_][A-Za-z0-9_]*)=([^\s\]]+)')
KEY_VAL_RE = re.compile(r'^([A-Za-z0-9_./:-]+)\s*=\s*(.*)$')


def parse_header_attrs(attr_str: str) -> dict[str, str]:
    attrs: dict[str, str] = {}
    if not attr_str:
        return attrs
    for m in ATTR_RE.finditer(attr_str):
        if m.group(1) is not None:
            attrs[m.group(1)] = m.group(2)
        else:
            attrs[m.group(3)] = m.group(4)
    return attrs


def parse_godot_file(path: Path) -> dict[str, Any]:
    """Parse a Godot text scene (.tscn) or resource (.tres) file."""
    text = path.read_text(encoding="utf-8")
    lines = text.splitlines()

    doc: dict[str, Any] = {
        "header": {},
        "ext_resources": {},
        "sub_resources": {},
        "resource": {},
        "nodes": [],
    }

    current_kind: str | None = None
    current_obj: dict[str, Any] | None = None
    i = 0
    n = len(lines)

    while i < n:
        line = lines[i]
        stripped = line.strip()
        if not stripped or stripped.startswith(";"):
            i += 1
            continue

        if stripped.startswith("["):
            m = SECTION_HEADER_RE.match(stripped)
            if m:
                kind = m.group(1)
                attrs = parse_header_attrs(m.group(2) or "")
                current_kind = kind
                if kind in ("gd_scene", "gd_resource"):
                    doc["header"] = attrs
                    current_obj = None
                elif kind == "ext_resource":
                    doc["ext_resources"][attrs["id"]] = attrs
                    current_obj = None
                elif kind == "sub_resource":
                    obj = {"__attrs__": attrs, "__props__": {}}
                    doc["sub_resources"][attrs["id"]] = obj
                    current_obj = obj["__props__"]
                elif kind == "resource":
                    current_obj = doc["resource"]
                elif kind == "node":
                    node_obj = {"__attrs__": attrs, "__props__": {}}
                    doc["nodes"].append(node_obj)
                    current_obj = node_obj["__props__"]
                else:
                    current_obj = None
                i += 1
                continue

        if current_obj is not None:
            m_kv = KEY_VAL_RE.match(line)
            if m_kv:
                key = m_kv.group(1)
                val_lines = [m_kv.group(2)]
                # Multi-line bracket/brace value accumulation
                balance = _delimiter_balance(val_lines[0])
                while balance > 0 and i + 1 < n:
                    i += 1
                    val_lines.append(lines[i])
                    balance += _delimiter_balance(lines[i])
                raw_val = "\n".join(val_lines).strip()
                try:
                    current_obj[key] = parse_variant(raw_val)
                except ValueError:
                    current_obj[key] = {"__raw__": raw_val}
        i += 1

    return doc


def _delimiter_balance(s: str) -> int:
    """Track net open {}, [], () outside double-quoted strings."""
    balance = 0
    in_str = False
    esc = False
    for ch in s:
        if esc:
            esc = False
            continue
        if ch == '\\' and in_str:
            esc = True
            continue
        if ch == '"':
            in_str = not in_str
            continue
        if not in_str:
            if ch in "{[(":
                balance += 1
            elif ch in "}])":
                balance -= 1
    return balance


# ---------------------------------------------------------------------------
# Extraction helpers
# ---------------------------------------------------------------------------

def _round_num(v: Any) -> Any:
    if isinstance(v, float):
        # Preserve precision cleanly without ugly IEEE artifacts
        r = round(v, 6)
        if abs(r) < 1e-9:
            return 0.0
        return r
    if isinstance(v, list):
        return [_round_num(x) for x in v]
    if isinstance(v, dict):
        return {k: _round_num(val) for k, val in v.items()}
    return v


def _time_to_logic_frame(t: float) -> int:
    return int(round(t * LOGIC_FPS))


def _resolve_ref(val: Any, doc: dict[str, Any]) -> Any:
    if isinstance(val, dict) and val.get("__ref__") == "ExtResource":
        res = doc["ext_resources"].get(val["id"])
        return res.get("path") if res else None
    return None


def _is_ref(val: Any, kind: str) -> bool:
    return isinstance(val, dict) and val.get("__ref__") == kind


# ---------------------------------------------------------------------------
# GDScript @export default reader (so JSON includes omitted Godot defaults)
# ---------------------------------------------------------------------------

EXPORT_VAR_RE = re.compile(
    r'^@export\s+var\s+([A-Za-z_][A-Za-z0-9_]*)(?:\s*:\s*[^=]+?)?\s*=\s*(.+?)(?:\s+#.*)?$'
)
ENUM_BLOCK_RE = re.compile(r'^enum\s+([A-Za-z_][A-Za-z0-9_]*)\s*\{([^}]*)\}', re.M)


def parse_gd_export_defaults(gd_path: Path) -> dict[str, Any]:
    """Read @export var default values and enum mappings from a .gd Resource class."""
    text = gd_path.read_text(encoding="utf-8")
    enum_values: dict[str, int] = {}
    for em in ENUM_BLOCK_RE.finditer(text):
        enum_name = em.group(1)
        idx = 0
        for raw_entry in em.group(2).split(","):
            entry = raw_entry.split("#", 1)[0].strip()
            if not entry:
                continue
            if "=" in entry:
                k, v = entry.split("=", 1)
                idx = int(v.strip())
                enum_values[f"{enum_name}.{k.strip()}"] = idx
            else:
                enum_values[f"{enum_name}.{entry}"] = idx
            idx += 1

    defaults: dict[str, Any] = {}
    for line in text.splitlines():
        m = EXPORT_VAR_RE.match(line.strip())
        if not m:
            continue
        name = m.group(1)
        raw_val = m.group(2).strip()
        if raw_val in enum_values:
            defaults[name] = enum_values[raw_val]
            continue
        try:
            defaults[name] = _round_num(parse_variant(raw_val))
        except ValueError:
            defaults[name] = raw_val
    return defaults


RESOURCE_DEFAULTS = {
    "res://data/AttackData.gd": parse_gd_export_defaults(ROOT / "data/AttackData.gd"),
    "res://data/ThrowData.gd": parse_gd_export_defaults(ROOT / "data/ThrowData.gd"),
    "res://data/SpecialMoveData.gd": parse_gd_export_defaults(ROOT / "data/SpecialMoveData.gd"),
    "res://data/HitPhaseData.gd": parse_gd_export_defaults(ROOT / "data/HitPhaseData.gd"),
    "res://data/AttackMovement.gd": parse_gd_export_defaults(ROOT / "data/AttackMovement.gd"),
}


def _clean_props(
    props: dict[str, Any],
    doc: dict[str, Any],
    apply_defaults_for: str | None = None,
) -> dict[str, Any]:
    """Convert parsed resource properties into clean, complete JSON values."""
    out: dict[str, Any] = {}
    script_path = apply_defaults_for or _resolve_ref(props.get("script"), doc)
    if script_path in RESOURCE_DEFAULTS:
        out.update(json.loads(json.dumps(RESOURCE_DEFAULTS[script_path])))

    for k, v in props.items():
        if k in ("script", "metadata/_custom_type_script"):
            continue
        if _is_ref(v, "ExtResource"):
            ext_path = _resolve_ref(v, doc)
            # Inline referenced AttackMovement .tres for self-contained JSON
            if ext_path and ext_path.endswith("_movement.tres"):
                ext_file = ROOT / ext_path.removeprefix("res://")
                if ext_file.is_file():
                    ext_doc = parse_godot_file(ext_file)
                    out[k] = _clean_props(ext_doc["resource"], ext_doc, "res://data/AttackMovement.gd")
                    continue
            out[k] = ext_path
        elif _is_ref(v, "SubResource"):
            sub = doc["sub_resources"].get(v["id"])
            if sub is not None:
                out[k] = _clean_props(sub["__props__"], doc)
            else:
                out[k] = {"subresource_id": v["id"]}
        elif isinstance(v, list):
            cleaned_list = []
            for item in v:
                if _is_ref(item, "SubResource"):
                    sub = doc["sub_resources"].get(item["id"])
                    cleaned_list.append(
                        _clean_props(sub["__props__"], doc) if sub else {"subresource_id": item["id"]}
                    )
                elif _is_ref(item, "ExtResource"):
                    cleaned_list.append(_resolve_ref(item, doc))
                else:
                    cleaned_list.append(_round_num(item))
            out[k] = cleaned_list
        else:
            out[k] = _round_num(v)
    return out


def extract_sprite_frames(sf_path: Path) -> dict[str, Any]:
    """Parse a Godot SpriteFrames .tres into an engine-agnostic animations map."""
    doc = parse_godot_file(sf_path)
    atlas_map: dict[str, dict[str, Any]] = {}
    for sub_id, sub in doc["sub_resources"].items():
        if sub["__attrs__"].get("type") == "AtlasTexture":
            props = sub["__props__"]
            tex_path = _resolve_ref(props.get("atlas"), doc)
            region = props.get("region")
            entry: dict[str, Any] = {"texture": tex_path}
            if isinstance(region, dict):
                entry["region"] = _round_num(region)
            if "margin" in props:
                entry["margin"] = _round_num(props["margin"])
            atlas_map[sub_id] = entry

    animations_out: dict[str, Any] = {}
    for anim in doc["resource"].get("animations", []):
        name = str(anim.get("name", ""))
        raw_loop = anim.get("loop", False)
        loop = bool(raw_loop)
        speed = _round_num(float(anim.get("speed", 5.0)))
        frames_out: list[dict[str, Any]] = []
        for fr in anim.get("frames", []):
            duration = _round_num(float(fr.get("duration", 1.0)))
            tex = fr.get("texture")
            frame_entry: dict[str, Any] = {"duration": duration}
            if _is_ref(tex, "SubResource") and tex["id"] in atlas_map:
                frame_entry.update(atlas_map[tex["id"]])
            elif _is_ref(tex, "ExtResource"):
                frame_entry["texture"] = _resolve_ref(tex, doc)
            else:
                frame_entry["texture"] = None
            frames_out.append(frame_entry)
        animations_out[name] = {
            "loop": loop,
            "speed_fps": speed,
            "frame_count": len(frames_out),
            "frames": frames_out,
        }
    return animations_out


def extract_defaults(doc: dict[str, Any], shapes: dict[str, list[float]]) -> dict[str, Any]:
    """Extract default node transforms/shapes from the scene tree."""
    defaults: dict[str, Any] = {
        "boxes": {},
        "animated_sprite": {},
        "sprite2d": {},
    }
    for node in doc["nodes"]:
        attrs = node["__attrs__"]
        props = node["__props__"]
        name = attrs.get("name", "")
        parent = attrs.get("parent", "")
        node_path = name if parent in ("", ".") else f"{parent}/{name}"

        if node_path in BOX_PATH_TO_NAME:
            box_name = BOX_PATH_TO_NAME[node_path]
            shape_ref = props.get("shape")
            shape_id = shape_ref["id"] if _is_ref(shape_ref, "SubResource") else None
            box_def: dict[str, Any] = {
                "node_path": node_path,
                "position": _round_num(props.get("position", [0.0, 0.0])),
                "disabled": bool(props.get("disabled", False)),
                "shape_id": shape_id,
                "size": _round_num(shapes.get(shape_id)) if shape_id and shape_id in shapes else None,
            }
            defaults["boxes"][box_name] = box_def
        elif node_path == "AnimatedSprite2D":
            defaults["animated_sprite"] = {
                "position": _round_num(props.get("position", [0.0, 0.0])),
                "offset": _round_num(props.get("offset", [0.0, 0.0])),
                "scale": _round_num(props.get("scale", [1.0, 1.0])),
                "rotation": _round_num(props.get("rotation", 0.0)),
                "flip_h": bool(props.get("flip_h", False)),
                "animation": props.get("animation"),
            }
        elif node_path == "Sprite2D":
            defaults["sprite2d"] = {
                "visible": bool(props.get("visible", True)),
                "position": _round_num(props.get("position", [0.0, 0.0])),
                "offset": _round_num(props.get("offset", [0.0, 0.0])),
                "scale": _round_num(props.get("scale", [1.0, 1.0])),
                "texture": _resolve_ref(props.get("texture"), doc),
                "hframes": props.get("hframes", 1),
                "vframes": props.get("vframes", 1),
            }
    return defaults


def extract_sounds(doc: dict[str, Any]) -> dict[str, Any]:
    """Extract AudioStreamPlayer node mappings."""
    sounds: dict[str, Any] = {}
    for node in doc["nodes"]:
        attrs = node["__attrs__"]
        if attrs.get("type") != "AudioStreamPlayer":
            continue
        props = node["__props__"]
        entry: dict[str, Any] = {
            "stream": _resolve_ref(props.get("stream"), doc),
        }
        if "volume_db" in props:
            entry["volume_db"] = _round_num(props["volume_db"])
        if "pitch_scale" in props:
            entry["pitch_scale"] = _round_num(props["pitch_scale"])
        sounds[attrs["name"]] = entry
    return sounds


def _group_tracks(props: dict[str, Any]) -> list[dict[str, Any]]:
    """Group flat `tracks/N/field` keys into structured track dicts."""
    grouped: dict[int, dict[str, Any]] = {}
    for key, val in props.items():
        m = re.match(r'^tracks/(\d+)/(.+)$', key)
        if not m:
            continue
        idx = int(m.group(1))
        field = m.group(2)
        grouped.setdefault(idx, {})[field] = val
    return [grouped[i] for i in sorted(grouped.keys())]


def _resolve_box_timeline(
    raw_props: dict[str, list[dict[str, Any]]],
    default_box: dict[str, Any] | None,
    shapes: dict[str, list[float]],
    length_seconds: float,
) -> dict[str, Any]:
    """Merge disabled/shape/shape:size/position tracks into a resolved timeline."""
    # Collect all unique timestamps
    times_set: set[float] = set()
    for keys in raw_props.values():
        for kf in keys:
            times_set.add(round(float(kf["time"]), 6))
    times = sorted(times_set)

    # Index keyframes per property by rounded time
    by_prop_time: dict[str, dict[float, Any]] = {}
    for prop, keys in raw_props.items():
        idx_map: dict[float, Any] = {}
        for kf in keys:
            idx_map[round(float(kf["time"]), 6)] = kf["value"]
        by_prop_time[prop] = idx_map

    # Track current state starting from scene defaults
    cur_disabled = bool(default_box["disabled"]) if default_box else False
    cur_pos = list(default_box["position"]) if default_box else [0.0, 0.0]
    cur_shape_id = default_box["shape_id"] if default_box else None
    cur_size = list(default_box["size"]) if (default_box and default_box.get("size") is not None) else None

    states: list[dict[str, Any]] = []
    for t in times:
        if "disabled" in by_prop_time and t in by_prop_time["disabled"]:
            cur_disabled = bool(by_prop_time["disabled"][t])
        if "position" in by_prop_time and t in by_prop_time["position"]:
            val = by_prop_time["position"][t]
            if isinstance(val, list):
                cur_pos = _round_num(val)
        if "shape" in by_prop_time and t in by_prop_time["shape"]:
            val = by_prop_time["shape"][t]
            if val is None:
                cur_shape_id = None
                cur_size = None
            elif _is_ref(val, "SubResource"):
                cur_shape_id = val["id"]
                cur_size = _round_num(list(shapes[cur_shape_id])) if cur_shape_id in shapes else None
        if "shape:size" in by_prop_time and t in by_prop_time["shape:size"]:
            val = by_prop_time["shape:size"][t]
            if isinstance(val, list):
                cur_size = _round_num(val)

        active = (
            not cur_disabled
            and cur_shape_id is not None
            and cur_size is not None
            and len(cur_size) == 2
            and cur_size[0] > 0
            and cur_size[1] > 0
        )
        states.append({
            "time_seconds": _round_num(t),
            "logic_frame": _time_to_logic_frame(t),
            "active": active,
            "disabled": cur_disabled,
            "shape_id": cur_shape_id,
            "position": list(cur_pos),
            "size": list(cur_size) if cur_size is not None else None,
        })

    # Compute active windows in 60 FPS logic frames
    total_frames = _time_to_logic_frame(length_seconds)
    active_windows: list[dict[str, Any]] = []
    win_start: dict[str, Any] | None = None
    for st in states:
        if st["active"] and win_start is None:
            win_start = st
        elif not st["active"] and win_start is not None:
            s_f = win_start["logic_frame"]
            e_f = st["logic_frame"]
            active_windows.append({
                "start_frame": s_f,
                "end_frame": e_f,
                "duration_frames": max(0, e_f - s_f),
                "position": win_start["position"],
                "size": win_start["size"],
            })
            win_start = None
    if win_start is not None:
        s_f = win_start["logic_frame"]
        active_windows.append({
            "start_frame": s_f,
            "end_frame": total_frames,
            "duration_frames": max(0, total_frames - s_f),
            "position": win_start["position"],
            "size": win_start["size"],
        })

    return {
        "raw_tracks": raw_props,
        "timeline": states,
        "active_windows": active_windows,
    }


def _enrich_sprite_keyframes(
    animated_sprite_tracks: dict[str, list[dict[str, Any]]],
    sprites: dict[str, Any],
) -> list[dict[str, Any]]:
    """Build combined AnimatedSprite2D animation+frame keyframes with resolved texture refs."""
    anim_kfs = animated_sprite_tracks.get("animation", [])
    frame_kfs = animated_sprite_tracks.get("frame", [])
    if not anim_kfs and not frame_kfs:
        return []

    times = sorted(
        {round(float(kf["time"]), 6) for kf in anim_kfs}
        | {round(float(kf["time"]), 6) for kf in frame_kfs}
    )
    anim_by_t = {round(float(kf["time"]), 6): kf["value"] for kf in anim_kfs}
    frame_by_t = {round(float(kf["time"]), 6): int(kf["value"]) for kf in frame_kfs}

    cur_anim: str | None = None
    cur_frame: int = 0
    resolved: list[dict[str, Any]] = []
    for t in times:
        if t in anim_by_t:
            cur_anim = str(anim_by_t[t])
        if t in frame_by_t:
            cur_frame = frame_by_t[t]
        tex_info: dict[str, Any] = {}
        if cur_anim and cur_anim in sprites:
            frames = sprites[cur_anim]["frames"]
            if 0 <= cur_frame < len(frames):
                tex_info = {
                    "texture": frames[cur_frame].get("texture"),
                    "region": frames[cur_frame].get("region"),
                }
        entry: dict[str, Any] = {
            "time_seconds": _round_num(t),
            "logic_frame": _time_to_logic_frame(t),
            "sprite_anim": cur_anim,
            "frame_index": cur_frame,
        }
        if tex_info:
            entry.update(tex_info)
        resolved.append(entry)
    return resolved


def extract_animations(
    doc: dict[str, Any],
    defaults: dict[str, Any],
    shapes: dict[str, list[float]],
    sprites: dict[str, Any],
) -> dict[str, Any]:
    """Extract all animations from the AnimationPlayer's AnimationLibrary."""
    # Find AnimationLibrary mapping animation name -> SubResource id
    anim_lib_map: dict[str, str] = {}
    for node in doc["nodes"]:
        if node["__attrs__"].get("name") == "AnimationPlayer":
            lib_ref = node["__props__"].get("libraries/")
            if _is_ref(lib_ref, "SubResource"):
                lib_sub = doc["sub_resources"].get(lib_ref["id"])
                if lib_sub:
                    data = lib_sub["__props__"].get("_data", {})
                    for anim_name, anim_ref in data.items():
                        if _is_ref(anim_ref, "SubResource"):
                            anim_lib_map[str(anim_name)] = anim_ref["id"]
            break

    out: dict[str, Any] = {}
    for anim_name in sorted(anim_lib_map.keys()):
        sub_id = anim_lib_map[anim_name]
        sub = doc["sub_resources"].get(sub_id)
        if not sub:
            continue
        props = sub["__props__"]
        # Godot Animation.length defaults to 1.0s when the scene omits it.
        length_s = float(props.get("length", 1.0))
        step_s = float(props.get("step", 1.0 / LOGIC_FPS))
        loop_mode_int = int(props.get("loop_mode", 0))

        box_raw: dict[str, dict[str, list[dict[str, Any]]]] = {}
        sprite_animated: dict[str, list[dict[str, Any]]] = {}
        sprite_2d: dict[str, list[dict[str, Any]]] = {}
        vfx_tracks: dict[str, dict[str, list[dict[str, Any]]]] = {}
        events: list[dict[str, Any]] = []
        unmapped_tracks: list[dict[str, Any]] = []

        for tr in _group_tracks(props):
            tr_type = tr.get("type")
            tr_path = str(tr.get("path", ""))
            enabled = bool(tr.get("enabled", True))
            keys = tr.get("keys") or {}
            times = keys.get("times", [])
            values = keys.get("values", [])

            if tr_type == "method":
                for t_raw, v in zip(times, values):
                    t = float(t_raw)
                    ev = {
                        "time_seconds": _round_num(t),
                        "logic_frame": _time_to_logic_frame(t),
                        "method": str(v.get("method", "")) if isinstance(v, dict) else str(v),
                        "args": _round_num(v.get("args", [])) if isinstance(v, dict) else [],
                        "enabled": enabled,
                    }
                    events.append(ev)
                continue

            if tr_type != "value" or ":" not in tr_path:
                unmapped_tracks.append({"type": tr_type, "path": tr_path, "enabled": enabled})
                continue

            node_part, prop_part = tr_path.split(":", 1)
            update_mode = UPDATE_MODE_NAMES.get(int(keys.get("update", 0)), str(keys.get("update", 0)))
            kfs: list[dict[str, Any]] = []
            for t_raw, v in zip(times, values):
                t = float(t_raw)
                val_json = v
                if _is_ref(v, "SubResource"):
                    val_json = {"shape_id": v["id"]}
                elif _is_ref(v, "ExtResource"):
                    val_json = _resolve_ref(v, doc)
                else:
                    val_json = _round_num(v)
                kf_obj: dict[str, Any] = {
                    "time": _round_num(t),
                    "frame": _time_to_logic_frame(t),
                    "value": val_json,
                }
                if update_mode != "discrete":
                    kf_obj["update"] = update_mode
                if not enabled:
                    kf_obj["enabled"] = False
                kfs.append(kf_obj)

            if node_part in BOX_PATH_TO_NAME:
                box_name = BOX_PATH_TO_NAME[node_part]
                # Preserve SubResource shape refs directly for box resolver
                raw_kfs = [
                    {
                        "time": float(t_raw),
                        "frame": _time_to_logic_frame(float(t_raw)),
                        "value": v,
                        "enabled": enabled,
                    }
                    for t_raw, v in zip(times, values)
                ]
                box_raw.setdefault(box_name, {})[prop_part] = raw_kfs
            elif node_part == "AnimatedSprite2D":
                sprite_animated[prop_part] = kfs
            elif node_part == "Sprite2D":
                sprite_2d[prop_part] = kfs
            elif node_part.startswith("spawnfire/"):
                vfx_tracks.setdefault(node_part, {})[prop_part] = kfs
            else:
                unmapped_tracks.append({"type": tr_type, "path": tr_path, "keyframes": kfs})

        # Resolve boxes (using raw SubResource refs before JSON serialization)
        boxes_out: dict[str, Any] = {}
        for box_name in sorted(box_raw.keys()):
            default_box = defaults["boxes"].get(box_name)
            resolved = _resolve_box_timeline(box_raw[box_name], default_box, shapes, length_s)
            # Clean raw_tracks for JSON output
            clean_raw: dict[str, Any] = {}
            for prop_name, r_kfs in resolved["raw_tracks"].items():
                clean_kfs = []
                for kf in r_kfs:
                    v = kf["value"]
                    if _is_ref(v, "SubResource"):
                        v_out: Any = {"shape_id": v["id"], "size": _round_num(shapes.get(v["id"]))}
                    else:
                        v_out = _round_num(v)
                    c_obj: dict[str, Any] = {
                        "time_seconds": _round_num(kf["time"]),
                        "logic_frame": kf["frame"],
                        "value": v_out,
                    }
                    if not kf.get("enabled", True):
                        c_obj["enabled"] = False
                    clean_kfs.append(c_obj)
                clean_raw[prop_name] = clean_kfs

            boxes_out[box_name] = {
                "active_windows": resolved["active_windows"],
                "timeline": resolved["timeline"],
                "tracks": clean_raw,
            }

        # Derive standard fighting-game frame summary from hitbox (or throw_hit if no hitbox)
        total_frames = _time_to_logic_frame(length_s)
        frame_summary: dict[str, Any] = {"total_frames": total_frames}
        primary_box = "hitbox" if "hitbox" in boxes_out else ("throw_hit" if "throw_hit" in boxes_out else None)
        if primary_box and boxes_out[primary_box]["active_windows"]:
            wins = boxes_out[primary_box]["active_windows"]
            first_start = wins[0]["start_frame"]
            last_end = wins[-1]["end_frame"]
            frame_summary.update({
                "source_box": primary_box,
                "startup_frames": first_start,
                "active_frames": sum(w["duration_frames"] for w in wins),
                "first_active_frame": first_start,
                "last_active_frame": last_end,
                "recovery_frames": max(0, total_frames - last_end),
                "window_count": len(wins),
            })

        events.sort(key=lambda e: (e["time_seconds"], e["method"]))

        anim_entry: dict[str, Any] = {
            "length_seconds": _round_num(length_s),
            "length_logic_frames": total_frames,
            "step_seconds": _round_num(step_s),
            "loop_mode": LOOP_MODE_NAMES.get(loop_mode_int, str(loop_mode_int)),
            "frame_summary": frame_summary,
            "boxes": boxes_out,
            "sprite_timeline": _enrich_sprite_keyframes(sprite_animated, sprites),
            "sprite_tracks": {
                "animated_sprite": sprite_animated,
                "sprite2d": sprite_2d,
            },
            "events": events,
        }
        if vfx_tracks:
            anim_entry["vfx_tracks"] = vfx_tracks
        if unmapped_tracks:
            anim_entry["unmapped_tracks"] = unmapped_tracks
        out[anim_name] = anim_entry

    return out


def extract_moves(doc: dict[str, Any], moveset_script_path: Path) -> dict[str, Any]:
    """Extract normals, throws, and specials with explicit source routing metadata."""
    moves: dict[str, Any] = {
        "normals_source": None,
        "normals": {},
        "throws_source": None,
        "throws": {},
        "specials": {},
    }

    # Root node: attack_data & throw_data
    root_node = doc["nodes"][0] if doc["nodes"] else None
    if root_node:
        atk_ref = root_node["__props__"].get("attack_data")
        if _is_ref(atk_ref, "ExtResource"):
            atk_res_path = _resolve_ref(atk_ref, doc)
            moves["normals_source"] = atk_res_path
            atk_file = ROOT / atk_res_path.removeprefix("res://")
            if atk_file.is_file():
                atk_doc = parse_godot_file(atk_file)
                moves["normals"] = _clean_props(atk_doc["resource"], atk_doc)

        thr_ref = root_node["__props__"].get("throw_data")
        if _is_ref(thr_ref, "SubResource"):
            thr_sub = doc["sub_resources"].get(thr_ref["id"])
            if thr_sub:
                moves["throws_source"] = f"embedded:{thr_ref['id']}"
                moves["throws"] = _clean_props(thr_sub["__props__"], doc)
        elif _is_ref(thr_ref, "ExtResource"):
            thr_res_path = _resolve_ref(thr_ref, doc)
            moves["throws_source"] = thr_res_path
            thr_file = ROOT / thr_res_path.removeprefix("res://")
            if thr_file.is_file():
                thr_doc = parse_godot_file(thr_file)
                moves["throws"] = _clean_props(thr_doc["resource"], thr_doc)

    # Parse MoveSet fallback paths from script
    script_text = moveset_script_path.read_text(encoding="utf-8")
    load_re = re.compile(r'_load_smd\(\s*(smd_[A-Za-z0-9_]+)\s*,\s*"([^"]+)"\s*\)')
    pair_re = re.compile(r'\[\s*(smd_[A-Za-z0-9_]+)\s*,\s*"([^"]+)"\s*\]')
    fallbacks: dict[str, str] = {}
    for pat in (load_re, pair_re):
        for m in pat.finditer(script_text):
            fallbacks[m.group(1)] = m.group(2)

    # Find MoveSet node assignments
    ms_props: dict[str, Any] = {}
    for node in doc["nodes"]:
        if node["__attrs__"].get("name") == "MoveSet":
            ms_props = node["__props__"]
            break

    for export_name in sorted(fallbacks.keys()):
        fallback_path = fallbacks[export_name]
        assigned = ms_props.get(export_name)
        entry: dict[str, Any] = {"fallback_path": fallback_path}

        if _is_ref(assigned, "ExtResource"):
            ext_path = _resolve_ref(assigned, doc)
            entry["source_kind"] = "external"
            entry["active_source"] = ext_path
            tres_file = ROOT / ext_path.removeprefix("res://")
            if tres_file.is_file():
                tres_doc = parse_godot_file(tres_file)
                entry["data"] = _clean_props(tres_doc["resource"], tres_doc)
        elif _is_ref(assigned, "SubResource"):
            sub = doc["sub_resources"].get(assigned["id"])
            entry["source_kind"] = "embedded"
            entry["active_source"] = f"embedded:{assigned['id']}"
            if sub:
                entry["data"] = _clean_props(sub["__props__"], doc)
            # Also capture fallback data when different so drift is visible
            fb_file = ROOT / fallback_path.removeprefix("res://")
            if fb_file.is_file():
                fb_doc = parse_godot_file(fb_file)
                fb_clean = _clean_props(fb_doc["resource"], fb_doc)
                if entry.get("data") != fb_clean:
                    entry["differs_from_fallback"] = True
                    entry["fallback_data"] = fb_clean
                else:
                    entry["differs_from_fallback"] = False
        else:
            entry["source_kind"] = "fallback"
            entry["active_source"] = fallback_path
            fb_file = ROOT / fallback_path.removeprefix("res://")
            if fb_file.is_file():
                fb_doc = parse_godot_file(fb_file)
                entry["data"] = _clean_props(fb_doc["resource"], fb_doc)

        moves["specials"][export_name] = entry

    return moves


def extract_character(spec: dict[str, str]) -> dict[str, Any]:
    scene_path = ROOT / spec["scene"]
    doc = parse_godot_file(scene_path)

    # Collect RectangleShape2D sizes
    shapes: dict[str, list[float]] = {}
    for sub_id, sub in doc["sub_resources"].items():
        if sub["__attrs__"].get("type") == "RectangleShape2D":
            size = sub["__props__"].get("size", [20.0, 20.0])
            shapes[sub_id] = _round_num(size)

    # Find SpriteFrames path from AnimatedSprite2D
    sf_res_path: str | None = None
    sprites: dict[str, Any] = {}
    for node in doc["nodes"]:
        if node["__attrs__"].get("name") == "AnimatedSprite2D":
            sf_ref = node["__props__"].get("sprite_frames")
            if _is_ref(sf_ref, "ExtResource"):
                sf_res_path = _resolve_ref(sf_ref, doc)
                sf_file = ROOT / sf_res_path.removeprefix("res://")
                if sf_file.is_file():
                    sprites = extract_sprite_frames(sf_file)
            break

    defaults = extract_defaults(doc, shapes)
    sounds = extract_sounds(doc)
    animations = extract_animations(doc, defaults, shapes, sprites)
    moves = extract_moves(doc, ROOT / spec["moveset_script"])

    return {
        "schema_version": SCHEMA_VERSION,
        "character_id": spec["id"],
        "fps_basis": {
            "logic_fps": LOGIC_FPS,
            "physics_fps": PHYSICS_FPS,
        },
        "source_scene": f"res://{spec['scene']}",
        "source_sprite_frames": sf_res_path,
        "defaults": defaults,
        "sounds": sounds,
        "sprites": sprites,
        "animations": animations,
        "moves": moves,
    }


def serialize_json(data: dict[str, Any]) -> str:
    return json.dumps(data, ensure_ascii=False, indent=2, sort_keys=True) + "\n"


def preserve_json_events(data: dict[str, Any], spec: dict[str, Any]) -> dict[str, Any]:
    """Stage 3 priority 3b: method tracks were deleted from the scenes and
    JSON is now the source of truth for events. Preserve existing JSON
    events for animations whose scene no longer carries them."""
    existing_path = ROOT / spec["output"]
    if existing_path.is_file():
        try:
            existing_data = json.loads(existing_path.read_text(encoding="utf-8"))
        except (ValueError, OSError):
            existing_data = {}
        for anim_name, anim in data["animations"].items():
            if not anim.get("events"):
                old_events = (
                    existing_data.get("animations", {})
                    .get(anim_name, {})
                    .get("events", [])
                )
                if old_events:
                    anim["events"] = old_events
            # Boxes switch: .tscn box tracks deleted, JSON boxes are truth.
            if not anim.get("boxes"):
                old_boxes = (
                    existing_data.get("animations", {})
                    .get(anim_name, {})
                    .get("boxes", {})
                )
                if old_boxes:
                    anim["boxes"] = old_boxes
                    old_summary = (
                        existing_data.get("animations", {})
                        .get(anim_name, {})
                        .get("frame_summary", {})
                    )
                    if old_summary:
                        summary = dict(old_summary)
                        total_frames = int(anim.get("length_logic_frames", summary.get("total_frames", 0)))
                        summary["total_frames"] = total_frames
                        if "last_active_frame" in summary:
                            summary["recovery_frames"] = max(
                                0, total_frames - int(summary.get("last_active_frame", 0))
                            )
                        anim["frame_summary"] = summary
            # Sprite switch: .tscn sprite tracks deleted, JSON is truth.
            old_anim = existing_data.get("animations", {}).get(anim_name, {})
            if not anim.get("sprite_timeline") and old_anim.get("sprite_timeline"):
                anim["sprite_timeline"] = old_anim["sprite_timeline"]
            # JSON sprite_tracks are truth even when the scene still
            # carries stale tracks (frame_data_editor edits body_offset
            # etc. directly in JSON; extraction must not overwrite).
            if old_anim.get("sprite_tracks"):
                anim["sprite_tracks"] = old_anim["sprite_tracks"]
            # VFX switch: DAV spawnfire tracks deleted, JSON vfx_tracks are truth.
            if not anim.get("vfx_tracks") and old_anim.get("vfx_tracks"):
                anim["vfx_tracks"] = old_anim["vfx_tracks"]
        # Sound switch: scene players no longer carry stream/volume/pitch.
        old_sounds = existing_data.get("sounds", {})
        extracted_sounds = data.get("sounds") or {}
        extracted_missing_stream = (not extracted_sounds) or any(
            not (entry or {}).get("stream") for entry in extracted_sounds.values()
        )
        if old_sounds and extracted_missing_stream:
            data["sounds"] = old_sounds
    return data


def main() -> int:
    parser = argparse.ArgumentParser(description="Extract engine-agnostic character JSON from Godot scenes.")
    parser.add_argument("--check", action="store_true", help="Verify existing JSON matches fresh extraction.")
    args = parser.parse_args()

    OUTPUT_DIR.mkdir(parents=True, exist_ok=True)
    drifts: list[str] = []

    for spec in CHARACTER_SPECS:
        data = extract_character(spec)
        data = preserve_json_events(data, spec)
        rendered = serialize_json(data)
        out_path = ROOT / spec["output"]

        if args.check:
            if not out_path.is_file():
                drifts.append(f"MISSING: {spec['output']}")
                continue
            existing = out_path.read_text(encoding="utf-8")
            if existing != rendered:
                drifts.append(f"DRIFT: {spec['output']}")
            else:
                print(
                    f"  OK {spec['output']}: "
                    f"{len(data['animations'])} animations, "
                    f"{len(data['sprites'])} sprite anims, "
                    f"{len(data['sounds'])} sounds, "
                    f"{len(data['moves']['specials'])} specials"
                )
        else:
            out_path.write_text(rendered, encoding="utf-8")
            size_kb = len(rendered.encode("utf-8")) / 1024.0
            print(
                f"  WROTE {spec['output']} ({size_kb:.1f} KB): "
                f"{len(data['animations'])} animations, "
                f"{len(data['sprites'])} sprite anims, "
                f"{len(data['sounds'])} sounds, "
                f"{len(data['moves']['specials'])} specials"
            )

    if drifts:
        print("\nERROR: Character JSON out of sync with .tscn/.tres sources:")
        for d in drifts:
            print(f"  - {d}")
        print("Run: python3 tools/extract_character_json.py")
        return 1

    return 0


if __name__ == "__main__":
    sys.exit(main())
