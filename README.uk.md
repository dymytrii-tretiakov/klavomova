<div align="center">

<img src=".github/assets/icon.png" width="128" height="128" alt="Іконка LayoutFlip">

# LayoutFlip

**Виправляє англійські та українські слова, набрані не в тій розкладці, просто там, де ви пишете.**

[![Останній реліз](https://img.shields.io/github/v/release/dymytrii-tretiakov/layoutflip?label=реліз)](https://github.com/dymytrii-tretiakov/layoutflip/releases/latest)
[![macOS 26+](https://img.shields.io/badge/macOS-26%2B-000000?logo=apple)](https://github.com/dymytrii-tretiakov/layoutflip/releases/latest)
[![Нотаризовано](https://img.shields.io/badge/Developer%20ID-нотаризовано-2ea44f)](#встановлення)
[![Ліцензія MIT](https://img.shields.io/badge/ліцензія-MIT-blue)](LICENSE)

[English](README.md) · **Українська**

[**Завантажити LayoutFlip для Mac**](https://github.com/dymytrii-tretiakov/layoutflip/releases/latest)

</div>

---

Надрукували ціле слово й лише тоді помітили, що розкладка не та? LayoutFlip живе в menu bar і виправляє це за вас:

| Ви набрали | Розкладка | LayoutFlip пропонує |
| --- | --- | --- |
| `ghbdsn` | англійська | `привіт` |
| `руддщ` | українська | `hello` |

## Можливості

**Виправляє під час набору**
- Кожне слово перевіряється після пробілу, а виправлення з'являється в невеликій панелі біля курсора.
- Автоматична заміна сама застосовує впевнені виправлення. Доки ви її не ввімкнете, вона вимкнена.
- Скасуйте останнє виправлення або виділіть будь-який текст і переведіть його в іншу розкладку.
- Усе можна робити з клавіатури: відкрити панель, прийняти, закрити або залишити слово як є.

**Не заважає**
- AI-команди й технічні терміни залишаються без змін.
- Для кожного застосунку свій режим: «Авто», «Лише підказки» або «Вимкнено».
- Локальні винятки залишають слова як є, а власний список термінів можна імпортувати.
- Поля паролів і macOS Secure Input завжди ігноруються.

**Ще в menu bar**
- Режим чищення блокує клавіатуру, трекпад і мишу, щоб їх можна було протерти. Наберіть `unlock`, щоб завершити раніше.
- Індикатори CPU, пам'яті та стартового диска з графіками за останні п'ять хвилин.
- З 18 грудня до 15 січня робочий стіл за бажанням прикрашають гірлянда й сніг.

Нативний інтерфейс Liquid Glass, українською та англійською.

## Приватність

LayoutFlip працює повністю на вашому Mac. Без акаунтів, аналітики, реклами й мережевих з'єднань. Те, що ви набираєте, ніколи нікуди не надсилається, не записується й не зберігається в історії. Докладніше в [політиці приватності](https://dymytrii-tretiakov.github.io/layoutflip/uk/).

## Встановлення

1. Завантажте `LayoutFlip-<версія>.dmg` з [останнього релізу](https://github.com/dymytrii-tretiakov/layoutflip/releases/latest).
2. Відкрийте його й перетягніть **LayoutFlip** у **Програми** (Applications).
3. Запустіть LayoutFlip і надайте дозволи, які він попросить, у Системних параметрах → Приватність і безпека:
   - **Моніторинг вводу**, щоб помічати слова, набрані не в тій розкладці;
   - **Універсальний доступ**, щоб їх замінювати.

   Сповіщення необов'язкові.

Потрібна macOS 26.0 або новіша. Застосунок підписано Developer ID і нотаризовано Apple. Його немає в Mac App Store, бо App Sandbox блокує доступ через Accessibility, без якого LayoutFlip не працює. До кожного релізу додано контрольну суму SHA-256 образу диска.

## Збирання з коду

Потрібен Xcode зі Swift 6.2 або новішим і macOS 26 SDK або новішим. Відкрийте `LayoutFlip.xcodeproj` і запустіть спільну схему `LayoutFlip` або зберіть і протестуйте з командного рядка:

```zsh
xcodebuild -project LayoutFlip.xcodeproj -scheme LayoutFlip -configuration Debug -destination 'platform=macOS' build
swift test --package-path KeySwitchKit
```

Застосунок складається з трьох локальних модулів Swift package: `KeySwitchCore` містить доменні правила й інтерфейси, `KeySwitchPlatform` інтегрується з macOS, а `KeySwitchUI` містить SwiftUI views.

<details>
<summary><b>Як випустити реліз</b> (для мейнтейнерів)</summary>

Релізи виходять як нотаризовані образи диска на GitHub Releases. Одноразове налаштування на Mac, з якого робиться реліз:

1. Локальний сертифікат `Developer ID Application` команди `4WYV4L7JJ8` у login keychain (його показує `security find-identity -v -p codesigning`). Якщо Xcode відмовляється його створити, зробіть CSR у Keychain Access і створіть сертифікат на developer.apple.com.
2. Профіль notarytool у keychain: `xcrun notarytool store-credentials layoutflip-notary --apple-id <Apple ID> --team-id 4WYV4L7JJ8` з app-specific password.

Випуск релізу:

1. Підніміть `MARKETING_VERSION` і `CURRENT_PROJECT_VERSION` у `Configuration/Base.xcconfig` і змерджте в `main`.
2. З чистого checkout `main` запустіть `scripts/release.sh`. Скрипт робить archive, export з Developer ID, нотаризує й степлить застосунок і образ диска, перевіряє обидва через `stapler` і `spctl` і створює `build/release/LayoutFlip-<версія>.dmg` разом із файлом SHA-256.
3. Опублікуйте: `gh release create v<версія> build/release/LayoutFlip-<версія>.dmg build/release/LayoutFlip-<версія>.dmg.sha256 --title "LayoutFlip <версія>" --notes-file <нотатки>`.

</details>

## Підтримка

Повідомляйте про помилки й ставте запитання в [GitHub Issues](https://github.com/dymytrii-tretiakov/layoutflip/issues). Не публікуйте особисті дані у відкритих issues.

## Ліцензія

[MIT](LICENSE) © 2026 Dymytrii Tretiakov
