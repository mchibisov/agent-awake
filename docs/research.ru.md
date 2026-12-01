# Исследование: как держать закрытый MacBook бодрствующим для ИИ-агентов

[English version](research.md) · [Назад к README](../README.ru.md)

Вопрос: как держать MacBook на чипе Apple (проверено на M4 Pro, macOS 27.2) бодрствующим при полностью закрытой крышке и без внешнего монитора, чтобы Codex, Claude Code и OpenCode продолжали работать, и желательно только пока они работают. Исследование проведено в ноябре 2026.

## Коротко

- Apple поддерживает работу с закрытой крышкой только в clamshell-режиме: внешний дисплей плюс питание.
- Без дисплея закрытие крышки запускает Clamshell Sleep. Power assertions (`caffeinate`, приложения «не спать», `prevent_idle_sleep` в Codex, «Keep computer awake» в Claude) блокируют только сон по бездействию и его не останавливают.
- Единственный бесплатный переключатель, который работает без дисплея, это недокументированный `sudo pmset -a disablesleep 1` (в `pmset -g` виден как `SleepDisabled 1`, есть на macOS 27.2). Все рабочие инструменты для закрытой крышки используют его внутри.
- Его опасность в том, что он глобальный, и про него легко забыть. AgentAwake включает его только пока работает агент и выключает после. Если крышка в этот момент закрыта, он вызывает `pmset sleepnow`: сон по закрытию крышки срабатывает только в момент закрытия.

## Сравнение способов

Оценки из 10 для этого сценария (настольные Codex и Claude, плюс OpenCode).

| Способ | Open source | ★ | Закрытая крышка без монитора | Только пока работает агент | GUI | Защита от перегрева | Оценка |
|---|---|---|---|---|---|---|---|
| **Agent Awake** (этот репо) | проприетарная | новый | да (`disablesleep`) | да: Codex и Claude по их собственным сигналам, OpenCode через плагин; проверено на 7 днях истории | меню + настройки | да | **8.5** |
| Adrafinil | MIT | 532 | да (helper, `disablesleep`) | через хуки агентов (в основном CLI, настольные приложения не описаны); поведение при Esc не описано | да | да | 7.5 |
| Скрипты на хуках (`UserPromptSubmit` / `Stop`) | разные | <10 | да | да для CLI, но Esc пропускает `Stop`, режим может висеть до таймаута | нет | редко | 6 |
| `sudo pmset -a disablesleep 1` вручную | встроено | n/a | да | нет, легко забыть | нет | нет | 6 |
| Amphetamine + Power Protect | нет (бесплатно) | Enhancer 1.16k | да, на Apple Silicon нужен доп. скрипт | только «пока открыто приложение» | да | нет | 5 |
| Переключатели `disablesleep` (Sleepless, Capsomnia, caffeinate-disablesleep) | MIT | от 58 до 452 | да | нет, вручную | да | у некоторых | 5.5 |
| `caffeinate -si <команда>` | встроено | n/a | спорно: только от сети, через DarkWake, ненадёжно | да | нет | нет | 4 |
| KeepingYouAwake | MIT | 7k | нет (в README сказано: только открытая крышка) | нет | да | нет | 3 |
| `prevent_idle_sleep` в Codex, «Keep computer awake» в Claude | встроено | n/a | нет | да | встроено | нет | 2.5 |
| Внешний монитор или HDMI-заглушка | n/a | n/a | да (официально) | нет | n/a | n/a | не бесплатно, вне условий |

`pmset sleep 0` и «Предотвращать автоматический переход в режим сна при выключенном дисплее» на сон от крышки не влияют.

## Флаги `caffeinate`

| Флаг или комбинация | Назначение | Закрытая крышка без монитора | Ограничения |
|---|---|---|---|
| без флагов или `-i` | запрет сна по бездействию | нет | только при открытой крышке |
| `-d` | не гасить дисплей | нет | встроенный дисплей при закрытой крышке гаснет всегда |
| `-m` | не усыплять диск | нет | на SSD бесполезен |
| `-s` | запрет системного сна | спорно, скорее нет | только от сети, на батарее молча игнорируется |
| `-u` | «пользователь активен» | нет | по умолчанию 5 с |
| `-t N` | таймаут | n/a | игнорируется, если передана команда |
| `-w PID` | держать, пока жив PID | n/a | игнорируется, если передана команда |
| `caffeinate -i codex` | держать, пока идёт команда | нет | только при открытой крышке |
| `-dimsu` | всё сразу | как `-s` | сон от крышки не отменяет |

