#!/bin/bash
# 输出可在宿主 shell 中 eval 的环境变量。
set -euo pipefail
dir=$(cd "$(dirname "$0")" && pwd)
. "$dir/common.sh"

name=kwh
case " $* " in *" -h "* | *" --help "*) echo "用法: eval \"\$(env.sh [NAME])\""; exit 0 ;; esac
[ $# -le 1 ] || kwh_die "用法: env.sh [NAME]"
[ $# -eq 1 ] && name=$1

kwh_load_state "$name"
printf 'export DISPLAY=%q\n' "$KWH_DISPLAY"
printf 'export XAUTHORITY=%q\n' "$KWH_XAUTHORITY"
