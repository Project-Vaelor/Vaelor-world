#!/usr/bin/env bash
# Локальная проверка мира: импорт, строгий экспорт, UID, ChunkSchema и diff с сервером.
# Использование: tools/check_world.sh [--skip-import]
# Переменные: VAELOR_SERVER_DIR, VAELOR_COMPARE_DIR, GODOT_BIN
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT_BIN:-godot}"
PARENT="$(dirname "$ROOT")"
SKIP_IMPORT=0
while [[ $# -gt 0 ]]; do
	case "$1" in
		--skip-import) SKIP_IMPORT=1; shift ;;
		-h|--help) sed -n '1,4p' "$0"; exit 0 ;;
		*) echo "Неизвестный аргумент: $1" >&2; exit 2 ;;
	esac
done

SERVER_DIR="${VAELOR_SERVER_DIR:-}"
if [[ -z "$SERVER_DIR" ]]; then
	for name in Vaelor-server vaelor_server; do
		if [[ -d "$PARENT/$name" ]]; then
			SERVER_DIR="$PARENT/$name"
			break
		fi
	done
fi
if [[ -z "$SERVER_DIR" || ! -d "$SERVER_DIR" ]]; then
	echo "Не найден Vaelor-server рядом с миром. Укажите VAELOR_SERVER_DIR." >&2
	exit 1
fi
COMPARE_DIR="${VAELOR_COMPARE_DIR:-$SERVER_DIR/src/vaelor_server/data/world}"

TMP_DIR="$(mktemp -d)"
cleanup() { rm -rf "$TMP_DIR"; }
trap cleanup EXIT
OUT_DIR="$TMP_DIR/chunks"

if [[ "$SKIP_IMPORT" -eq 0 ]]; then
	"$GODOT_BIN" --headless --path "$ROOT" --import >"$TMP_DIR/import.log" 2>&1 || {
		echo "Импорт Godot завершился ошибкой:" >&2
		tail -n 40 "$TMP_DIR/import.log" >&2
		exit 1
	}
fi

VAELOR_WORLD_OUT="$OUT_DIR" "$GODOT_BIN" --headless --path "$ROOT" --script res://tools/export_world.gd
python3 "$ROOT/tools/check_uids.py" "$ROOT"

PYTHON_BIN=""
if [[ -x "$SERVER_DIR/.venv/bin/python" ]]; then
	PYTHON_BIN="$SERVER_DIR/.venv/bin/python"
elif python3 -c "import pydantic" >/dev/null 2>&1; then
	PYTHON_BIN="python3"
fi

if [[ -n "$PYTHON_BIN" ]]; then
	PYTHONPATH="$SERVER_DIR/src${PYTHONPATH:+:$PYTHONPATH}" "$PYTHON_BIN" \
		"$ROOT/tools/validate_chunks.py" "$OUT_DIR" \
		--server-dir "$SERVER_DIR" \
		--compare "$COMPARE_DIR" \
		--assets-dir "$ROOT/assets"
elif command -v uv >/dev/null 2>&1; then
	PYTHONPATH="$SERVER_DIR/src${PYTHONPATH:+:$PYTHONPATH}" uv run --directory "$SERVER_DIR" python \
		"$ROOT/tools/validate_chunks.py" "$OUT_DIR" \
		--server-dir "$SERVER_DIR" \
		--compare "$COMPARE_DIR" \
		--assets-dir "$ROOT/assets"
else
	echo "Нужен Python с pydantic (или uv): установите зависимости Vaelor-server." >&2
	exit 1
fi
