**Русский** | [English](README.en.md)

<p align="center">
  <img src="art/icon.png" width="220" alt="chistocloud">
</p>

<h1 align="center">chistocloud</h1>

<p align="center">
  <strong>Только музыка, без лишнего визуального шума.</strong><br>
  Нативный iOS5+ клиент soundcloak — альтернативного интерфейса soundcloud на <a href="https://maid.zone">maid.zone</a>.
</p>

Основано на **Overtone** от [sqmrak](https://github.com/sqmrak).

<!-- chisto-gallery:start -->
## Скриншоты

<table align="center">
  <tr>
    <td align="center" width="50%">
      <a href="art/screenshots/IMG_0045.PNG"><img src="art/screenshots/IMG_0045.PNG" width="260" alt="Поиск"></a><br>
      <strong>Поиск</strong>
    </td>
    <td align="center" width="50%">
      <a href="art/screenshots/IMG_0046.PNG"><img src="art/screenshots/IMG_0046.PNG" width="260" alt="Действия с треком"></a><br>
      <strong>Действия с треком</strong>
    </td>
  </tr>
  <tr>
    <td align="center" width="50%">
      <a href="art/screenshots/IMG_0047.PNG"><img src="art/screenshots/IMG_0047.PNG" width="260" alt="Загрузки"></a><br>
      <strong>Загрузки</strong>
    </td>
    <td align="center" width="50%">
      <a href="art/screenshots/IMG_0048.PNG"><img src="art/screenshots/IMG_0048.PNG" width="260" alt="Настройки"></a><br>
      <strong>Настройки</strong>
    </td>
  </tr>
</table>
<!-- chisto-gallery:end -->

## Установка

Добавьте репозиторий в **Cydia** → **Sources** → **Edit** → **Add**:

```text
https://checklist2012.github.io/cydia/
```

В [Releases](https://github.com/checklist2012/chistocloud/releases) также есть скомпилировнная .ipa

## О приложении

**chistocloud** — клиент soundcloak для старых iPhone и iPad на Objective-C и C. Рассчитан на **iOS 5, 6** (armv7) и **iOS 7, 8, 9** (armv7 и arm64).

Воспроизведение, поиск треков и плейлистов, очередь, повтор и офлайн-библиотека работают в гостевом режиме, без регистрации. Интерфейс на русском и английском: язык переключается в настройках.

Проект основан на Overtone — работе [@sqmrakdev](https://github.com/sqmrak).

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
