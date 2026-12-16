# Vaelor World

Репозиторий исходников карт и экспорта чанков для сервера.

Для контрибьюторов: [CONTRIBUTING.md](CONTRIBUTING.md).

## Структура

- `world_src/` — редактируемые сцены локаций (`hills.tscn`, `valley.tscn`) и heightmap-текстуры.
- `props/` — сцены пропов для редактирования карт (`crate`, `tree`, `campfire`).
- `world/` — скрипты предпросмотра рельефа (`terrain_preview.gd`, `terrain_mesh.gd`).
- `tools/export_world.gd` — экспорт сцен `world_src/*.tscn` в JSON-чанки сервера.
- `assets/` — сабмодуль `Vaelor-assets` с моделями.

## Открыть проект

```
godot --path .
```

## Экспорт мира

Чанки пишутся в `../Vaelor-server/src/vaelor_server/data/world/<location>/<cx>_<cz>.json`
(также поддерживается каталог `../vaelor_server`, либо путь из переменной `VAELOR_WORLD_OUT`).

```
godot --headless --path . --import
godot --headless --path . --script res://tools/export_world.gd
```

Параметры движения игрока берутся из `project.godot` (`[vaelor] movement/*`).
