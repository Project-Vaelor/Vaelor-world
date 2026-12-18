#!/usr/bin/env python3
"""Проверка экспортированных чанков мира по контракту Vaelor-server.

Проверяет:
- JSON-файлы по ChunkSchema (импортируется из соседнего Vaelor-server);
- соответствие имени файла/каталога полям location и cell;
- завершающий перевод строки;
- уникальность object_id/npc_id и клеток между локациями;
- существование сцен prop/object/npc в assets (Vaelor-assets);
- опционально сравнивает экспорт с закоммиченными чанками сервера.
"""

from __future__ import annotations

import argparse
import json
import sys
from collections import defaultdict
from pathlib import Path
from typing import Any

SCRIPT_DIR = Path(__file__).resolve().parent
WORLD_ROOT = SCRIPT_DIR.parent


def _find_server_dir(explicit: str | None) -> Path:
    if explicit:
        return Path(explicit).resolve()
    env = __import__("os").environ.get("VAELOR_SERVER_DIR")
    if env:
        return Path(env).resolve()
    parent = WORLD_ROOT.parent
    for name in ("Vaelor-server", "vaelor_server"):
        candidate = parent / name
        if candidate.is_dir():
            return candidate
    raise SystemExit(
        "Не найден Vaelor-server. Укажите --server-dir или VAELOR_SERVER_DIR."
    )


def _load_chunk_schema(server_dir: Path) -> Any:
    src = server_dir / "src"
    if not src.is_dir():
        raise SystemExit(f"В {server_dir} нет каталога src — это не Vaelor-server?")
    sys.path.insert(0, str(src))
    try:
        from vaelor_server.schemas.world import ChunkSchema
    except ImportError as exc:  # pragma: no cover - зависит от окружения
        raise SystemExit(
            "Не удалось импортировать ChunkSchema из Vaelor-server. "
            "Нужен Python с установленным pydantic (например, uv run в Vaelor-server)."
        ) from exc
    return ChunkSchema


def _asset_exists(assets_dir: Path | None, scene_path: str) -> bool:
    if assets_dir is None or not scene_path.startswith("res://assets/"):
        return True
    rel = scene_path.removeprefix("res://assets/")
    return (assets_dir / rel).is_file()


def _validate_chunks(
    chunks_dir: Path,
    schema_cls: Any,
    assets_dir: Path | None,
) -> tuple[list[str], int]:
    errors: list[str] = []
    files = sorted(chunks_dir.rglob("*.json"))
    if not files:
        return [f"В {chunks_dir} нет JSON-чанков"], 0

    object_ids: dict[str, str] = {}
    npc_ids: dict[str, str] = {}
    cell_owners: dict[tuple[int, int], str] = {}

    for path in files:
        rel = path.relative_to(chunks_dir)
        parts = rel.parts
        if len(parts) != 2:
            errors.append(f"{rel}: ожидается <location>/<cx>_<cz>.json")
            continue
        location, filename = parts
        if not filename.endswith(".json"):
            errors.append(f"{rel}: не JSON")
            continue
        try:
            cx_s, cz_s = filename[:-5].split("_")
            file_cell = (int(cx_s), int(cz_s))
        except ValueError:
            errors.append(f"{rel}: имя файла должно быть <cx>_<cz>.json")
            continue

        raw_bytes = path.read_bytes()
        if not raw_bytes.endswith(b"\n"):
            errors.append(f"{rel}: JSON не завершается переводом строки")
        try:
            raw = json.loads(raw_bytes.decode("utf-8"))
        except (UnicodeDecodeError, json.JSONDecodeError) as exc:
            errors.append(f"{rel}: некорректный JSON: {exc}")
            continue

        try:
            chunk = schema_cls.model_validate(raw)
        except Exception as exc:  # pydantic.ValidationError
            details = str(exc).replace("\n", " ")
            errors.append(f"{rel}: нарушение ChunkSchema: {details}")
            continue

        if chunk.location != location:
            errors.append(
                f"{rel}: location '{chunk.location}' не совпадает с каталогом '{location}'"
            )
        if tuple(chunk.cell) != file_cell:
            errors.append(
                f"{rel}: cell {tuple(chunk.cell)} не совпадает с именем файла {file_cell}"
            )
        if abs(float(chunk.size) - 32.0) > 1e-6:
            errors.append(f"{rel}: size={chunk.size}, ожидается 32.0")
        if file_cell in cell_owners:
            errors.append(
                f"{rel}: клетка {file_cell} уже занята чанком {cell_owners[file_cell]}"
            )
        else:
            cell_owners[file_cell] = str(rel)

        for prop in list(chunk.props) + list(chunk.objects):
            if not _asset_exists(assets_dir, prop.scene):
                errors.append(
                    f"{rel}: сцена '{prop.scene}' не найдена в assets (Vaelor-assets)"
                )
            elif not prop.scene.startswith("res://assets/"):
                errors.append(
                    f"{rel}: сцена '{prop.scene}' должна лежать в res://assets/..."
                )
        for obj in chunk.objects:
            prev = object_ids.get(obj.id)
            if prev is not None:
                errors.append(f"{rel}: object_id '{obj.id}' уже есть в {prev}")
            else:
                object_ids[obj.id] = str(rel)
        for npc in chunk.npcs:
            prev = npc_ids.get(npc.id)
            if prev is not None:
                errors.append(f"{rel}: npc_id '{npc.id}' уже есть в {prev}")
            else:
                npc_ids[npc.id] = str(rel)
            if npc.scene:
                if not npc.scene.startswith("res://assets/"):
                    errors.append(
                        f"{rel}: сцена NPC '{npc.scene}' должна лежать в res://assets/..."
                    )
                elif not _asset_exists(assets_dir, npc.scene):
                    errors.append(
                        f"{rel}: сцена NPC '{npc.scene}' не найдена в assets (Vaelor-assets)"
                    )

    return errors, len(files)


