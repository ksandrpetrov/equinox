# Equinox

## 1. Назначение

Приложение календаря в строке меню macOS. Сохраняй данные, стабильность сценариев и границы слоёв. Сверяй решение с [архитектурой](ARCHITECTURE.md) и [сборкой и подписью](BUILD.md).

## 2. Критерии изменения

### 2.1. Поддерживаемость

- Бизнес-логика дат/сетки/лейаута — в `equinox/Core/`, без AppKit/SwiftUI/EventKit
- EventKit — только через `CalendarStore`
- UI — только в `equinox/UI/`, получает `AppState` и `SizeMetrics` явно

### 2.2. Владение состоянием

- Константы UserDefaults — `let k*` в `equinox/App/Constants.swift`
- Говорящие имена, маленькие функции, явные контракты (`CalendarDate`, `DayEvent`, `NewEventDraft`)
- `SizeMetrics` передаётся параметром, не через environment
- Чистые функции в `Core/` + XCTest в `equinoxTests/`; view вызывает `appState.createEvent(from:)`, не строит `EKEvent`
- **UI access:** мутации через `AppState` facade; чтение и `@Bindable` — напрямую `appState.events` / `panel` (см. `ARCHITECTURE.md` § UI access patterns)

### 2.3. Отсутствие мёртвого кода

Запрещены неиспользуемые компоненты, флаги, ветки, неактуальные комментарии, временные обходы без срока жизни, закомментированный код, абстракции «на будущее».

При удалении фичи синхронно убрать: Swift view/controller, `k*`-ключи в `Constants.swift`, `PreferencesStore`, settings tab, assets, entitlements, тесты и локализацию.

### 2.4. Стабильность продукта

- `CalendarStore` — `actor`; не нарушать изоляцию EventKit
- `NotificationCenter`: `kEquinoxSizePreferenceChanged`, `kEquinoxMenuBarAppearanceChanged` — не ломать подписчиков (события календаря — через `EventsCoordinator.syncFromCalendarStore()`)
- Разрешение Calendar в TCC принадлежит `equinox.app`

### 2.5. Стабильность бизнес-сценариев

Выбери затронутый сценарий в разделе 5 и способ проверки в разделе 7. Выясни ожидаемое поведение по коду и тестам. Если осталось несколько несовместимых вариантов, уточни продуктовый выбор до изменения спорного поведения. Укажи последствия изменения.

### 2.6. Стабильность UI/UX

- `DesignTokens.swift`, `PanelComponents`, `SettingsComponents`
- Размеры S/M/L через `SizeMetrics` — не хардкодить пиксели
- Строки — `String(localized:bundle:comment:)` с `bundle: .equinox`; перевод — `ru.lproj` (workflow в [BUILD.md](BUILD.md))

---

## 3. Перед началом работы

Начни с соответствующей строки в таблице. Проверь вызовы, соседнюю реализацию и тесты. Расширяй существующие `CalendarStore`, `PreferencesStore` и `DesignTokens` в границах их ответственности.

### Карта «куда смотреть первым»

| Задача | Сначала изучить |
|--------|-----------------|
| Сетка/даты | `Core/MonthGrid.swift`, `Core/CalendarDate.swift`, `equinoxTests/MonthGridTests.swift` |
| События/лейаут | `Core/EventLayout.swift`, `Services/EventKit/CalendarStore.swift` |
| Meeting URLs | `Core/MeetingProvider.swift` (реестр провайдеров), `Core/JoinURLDetection.swift`, `equinoxTests/JoinURLDetectionTests.swift` |
| UI панели | `UI/Main/`, `UI/Design/DesignTokens.swift` |
| Настройки | `UI/Settings/`, `Services/PreferencesStore.swift`, `App/Constants.swift` |
| Menu bar | `UI/MenuBar/StatusItemController.swift`, `MenuBarIconRenderer.swift` |
| Privacy / TCC | `PrivacySettingsTab.swift`, `CalendarAccessMapping.swift`, `AppDelegate` |
| Calendar mapping | `Services/EventKit/EventKitCalendarMapping.swift` — не дублировать в `CalendarStore` |

