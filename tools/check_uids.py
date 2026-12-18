#!/usr/bin/env python3
"""Проверка дублирующихся resource UID в проекте мира."""

from __future__ import annotations

import argparse
import re
import sys
from collections import defaultdict
from pathlib import Path

UID_DECL_RE = re.compile(r'uid="(uid://[^"]+)"')
UID_FILE_RE = re.compile(r"uid://[A-Za-z0-9_-]+")
SKIP_DIRS = {".git", ".godot", ".venv", "preview", "__pycache__"}


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "root",
        nargs="?",
        default=".",
        help="корень проекта (по умолчанию текущий каталог)",
    )
    args = parser.parse_args(argv)
    root = Path(args.root).resolve()

    owners: dict[str, list[str]] = defaultdict(list)
    for path in sorted(root.rglob("*")):
        if not path.is_file():
            continue
        if any(part in SKIP_DIRS for part in path.relative_to(root).parts):
            continue
        rel = str(path.relative_to(root))
        if path.suffix == ".uid":
            text = path.read_text(encoding="utf-8", errors="ignore").strip()
            match = UID_FILE_RE.search(text)
            if match:
                owners[match.group(0)].append(rel)
        elif path.suffix in {".tscn", ".tres"}:
            for line in path.read_text(encoding="utf-8", errors="ignore").splitlines():
                stripped = line.strip()
                if not (stripped.startswith("[gd_scene") or stripped.startswith("[gd_resource")):
                    continue
                match = UID_DECL_RE.search(stripped)
                if match:
                    owners[match.group(1)].append(rel)
                break

    duplicates = {uid: files for uid, files in owners.items() if len(files) > 1}
    if duplicates:
        for uid, files in sorted(duplicates.items()):
            print(f"ERROR: дублирующийся UID {uid}: {', '.join(files)}", file=sys.stderr)
        print(f"Найдено дублирующихся UID: {len(duplicates)}", file=sys.stderr)
        return 1
    print(f"UID уникальны: {len(owners)} ресурсов")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
