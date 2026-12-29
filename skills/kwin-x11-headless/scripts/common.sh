#!/bin/bash
# kwin-x11-headless 公共常量与状态文件定位，被同目录脚本 source。

set -euo pipefail

KWH_BASE=/var/lib/kwin-x11-headless
KWH_ACCOUNT_PREFIX=kwh_
KWH_NAME_RE='^[a-z0-9][a-z0-9_-]{0,19}$'

kwh_die() { printf 'kwin-x11-headless: %s\n' "$*" >&2; exit 1; }
kwh_log() { printf 'kwin-x11-headless: %s\n' "$*" >&2; }

# 环境名会拼进账号名、单元名、家目录与状态文件路径，凡接收名字的脚本都先过这道校验。
kwh_valid_name() {
  [[ ${1:-} =~ $KWH_NAME_RE ]]
}

kwh_check_name() {
  kwh_valid_name "${1:-}" || kwh_die "环境名只允许小写字母、数字、-、_，最长 20 字符：[${1:-}]"
}

# 宿主用户：sudo 调用时取 SUDO_UID，否则取当前 uid。
kwh_host_uid() {
  if [ -n "${KWH_HOST_UID:-}" ]; then printf '%s\n' "$KWH_HOST_UID"; return; fi
  if [ -n "${SUDO_UID:-}" ] && [ "$SUDO_UID" != 0 ]; then printf '%s\n' "$SUDO_UID"; return; fi
  id -u
}

kwh_host_gid() {
  if [ -n "${KWH_HOST_GID:-}" ]; then printf '%s\n' "$KWH_HOST_GID"; return; fi
  if [ -n "${SUDO_GID:-}" ] && [ "$SUDO_GID" != 0 ]; then printf '%s\n' "$SUDO_GID"; return; fi
  id -g
}

kwh_host_home() {
  getent passwd "$(kwh_host_uid)" | cut -d: -f6
}

kwh_state_file() {
  kwh_check_name "${1:-}"
  printf '%s\n' "$(kwh_host_home)/.cache/kwin-x11-headless/$1.env"
}

kwh_host_xauth() {
  kwh_check_name "${1:-}"
  printf '%s\n' "$(kwh_host_home)/.cache/kwin-x11-headless/$1.Xauthority"
}

# 状态文件在宿主用户可写的 ~/.cache 下，root 读取时绝不能 source 它：
# 只按白名单键解析，取值逐一校验字符集，路径、账号、单元名一律由环境名重新推导。
kwh_load_state() {
  local name=${1:-kwh} file line val
  kwh_check_name "$name"
  file=$(kwh_state_file "$name")
  [ -f "$file" ] && [ ! -L "$file" ] || kwh_die "找不到环境 $name 的状态文件（$file）"
  KWH_NAME=$name
  KWH_ACCOUNT="${KWH_ACCOUNT_PREFIX}${name}"
  KWH_UNIT="kwh-${name}.service"
  KWH_HOME="$KWH_BASE/$name/home"
  KWH_XAUTHORITY=$(kwh_host_xauth "$name")
  KWH_UID=
  KWH_GID=
  KWH_DISPLAY=
  KWH_DISPLAY_NUM=
  KWH_GEOMETRY=
  KWH_KWIN=
  while IFS= read -r line; do
    val=${line#*=}
    case "$line" in
      KWH_UID=*) if [[ $val =~ ^[0-9]{1,10}$ ]]; then KWH_UID=$val; fi ;;
      KWH_GID=*) if [[ $val =~ ^[0-9]{1,10}$ ]]; then KWH_GID=$val; fi ;;
      KWH_DISPLAY_NUM=*) if [[ $val =~ ^1[0-9][0-9]$ ]]; then KWH_DISPLAY_NUM=$val; fi ;;
      KWH_DISPLAY=*) if [[ $val =~ ^:[0-9]{2,4}$ ]]; then KWH_DISPLAY=$val; fi ;;
      KWH_GEOMETRY=*) if [[ $val =~ ^[0-9]{2,5}x[0-9]{2,5}$ ]]; then KWH_GEOMETRY=$val; fi ;;
      KWH_KWIN=*) if [[ $val =~ ^/[A-Za-z0-9._/@+-]+$ ]]; then KWH_KWIN=$val; fi ;;
    esac
  done <"$file"
  [ -n "$KWH_UID" ] || kwh_die "状态文件 $file 缺少有效 uid"
  [ -n "$KWH_DISPLAY_NUM" ] || kwh_die "状态文件 $file 缺少有效显示号"
  KWH_DISPLAY=${KWH_DISPLAY:-":$KWH_DISPLAY_NUM"}
}

# 任何要删除、改权限的路径都必须落在 KWH_BASE 之内，避免环境名或状态文件把路径带出去。
kwh_require_under_base() {
  local canon
  canon=$(readlink -m "$1")
  case "$canon" in
    "$KWH_BASE"/*) printf '%s\n' "$canon" ;;
    *) kwh_die "拒绝操作 $1：不在 $KWH_BASE 下" ;;
  esac
}

# 需要 root 的脚本在解析参数前调用：已是 root 直接返回，否则用已缓存的 sudo 凭据重入。
kwh_need_root() {
  if [ "$(id -u)" -eq 0 ]; then return; fi
  if sudo -n true 2>/dev/null; then exec sudo -n -- "$0" "$@"; fi
  kwh_die "需要 root 权限：请先在终端执行 sudo -v，然后重试"
}
