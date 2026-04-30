#!/bin/bash
set -eu

if [ -z "${BASH_VERSION:-}" ]; then
  if command -v bash >/dev/null 2>&1; then
    exec bash "$0" "$@"
  fi
fi

print_banner() {
  cat <<'EOF'
   ____  _____  _   _                         
  / __ \|  __ \| \ | |                        
 | |  | | |__) |  \| |___  ___ _ __  ___  ___ 
 | |  | |  ___/| . ` / __|/ _ \ '_ \/ __|/ _ \
 | |__| | |    | |\  \__ \  __/ | | \__ \  __/
  \____/|_|    |_| \_|___/\___|_| |_|___/\___|                     
  ___ _ _ __   __ _  | |__   _____  __        
 / __| | '_ \ / _` | | '_ \ / _ \ \/ /        
 \__ \ | | | | (_| | | |_) | (_) >  <         
 |___/_|_| |_|\__, | |_.__/ \___/_/\_\        
               __/ |                          
              |___/                           
EOF
  echo
}

need_cmd() {
  command -v "$1" >/dev/null 2>&1
}

die() {
  echo "Ошибка: $*" >&2
  exit 1
}

need_root() {
  [ "$(id -u)" -eq 0 ] || die "запусти от root (sudo sh $0)"
}

debug() {
  if [ "${DEBUG:-0}" = "1" ]; then
    echo "DEBUG: $*" >&2
  fi
}

http_get() {
  # prints response body to stdout
  url="$1"
  curl_ipv4_flag=""
  if [ "${FORCE_IPV4:-0}" = "1" ]; then
    curl_ipv4_flag="-4"
  fi

  if need_cmd curl; then
    debug "using curl ($({ command -v curl || true; } 2>/dev/null))"
    debug "request url: $url"
    # Держим максимально простой curl, как в твоём рабочем примере
    # (лишние флаги/парсинг HTTP-кода убраны — на некоторых сборках curl это может мешать)
    curl -sS \
      --connect-timeout 10 \
      --max-time 30 \
      -H "User-Agent: opnsense-sing-box-installer" \
      $curl_ipv4_flag \
      "$url"
  elif need_cmd fetch; then
    debug "using fetch ($({ command -v fetch || true; } 2>/dev/null))"
    debug "request url: $url"
    # fetch не даёт удобного HTTP-кода; просто пробуем с таймаутом
    fetch -T 30 -qo - "$url"
  else
    echo "Ошибка: нужен curl или fetch для загрузки данных." >&2
    exit 1
  fi
}

list_versions() {
  # Prints tag names, one per line
  # Один запрос к API; показываем только последние N релизов
  max_versions="${MAX_VERSIONS:-15}"
  echo "Получаю список релизов с GitHub (последние: ${max_versions})..." >&2
  debug "FORCE_IPV4=${FORCE_IPV4:-0} MAX_VERSIONS=$max_versions"

  json="$(http_get "https://api.github.com/repos/Vincent-Loeng/bsd-box/releases?per_page=${max_versions}")"
  if [ -z "${json}" ]; then
    echo "Не удалось получить ответ от GitHub API." >&2
    echo "Подсказка: попробуй FORCE_IPV4=1 или проверь DNS/шлюз." >&2
    exit 1
  fi

  if need_cmd jq; then
    printf "%s" "$json" | jq -r '.[].tag_name' | awk -v n="$max_versions" 'NR<=n{print}'
  else
    echo "Ошибка: не найден jq. Установи jq или добавь его в базовую систему." >&2
    echo "Проверка: jq -r '.[].tag_name' < releases.json" >&2
    exit 1
  fi
}

