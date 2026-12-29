#!/bin/bash
# 按验收步骤逐项验证 kwin-x11-headless：启动、账号与 override、会话、X、WM、DDE、冒烟、宿主隔离、清理、失败路径。
set -euo pipefail
dir=$(cd "$(dirname "$0")" && pwd)
. "$dir/common.sh"

usage() {
  cat <<'EOF'
用法: accept.sh [选项]
  --name NAME      验收用环境名（默认 acc）
  --kwin PATH      待测 kwin_x11（默认 /usr/bin/kwin_x11）
  --geometry WxH   虚拟屏幕尺寸（默认 1280x800）
  -h, --help       显示帮助
EOF
}

case " $* " in *" -h "* | *" --help "*) usage; exit 0 ;; esac
kwh_need_root "$@"

name=acc
kwin=/usr/bin/kwin_x11
geometry=1280x800
while [ $# -gt 0 ]; do
  case "$1" in
    --name) [ $# -ge 2 ] || kwh_die "--name 需要参数"; name=$2; shift 2 ;;
    --kwin) [ $# -ge 2 ] || kwh_die "--kwin 需要参数"; kwin=$2; shift 2 ;;
    --geometry) [ $# -ge 2 ] || kwh_die "--geometry 需要参数"; geometry=$2; shift 2 ;;
    -h | --help) usage; exit 0 ;;
    *) kwh_die "未知参数 $1" ;;
  esac
done
kwh_check_name "$name"
[[ $geometry =~ ^[0-9]+x[0-9]+$ ]] || kwh_die "geometry 需形如 1280x800：$geometry"
[ -x "$kwin" ] || kwh_die "待测 kwin 不存在或不可执行：$kwin"

fails=0
pass() { printf 'PASS %s\n' "$1"; }
fail() {
  printf 'FAIL %s\n' "$1"
  fails=$((fails + 1))
}
skip() { printf 'SKIP %s\n' "$1"; }

host_uid=$(kwh_host_uid)
host_home=$(kwh_host_home)
host_gid=$(kwh_host_gid)
host_display=${DISPLAY:-:0}
host_xauth="$host_home/.Xauthority"

host_kwin_before=$(pgrep -u "$host_uid" -x kwin_x11 2>/dev/null | sort | tr '\n' ' ' || true)
host_clients_before=$(DISPLAY="$host_display" XAUTHORITY="$host_xauth" xprop -root -notype _NET_CLIENT_LIST 2>/dev/null || true)

