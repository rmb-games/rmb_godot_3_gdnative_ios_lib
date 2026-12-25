# RMB GDNative для Godot 3.6.3 и iOS

Полный пакет содержит 14 отдельных статических библиотек NativeScript. Для подключения к готовому шаблону Xcode достаточно артефакта **RMB-GDNative-iOS** из успешного запуска [iOS GDNative](https://github.com/rmb-games/rmb_godot_3_gdnative_ios_lib/actions/workflows/ios.yml). Исходники Godot и заголовки C++ в приложение добавлять не нужно.

## Сборка

На macOS с Xcode 26.6, XcodeGen 2.49.1, Git и Python 3.10+ выполните `python3 tools/build.py` из корня. Выходной каталог `dist` должен быть пустым. Для другой папки укажите `--output путь`. Заголовки C ABI скачиваются при сборке на фиксированной ревизии из [godot-headers](https://github.com/godotengine/godot-headers/tree/10b5e310edb493de6fcd302a6c27baedec880193). Для локальной копии используйте `--headers путь`.

Полная сборка проверяет совместную линковку всех модулей с SDK в неподписанном приложении, архитектуры и три точки входа каждого архива. Режим `--prepare-only` работает без Xcode и создаёт только проект сборки, контракты и ресурсы. Подписание и публикация приложения в сборку не входят.

Для сборки одного сервиса используйте `python3 tools/build.py --library share`. В этом режиме Xcode компилирует только выбранную библиотеку и упаковывает её без контрольного приложения и проверок полной сборки. В GitHub Actions укажите `share` в поле `library` при ручном запуске или добавьте отдельной последней строкой сообщения коммита `Build-iOS-Library: share` при отправке в main. Имя отдельного артефакта — `RMB-GDNative-iOS-share`. Если сервис не указан, собирается весь комплект.

## Подключение к существующему Xcode-проекту с PCK

1. Скопируйте нужные сервисы из `godot/bin/ios` в `res://bin/ios`. Структура для всех платформ — `bin/<платформа>/<сервис>/<сервис>.gdns`. Рядом лежат одноимённый `.gdnlib` и библиотека. Для выборочного экспорта PCK добавьте маски `bin/ios/*/*.gdns, bin/ios/*/*.gdnlib`. Пример загрузки в Godot 3 — `load("res://bin/ios/ad_service/ad_service.gdns").new()`. Сохраните один экземпляр Reference на время работы.
2. Добавьте соответствующие `xcframeworks/*.xcframework` в **Link Binary With Libraries** с **Do Not Embed**. Внутри находятся arm64 для устройства и универсальный архив arm64 и x86_64 для симулятора. Для каждого выбранного сервиса включите `host/registration/<имя>.cpp` в **Compile Sources** приложения. Файлы заполняют таблицу символов готового движка. Включите `-ObjC`, Swift 5 и iOS 16+. Если Xcode ещё не использует Swift, добавьте пустой Swift-файл в целевой модуль приложения.
3. Подключите Swift Packages из таблицы к целевому модулю приложения. Версии и продукты перечислены в `packages.json`. Они остаются зависимостями приложения. Исключите одновременную линковку прежних реализаций тех же сервисов. AdService и AppShareDialog работают без Swift Packages.
4. Для APNs, событий URL и уведомлений Firebase добавьте в приложение `host/RMBEvents.m` с заголовком `RMBEvents.h` и ARC. Проверьте раздел о делегатах ниже.
5. Если Xcode-проект генерирует экспортёр Godot 3.6.3 для iOS, он уже подключает архив устройства из `res://` и создаёт регистрацию. В таком проекте пропустите повторную линковку XCFramework и файлов регистрации того же сервиса. Добавьте SDK и при необходимости RMBEvents вручную.

При переходе со старого комплекта замените пути в загрузчике и фильтрах экспорта, затем уберите прежнюю папку `bin/rmb_ios`. Не оставляйте в проекте две версии регистрации одной библиотеки. Обновляйте только `bin/ios`, сохраняя соседние каталоги `bin/macos` и `bin/tvos`.

Для симулятора проверьте сам движок командой `xcrun lipo -archs путь/к/libgodot.a`. В шаблоне Godot 3.6.3 каталог `ios-arm64_x86_64-simulator` может содержать только x86_64. Для симулятора на Apple Silicon потребуется шаблон с arm64 для симулятора. На физическом iPhone используется отдельный архив устройства.

## Модули и зависимости

| Папка | Имя в игре | SDK или системная служба |
|---|---|---|
| rate_me | RateMe | StoreKit |
| hepatics | GodotIOSHepatic | CoreHaptics, GameController |
| store_kit_2 | GodotStoreKit2 | StoreKit 2 |
| amplitude | GodotAmplitude | AmplitudeSwift 1.20.0 и ApphudSDK 4.7.3 |
| firebase_core | GodotFirebaseCore | FirebaseCore 13.2.0 |
| firebase_analitics | FirebaseAnalytics | FirebaseCore, FirebaseAnalytics 13.2.0 |
| firebase_crashlitics | GodotFirebaseCrashlytics | FirebaseCore, FirebaseCrashlytics 13.2.0 |
| firebase_cloud_message | FirebaseCloudMessaging | FirebaseCore, FirebaseMessaging 13.2.0 |
| apn | APN | UserNotifications, Push Notifications |
| apphud | GodotAppHud | ApphudSDK 4.7.3 |
| apple_event | GodotAppleEvent | UIKit |
| spotlight | Spotlight | CoreSpotlight, UniformTypeIdentifiers |
| ad_service | AdService | AdServices |
| share | AppShareDialog | UIKit |

Методы и сигналы определены в `Services/<имя>/api.json` и собраны в `contracts.json` артефакта. Сохраняются регистр и исторические написания. GDNative создаёт экземпляры Reference. Вызов через `Engine.get_singleton` требует прежней регистрации движка. В проектах, где её нет, используйте загрузку через .gdns или менеджер плагинов с таким резервным путём.

Все вызовы, создание и освобождение последней ссылки на сервис выполняйте на главном потоке Godot. У APN свойство `badge_number` и пять значений `PUSH_*` доступны через экземпляр, например `apn.PUSH_DEFAULT`. После ошибки регистрации Apphud по тайм-ауту перед повторным `start` вызовите `log_out`. Адаптер дождётся завершения выхода.

## Отправка рисунка из Coloring

В готовом шаблоне с PCK подключите `xcframeworks/share.xcframework` и `host/registration/share.cpp` по инструкции выше. Сервис использует [системное меню iOS](https://developer.apple.com/documentation/uikit/uiactivityviewcontroller). Приложение передаёт изображение, пользователь выбирает получателя и подтверждает отправку.

```gdscript
var share = Singletones.get_GamePlugin().get_plugin("AppShareDialog", ["share_image"])
if share:
    share.share_image(abs_path_buffer, "Image Sharing", "Sharing image with Game", " ")
```

Передайте абсолютный путь к сохранённому PNG внутри `user://` (Documents). Например, используйте `OS.get_user_data_dir().plus_file("temp_share_img.png")` после успешного `save_png`. Поддерживается одиночный PNG размером до 32 МиБ и 16 777 216 пикселей. Сервис считывает файл до возврата в игру и декодирует его в фоновом потоке. Строка из пробелов пропускается. На iPad меню привязано к центру окна игры. Без описания `NSPhotoLibraryAddUsageDescription` действие сохранения в медиатеку исключено.

Также доступны `share_text(title, subject, text)` и `is_supported()`. Сигнал `failed(operation, error)` сообщает об ошибке чтения, недоступном окне, повторном запросе во время отправки или ошибке системной службы. Отмена меню пользователем проходит без сигнала.

## Атрибуция Apple Ads

Подключите сигнал `attribution_completed(result)` перед вызовом `request_attribution()`. Параллельные вызовы объединяются. При `status == "attributed"` поле `campaignId` содержит строку с идентификатором кампании, пустую при отсутствии ID. Значение `unattributed` означает, что Apple не подтвердила атрибуцию. При `error` доступен код `reason`. Сетевую ошибку и тестовый ответ не следует сохранять как источник установки.

Токен запрашивается в фоне и отправляется только на [сервер Apple](https://developer.apple.com/documentation/adservices/aaattribution/attributiontoken%28%29). В Godot он не передаётся. Максимум три попытки с интервалом пять секунд при 404, 5xx и сетевых ошибках. Имя кампании можно сопоставить с ID в отчётах Apple Ads.

## Делегаты и конфигурация

- RMBEvents подключается к реестрам приложения и сцен Godot 3.6.3. Существующие методы делегатов сохраняются. Если хост уже обрабатывает события, передавайте их один раз через методы RMBEvents на главном потоке. Существующий делегат Messaging передаёт обновления токена через `messagingToken:`. При собственной обработке UNUserNotificationCenter передавайте сообщения через `received:` и `tapped:`. Для уведомлений включите Push Notifications, при необходимости Background Modes → Remote notifications и настройте APNs.
- Включите соответствующий Bundle ID файл GoogleService-Info.plist в приложение. При ручной передаче APNs используйте `FirebaseAppDelegateProxyEnabled = NO`. Для совместимости с FCM registration token оставьте `FirebaseMessagingInstallationIdEnabled` выключенным. Настройте выгрузку dSYM для Crashlytics. Секреты и настройки приложения не входят в пакет.
- Метод `setup_print_handler` принимает строки от `[RMBEvents logLine:]`. У GDNative нет API глобального перехвата вывода движка. Прямой вызов `log` доступен независимо от хоста. Game Center в FirebaseCore возвращает прежний ERR_UNAVAILABLE без FirebaseAuth.
- При покупке через StoreKit 2 запускайте Apphud в режиме наблюдателя и назначьте одного владельца завершения транзакций. Проверьте покупки, восстановление, отложенные платежи и смену аккаунта в Sandbox. Уведомление RateMe.finished означает передачу запроса системе. Решение о показе окна принимает StoreKit.
- Для отката восстановите предыдущие PCK и набор библиотек приложения вместе, исключив из сборки соответствующие файлы регистрации.