def _describe_semantic_diff(a: Any, b: Any, prefix: str = "") -> list[str]:
    diffs: list[str] = []
    if type(a) is not type(b):
        return [f"{prefix or '<root>'}: тип {type(a).__name__} != {type(b).__name__}"]
    if isinstance(a, dict):
        for key in sorted(set(a) | set(b)):
            if key not in a:
                diffs.append(f"{prefix}/{key}: только в серверных чанках")
            elif key not in b:
                diffs.append(f"{prefix}/{key}: только в экспорте")
            else:
                diffs.extend(_describe_semantic_diff(a[key], b[key], f"{prefix}/{key}"))
        return diffs
    if isinstance(a, list):
        if len(a) != len(b):
            diffs.append(f"{prefix}: длина {len(a)} != {len(b)}")
            return diffs
        for i, (x, y) in enumerate(zip(a, b)):
            diffs.extend(_describe_semantic_diff(x, y, f"{prefix}[{i}]"))
        return diffs
    if a != b:
        diffs.append(f"{prefix}: {a!r} != {b!r}")
    return diffs


def _compare(
    chunks_dir: Path,
    compare_dir: Path,
) -> list[str]:
    errors: list[str] = []
    if not compare_dir.is_dir():
        return [f"Каталог для сравнения не найден: {compare_dir}"]

    exported = {p.relative_to(chunks_dir): p for p in chunks_dir.rglob("*.json")}
    committed = {p.relative_to(compare_dir): p for p in compare_dir.rglob("*.json")}
    for rel in sorted(set(exported) - set(committed)):
        errors.append(f"diff: {rel} есть в экспорте, но нет в чанках сервера")
    for rel in sorted(set(committed) - set(exported)):
        errors.append(f"diff: {rel} есть в чанках сервера, но нет в экспорте")
    for rel in sorted(set(exported) & set(committed)):
        exp_bytes = exported[rel].read_bytes()
        com_bytes = committed[rel].read_bytes()
        if exp_bytes == com_bytes:
            continue
        try:
            exp_json = json.loads(exp_bytes.decode("utf-8"))
            com_json = json.loads(com_bytes.decode("utf-8"))
        except (UnicodeDecodeError, json.JSONDecodeError) as exc:
            errors.append(f"diff: {rel}: ошибка чтения JSON: {exc}")
            continue
        if exp_json == com_json:
            errors.append(
                f"diff: {rel}: семантически совпадает, но отличается форматирование/перевод строки"
            )
        else:
            details = _describe_semantic_diff(com_json, exp_json)
            shown = "; ".join(details[:5])
            if len(details) > 5:
                shown += f" … ещё {len(details) - 5}"
            errors.append(f"diff: {rel}: семантически отличается ({shown})")
    return errors


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("chunks_dir", help="каталог экспортированных чанков")
    parser.add_argument(
        "--compare",
        help="каталог закоммиченных чанков сервера для сравнения",
    )
    parser.add_argument("--server-dir", help="путь к Vaelor-server (для ChunkSchema)")
    parser.add_argument(
        "--assets-dir",
        help="путь к корню Vaelor-assets (по умолчанию <world>/assets)",
    )
    args = parser.parse_args(argv)

    chunks_dir = Path(args.chunks_dir).resolve()
    if not chunks_dir.is_dir():
        raise SystemExit(f"Каталог чанков не найден: {chunks_dir}")
    server_dir = _find_server_dir(args.server_dir)
    schema_cls = _load_chunk_schema(server_dir)

    assets_dir: Path | None
    if args.assets_dir:
        assets_dir = Path(args.assets_dir).resolve()
    else:
        default_assets = WORLD_ROOT / "assets"
        assets_dir = default_assets if default_assets.is_dir() else None

    errors, count = _validate_chunks(chunks_dir, schema_cls, assets_dir)
    if args.compare:
        errors.extend(_compare(chunks_dir, Path(args.compare).resolve()))

    if errors:
        for error in errors:
            print(f"ERROR: {error}", file=sys.stderr)
        print(
            f"Проверка чанков не пройдена: {len(errors)} ошибок",
            file=sys.stderr,
        )
        return 1

    suffix = f", сравнение с {args.compare} совпало" if args.compare else ""
    print(f"Чанки валидны: {count} файлов{suffix}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
