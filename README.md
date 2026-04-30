# OPNsense sing-box installer (bsd-box)

Этот репозиторий содержит простой установщик `sing-box` для **OPNsense** (FreeBSD).

Установщик:

- получает список релизов `Vincent-Loeng/bsd-box`, предлагает выбрать версию
- скачивает бинарник **FreeBSD amd64** из выбранного релиза (`bsd-box-freebsd-amd64.xz`)
- устанавливает `sing-box` и интегрирует сервис в OPNsense

Источник бинарников: [`Vincent-Loeng/bsd-box` releases](https://github.com/Vincent-Loeng/bsd-box/releases)

## Быстрый старт (OPNsense)

Скопируй `install.sh` на OPNsense и запусти:

```sh
sh install.sh
```

Дальше выбери версию из списка (или введи тег вручную, например `v1.13.11-vincent`).

После установки:

```sh
service sing-box onestart
service sing-box status
```

## Что будет установлено

- **Бинарник**: `/usr/local/sbin/sing-box`
- **Конфиг**: `/usr/local/etc/sing-box/config.json`
  - если конфига нет, создаётся стартовый `config.json` и `config.json.sample`
- **Сервис rc.d**: `/usr/local/etc/rc.d/sing-box`
- **Автозапуск (OPNsense)**: `/conf/rc.conf.local`
  - добавляются:
    - `sing_box_enable="YES"`
    - `sing_box_config="/usr/local/etc/sing-box/config.json"`
  - если нужно, создаётся симлинк: `/etc/rc.conf.local -> /conf/rc.conf.local`
- **Провайдер сервиса для UI OPNsense**: `/usr/local/etc/inc/plugins.inc.d/singbox.inc`
  - позволяет управлять сервисом через **Diagnostics → Services**

PID-файл: `/var/run/sing-box.pid`

## Требования

Минимально нужно:

- `curl` **или** `fetch` (для загрузки)
- `jq` (для разбора JSON релизов GitHub)
- `xz` (для распаковки `.xz`)
- запуск **от root**

## Управление сервисом

Запуск/остановка/перезапуск:

```sh
service sing-box onestart
service sing-box onestop
service sing-box onerestart
```

Статус:

```sh
service sing-box status
```

Автозапуск включается установщиком через `/conf/rc.conf.local`.

## Настройка

Отредактируй конфиг:

`/usr/local/etc/sing-box/config.json`

Потом перезапусти сервис:

```sh
service sing-box onerestart
```

## Удаление

Если хочешь удалить установленное:

```sh
service sing-box onestop || true
rm -f /usr/local/sbin/sing-box
rm -f /usr/local/etc/rc.d/sing-box
rm -f /usr/local/etc/inc/plugins.inc.d/singbox.inc
rm -rf /usr/local/etc/sing-box
```

И вручную удали (если нужно) строки из `/conf/rc.conf.local`:

- `sing_box_enable=...`
- `sing_box_config=...`
