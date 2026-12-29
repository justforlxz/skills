#!/bin/bash
# 由 kwh-*.service 以临时账号身份运行：拉起用户总线、Xvnc 与 dde-session。
set -euo pipefail

: "${KWH_DISPLAY_NUM:?KWH_DISPLAY_NUM 未设置}"
: "${KWH_GEOMETRY:?KWH_GEOMETRY 未设置}"
: "${KWH_RFB_PORT:?KWH_RFB_PORT 未设置}"
: "${XAUTHORITY:?XAUTHORITY 未设置}"
: "${XDG_RUNTIME_DIR:?XDG_RUNTIME_DIR 未设置}"

log() { printf 'kwin-x11-headless session: %s\n' "$*" >&2; }

bus_started=0
for _ in $(seq 1 150); do
  if systemctl --user start dbus.socket 2>/dev/null; then bus_started=1; break; fi
  sleep 0.2
done
[ "$bus_started" = 1 ] || { log "dbus.socket 启动超时"; exit 1; }

for _ in $(seq 1 150); do
  [ -S "$XDG_RUNTIME_DIR/bus" ] && break
  sleep 0.2
done
[ -S "$XDG_RUNTIME_DIR/bus" ] || { log "会话总线 $XDG_RUNTIME_DIR/bus 未出现"; exit 1; }

dbus-update-activation-environment --systemd \
  HOME USER LOGNAME XDG_RUNTIME_DIR DBUS_SESSION_BUS_ADDRESS DISPLAY XAUTHORITY \
  XDG_SESSION_TYPE XDG_SESSION_CLASS XDG_CURRENT_DESKTOP DESKTOP_SESSION \
  QT_QPA_PLATFORM GDK_BACKEND SDL_VIDEODRIVER 2>/dev/null || true

xvnc_log="$HOME/xvnc.log"
Xvnc ":$KWH_DISPLAY_NUM" \
  -geometry "$KWH_GEOMETRY" \
  -depth 24 \
  -auth "$XAUTHORITY" \
  -nolisten tcp \
  -noreset \
  -interface 127.0.0.1 \
  -localhost yes \
  -rfbport "$KWH_RFB_PORT" \
  -SecurityTypes None \
  -AlwaysShared=1 \
  -DisconnectClients=0 \
  -AcceptCutText=0 \
  -SendCutText=0 \
  -AcceptSetDesktopSize=0 \
  -AllowOverride= \
  ${KWH_DPI:+-dpi "$KWH_DPI"} \
  >>"$xvnc_log" 2>&1 &
xvnc_pid=$!

ready=0
for _ in $(seq 1 100); do
  if ! kill -0 "$xvnc_pid" 2>/dev/null; then
    log "Xvnc 提前退出，见 $xvnc_log"
    tail -n 20 "$xvnc_log" >&2 || true
    exit 1
  fi
  if xdpyinfo -display ":$KWH_DISPLAY_NUM" >/dev/null 2>&1; then ready=1; break; fi
  sleep 0.2
done
[ "$ready" = 1 ] || { log "X 服务器 20s 内未就绪，见 $xvnc_log"; exit 1; }

if [ -n "${KWH_DPI:-}" ]; then
  printf 'Xft.dpi:\t%s\n' "$KWH_DPI" | xrdb -merge
fi

log "启动 dde-session（显示 :$KWH_DISPLAY_NUM，几何 $KWH_GEOMETRY）"
exec /usr/bin/dde-session
