# GTIN Helper для iOS (прототип)

Порт Android-версии GTIN Helper на Swift + WKWebView: те же `page.js` и
`android_page_bridge.js` из `android-prototype/app/src/main/assets`, тот же
интерфейс моста `window.AndroidGtinHelper`.

## Что реализовано

- Вкладки на WKWebView: `+` — новая, стрелки ←/→ — переключение, счётчик
  фоновых вкладок в заголовке (нажатие — список вкладок и «Закрыть все»).
- Кнопка «Заполнить» (плавающая) — `window.gtinAndroidFill()` на текущей вкладке.
- Меню (⋯): Обновить, Автозаполнение фоновых, Импорт базы (из файла /
  по ссылке Google Docs), Поделиться базой, Дев. настройки,
  Очистить помощника.
- Кнопка 🚚 — открывает «Отгрузку» в боковом меню Меркурии.
- Долгое нажатие на ссылку — меню: открыть здесь / в фоновой вкладке
  (ссылка подсвечивается зелёным) / скопировать.
- Подавление JS-alert'ов сайта, десктопный user-agent, viewport width=1280.
- База и настройки — в UserDefaults; при первом запуске база импортируется
  из прилагаемого `gtin-settings-2026-12-04.json`.

## Как собрать и установить на iPhone (без платного аккаунта)

### Вариант A: современный Mac (macOS 14+ с Xcode 16+)

1. Распакуйте архив на Mac.
2. Откройте `GTINHelper.xcodeproj` в Xcode.
3. Выберите таргет **GTINHelper** → вкладка **Signing & Capabilities** →
   включите **Automatically manage signing** и в **Team** выберите свой
   Apple ID (Personal Team). Если Xcode просит — войдите в Apple ID в
   настройках Xcode → Accounts.
4. При необходимости поменяйте Bundle Identifier на уникальный
   (например `com.вашеимя.gtinhelper`) — иначе подпись может не создаться.
5. Подключите iPhone по кабелю, выберите его в списке устройств рядом с
   кнопкой Run, нажмите **Run (▶)**.
6. На iPhone: Настройки → Основные → VPN и управление устройством →
   доверять сертификату разработчика.

### Вариант B: старый Mac (macOS 12 Monterey, Xcode не поднимается) — GitHub Actions + Sideloadly

Новый Xcode не нужен: сборку делает облако, а подпись и установку на
iPhone выполняет бесплатный Sideloadly (работает на macOS 12 и Windows).

1. Загрузите проект в репозиторий на GitHub (весь корень с папкой
   `ios-prototype/` и `.github/workflows/ios-build.yml`).
2. На GitHub: Actions → **iOS build (unsigned IPA)** → Run workflow.
   Через ~10 минут в артефактах появится `GTINHelper-unsigned-ipa`.
3. Скачайте артефакт (внутри `GTINHelper-unsigned.ipa`).
4. Установите Sideloadly (sideloadly.io) на Mac/Windows, подключите
   iPhone кабелем, перетащите IPA в окно Sideloadly, введите Apple ID →
   Start. Приложение установится на iPhone.
5. На iPhone: Настройки → Основные → VPN и управление устройством →
   доверять сертификату.

Ограничения бесплатного Apple ID (одинаковы для обоих вариантов):
подпись живёт **7 дней** (переподписать через Sideloadly/Xcode — пара
кликов), максимум 3 приложения, без TestFlight.

Когда появится платный аккаунт ($99) — то же самое собирается и раздаётся
через TestFlight без ограничений, а workflow можно дополнить шагом подписи
и загрузки в App Store Connect.

## Проверка перед сборкой на устройство

Можно сначала запустить в **симуляторе** (не требует подписи): схема
GTINHelper → любой iPhone-симулятор → Run. На симуляторе удобно проверить
вкладки, мост и заполнение на мок-странице
`http://<IP-Mac>:8000/docs/ios-test.html` (сервер: `python3 -m http.server 8000`
из корня репозитория).

## Структура

```
GTINHelper.xcodeproj   — проект Xcode
GTINHelper/
  AppDelegate.swift            — точка входа (без storyboard)
  MainViewController.swift     — вкладки, мост, меню, импорт/экспорт
  SettingsViewController.swift — дев. настройки (JSON)
  Info.plist
  page.js                      — боевой скрипт заполнения (копия из Android)
  android_page_bridge.js       — боевой мост fillAll (копия из Android)
  gtin-settings-2026-12-04.json— стартовая база GTIN
```
