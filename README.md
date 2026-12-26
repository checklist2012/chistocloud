<p align="center">
  <img src="art/icon.png" width="220" alt="chistocloud">
</p>

<h1 align="center">chistocloud</h1>

<p align="center">
  <strong>Только музыка, без лишнего визуального шума.</strong><br>
  Нативный клиент для прослушивания музыки через Soundcloak — фронтенд SoundCloud на <a href="https://maid.zone">maid.zone</a>.
</p>

<p align="center"><strong>Русский</strong> · <a href="README.en.md">English</a></p>

## Установка

Добавьте репозиторий в **Cydia** → **Sources** → **Edit** → **Add**:

```text
https://checklist2012.github.io/cydia/
```

Затем найдите **chistocloud** и нажмите «Install». Пакет содержит armv7 и arm64.

## О приложении

**chistocloud** — нативный плеер для старых iPhone и iPad на Objective-C и C. Рассчитан на **iOS 5, 6** (armv7) и **iOS 7, 8, 9** (armv7 и arm64).

Музыка идёт через Soundcloak. Воспроизведение, поиск треков и плейлистов, очередь, повтор и офлайн-библиотека работают в гостевом режиме, без регистрации. Интерфейс на русском и английском: язык переключается в настройках.

Проект основан на Overtone — работе [@sqmrakdev](https://github.com/sqmrak).

## Скриншоты

<table>
  <tr>
    <td width="50%"><img src="screenshots/01-search.png" width="260" alt="Поиск"><br><sub>Поиск: треки, люди и плейлисты</sub></td>
    <td width="50%"><img src="screenshots/02-player.png" width="260" alt="Плеер"><br><sub>Плеер: прогресс, перемотка, управление и очередь</sub></td>
  </tr>
  <tr>
    <td width="50%"><img src="screenshots/03-offline-saved.png" width="260" alt="Сохранено офлайн"><br><sub>Трек сохранён в офлайн-библиотеку</sub></td>
    <td width="50%"><img src="screenshots/04-downloads.png" width="260" alt="Загрузки"><br><sub>Загрузки в библиотеке</sub></td>
  </tr>
  <tr>
    <td width="50%"><img src="screenshots/05-settings.png" width="260" alt="Настройки"><br><sub>Настройки: язык, инстанс Soundcloak, результат загрузки</sub></td>
  </tr>
</table>

## Сборка из исходников

Универсальная сборка **armv7 + arm64** через [meow](https://github.com/sqmrak/meow):

```sh
OVERTONE_AUTO_INSTALL=0 ./build.sh          # собрать пакеты
OVERTONE_SSH_PASS=alpine ./build.sh          # собрать и установить .deb по SSH
```

Тесты C-ядра: `make -C tests test`.

## Авторство

- Иконка: иллюстрация **zer0h**, использована по принципу **fair use** для **некоммерческого** использования.
- Лицензия кода: GPL-3.0-only.
- Built with meow by sqmrak, https://github.com/sqmrak/meow