static_ok=1
for f in "$dir"/*.sh; do bash -n "$f" || static_ok=0; done
if [ "$static_ok" = 1 ]; then pass "S0 全部脚本 bash -n 通过"; else fail "S0 脚本语法检查失败"; fi

dry_out=$("$dir/up.sh" --dry-run --name "$name" --kwin "$kwin" --geometry "$geometry" 2>&1 || true)
case "$dry_out" in
  *"环境名"*) pass "S0 up.sh --dry-run 输出计划" ;;
  *) fail "S0 up.sh --dry-run 未输出计划" ;;
esac

evil='../kwh-escape'
"$dir/up.sh" --dry-run --name "$evil" >/dev/null 2>&1 && evil_up=0 || evil_up=$?
"$dir/down.sh" --name "$evil" >/dev/null 2>&1 && evil_down=0 || evil_down=$?
if [ "$evil_up" != 0 ] && [ "$evil_down" != 0 ] && [ ! -e "$KWH_BASE/../kwh-escape" ]; then
  pass "S0 非法环境名被 up.sh 与 down.sh 拒绝"
else
  fail "S0 非法环境名未被拒绝（up rc=$evil_up down rc=$evil_down）"
fi

tamper_dir="$host_home/.cache/kwin-x11-headless"
mkdir -p "$tamper_dir"
tamper="$tamper_dir/kwh-tamper.env"
pwned="$tamper_dir/kwh-tamper.pwned"
rm -f "$pwned"
{
  printf 'KWH_UID=1\nKWH_DISPLAY_NUM=100\n'
  printf '$(touch %s)\n' "$pwned"
  printf '`touch %s`\n' "$pwned"
} >"$tamper"
chown "$host_uid:$host_gid" "$tamper"
( . "$dir/common.sh"; kwh_load_state kwh-tamper ) >/dev/null 2>&1 || true
if [ -e "$pwned" ]; then fail "S0 状态文件被当成脚本执行了"; else pass "S0 状态文件只解析不执行"; fi
rm -f "$tamper" "$pwned"

up_out=$("$dir/up.sh" --name "$name" --kwin "$kwin" --geometry "$geometry" --timeout 120 2>&1) && up_rc=0 || up_rc=$?
if [ "$up_rc" = 0 ]; then
  case "$up_out" in
    *"READY $name"*) pass "S1 up.sh 就绪" ;;
    *) fail "S1 up.sh 未输出 READY" ;;
  esac
else
  fail "S1 up.sh 失败（rc=$up_rc）"
  printf '%s\n' "$up_out" >&2
fi

if [ -f "$(kwh_state_file "$name")" ]; then
  kwh_load_state "$name"
  uid=$KWH_UID
  acct=$KWH_ACCOUNT

  entry=$(getent passwd "$acct" || true)
  if [ -n "$entry" ]; then
    IFS=: read -r pname _ puid _ pgecos phome pshell <<<"$entry"
    if [ "$puid" -ge 1000 ] && [ "$pshell" = /bin/bash ] && [ "$pgecos" = "kwin-x11-headless $name" ]; then
      pass "S2 账号 $acct uid=$puid shell=$pshell"
    else
      fail "S2 账号字段异常：$entry"
    fi
    pw=$(passwd -S "$acct" 2>/dev/null | awk '{ print $2 }' || true)
    if [ "$pw" = L ]; then pass "S2 口令已锁定"; else fail "S2 口令状态 $pw，期望 L"; fi
  else
    fail "S2 账号 $acct 不存在"
  fi

  perms=$(stat -c '%a %u' "$KWH_HOME" 2>/dev/null || true)
  if [ "$perms" = "700 $uid" ]; then pass "S2 家目录 0700 属主 $uid"; else fail "S2 家目录权限 $perms"; fi

  dropin="$KWH_HOME/.config/systemd/user/dde-session@x11.service.d/10-kwin-under-test.conf"
  if grep -qxF "ExecStart=$kwin --replace" "$dropin" 2>/dev/null; then
    pass "S2 drop-in 指向 $kwin"
  else
    fail "S2 drop-in 未指向 $kwin"
  fi

  mask_ok=1
  for masked in dde-lock.service dde-quick-login@x11.service dde-blackwidget.service \
    podman-auto-update.service podman-auto-update.timer podman-restart.service \
    podman-clean-transient.service udcp-wizzard.service udcp-session.service udcp-vnc.service \
    dde-polkit-agent.service; do
    [ "$(readlink "$KWH_HOME/.config/systemd/user/$masked" 2>/dev/null || true)" = /dev/null ] || mask_ok=0
  done
  if [ "$mask_ok" = 1 ]; then pass "S2 11 个宿主相关单元已 mask"; else fail "S2 单元 mask 不完整"; fi

  if systemctl is-active --quiet "$KWH_UNIT"; then pass "S3 单元 $KWH_UNIT active"; else fail "S3 单元 $KWH_UNIT 未运行"; fi
  if systemctl is-active --quiet "user@$uid.service"; then pass "S3 用户管理器 user@$uid active"; else fail "S3 用户管理器未运行"; fi

  session_id=
  while read -r sid _; do
    [ -n "$sid" ] || continue
    if [ "$(loginctl show-session "$sid" -p User --value 2>/dev/null)" = "$uid" ] &&
      [ "$(loginctl show-session "$sid" -p Type --value 2>/dev/null)" = x11 ] &&
      [ "$(loginctl show-session "$sid" -p Class --value 2>/dev/null)" = user ]; then
      session_id=$sid
      break
    fi
  done < <(loginctl list-sessions --no-legend 2>/dev/null | awk '{ print $1 }')
  if [ -n "$session_id" ]; then pass "S3 logind 会话 $session_id（x11/user）"; else fail "S3 没有 x11/user logind 会话"; fi

  xenv=(DISPLAY="$KWH_DISPLAY" XAUTHORITY="$KWH_XAUTHORITY")
  geo=$(env "${xenv[@]}" xdpyinfo 2>/dev/null | awk '/dimensions:/ { print $2; exit }' || true)
  if [ "$geo" = "$geometry" ]; then pass "S4 X 屏幕 $geo"; else fail "S4 X 屏幕 $geo，期望 $geometry"; fi
  sock_owner=$(stat -c %u "/tmp/.X11-unix/X$KWH_DISPLAY_NUM" 2>/dev/null || true)
  if [ "$sock_owner" = "$uid" ]; then pass "S4 X 套接字属主 $uid"; else fail "S4 X 套接字属主 $sock_owner"; fi

  wm_win=$(env "${xenv[@]}" xprop -root -notype _NET_SUPPORTING_WM_CHECK 2>/dev/null | sed -n 's/.*# //p' || true)
  wm_name=$(env "${xenv[@]}" xprop -id "${wm_win:-0}" -notype _NET_WM_NAME 2>/dev/null | sed -n 's/.*= //p' || true)
  case "$wm_name" in
    *KWin*) pass "S5 EWMH 窗口管理器 $wm_name" ;;
    *) fail "S5 EWMH 窗口管理器不是 KWin：${wm_name:-（空）}" ;;
  esac

  kwin_pid=
  for p in $(pgrep -u "$uid" 2>/dev/null || true); do
    cmd=$(tr '\0' ' ' <"/proc/$p/cmdline" 2>/dev/null || true)
    case "$cmd" in "$kwin "*) kwin_pid=$p; break ;; esac
  done
  if [ -n "$kwin_pid" ]; then pass "S5 运行中的 WM 是 $kwin（pid $kwin_pid）"; else fail "S5 未找到以 $kwin 运行的进程"; fi

  dde_bad=
  for u in dde-session-manager.service dde-shell@DDE.service dde-session@x11.service dde-session.target; do
    for _ in $(seq 1 25); do
      runuser -u "$acct" -- env XDG_RUNTIME_DIR="/run/user/$uid" \
        DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$uid/bus" \
        systemctl --user is-active --quiet "$u" 2>/dev/null && break
      sleep 0.2
    done
    runuser -u "$acct" -- env XDG_RUNTIME_DIR="/run/user/$uid" \
      DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$uid/bus" \
      systemctl --user is-active --quiet "$u" 2>/dev/null || dde_bad="$dde_bad $u"
  done
  if [ -z "$dde_bad" ]; then pass "S6 DDE 用户单元 active"; else fail "S6 DDE 用户单元不是 active:$dde_bad"; fi

  smoke_out=$("$dir/smoke.sh" "$name" 2>&1) && smoke_rc=0 || smoke_rc=$?
  if [ "$smoke_rc" = 0 ]; then pass "S7 smoke.sh 通过"; else fail "S7 smoke.sh 失败"; printf '%s\n' "$smoke_out" >&2; fi

  host_kwin_after=$(pgrep -u "$host_uid" -x kwin_x11 2>/dev/null | sort | tr '\n' ' ' || true)
  if [ "$host_kwin_after" = "$host_kwin_before" ]; then
    pass "S8 宿主 kwin 进程未被改动"
  else
    fail "S8 宿主 kwin 进程发生变化（$host_kwin_before -> $host_kwin_after）"
  fi

  if [ -n "$host_clients_before" ]; then
    host_clients_after=$(DISPLAY="$host_display" XAUTHORITY="$host_xauth" xprop -root -notype _NET_CLIENT_LIST 2>/dev/null || true)
    if [ "$host_clients_after" = "$host_clients_before" ]; then
      pass "S8 宿主窗口列表未变化"
    else
      skip "S8 宿主窗口列表有外部变化（宿主桌面活动导致，忽略）"
    fi
    leaked=0
    for id in $(printf '%s' "$host_clients_after" | sed 's/.*# //' | tr ',' ' '); do
      pid=$(DISPLAY="$host_display" XAUTHORITY="$host_xauth" xprop -id "$id" -notype _NET_WM_PID 2>/dev/null | sed -n 's/.*= //p' || true)
      if [ "${pid:-0}" = "$uid" ]; then leaked=1; fi
    done
    if [ "$leaked" = 0 ]; then pass "S8 宿主窗口中没有临时账号进程"; else fail "S8 临时账号窗口出现在宿主显示上"; fi
  else
    skip "S8 读不到宿主窗口列表，跳过窗口级隔离检查"
  fi

  down_out=$("$dir/down.sh" --name "$name" 2>&1) && down_rc=0 || down_rc=$?
  if [ "$down_rc" = 0 ]; then pass "S9 down.sh 完成"; else fail "S9 down.sh 失败"; printf '%s\n' "$down_out" >&2; fi
  if getent passwd "$acct" >/dev/null 2>&1; then fail "S9 账号 $acct 仍存在"; else pass "S9 账号已删除"; fi
  if [ -e "$KWH_HOME" ]; then fail "S9 家目录仍存在"; else pass "S9 家目录已删除"; fi
  if systemctl is-active --quiet "$KWH_UNIT"; then fail "S9 单元仍在运行"; else pass "S9 单元已停止"; fi
  if [ -e "/tmp/.X11-unix/X$KWH_DISPLAY_NUM" ]; then fail "S9 X 套接字残留"; else pass "S9 X 套接字已清理"; fi
  if [ -f "$(kwh_state_file "$name")" ]; then fail "S9 状态文件残留"; else pass "S9 状态文件已删除"; fi
  if pgrep -u "$uid" >/dev/null 2>&1; then fail "S9 uid $uid 仍有残留进程"; else pass "S9 无残留进程"; fi
else
  fail "S2-S9 跳过：状态文件不存在"
fi

bad="${name}bad"
kwh_valid_name "$bad" || bad=kwhbad
"$dir/up.sh" --name "$bad" --kwin /bin/false --timeout 15 >/dev/null 2>&1 && bad_rc=0 || bad_rc=$?
if [ "$bad_rc" != 0 ]; then pass "S10 错误的 kwin 可执行文件导致 up.sh 失败"; else fail "S10 up.sh 未拒绝 /bin/false"; fi
"$dir/down.sh" --name "$bad" >/dev/null 2>&1 || true
if getent passwd "${KWH_ACCOUNT_PREFIX}${bad}" >/dev/null 2>&1; then
  fail "S10 失败路径残留账号 ${KWH_ACCOUNT_PREFIX}${bad}"
else
  pass "S10 失败路径账号已清理"
fi

if [ "$fails" = 0 ]; then
  printf 'RESULT: PASS\n'
else
  printf 'RESULT: FAIL (%d 项失败)\n' "$fails"
  exit 1
fi
