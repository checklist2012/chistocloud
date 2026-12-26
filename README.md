<p align="center">
  <img src="art/chistocloud-icon.png" width="220" alt="chistocloud">
</p>

<h1 align="center">chistocloud</h1>

<p align="center">
  <strong>Текстовый клиент для прослушивания музыки через Soundcloak — фронтенд SoundCloud на maid.zone.</strong><br>
  Никаких обложек, аватарок, волновых форм и визуального шума. Только музыка, поиск, очередь и офлайн-библиотека.
</p>

<p align="center"><strong>Русский</strong> · <a href="README.en.md">English</a></p>

## О приложении

**chistocloud** — нативный клиент для старых iPhone и iPad (iOS 5 и новее) с текстовым интерфейсом на Objective-C и C.
Музыка берётся через **Soundcloak** — открытый фронтенд SoundCloud, доступный на **maid.zone**. Гостевой режим работает без аккаунта и пароля.

Интерфейс доступен на **русском и английском**; язык переключается в настройках приложения без перезапуска.

Проект основан на **Overtone** — клиенте от **[@sqmrakdev](https://github.com/sqmrak)**. Идея текстового минимализма и звукоцентричного интерфейса вдохновлена **[@sqmrakdev](https://github.com/sqmrak)** и **maid.zone**.

## Возможности

- Поиск треков, артистов и плейлистов, просмотр публичных плейлистов и ленты.
- Очередь, перемешивание, повтор (выкл. / один / все), фоновое воспроизведение и управление с экрана блокировки.
- Офлайн-библиотека: треки и плейлисты сохраняются и продолжают загружаться при выключенном экране.
- Два языка: русский и английский, переключение в настройках.
- Универсальная сборка **armv7 + arm64** через [meow](https://github.com/sqmrak/meow): `chistocloud-v*.ipa` и `chistocloud-v*.deb` для джейлбрейкнутых устройств.

## Сборка и установка

На macOS с установленным `meow`, SDK и статическим OpenSSL для обеих архитектур:

```sh
OVERTONE_AUTO_INSTALL=0 ./build.sh          # только собрать IPA и DEB
OVERTONE_SSH_PASS=alpine ./build.sh          # собрать и установить .deb по SSH через iproxy
```

Готовые пакеты: [Releases](https://github.com/checklist2012/chistocloud/releases/latest).
Тесты C-ядра: `make -C tests test`.

## Авторство и лицензия

- Иконка приложения: иллюстрация **zer0h**, использована по принципу **fair use** для **некоммерческого** использования.
- Код: GPL-3.0-only, основан на Overtone (**[@sqmrakdev](https://github.com/sqmrak)**).
- Вдохновение: [@sqmrakdev](https://github.com/sqmrak) и [maid.zone](https://maid.zone).
- Built with meow by sqmrak, https://github.com/sqmrak/meow
