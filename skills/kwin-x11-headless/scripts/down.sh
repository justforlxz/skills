#!/bin/bash
# 停止并清理临时桌面环境：停单元、杀残留进程、删账号与家目录。
set -euo pipefail
dir=$(cd "$(dirname "$0")" && pwd)
. "$dir/common.sh"

usage() {
  cat <<'EOF'
用法: down.sh [选项]
  --name NAME   环境名（默认 kwh）
  --keep        保留家目录与状态文件，便于排查
  -h, --help    显示帮助
EOF
}

case " $* " in *" -h "* | *" --help "*) usage; exit 0 ;; esac
kwh_need_root "$@"

name=kwh
keep=0
while [ $# -gt 0 ]; do
  case "$1" in
    --name) [ $# -ge 2 ] || kwh_die "--name 需要参数"; name=$2; shift 2 ;;
    --keep) keep=1; shift ;;
    -h | --help) usage; exit 0 ;;
    *) kwh_die "未知参数 $1" ;;
  esac
done
kwh_check_name "$name"

acct="${KWH_ACCOUNT_PREFIX}${name}"
unit="kwh-${name}.service"
home="$KWH_BASE/$name/home"
state_file=$(kwh_state_file "$name")
host_xauth=$(kwh_host_xauth "$name")
display=
uid=

if [ -f "$state_file" ]; then
  kwh_load_state "$name"
  acct=$KWH_ACCOUNT
  unit=$KWH_UNIT
  home=$KWH_HOME
  display=$KWH_DISPLAY_NUM
  uid=$KWH_UID
fi
if [ -z "$uid" ] && getent passwd "$acct" >/dev/null; then uid=$(id -u "$acct"); fi
case "$uid" in '' | *[!0-9]*) kwh_die "uid 不是数字：$uid" ;; esac
case "$display" in '' | [1-9][0-9][0-9]) ;; *) kwh_die "显示号越界：$display" ;; esac
kwh_require_under_base "$home" >/dev/null
target=$(kwh_require_under_base "$KWH_BASE/$name")

systemctl stop "$unit" 2>/dev/null || true
for _ in $(seq 1 100); do systemctl is-active --quiet "$unit" || break; sleep 0.2; done

if [ -n "$uid" ]; then
  pkill -TERM -u "$uid" 2>/dev/null || true
  sleep 1
  systemctl stop "user@$uid.service" 2>/dev/null || true
  pkill -KILL -u "$uid" 2>/dev/null || true
  for _ in $(seq 1 50); do pgrep -u "$uid" >/dev/null 2>&1 || break; sleep 0.2; done
fi

if [ -n "$display" ]; then
  for f in "/tmp/.X11-unix/X$display" "/tmp/.X$display-lock"; do
    if [ -e "$f" ] && [ -n "$uid" ] && [ "$(stat -c %u "$f" 2>/dev/null || echo x)" = "$uid" ]; then rm -f "$f"; fi
  done
fi

if getent passwd "$acct" >/dev/null; then
  userdel "$acct" 2>/dev/null || kwh_log "userdel $acct 失败"
fi
if getent group "$acct" >/dev/null; then groupdel "$acct" 2>/dev/null || true; fi

if [ "$keep" = 1 ]; then
  kwh_log "保留家目录 $home 与状态文件 $state_file"
else
  rm -rf "$target"
  rm -f "$state_file" "$host_xauth"
  rmdir "$KWH_BASE" 2>/dev/null || true
fi

if [ -n "$uid" ] && pgrep -u "$uid" >/dev/null 2>&1; then
  kwh_die "账号 uid $uid 仍有残留进程"
fi
printf 'DOWN %s\n' "$name"
