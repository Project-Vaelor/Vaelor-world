#!/usr/bin/env bash
# Локальный цикл превью без выкладки на удалённый сервер:
#   1) строгий экспорт чанков в локальный Vaelor-server/data/world;
#   2) запуск локального сервера (если он ещё не отвечает и есть uv);
#   3) запуск клиента Vaelor-client (по умолчанию http://localhost:8080).
# Использование: tools/preview_local.sh [--export-only] [--no-client] [--no-server-start]
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT_BIN:-godot}"
PARENT="$(dirname "$ROOT")"
CLIENT_DIR="${VAELOR_CLIENT_DIR:-$PARENT/Vaelor-client}"
SERVER_DIR="${VAELOR_SERVER_DIR:-}"
if [[ -z "$SERVER_DIR" ]]; then
	for name in Vaelor-server vaelor_server; do
		if [[ -d "$PARENT/$name" ]]; then
			SERVER_DIR="$PARENT/$name"
			break
		fi
	done
fi

EXPORT_ONLY=0
NO_CLIENT=0
NO_SERVER_START=0
while [[ $# -gt 0 ]]; do
	case "$1" in
		--export-only) EXPORT_ONLY=1; shift ;;
		--no-client) NO_CLIENT=1; shift ;;
		--no-server-start) NO_SERVER_START=1; shift ;;
		-h|--help) sed -n '1,6p' "$0"; exit 0 ;;
		*) echo "Неизвестный аргумент: $1" >&2; exit 2 ;;
	esac
done

if [[ -z "$SERVER_DIR" || ! -d "$SERVER_DIR" ]]; then
	echo "Не найден Vaelor-server рядом с миром. Укажите VAELOR_SERVER_DIR." >&2
	exit 1
fi
WORLD_OUT="$SERVER_DIR/src/vaelor_server/data/world"

echo "Экспорт мира в локальный сервер: $WORLD_OUT"
VAELOR_WORLD_OUT="$WORLD_OUT" "$GODOT_BIN" --headless --path "$ROOT" --script res://tools/export_world.gd

if [[ "$EXPORT_ONLY" -eq 1 ]]; then
	echo "Готово: чанки обновлены локально (без выкладки)."
	exit 0
fi

SERVER_PID=""
cleanup() {
	if [[ -n "$SERVER_PID" ]] && kill -0 "$SERVER_PID" 2>/dev/null; then
		kill "$SERVER_PID" 2>/dev/null || true
		wait "$SERVER_PID" 2>/dev/null || true
	fi
}
trap cleanup EXIT

if [[ "$NO_SERVER_START" -eq 0 ]]; then
	if ! curl -fsS --max-time 1 "http://localhost:8080/" >/dev/null 2>&1 \
			&& ! curl -fsS --max-time 1 "http://localhost:8080/health" >/dev/null 2>&1; then
		if command -v uv >/dev/null 2>&1; then
			echo "Запуск локального сервера: uv run vaelor-server (лог: /tmp/vaelor-server.log)"
			( cd "$SERVER_DIR" && uv run vaelor-server ) >/tmp/vaelor-server.log 2>&1 &
			SERVER_PID=$!
			for _ in $(seq 1 40); do
				if ! kill -0 "$SERVER_PID" 2>/dev/null; then
					echo "Локальный сервер завершился при старте, см. /tmp/vaelor-server.log" >&2
					tail -n 30 /tmp/vaelor-server.log >&2 || true
					exit 1
				fi
				if curl -fsS --max-time 1 "http://localhost:8080/" >/dev/null 2>&1 \
						|| curl -fsS --max-time 1 "http://localhost:8080/health" >/dev/null 2>&1; then
					break
				fi
				sleep 0.25
			done
		else
			echo "uv не найден — запустите сервер вручную: cd \"$SERVER_DIR\" && uv run vaelor-server" >&2
		fi
	else
		echo "Локальный сервер уже отвечает на http://localhost:8080"
	fi
fi

if [[ "$NO_CLIENT" -eq 1 ]]; then
	echo "Готово: локальные чанки и сервер подготовлены."
	cleanup
	trap - EXIT
	exit 0
fi

if [[ ! -d "$CLIENT_DIR" ]]; then
	echo "Не найден клиент: $CLIENT_DIR (укажите VAELOR_CLIENT_DIR)" >&2
	exit 1
fi
echo "Запуск клиента: $CLIENT_DIR (сервер в настройках должен быть http://localhost:8080)"
"$GODOT_BIN" --path "$CLIENT_DIR" --run
