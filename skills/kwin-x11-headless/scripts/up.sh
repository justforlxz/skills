#!/bin/bash
# 创建临时账号、写入 dde-session@x11 的 kwin override、启动 Xvnc + dde-session。
set -euo pipefail
dir=$(cd "$(dirname "$0")" && pwd)
. "$dir/common.sh"

usage() {
  cat <<'EOF'
用法: up.sh [选项]
  --name NAME        环境名，账号为 kwh_NAME（默认 kwh）
  --kwin PATH        待测 kwin_x11 可执行文件（默认 /usr/bin/kwin_x11）
  --geometry WxH     虚拟屏幕尺寸（默认 1280x800）
  --dpi N            设置 Xft.dpi
  --env KEY=VALUE    追加给 kwin 的环境变量，可重复
  --timeout SECONDS  等待会话就绪的秒数（默认 90）
  --dry-run          只打印计划，不改动系统
  -h, --help         显示帮助
EOF
}

case " $* " in *" -h "* | *" --help "*) usage; exit 0 ;; esac
case " $* " in *" --dry-run "*) ;; *) kwh_need_root "$@" ;; esac

name=kwh
kwin=/usr/bin/kwin_x11
geometry=1280x800
dpi=
timeout=90
dry_run=0
kwin_env=()

while [ $# -gt 0 ]; do
  case "$1" in
    --name) [ $# -ge 2 ] || kwh_die "--name 需要参数"; name=$2; shift 2 ;;
    --kwin) [ $# -ge 2 ] || kwh_die "--kwin 需要参数"; kwin=$2; shift 2 ;;
    --geometry) [ $# -ge 2 ] || kwh_die "--geometry 需要参数"; geometry=$2; shift 2 ;;
    --dpi) [ $# -ge 2 ] || kwh_die "--dpi 需要参数"; dpi=$2; shift 2 ;;
    --env) [ $# -ge 2 ] || kwh_die "--env 需要参数"; kwin_env+=("$2"); shift 2 ;;
    --timeout) [ $# -ge 2 ] || kwh_die "--timeout 需要参数"; timeout=$2; shift 2 ;;
    --dry-run) dry_run=1; shift ;;
    -h | --help) usage; exit 0 ;;
    *) kwh_die "未知参数 $1" ;;
  esac
done

kwh_check_name "$name"
[[ $geometry =~ ^[0-9]+x[0-9]+$ ]] || kwh_die "geometry 需形如 1280x800：$geometry"
[ -z "$dpi" ] || [[ $dpi =~ ^[0-9]+$ ]] || kwh_die "dpi 需为整数：$dpi"
[[ $timeout =~ ^[0-9]+$ ]] || kwh_die "timeout 需为整数：$timeout"
[ -x "$kwin" ] || kwh_die "待测 kwin 不存在或不可执行：$kwin"

acct="${KWH_ACCOUNT_PREFIX}${name}"
unit="kwh-${name}.service"
home="$KWH_BASE/$name/home"
state_file=$(kwh_state_file "$name")
host_xauth=$(kwh_host_xauth "$name")
agent_auth="$home/.Xauthority"
dropin="$home/.config/systemd/user/dde-session@x11.service.d/10-kwin-under-test.conf"

if getent passwd "$acct" >/dev/null; then
  kwh_die "账号 $acct 已存在；先运行 down.sh --name $name 清理"
fi
if [ -f "$state_file" ]; then
  kwh_die "环境 $name 已存在（$state_file）；先运行 down.sh --name $name 清理"
fi

display=
for n in $(seq 100 199); do
  [ -e "/tmp/.X11-unix/X$n" ] && continue
  [ -e "/tmp/.X$n-lock" ] && continue
  if ss -H -ltn 2>/dev/null | awk -v p=":$((5900 + n))" '$4 ~ p"$"' | grep -q .; then continue; fi
  display=$n
  break
done
[ -n "$display" ] || kwh_die "100–199 没有空闲的显示号"

if [ "$dry_run" = 1 ]; then
  cat <<EOF
环境名     : $name
账号       : $acct
单元       : $unit
家目录     : $home
显示号     : :$display（RFB 端口 $((5900 + display))）
待测 kwin  : $kwin
几何       : $geometry
drop-in    : $dropin
宿主可读 Xauthority: $host_xauth
状态文件   : $state_file
EOF
  exit 0
fi

host_uid=$(kwh_host_uid)
host_gid=$(kwh_host_gid)

install -d -m 0711 "$KWH_BASE"
useradd -M --user-group \
  --home-dir "$home" \
  --shell /bin/bash \
  --comment "kwin-x11-headless $name" \
  --password '!' \
  -- "$acct"
uid=$(id -u "$acct")
gid=$(id -g "$acct")
install -d -m 0700 -o "$uid" -g "$gid" "$home"

for d in .config .config/systemd .config/systemd/user \
  .config/systemd/user/dde-session@x11.service.d .config/autostart; do
  install -d -m 0700 -o "$uid" -g "$gid" "$home/$d"
done

for masked in dde-lock.service dde-quick-login@x11.service dde-blackwidget.service \
  podman-auto-update.service podman-auto-update.timer podman-restart.service \
  podman-clean-transient.service udcp-wizzard.service udcp-session.service udcp-vnc.service \
  dde-polkit-agent.service; do
  ln -sfn /dev/null "$home/.config/systemd/user/$masked"
  chown -h "$uid:$gid" "$home/.config/systemd/user/$masked"
done