### Структура

```
equinox/     — macOS menu bar app (Swift/SwiftUI + AppKit)
  App/       — lifecycle, AppState, Constants
  Core/      — чистая логика
  Services/  — EventKit, preferences, platform
  UI/        — SwiftUI + Design tokens
equinoxTests/
run.sh       — сборка и запуск GUI (Release)
scripts/     — вспомогательные скрипты сборки и проверки
```

| Таргет | Назначение |
|--------|------------|
| `equinox` | GUI |
| `EquinoxKit` | Библиотека приложения и ресурсы |
| `equinoxTests` | Тесты без запуска приложения |
| `equinoxGraphicsHost` | Изолированный AppKit-host |
| `equinoxGraphicsTests` | Рендеры и компоновка UI |

```bash
test -e Local.xcconfig || cp Local.xcconfig.example Local.xcconfig
```

`Local.xcconfig` — gitignored. **Не коммитить** и **не менять** `DEVELOPMENT_TEAM` / `ProvisioningStyle` в `project.pbxproj`.

---

## 4. Правила изменения кода

- Минимально достаточный diff; без большого рефакторинга и новой архитектуры (нет Redux/TCA)
- Не дублировать логику между `Core/` и `CalendarStore`
- Не оставлять TODO без контекста; удалять код, ставший ненужным
- Стиль: `@Observable`, `actor`, `Sendable`, `@MainActor` где принято
- EventKit-мутации только в `CalendarStore`
- Не менять публичные контракты без описания последствий: `k*` keys, `equinox://date/yyyy-MM-dd`
- **Запрещено:** signing в `project.pbxproj`, Debug-only поведение, прямой EventKit в UI, новые зависимости без обоснования, случайные UI-изменения, врать о проверках

### Слои

| Слой | Можно | Нельзя |
|------|-------|--------|
| `Core/` | Чистые функции | AppKit, SwiftUI, EventKit, сеть |
| `Services/` | EventKit, UserDefaults | SwiftUI views |
| `UI/` | Презентация, `@Bindable AppState` | Прямой `EKEventStore` |

### Состояние

- `AppState` — `@Observable @MainActor`
- `PreferencesStore.shared` — `@Observable @MainActor`, персистентные настройки
- `CalendarStore` — `actor`, единственный шлюз EventKit в GUI
- AppKit: `StatusItemController` (status item, popover, pinned panel); SwiftUI: `MainPanelView`, `SettingsView`
- Локальный запуск — **только Release** (`./run.sh`)

---

## 5. Бизнес-сценарии

Проследи затронутое действие до наблюдаемого результата. Для ошибок и пустых данных проверь, что остаётся на экране и что сохраняется. При изменении календаря проверь соседние даты, повторяющиеся события и выбранные календари.

### GUI (equinox.app)

| Сценарий | Ключевые файлы |
|----------|----------------|
| Месячная сетка | `CalendarGridView`, `DayCellView`, `MonthGrid` |
| Agenda | `AgendaView`, `AgendaComponents` |
| Навигация / выбор дня | `AppState.events.monthDate`, `AppState.events.selectedDate`, `PanelCommandBar` |
| Создание события | `NewEventSheet` → `NewEventDraft` → `AppState.createEvent(from:)` |
| Просмотр/удаление | `EventDetailView` → `AppState.deleteEvent`, из списка через `deleteEventFromAgenda` |
| RSVP | Только чтение: `EventParticipationStatus` → сведения события |
| **Редактирование в GUI** | **Не поддерживается** |
| Фильтр календарей | Settings → Calendars, `CalendarSelectionStorage` |
| Pin vs popover | `StatusItemController`, `kPanelPinned` |
| Menu bar icon | `MenuBarIconRenderer`, настройки icon type |
| Meeting indicator | `kShowMeetingIndicator` |
| Global shortcut | `KeyboardShortcuts`, `KeyboardShortcutNames`, `ShortcutsSettingsTab` |
| Join meeting | `MeetingProviderRegistry`, `JoinURLDetection`, `NativeJoinURL` — новый провайдер добавляется только в реестр |
| Privacy / TCC | `PrivacySettingsTab`, `AppDelegate` |
| Deep link `equinox://date/yyyy-MM-dd` | `AppDelegate.application(_:open:)` |
| Настройки (6 tabs) | `SettingsView`, `*SettingsTab` |
| Launch at login | `LaunchAtLogin.swift` |

