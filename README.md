<p align="center">
  <img src="art/icon.png" width="220" alt="chistocloud">
</p>

<h1 align="center">chistocloud</h1>

<p align="center">
  <strong>Нативный клиент для прослушивания музыки через Soundcloak — фронтенд SoundCloud на <a href="https://maid.zone">maid.zone</a>.</strong><br>
  Работает на iPhone и iPad с iOS 5 и новее, в гостевом режиме без аккаунта.
</p>

<p align="center"><strong>Русский</strong> · <a href="README.en.md">English</a></p>

## О приложении

**chistocloud** — нативный плеер для старых iPhone и iPad на Objective-C и C. Он рассчитан на **iOS 5, 6** (устройства armv7) и **iOS 7, 8, 9** (armv7 и arm64); универсальный пакет содержит обе архитектуры.

Музыка идёт через Soundcloak — фронтенд SoundCloud на [maid.zone](https://maid.zone). Воспроизведение, поиск треков и плейлистов, очередь, повтор и офлайн-библиотека работают в гостевом режиме, без регистрации.

Интерфейс на русском и английском: язык переключается в настройках приложения.

Проект основан на Overtone — работе [@sqmrakdev](https://github.com/sqmrak).

## Сборка

Универсальная сборка **armv7 + arm64** через [meow](https://github.com/sqmrak/meow) даёт `chistocloud-v*.ipa` и `chistocloud-v*.deb`:

```sh
OVERTONE_AUTO_INSTALL=0 ./build.sh          # собрать пакеты
OVERTONE_SSH_PASS=alpine ./build.sh          # собрать и установить .deb по SSH
```

Готовые пакеты: [Releases](https://github.com/checklist2012/chistocloud/releases/latest). Тесты C-ядра: `make -C tests test`.

## Авторство

- Иконка: иллюстрация **zer0h**, использована по принципу **fair use** для **некоммерческого** использования.
- Лицензия кода: GPL-3.0-only.
- Built with meow by sqmrak, https://github.com/sqmrak/meow
