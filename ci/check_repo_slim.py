#!/usr/bin/env python3
"""AI-compat F2 guard: no committed Web export artifacts, fonts allowlist.

CI (deploy-web.yml) generates the Web export into build/web/ and deploys
that artifact to GitHub Pages, so root 2ndFight.* export copies are stale
duplicates. Fonts: only the four referenced by project.godot/scenes stay;
unreferenced font files bloated the repo (~161 MB) and the exported .pck.
Runs via check_character_json.py (scoped PAT cannot edit workflows).

Checks git-tracked files (git ls-files), so a local export or untracked
font experiments on a dev machine do not false-fail; falls back to a
filesystem walk when git is unavailable.
"""
import os
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

ROOT_EXPORT_ARTIFACTS = [
    "2ndFight.html",
    "2ndFight.js",
    "2ndFight.wasm",
    "2ndFight.pck",
    "2ndFight.audio.worklet.js",
    "2ndFight.audio.position.worklet.js",
]

FONT_ALLOWLIST = {
    "assets/fonts/chin/LINESeedTW_TTF_Rg.ttf",  # project.godot custom_font
    "assets/fonts/RZ Musashi.ttf",              # world.tscn, PauseMenu.tscn
    "assets/fonts/Super Wonder.ttf",            # world.tscn
    "assets/fonts/Roundex.otf",                 # main_menu.tscn
}
FONT_TOTAL_LIMIT = 10 * 1024 * 1024


def tracked_files():
    try:
        out = subprocess.check_output(
            ["git", "ls-files", "-z"], cwd=ROOT, stderr=subprocess.DEVNULL)
        return set(out.decode().split("\0")) - {""}
    except Exception:
        return None


def main() -> int:
    errors = []
    tracked = tracked_files()
    if tracked is not None:
        present = tracked
        font_files = sorted(
            f for f in tracked
            if f.startswith("assets/fonts/") and not f.endswith(".import"))
    else:
        present = {name for name in ROOT_EXPORT_ARTIFACTS
                   if os.path.exists(os.path.join(ROOT, name))}
        font_files = []
        fonts_dir = os.path.join(ROOT, "assets", "fonts")
        for dirpath, _dirs, files in os.walk(fonts_dir):
            for name in files:
                if not name.endswith(".import"):
                    font_files.append(os.path.relpath(
                        os.path.join(dirpath, name), ROOT))

    for name in ROOT_EXPORT_ARTIFACTS:
        if name in present:
            errors.append(f"committed Web export artifact present: {name} "
                          "(CI generates build/web; see .gitignore)")
    total = 0
    for rel in font_files:
        path = os.path.join(ROOT, rel)
        if os.path.exists(path):
            total += os.path.getsize(path)
        if rel not in FONT_ALLOWLIST:
            errors.append(f"font not in allowlist: {rel} "
                          "(reference it and update ci/check_repo_slim.py, "
                          "or remove it)")
    for rel in FONT_ALLOWLIST:
        if not os.path.exists(os.path.join(ROOT, rel)):
            errors.append(f"referenced font missing: {rel}")
    if total > FONT_TOTAL_LIMIT:
        errors.append(f"fonts total {total} bytes exceeds {FONT_TOTAL_LIMIT}")
    print(f"Repo slim check (F2): fonts {total} bytes, "
          f"{len(FONT_ALLOWLIST)} allowlisted")
    if errors:
        for e in errors:
            print(f"  ERROR: {e}")
        return 1
    print("OK: no root export artifacts, fonts within allowlist")
    return 0


if __name__ == "__main__":
    sys.exit(main())