### Пограничные случаи

Пустой календарь; многодневные события; границы месяца; медленный EventKit fetch; `.EKEventStoreChanged`; TCC-разрешение приложения; даты 1583–3333; размеры S/M/L; pin ↔ popover.

---

## 6. UI/UX чеклист

При изменении UI проверить: loading/empty/error/disabled; длинные названия; S/M/L (`SizeMetrics`); popover и pinned panel (`kPanelPinned`, `kPinnedPanelVisible`); menu bar icon/hidden/meeting dot; все settings tabs; `EquinoxDesign.ColorToken`; glass/solid; light/dark/system; фокус в sheets; `KeyboardShortcuts`; локализация. **Не менять** отступы/цвета/размеры без задачи.

---

## 7. Тестирование

```bash
./scripts/test.sh                            # полный аудит, включая повторы, TSan и мутации
./scripts/test.sh --mode regression          # отдельный регрессионный прогон
./scripts/test.sh --configuration Debug --suite unit
./run.sh                                    # GUI Release
```

Штатные наборы — `equinoxTests/` и `equinoxGraphicsTests/`. В XCTest используй подставной `CalendarEventStore` и несохранённые объекты EventKit. При проверке записи в приложении используй отдельные тестовые события. Если ответ на запись потерян, сначала сверь состояние календаря. Не повторяй операцию вслепую и не сбрасывай TCC ради теста. [Режимы проверки](BUILD.md#тесты)

| Изменено | Проверки |
|----------|----------|
| `equinox/Core/*` | `./scripts/test.sh` |
| `CalendarStore`, `EventKitCalendarMapping` | test + `./run.sh` + fetch/create/delete |
| `PreferencesStore`, `Constants.swift` | `./run.sh` + persistence |
| `equinox/UI/*` | `./run.sh` + UI чеклист (раздел 6) |
| `project.pbxproj` | diff **без** `DEVELOPMENT_TEAM` |

**Нет в проекте:** SwiftLint, ESLint, pre-commit, CI, XCUITest. Архитектурные ограничения проверяет `DesignSystemComplianceTests`; остальные XCTest проверяют поведение и компоновку. `scripts/test.sh` запускает оба набора и отвергает пропуски и пустые прогоны. Не отмечать [x] без реального запуска.

---

Новые исходники добавлять в соответствующий target через Xcode: код без `@main` —
`EquinoxKit`, обычные тесты — `equinoxTests`, графические — `equinoxGraphicsTests`.
Не добавлять отдельный компилятор или список файлов для тестового раннера.
`Package.resolved` коммитится; обновление версии зависимости — отдельное изменение.

## 8. Ревью и результат

Сверь изменение с запросом и выбранным сценарием. Проверь отсутствие дублирования и мёртвого кода, актуальность тестов, синхронность `k*` в Constants, PreferencesStore и registerDefaults, сохранность настроек подписи.

Сообщи, что изменилось и почему, какие проверки прошли и где остался риск. Разделяй XCTest, графический тест и реальный сценарий в Release с EventKit. Укажи существенные допущения и пропуски.

Минимальная версия macOS — 26.0. Нотаризация выполняется вручную по [BUILD.md](BUILD.md).