## Насколько точен сигнал «агент работает»

Проверено по истории `pmset -g log` этого Mac (7 дней) и локальным файлам сессий.

- **Codex (приложение ChatGPT).** 55 из 56 сигналов «Electron» от ChatGPT совпали с локальной активностью Codex (`~/.codex/sessions`). Единственный промах пришёлся на системное событие.
- **Приложение Claude.** 103 из 116 сигналов совпали с активностью Claude Code (`~/.claude/projects`). Остальные 13 (часто ровно по 5 минут) пришлись на время без активности Claude Code: обычный чат или диктовка. Правило «сигнал И запись в историю за последние 7 минут или нагрузка CPU процесса Claude Code» сохранило около 94% реального времени работы и отсекло 99,6% ложного времени. Остаток реальной работы покрывают 90 с ожидания и проверка CPU.
- **OpenCode.** Во время работы он не держит сигнал (только «Preparing update», «Playing audio»). Эвристика по записи в `opencode.db-wal` плюс CPU давала ложные срабатывания от одного запуска десктоп-приложения (14 из 29 секунд простоя), поэтому от неё отказались. Плагин слушает `session.execution.started/succeeded/failed/interrupted` (OpenCode 2.x) и держит `caffeinate -i` ровно пока сессия выполняется. Проверено вживую: caffeinate появился на 11 секунд выполнения и исчез по `session.execution.succeeded`.
- **Claude Code в приложении Claude загружает пользовательские хуки** (`--setting-sources=user,project,local`), но детектор на хуках не понадобился.

Известный баг: собственная защита от сна в Claude Code перезапускает `caffeinate -i -t 300` каждые 240 с с коротким разрывом ([anthropics/claude-code#81832](https://github.com/anthropics/claude-code/issues/81832)). При включённом AgentAwake это не важно: `disablesleep` блокирует и сон по бездействию.

## Защита от перегрева

`ProcessInfo.processInfo.thermalState` (публичный API, без root) сообщает nominal, fair, serious, critical. AgentAwake раз в 30 с проверяет его маленькой утилитой и возвращает сон при serious или critical. Кроме того, macOS сама усыпляет Mac при тепловой аварии, независимо от сигналов.

## Ключевые источники

- Apple: [Подключение внешнего дисплея к MacBook Pro](https://support.apple.com/guide/macbook-pro/connect-an-external-display-apd8cdd74f57/mac), [два дисплея при закрытой крышке](https://support.apple.com/en-us/117373), [исходники PowerManagement (pmset, caffeinate)](https://github.com/apple-oss-distributions/PowerManagement)
- `man caffeinate`, `pmset -g` на macOS 27.2
- Anthropic: [документация Claude Code Desktop](https://code.claude.com/docs/en/desktop) («Closing the lid counts as sleep»), [claude-code#81832](https://github.com/anthropics/claude-code/issues/81832)
- OpenAI Codex: [фича `PreventIdleSleep`](https://github.com/openai/codex/blob/main/codex-rs/features/src/lib.rs), [issue #21703](https://github.com/openai/codex/issues/21703) (закрытая крышка, разрывы на раздаче с телефона)
- OpenCode: [документация плагинов](https://github.com/anomalyco/opencode/blob/dev/services/site/src/docs/content/build/plugins/server.mdx), [схема статуса сессии](https://github.com/anomalyco/opencode/blob/dev/packages/schema/src/session-status-event.ts)
- Инструменты: [KeepingYouAwake](https://github.com/newmarcel/KeepingYouAwake), [Amphetamine Enhancer](https://github.com/x74353/Amphetamine-Enhancer), [Amphetamine Power Protect](https://github.com/x74353/Amphetamine-Power-Protect), [Adrafinil](https://github.com/kageroumado/adrafinil), [Capsomnia](https://github.com/fuji-mak/Capsomnia), [Sleepless](https://github.com/Aboudjem/Sleepless), [caffeinate-disablesleep](https://github.com/demiaochen/caffeinate-disablesleep)
- Обсуждения: [Hacker News: сон от крышки срабатывает один раз, нужен sleepnow](https://news.ycombinator.com/item?id=50213717), [Macworld: clamshell-режим и disablesleep](https://www.macworld.com/article/673295/how-to-use-macbook-with-lid-closed-stop-closed-mac-sleeping.html)

Многие статьи 2026 года на эту тему написаны продавцами платных приложений «не спать», их выводы учитывались с поправкой на это.
