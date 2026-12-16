# Контрибьютинг в Vaelor World

В этом репозитории лежат исходники карт и экспорт чанков для сервера.
Клиент и сервер живут в соседних репозиториях (`Vaelor-client`, `Vaelor-server`).

## Требования

- Godot **4.7**
- Git и Git LFS (`git lfs install`)

## Первый запуск

```bash
git clone git@github.com:Project-Vaelor/Vaelor-world.git
cd Vaelor-world
git submodule update --init --recursive
git -C assets lfs pull
godot --headless --path . --import
godot --path .
```

`assets/` — сабмодуль `Vaelor-assets` с 3D-моделями. Если все ассеты не нужны,
можно оставить в нём только модели:

```bash
git -C assets sparse-checkout set models
```

Статус репозитория смотрите из корня `Vaelor-world`, а не из `assets/`.

## Ветки и PR

1. Создайте ветку от актуальной основной ветки:
   ```bash
   git switch -c feat/my-location
   ```
2. Внесите изменения в `world_src/` (и при необходимости в `props/`).
3. Проверьте экспорт (см. ниже).
4. Закоммитьте только исходники и изменения сцен:
   ```bash
   git add world_src props world tools project.godot README.md CONTRIBUTING.md
   git commit -m "feat(world): добавил локацию ..."
   git push -u origin feat/my-location
   ```
5. Откройте Pull Request.

## Как устроена карта

- Одна локация — один файл `world_src/<location>.tscn`. Имя файла становится
  именем локации в чанках.
- Мир разбит на клетки по **32 метра** (`CELL_SIZE` в `tools/export_world.gd`).
- Обязательные узлы сцены:
  - `Terrain` — рельеф:
    - плоский: `BoxShape3D` с размером, кратным 32, полностью покрывающий клетки;
    - heightmap: `Node3D` с метаданными `heightmap` (`res://world_src/*.png`),
      `height_scale`, `base_y`, `step`. Превью строится скриптом
      `world/terrain_preview.gd`.
  - `Props` — пропы. Дочерние узлы должны быть **инстансами сохранённых сцен**
    (`PackedScene`), вложенные пустые `Node3D` допустимы для группировки.
  - `NPCs` — узлы `Node3D` с `metadata/npc_id`, при необходимости
    `metadata/model` (путь к сцене) и дочерними `Marker3D` как точками пути.
  - `Spawns` — дочерние `Marker3D`, точки спавна игроков.

Если пропу нужно сделать интерактивным объектом, задайте ему
`metadata/object_id` — он попадёт в секцию `objects` чанка.

Поддерживаемые формы коллайдеров: `BoxShape3D`, `CylinderShape3D`,
`SphereShape3D`, `CapsuleShape3D`. Остальные формы экспорт пропускает
с предупреждением.

### Пропы

Сцены пропов лежат в `props/`. При экспорте путь сцены переводится в путь,
который ждёт клиент (`res://assets/...`). Таблица соответствий — константа
`CLIENT_SCENES` в `tools/export_world.gd`.

Если добавляете новый проп:

1. Сцену положите в `props/...`.
2. Добавьте соответствие в `CLIENT_SCENES` (или убедитесь, что путь уже
   существует в клиенте).
3. Исходную 3D-модель при необходимости добавьте в репозиторий `Vaelor-assets`
   (с LFS и разметкой REUSE) и используйте её в сцене.

### Параметры движения

Значения движения игрока для экспортируемых чанков лежат в `project.godot`
в секции `[vaelor]` (`movement/*`). Менять их стоит синхронно с клиентом и
сервером.

## Экспорт мира

```bash
godot --headless --path . --import
godot --headless --path . --script res://tools/export_world.gd
```

Чанки перезаписываются в
`../Vaelor-server/src/vaelor_server/data/world/<location>/<cx>_<cz>.json`.
Также поддерживается соседний каталог `../vaelor_server` или путь из
переменной окружения `VAELOR_WORLD_OUT`.

При экспорте смотрите предупреждения (`WARNING`): проп/спавн/NPC вне чанков
или неполное покрытие клетки рельефом — это повод поправить сцену.

Результат экспорта (JSON-чанки) коммитьте в репозиторий сервера отдельным PR.
Не редактируйте чанки вручную — они должны генерироваться из `world_src/`.

## Что не коммитить

- `.godot/` — кэш Godot.
- Изменения внутри сабмодуля `assets/` (модели и их лицензии меняются только
  через PR в `Vaelor-assets`).
- Сгенерированные Godot файлы в `assets/` (`*.import`, распакованные из GLB
  текстуры) — если они появились, удалите их и проверьте `git status` из корня
  `Vaelor-world`.

## Частые проблемы

- **Проп не попал в чанк** — он добавлен как обычный узел, а не инстанс сцены,
  либо находится вне покрытия рельефа.
- **`Плоская земля покрывает клетку ... не полностью`** — выровняйте
  `BoxShape3D` по сетке 32 м.
- **`heightmap не покрывает клетку`** — проверьте размер PNG, `step`, `base_y`
  и позицию узла `Terrain`.
- **После клонирования ассеты не грузятся** — выполните
  `git submodule update --init --recursive` и `godot --headless --path . --import`.
