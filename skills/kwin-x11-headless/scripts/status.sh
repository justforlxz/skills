#!/bin/bash
# 检查临时桌面环境状态：单元、X 服务器、窗口管理器、DDE 单元、logind 会话。
set -euo pipefail
dir=$(cd "$(dirname "$0")" && pwd)
. "$dir/common.sh"

case " $* " in *" -h "* | *" --help "*) echo "用法: status.sh [NAME]"; exit 0 ;; esac
[ $# -le 1 ] || kwh_die "用法: status.sh [NAME]"
if [ "$(id -u)" -ne 0 ] && sudo -n true 2>/dev/null; then exec sudo -n -- "$0" "$@"; fi

name=kwh
[ $# -eq 1 ] && name=$1
kwh_load_state "$name"

fail_flag=0
pass() { printf 'PASS %s\n' "$1"; }
fail() {
  printf 'FAIL %s\n' "$1"
  fail_flag=1
}

if systemctl is-active --quiet "$KWH_UNIT"; then
  pass "单元 $KWH_UNIT 运行中"
else
  fail "单元 $KWH_UNIT 未运行"
fi

if [ -S "/tmp/.X11-unix/X$KWH_DISPLAY_NUM" ]; then
  pass "X 套接字 /tmp/.X11-unix/X$KWH_DISPLAY_NUM 存在"
else
  fail "X 套接字 /tmp/.X11-unix/X$KWH_DISPLAY_NUM 不存在"
fi

xenv=(DISPLAY="$KWH_DISPLAY" XAUTHORITY="$KWH_XAUTHORITY")
geo=$(env "${xenv[@]}" xdpyinfo 2>/dev/null | awk '/dimensions:/ { print $2; exit }' || true)
if [ "$geo" = "$KWH_GEOMETRY" ]; then
  pass "屏幕几何 $geo"
else
  fail "屏幕几何 $geo，期望 $KWH_GEOMETRY"
fi

wm_win=$(env "${xenv[@]}" xprop -root -notype _NET_SUPPORTING_WM_CHECK 2>/dev/null | sed -n 's/.*# //p' || true)
if [ -n "$wm_win" ]; then
  wm_name=$(env "${xenv[@]}" xprop -id "$wm_win" -notype _NET_WM_NAME 2>/dev/null | sed -n 's/.*= //p' || true)
  case "$wm_name" in
    *KWin*) pass "EWMH 窗口管理器 $wm_name" ;;
    *) fail "EWMH 窗口管理器不是 KWin：${wm_name:-（空）}" ;;
  esac
else
  fail "根窗口没有 _NET_SUPPORTING_WM_CHECK"
fi

kwin_pid=
for p in $(pgrep -u "$KWH_UID" 2>/dev/null || true); do
  cmd=$(tr '\0' ' ' <"/proc/$p/cmdline" 2>/dev/null || true)
  case "$cmd" in
    "$KWH_KWIN "*) kwin_pid=$p; break ;;
  esac
done
if [ -n "$kwin_pid" ]; then
  pass "kwin 进程 pid=$kwin_pid（$KWH_KWIN）"
else
  fail "账号 $KWH_ACCOUNT 下没有运行 $KWH_KWIN"
fi

if [ "$(id -u)" -eq 0 ]; then
  for u in dde-session-manager.service dde-shell@DDE.service dde-session@x11.service dde-session.target; do
    # 单元刚 READY 时仍可能被 Restart=always 拉起，给 5s 重试窗口再判定。
    for _ in $(seq 1 25); do
      runuser -u "$KWH_ACCOUNT" -- env XDG_RUNTIME_DIR="/run/user/$KWH_UID" \
        DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$KWH_UID/bus" \
        systemctl --user is-active --quiet "$u" 2>/dev/null && break
      sleep 0.2
    done
    if runuser -u "$KWH_ACCOUNT" -- env XDG_RUNTIME_DIR="/run/user/$KWH_UID" \
      DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$KWH_UID/bus" \
      systemctl --user is-active --quiet "$u" 2>/dev/null; then
      pass "DDE 单元 $u active"
    else
      fail "DDE 单元 $u 不是 active"
    fi
  done
else
  printf 'SKIP DDE 单元检查（需要 root：sudo %s %s）\n' "$0" "$name"
fi

session_id=
while read -r sid _; do
  [ -n "$sid" ] || continue
  if [ "$(loginctl show-session "$sid" -p User --value 2>/dev/null)" = "$KWH_UID" ] &&
    [ "$(loginctl show-session "$sid" -p Type --value 2>/dev/null)" = x11 ]; then
    session_id=$sid
    break
  fi
done < <(loginctl list-sessions --no-legend 2>/dev/null | awk '{ print $1 }')
if [ -n "$session_id" ]; then
  pass "logind 会话 $session_id（Type=x11）"
else
  fail "找不到账号 $KWH_ACCOUNT 的 x11 logind 会话"
fi

if [ "$fail_flag" = 0 ]; then
  printf 'RESULT: PASS\n'
else
  printf 'RESULT: FAIL\n'
  exit 1
fi
