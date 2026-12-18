#!/usr/bin/env bash
# Экспортирует мир в временный каталог и рисует SVG-превью локаций (tools/preview_map.gd).
# Использование: tools/preview_map.sh [--location NAME] [--out DIR] [--chunks DIR]
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT_BIN:-godot}"
OUT_DIR="$ROOT/preview"
LOCATION=""
CHUNKS_DIR=""

while [[ $# -gt 0 ]]; do
	case "$1" in
		--location)
			[[ $# -ge 2 ]] || { echo "Ошибка: --location требует значение" >&2; exit 2; }
			LOCATION="$2"; shift 2 ;;
		--out)
			[[ $# -ge 2 ]] || { echo "Ошибка: --out требует значение" >&2; exit 2; }
			OUT_DIR="$2"; shift 2 ;;
		--chunks)
			[[ $# -ge 2 ]] || { echo "Ошибка: --chunks требует значение" >&2; exit 2; }
			CHUNKS_DIR="$2"; shift 2 ;;
		-h|--help)
			sed -n '1,3p' "$0"; exit 0 ;;
		*)
			echo "Неизвестный аргумент: $1" >&2; exit 2 ;;
	esac
done

TMP_DIR=""
cleanup() {
	if [[ -n "$TMP_DIR" && -d "$TMP_DIR" ]]; then
		rm -rf "$TMP_DIR"
	fi
}
trap cleanup EXIT

if [[ -z "$CHUNKS_DIR" ]]; then
	TMP_DIR="$(mktemp -d)"
	CHUNKS_DIR="$TMP_DIR/chunks"
	if ! VAELOR_WORLD_OUT="$CHUNKS_DIR" "$GODOT_BIN" --headless --path "$ROOT" --script res://tools/export_world.gd; then
		echo "Ошибка: экспорт мира не удался — превью не построено" >&2
		exit 1
	fi
fi

ARGS=(--chunks "$CHUNKS_DIR" --out "$OUT_DIR" --assets-dir "$ROOT/assets")
if [[ -n "$LOCATION" ]]; then
	ARGS+=(--location "$LOCATION")
fi
"$GODOT_BIN" --headless --path "$ROOT" --script res://tools/preview_map.gd -- "${ARGS[@]}"
