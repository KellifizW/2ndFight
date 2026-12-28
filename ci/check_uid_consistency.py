#!/usr/bin/env python3
"""Guard Godot UID consistency for scripts and scene/resource references.

AI-compat F1. Fresh clones used to emit "invalid UID" warnings (and, for
two scenes, pointed at script paths that no longer exist) because:

  1. 34 scripts added through the API had no committed .gd.uid sidecar,
     so every fresh import minted a different UID for them.
  2. Several ext_resource lines kept a stale path and/or UID after the
     script moved (ui/ -> scripts/ui/, healthbar/ -> scripts/ui/,
     AttackData.gd -> data/AttackData.gd, the nested gpu_noise addon).
  3. One orphan .gd.uid survived its deleted script.

This check fails when any of that regresses:

  * every .gd has a .gd.uid sidecar, and no orphan sidecar exists
    (the read-only backup folder is allowlisted);
  * UID values are unique across sidecars;
  * every ext_resource path in .tscn/.tres exists on disk;
  * every ext_resource UID pointing at a script matches that script's
    .gd.uid sidecar.

Imported-asset UIDs (textures, audio, fonts) live in .import files.
Owner approved committing them on 2026-12-28 (UIDs aligned to the
ext_resource references), so this check also fails when a .import file
is orphaned, when an ext_resource UID disagrees with the target's
.import UID, or when .gitignore starts ignoring .import files again.

Pure Python standard library; no Godot binary required.
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SKIP_DIRS = {".git", ".godot"}
# "backup(for reference only do not change)" is read-only by owner fiat;
# its MoveSet.gd.uid has no matching .gd (only .gda) and stays.
ORPHAN_ALLOWLIST = {"backup(for reference only do not change)/MoveSet.gd.uid"}

EXT_RESOURCE = re.compile(r"\[ext_resource[^\]]*\]")
ATTR = re.compile(r'(\w+)="([^"]*)"')


def iter_files(suffix: str):
    for path in sorted(ROOT.rglob(f"*{suffix}")):
        if any(part in SKIP_DIRS for part in path.relative_to(ROOT).parts):
            continue
        yield path


def main() -> int:
    errors: list[str] = []

    scripts = {p.relative_to(ROOT).as_posix() for p in iter_files(".gd")}
    sidecars = {
        p.relative_to(ROOT).as_posix()[:-4]: p.read_text().strip()
        for p in iter_files(".gd.uid")
    }

    for script in sorted(scripts - sidecars.keys()):
        errors.append(f"missing UID sidecar: {script}.uid")
    for orphan in sorted(sidecars.keys() - scripts):
        if f"{orphan}.uid" not in ORPHAN_ALLOWLIST:
            errors.append(f"orphan UID sidecar: {orphan}.uid (no {orphan})")

    seen: dict[str, str] = {}
    for script, uid in sorted(sidecars.items()):
        if not uid.startswith("uid://"):
            errors.append(f"malformed UID in {script}.uid: {uid!r}")
        elif uid in seen:
            errors.append(f"duplicate UID {uid}: {seen[uid]}.uid and {script}.uid")
        else:
            seen[uid] = script

    import_uids: dict[str, str] = {}
    for imp in iter_files(".import"):
        asset = imp.relative_to(ROOT).as_posix()[: -len(".import")]
        if not (ROOT / asset).exists():
            errors.append(f"orphan .import file: {asset}.import (no {asset})")
            continue
        m = re.search(r'^uid="(uid://[^"]+)"', imp.read_text(errors="ignore"), re.M)
        if m:
            if m.group(1) in import_uids.values():
                errors.append(f"duplicate imported-asset UID {m.group(1)}: {asset}.import")
            import_uids[asset] = m.group(1)

    gitignore = ROOT / ".gitignore"
    if gitignore.exists() and re.search(
        r"^\*\*/\*\.import$", gitignore.read_text(), re.M
    ):
        errors.append(".gitignore ignores **/*.import; .import files must stay committed")

    ref_count = 0
    for suffix in (".tscn", ".tres"):
        for path in iter_files(suffix):
            rel = path.relative_to(ROOT).as_posix()
            for line in EXT_RESOURCE.findall(path.read_text(errors="ignore")):
                attrs = dict(ATTR.findall(line))
                target = attrs.get("path", "")
                if not target.startswith("res://"):
                    continue
                ref_count += 1
                target = target[len("res://"):]
                if not (ROOT / target).exists():
                    errors.append(f"{rel}: ext_resource path missing: res://{target}")
                uid = attrs.get("uid")
                if uid and target in sidecars and sidecars[target] != uid:
                    errors.append(
                        f"{rel}: ext_resource UID {uid} != {target}.uid {sidecars[target]}"
                    )
                if uid and target in import_uids and import_uids[target] != uid:
                    errors.append(
                        f"{rel}: ext_resource UID {uid} != {target}.import "
                        f"{import_uids[target]}"
                    )

    print(
        f"UID consistency: {len(scripts)} scripts, {len(sidecars)} sidecars, "
        f"{ref_count} ext_resource refs, {len(import_uids)} imported assets"
    )
    if errors:
        print(f"\nERRORS ({len(errors)}):")
        for error in errors:
            print(f"  - {error}")
        return 1
    print("OK: every script has a unique UID sidecar; all ext_resource paths "
          "exist and script/imported-asset UIDs match")
    return 0


if __name__ == "__main__":
    sys.exit(main())
