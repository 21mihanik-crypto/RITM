# Проверка сборок Apple

## Что можно проверить из Linux
- Повторить исходные функциональные тесты: `TZ=Europe/Belgrade node --test qa/*.test.mjs tests/*.test.mjs`.
- Проверить синтаксис упаковочных сценариев (`bash -n`), XML property lists, ресурсы обеих целей Xcode, включение WebKit JS и оригинальных файлов интерфейса.
- Не считать эти проверки подтверждением компиляции Swift, установки, работы системных API или подписи.

## Что нужно подтвердить на macOS / в GitHub Actions
- `xcodebuild -list -project native/Ritm.xcodeproj` видит обе цели; сборки для macOS и iOS завершились.
- У macOS приложения Mach-O содержит arm64, совпадает имя исполняемого файла из `Info.plist`. `codesign --verify --strict --deep` проходит; `hdiutil verify` и пробное монтирование подтверждают, что DMG содержит корректный `.app`.
- iOS архив содержит `Payload/*.app`, настоящий Mach-O для устройства (не симулятор), верные bundle id, minimum OS, asset catalog. Имя отличает неподписанный IPA от готового подписанного.
- Для подписанного iPhone-пакета: профиль включает конкретный UDID, entitlement application-identifier соответствует сертификату и bundle ID, подпись валидна; тест на физическом iPhone после включения Developer Mode.
- На двух физических устройствах: первый запуск в авиарежиме, создать счётчик из шаблона, отметить и отменить, закрыть/открыть, изменить расписание, архивировать, открыть системный диалог экспорта, затем перенести JSON на другое устройство и подтвердить импорт. Не заявлять синхронизацию, если проверен только ручной обмен копиями.
- Приватность: не выдавать мост нативных функций внешним страницам, не принимать неподтверждённые команды из iframe. Не включать данные пользователей в исходники и артефакты CI.

## Ограничения выпуска

- Бесплатная Personal Team в Xcode: профиль истекает через 7 дней; повторный запуск/установка. Неподписанный IPA не запускается на обычном iPhone. [Apple Developer account overview](https://developer.apple.com/help/account/basics/about-your-developer-account), [Developer Mode](https://developer.apple.com/documentation/xcode/enabling-developer-mode-on-a-device?changes=___2).
- Для обычной доверенной установки Mac без предупреждений нужен сертификат Developer ID и нотариальное заверение Apple. Не отключать Gatekeeper глобально. [Нотариальное заверение](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution/), [изменения Sequoia](https://developer.apple.com/news/?id=saqachfa).
- GitHub `macos-15` — стандартный ARM64/M1 runner; минуты приватного репозитория ограничены тарифом. [GitHub](https://docs.github.com/en/actions/how-tos/write-workflows/choose-where-workflows-run/choose-the-runner-for-a-job).
- Создание `.github/workflows/apple-build.yml` через API требует отдельного разрешения Workflows:write; ручной запуск требует workflow на default branch. При запрете коннектора владелец может создать файл через веб-интерфейс и запустить Action. [Contents API](https://docs.github.com/en/rest/repos/contents), [manual dispatch](https://docs.github.com/en/actions/how-tos/manage-workflow-runs/manually-run-a-workflow).

## Проверка автоматической синхронизации через выбранную папку iCloud Drive

- Оба устройства должны использовать подходящую учётную запись iCloud и получить доступ к одной и той же папке через системный выбор. Выбор папки сам по себе не подтверждает отправку файлов в облако: локальный File Provider может синхронизировать их позднее. Срок доставки между устройствами не гарантируется.
- На iOS сохранять security-scoped URL как `.minimalBookmark` и восстанавливать через URL bookmark resolver. В macOS нужен sandbox entitlement `com.apple.security.files.bookmarks.app-scope`, создание/восстановление с `.withSecurityScope`. Сбалансировать start/stop access, при отзыве разрешения/устаревшем bookmark предложить повторный выбор. [Apple iOS](https://developer.apple.com/documentation/uikit/providing-access-to-directories), [Apple macOS](https://developer.apple.com/documentation/security/accessing-files-from-the-macos-app-sandbox).
- Проверять реальной парой устройств: создать разные привычки и отметки на обоих без сети, затем подключиться и открыть обе копии. После обмена обе истории должны содержать независимые изменения. Затем удалить отметку, повторно запустить синхронизацию и убедиться, что отложенная старая копия не вернула отметку. Не путать независимые изменения и одновременную правку одной записи; последняя регулируется точным правилом разрешения конфликта.
- Восстановление копии должно требовать подтверждения, не должно запускать скрытой замены всего локального журнала при подключении папки. Отзыв папки или временная недоступность не должны уничтожать локальную историю. Для проверки взять временную пустую/повреждённую папку, но никогда не менять настоящие данные пользователя.
- Операции с iCloud Drive координировать через `NSFileCoordinator` вне главного потока; это согласование локального доступа с File Provider, а не распределённая блокировка между устройствами. [Apple](https://developer.apple.com/documentation/Foundation/improving-performance-and-stability-when-accessing-the-file-system).