for hidden in udcp-wizzard-exec.desktop udcp-session-exec.desktop udcp-vnc-exec.desktop; do
  entry="$home/.config/autostart/$hidden"
  printf '# kwin-x11-headless\n[Desktop Entry]\nType=Application\nName=%s\nHidden=true\n' "${hidden%.desktop}" >"$entry"
  chown "$uid:$gid" "$entry"
  chmod 644 "$entry"
done

{
  printf '# kwin-x11-headless (%s)\n' "$name"
  printf '[Service]\n'
  printf 'ExecStart=\n'
  printf 'ExecStart=%s --replace\n' "$kwin"
  for item in ${kwin_env[@]+"${kwin_env[@]}"}; do
    printf 'Environment="%s"\n' "$item"
  done
} >"$dropin"
chown "$uid:$gid" "$dropin"
chmod 644 "$dropin"

cookie=$(mcookie)
: >"$agent_auth"
xauth -f "$agent_auth" add ":$display" MIT-MAGIC-COOKIE-1 "$cookie"
chown "$uid:$gid" "$agent_auth"
chmod 600 "$agent_auth"
install -d -m 0700 -o "$host_uid" -g "$host_gid" "$(dirname "$host_xauth")"
install -m 0600 -o "$host_uid" -g "$host_gid" "$agent_auth" "$host_xauth"

session_script="$KWH_BASE/$name/session.sh"
install -m 0755 -o root -g root "$dir/session.sh" "$session_script"

umask 077
{
  printf 'KWH_NAME=%q\n' "$name"
  printf 'KWH_ACCOUNT=%q\n' "$acct"
  printf 'KWH_UID=%q\n' "$uid"
  printf 'KWH_GID=%q\n' "$gid"
  printf 'KWH_HOME=%q\n' "$home"
  printf 'KWH_UNIT=%q\n' "$unit"
  printf 'KWH_DISPLAY=%q\n' ":$display"
  printf 'KWH_DISPLAY_NUM=%q\n' "$display"
  printf 'KWH_GEOMETRY=%q\n' "$geometry"
  printf 'KWH_DPI=%q\n' "$dpi"
  printf 'KWH_KWIN=%q\n' "$kwin"
  printf 'KWH_XAUTHORITY=%q\n' "$host_xauth"
  printf 'KWH_AGENT_XAUTHORITY=%q\n' "$agent_auth"
  printf 'KWH_DBUS=%q\n' "unix:path=/run/user/$uid/bus"
  printf 'KWH_HOST_UID=%q\n' "$host_uid"
  printf 'KWH_HOST_GID=%q\n' "$host_gid"
} >"$state_file"
chown "$host_uid:$host_gid" "$state_file"
chmod 600 "$state_file"

systemd-run \
  --unit="$unit" \
  --description="kwin-x11-headless ($name)" \
  --quiet --collect --no-block \
  --property=Type=simple \
  --property=User="$acct" \
  --property=Group="$gid" \
  --property=PAMName=runuser-l \
  --property=KillMode=control-group \
  --property=TimeoutStopSec=15s \
  --property=SendSIGKILL=yes \
  --property=WorkingDirectory="$home" \
  --setenv=HOME="$home" \
  --setenv=USER="$acct" \
  --setenv=LOGNAME="$acct" \
  --setenv=XDG_RUNTIME_DIR="/run/user/$uid" \
  --setenv=DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$uid/bus" \
  --setenv=DISPLAY=":$display" \
  --setenv=XAUTHORITY="$agent_auth" \
  --setenv=XDG_SESSION_TYPE=x11 \
  --setenv=XDG_SESSION_CLASS=user \
  --setenv=XDG_CURRENT_DESKTOP=Deepin \
  --setenv=DESKTOP_SESSION=deepin \
  --setenv=QT_QPA_PLATFORM=xcb \
  --setenv=GDK_BACKEND=x11 \
  --setenv=SDL_VIDEODRIVER=x11 \
  --setenv=KWH_NAME="$name" \
  --setenv=KWH_DISPLAY_NUM="$display" \
  --setenv=KWH_GEOMETRY="$geometry" \
  --setenv=KWH_DPI="$dpi" \
  --setenv=KWH_RFB_PORT="$((5900 + display))" \
  "$session_script"

kwh_log "等待会话就绪（显示 :$display，最长 ${timeout}s）…"
ready=0
deadline=$(($(date +%s) + timeout))
while [ "$(date +%s)" -lt "$deadline" ]; do
  if ! systemctl is-active --quiet "$unit"; then break; fi
  wm_win=$(DISPLAY=":$display" XAUTHORITY="$host_xauth" xprop -root -notype _NET_SUPPORTING_WM_CHECK 2>/dev/null | sed -n 's/.*# //p' || true)
  wm_name=$(DISPLAY=":$display" XAUTHORITY="$host_xauth" xprop -id "${wm_win:-0}" -notype _NET_WM_NAME 2>/dev/null | sed -n 's/.*= //p' || true)
  case "$wm_name" in
    *KWin*)
      if runuser -u "$acct" -- env XDG_RUNTIME_DIR="/run/user/$uid" \
        systemctl --user is-active --quiet dde-session-manager.service dde-shell@DDE.service \
        dde-session@x11.service dde-session.target 2>/dev/null; then
        ready=1
        break
      fi
      ;;
  esac
  sleep 0.5
done

if [ "$ready" != 1 ]; then
  kwh_log "会话未在 ${timeout}s 内就绪，journalctl -u $unit 最后 20 行："
  journalctl -u "$unit" -n 20 --no-pager >&2 || true
  kwh_die "启动失败；运行 down.sh --name $name 清理"
fi

printf 'READY %s\n' "$name"
printf 'eval "$(%s/env.sh %s)"\n' "$dir" "$name"