download_and_install_opnsense_amd64() {
  tag="$1"
  prefix="${PREFIX:-/usr/local}"
  sbin="${prefix}/sbin"
  asset="bsd-box-freebsd-amd64.xz"
  url="https://github.com/Vincent-Loeng/bsd-box/releases/download/${tag}/${asset}"

  need_root
  need_cmd xz || die "не найден xz (нужен для распаковки .xz)"

  tmp="$(mktemp -t bsd-box-bin.XXXXXX)" || die "mktemp"
  trap 'rm -f "${tmp}" "${tmp}.xz"' EXIT INT TERM

  echo "Загрузка: ${url}" >&2
  if need_cmd fetch; then
    fetch -qRo "${tmp}.xz" "${url}" || die "загрузка не удалась"
  elif need_cmd curl; then
    curl -fsSL --connect-timeout 10 --max-time 300 -o "${tmp}.xz" "${url}" || die "загрузка не удалась"
  else
    die "нужен curl или fetch"
  fi

  xz -d -c "${tmp}.xz" >"${tmp}" || die "распаковка xz не удалась"
  rm -f "${tmp}.xz"

  chmod 0555 "${tmp}"
  mkdir -p "${sbin}"
  install -C -o root -g wheel -m 0555 "${tmp}" "${sbin}/sing-box" || die "install sing-box"

  rm -f "${tmp}"
  trap - EXIT INT TERM

  echo "Бинарник установлен: ${sbin}/sing-box" >&2
  "${sbin}/sing-box" version || true
}

write_rc_d() {
  prefix="${PREFIX:-/usr/local}"
  sbin="${prefix}/sbin"
  etcdir="${prefix}/etc/sing-box"
  rcscript="${prefix}/etc/rc.d/sing-box"
  rundir="/var/run"
  pidfile="${rundir}/sing-box.pid"

  mkdir -p "$(dirname "${rcscript}")"
  cat >"${rcscript}" <<EOF
#!/bin/sh
#
# PROVIDE: sing-box
# REQUIRE: NETWORKING
# KEYWORD: shutdown
#
# В /conf/rc.conf.local (OPNsense) или /etc/rc.conf:
#   sing_box_enable="YES"
#   sing_box_config="${etcdir}/config.json"
# Опционально:
#   sing_box_extra_flags=""   # доп. аргументы к sing-box run
#

. /etc/rc.subr

name=sing_box
rcvar=sing_box_enable

load_rc_config \$name

: \${sing_box_enable:="NO"}
: \${sing_box_config:="${etcdir}/config.json"}
: \${sing_box_extra_flags:=""}

command="/usr/sbin/daemon"
pidfile="${pidfile}"
procname="${sbin}/sing-box"

start_precmd=sing_box_precmd

sing_box_precmd()
{
  if [ ! -f "\${sing_box_config}" ]; then
    warn "нет конфига \${sing_box_config}"
    return 1
  fi
  mkdir -p "\$(dirname "\${pidfile}")" 2>/dev/null || true
  mkdir -p /tmp/sing-box 2>/dev/null || true
}

command_args="-c -f -p \${pidfile} ${sbin}/sing-box run -c \${sing_box_config} \${sing_box_extra_flags}"

run_rc_command "\$1"
EOF
  chmod 0555 "${rcscript}"
  echo "Скрипт rc.d установлен: ${rcscript}" >&2
}

ensure_etc_layout() {
  prefix="${PREFIX:-/usr/local}"
  etcdir="${prefix}/etc/sing-box"
  mkdir -p "${etcdir}"

  if [ ! -f "${etcdir}/config.json" ]; then
    cat >"${etcdir}/config.json.sample" <<'SAMPLE_EOF'
{
  "log": { "level": "info" },
  "inbounds": [],
  "outbounds": []
}
SAMPLE_EOF
    cp -n "${etcdir}/config.json.sample" "${etcdir}/config.json" 2>/dev/null || true
    echo "Создан стартовый конфиг: ${etcdir}/config.json (и sample рядом)." >&2
  fi
}

ensure_opnsense_rc_conf_link() {
  [ -d /conf ] || return 0
  if [ ! -e /etc/rc.conf.local ]; then
    ln -s /conf/rc.conf.local /etc/rc.conf.local
    echo "Создан симлинк: /etc/rc.conf.local -> /conf/rc.conf.local" >&2
  fi
}

