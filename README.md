# Vaelor World

Репозиторий исходников карт и экспорта чанков для сервера.

Для контрибьюторов: [CONTRIBUTING.md](CONTRIBUTING.md).

## Структура

- `world_src/` — редактируемые сцены локаций (`hills.tscn`, `valley.tscn`,
  `observer_island.tscn`) и heightmap-текстуры.
- `world/` — скрипты предпросмотра рельефа (`terrain_preview.gd`,
  `terrain_mesh.gd`).
- `tools/export_world.gd` — строгий экспорт сцен `world_src/*.tscn` в JSON-чанки
  сервера (ненулевой exit code при ошибках и предупреждениях, атомарная запись).
- `tools/validate_chunks.py` — валидация чанков по `ChunkSchema` из
  `Vaelor-server` и сравнение с чанками сервера.
- `tools/check_world.sh` — локальная проверка: импорт, экспорт, UID,
  `ChunkSchema`, diff.
- `tools/preview_map.sh` / `tools/preview_map.gd` — top-down SVG-превью
  локаций (рельеф, пропы, объекты, NPC с путями, спавны).
- `tools/preview_local.sh` — локальный цикл превью: экспорт в локальный
  `Vaelor-server`, запуск сервера и клиента без выкладки.
- `tools/check_uids.py` — проверка дублирующихся resource UID.
- `assets/` — сабмодуль `Vaelor-assets`: модели, текстуры и сцены пропов
  (`res://assets/...`). Не редактировать его содержимое из этого репозитория.

## Открыть проект

```bash
git submodule update --init --recursive
git -C assets lfs pull
godot --headless --path . --import
godot --path .
```

Пропы и модели подключаются в сценах напрямую из `res://assets/...`, поэтому
в редакторе видно то же, что и у клиента.

## Экспорт мира

```bash
godot --headless --path . --script res://tools/export_world.gd
```

Чанки пишутся в `../Vaelor-server/src/vaelor_server/data/world/<location>/<cx>_<cz>.json`
(также поддерживается каталог `../vaelor_server`, либо путь из переменной
`VAELOR_WORLD_OUT`). Экспорт атомарный: при ошибке или предупреждении он
завершается с ненулевым кодом и не меняет существующие чанки; устаревшие
каталоги локаций удаляются после успешной записи.

Параметры движения берутся из `project.godot`: `[vaelor] movement/*`, а
`gravity` — из `physics/3d/default_gravity`.

## Проверки

```bash
tools/check_world.sh
```

Скрипт запускает импорт, строгий экспорт, проверку UID, валидацию по
`ChunkSchema` и сравнение с чанками сервера. В CI (`.github/workflows/ci.yml`)
выполняются те же шаги; дополнительно проверяется, что экспорт из `world_src`
совпадает с закоммиченными чанками `Vaelor-server`.

## Превью без сервера и выкладки

```bash
# SVG-карта всех локаций в preview/<location>.svg
tools/preview_map.sh

# Только одна локация / другой каталог
tools/preview_map.sh --location valley --out preview

# Локальный цикл: экспорт в ../Vaelor-server + локальный сервер + клиент
tools/preview_local.sh

# Только обновить локальные чанки (без запуска сервера/клиента)
tools/preview_local.sh --export-only
```

Карта превью подсвечивает красным пропы/объекты/NPC, для которых не найдена
сцена в `assets/`, и рисует пути NPC (сплошной — замкнутый, пунктир —
открытый). Подробности по формату сцен и добавлению пропов —
в [CONTRIBUTING.md](CONTRIBUTING.md).
