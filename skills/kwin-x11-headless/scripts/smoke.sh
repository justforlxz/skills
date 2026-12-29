#!/bin/bash
# 在临时桌面环境里做一次 kwin 基本功能冒烟：窗口管理、缩放、激活、工作区切换。
set -euo pipefail
dir=$(cd "$(dirname "$0")" && pwd)
. "$dir/common.sh"

case " $* " in *" -h "* | *" --help "*) echo "用法: smoke.sh [NAME]"; exit 0 ;; esac
[ $# -le 1 ] || kwh_die "用法: smoke.sh [NAME]"
name=kwh
[ $# -eq 1 ] && name=$1
kwh_load_state "$name"

export DISPLAY="$KWH_DISPLAY"
export XAUTHORITY="$KWH_XAUTHORITY"

fail_flag=0
pass() { printf 'PASS %s\n' "$1"; }
fail() {
  printf 'FAIL %s\n' "$1"
  fail_flag=1
}

wm_win=$(xprop -root -notype _NET_SUPPORTING_WM_CHECK 2>/dev/null | sed -n 's/.*# //p' || true)
if [ -n "$wm_win" ]; then
  wm_name=$(xprop -id "$wm_win" -notype _NET_WM_NAME 2>/dev/null | sed -n 's/.*= //p' || true)
  case "$wm_name" in
    *KWin*) pass "EWMH 窗口管理器 $wm_name" ;;
    *) fail "EWMH 窗口管理器不是 KWin：${wm_name:-（空）}" ;;
  esac
else
  fail "根窗口没有 _NET_SUPPORTING_WM_CHECK"
fi

xmessage -name kwh-smoke -title kwh-smoke -geometry 200x120+40+40 'kwh-smoke' >/dev/null 2>&1 &
client_pid=$!
trap 'kill "$client_pid" 2>/dev/null || true' EXIT

win=
for _ in $(seq 1 50); do
  win=$(xdotool search --onlyvisible --classname '^kwh-smoke$' 2>/dev/null | head -1 || true)
  [ -n "$win" ] && break
  sleep 0.2
done
if [ -z "$win" ]; then
  fail "测试窗口未出现"
  printf 'RESULT: FAIL\n'
  exit 1
fi
pass "测试窗口已映射（window $win）"

in_list=0
for id in $(xprop -root _NET_CLIENT_LIST 2>/dev/null | sed 's/.*# //' | tr ',' ' '); do
  if [ "$((id))" -eq "$win" ] 2>/dev/null; then in_list=1; fi
done
if [ "$in_list" = 1 ]; then pass "窗口在 _NET_CLIENT_LIST 中"; else fail "窗口未进入 _NET_CLIENT_LIST"; fi

xdotool windowsize "$win" 320 240
size=
for _ in $(seq 1 25); do
  size=$(xwininfo -id "$win" 2>/dev/null | awk '/Width:/ { w=$2 } /Height:/ { h=$2 } END { if (w && h) print w"x"h }' || true)
  [ "$size" = "320x240" ] && break
  sleep 0.2
done
if [ "$size" = "320x240" ]; then pass "窗口缩放 $size"; else fail "窗口缩放结果 $size，期望 320x240"; fi

xdotool windowactivate "$win" 2>/dev/null || true
active=
for _ in $(seq 1 25); do
  active=$(xprop -root -notype _NET_ACTIVE_WINDOW 2>/dev/null | sed -n 's/.*# //p' || true)
  [ -n "$active" ] && [ "$((active))" -eq "$win" ] 2>/dev/null && break
  sleep 0.2
done
if [ -n "$active" ] && [ "$((active))" -eq "$win" ] 2>/dev/null; then
  pass "窗口激活（_NET_ACTIVE_WINDOW=$active）"
else
  fail "窗口激活失败（_NET_ACTIVE_WINDOW=${active:-空}）"
fi

desktops=$(xprop -root -notype _NET_NUMBER_OF_DESKTOPS 2>/dev/null | sed -n 's/.*= //p' || true)
cur=$(xprop -root -notype _NET_CURRENT_DESKTOP 2>/dev/null | sed -n 's/.*= //p' || true)
if [ "${desktops:-1}" -ge 2 ]; then
  target=$(((cur + 1) % desktops))
  xdotool set_desktop "$target"
  now=
  for _ in $(seq 1 25); do
    now=$(xprop -root -notype _NET_CURRENT_DESKTOP 2>/dev/null | sed -n 's/.*= //p' || true)
    [ "$now" = "$target" ] && break
    sleep 0.2
  done
  if [ "$now" = "$target" ]; then
    pass "工作区切换 $cur -> $target"
  else
    fail "工作区切换失败（当前 $now）"
  fi
  xdotool set_desktop "$cur"
else
  printf 'SKIP 只有一个工作区，跳过切换检查\n'
fi

if [ "$fail_flag" = 0 ]; then
  printf 'RESULT: PASS\n'
else
  printf 'RESULT: FAIL\n'
  exit 1
fi