enable_on_opnsense() {
  prefix="${PREFIX:-/usr/local}"
  etcdir="${prefix}/etc/sing-box"
  rcfile="/conf/rc.conf.local"
  [ -d /conf ] || return 0

  if command -v sysrc >/dev/null 2>&1; then
    sysrc -f "${rcfile}" sing_box_enable="YES" >/dev/null || true
    sysrc -f "${rcfile}" sing_box_config="${etcdir}/config.json" >/dev/null || true
  else
    touch "${rcfile}"
    grep -q '^sing_box_enable=' "${rcfile}" 2>/dev/null || echo 'sing_box_enable="YES"' >>"${rcfile}"
    grep -q '^sing_box_config=' "${rcfile}" 2>/dev/null || echo "sing_box_config=\"${etcdir}/config.json\"" >>"${rcfile}"
  fi

  echo "Включено в автозапуске: ${rcfile}" >&2
}

install_opnsense_service_provider() {
  # Появление сервиса в UI OPNsense (Diagnostics -> Services)
  target_dir="/usr/local/etc/inc/plugins.inc.d"
  target="${target_dir}/singbox.inc"
  [ -d "${target_dir}" ] || return 0

  cat >"${target}" <<'EOF'
<?php

/* Local service provider for sing-box (custom install). */

function singbox_services()
{
    if (file_exists("/usr/local/etc/rc.d/sing-box") === false) {
        return [];
    }

    $pconfig = [];
    $pconfig["description"] = gettext("sing-box");
    $pconfig["name"] = "sing-box";
    $pconfig["pidfile"] = "/var/run/sing-box.pid";

    /* Use rc(8) for lifecycle management */
    $pconfig["mwexec"]["start"] = ["/usr/sbin/service sing-box onestart"];
    $pconfig["mwexec"]["stop"] = ["/usr/sbin/service sing-box onestop"];
    $pconfig["mwexec"]["restart"] = ["/usr/sbin/service sing-box onerestart"];

    return [$pconfig];
}
EOF
  chmod 0644 "${target}"
  echo "Добавлен провайдер сервиса OPNsense: ${target}" >&2
}

prompt_select_version() {
  tags="$(list_versions || true)"
  if [ -z "${tags}" ]; then
    echo "Не удалось получить список релизов с GitHub." >&2
    echo "Проверь сеть/доступ к api.github.com и попробуй снова." >&2
    exit 1
  fi

  echo "Доступные версии (релизы) из репозитория Vincent-Loeng/bsd-box:" >&2
  echo >&2

  i=1
  while IFS= read -r t; do
    printf "  %2d) %s\n" "$i" "$t" >&2
    i=$((i + 1))
  done <<EOF
$tags
EOF

  echo >&2

  tags_list="$(printf "%s\n" "$tags")"
  total="$(printf "%s\n" "$tags_list" | awk 'END{print NR}')"

  while :; do
    printf "Какую версию установить? (1-%s или укажи тег вручную): " "$total" >&2
    IFS= read -r choice
    [ -n "${choice}" ] || continue

    case "$choice" in
      *[!0-9]*)
        printf "%s\n" "$choice"
        return 0
        ;;
      *)
        if [ "$choice" -ge 1 ] 2>/dev/null && [ "$choice" -le "$total" ] 2>/dev/null; then
          printf "%s\n" "$tags_list" | awk -v n="$choice" 'NR==n{print; exit}'
          return 0
        fi
        ;;
    esac

    echo "Неверный выбор. Попробуй ещё раз." >&2
  done
}

main() {
  print_banner
  selected_tag="$(prompt_select_version)"

  echo >&2
  echo "Выбрана версия: $selected_tag" >&2
  echo >&2

  download_and_install_opnsense_amd64 "$selected_tag"

  ensure_etc_layout
  write_rc_d
  ensure_opnsense_rc_conf_link
  enable_on_opnsense
  install_opnsense_service_provider

  echo >&2
  echo "Готово. Можно запускать: service sing-box onestart" >&2
}

main "$@"
