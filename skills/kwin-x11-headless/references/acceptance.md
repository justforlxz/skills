# 验收步骤

一次跑完：`sudo scripts/accept.sh`（默认环境名 `acc`，`--kwin` 指定待测 kwin_x11）。每步输出 `PASS/FAIL/SKIP`，最后一行 `RESULT: PASS` 或 `RESULT: FAIL (N 项失败)`。

## S0 静态

- 所有脚本 `bash -n` 通过。
- `up.sh --dry-run` 输出计划（账号、单元、家目录、显示号、drop-in 路径），不建账号、不起单元。
- 非法环境名（`../kwh-escape`）被 `up.sh` 与 `down.sh` 拒绝，`/var/lib/kwin-x11-headless` 外没有生成任何路径。
- 篡改过的状态文件（含 `$(...)`、反引号）只被解析、不被执行，不会落出标记文件。

## S1 启动

- `up.sh --name acc --geometry 1280x800` 退出码 0，输出 `READY acc`。
- 失败时 `up.sh` 打印 `journalctl -u kwh-acc.service` 末尾日志，并以非 0 退出。

## S2 账号与 override

- `getent passwd kwh_acc`：uid ≥ 1000、shell `/bin/bash`、GECOS 为 `kwin-x11-headless acc`。
- `passwd -S kwh_acc` 第二列为 `L`（口令锁定）。
- 家目录 `/var/lib/kwin-x11-headless/acc/home` 为 `0700`，属主是账号 uid。
- `~/.config/systemd/user/dde-session@x11.service.d/10-kwin-under-test.conf` 含 `ExecStart=<待测 kwin> --replace`，且前面有一行空的 `ExecStart=`。
- 11 个宿主相关单元（`dde-lock`、`dde-quick-login@x11`、`dde-blackwidget`、`podman-*`、`udcp-*`、`dde-polkit-agent`）都是指向 `/dev/null` 的符号链接。

## S3 会话

- `systemctl is-active kwh-acc.service` 为 active。
- `systemctl is-active user@<uid>.service` 为 active（PAMName 拉起用户管理器）。
- `loginctl list-sessions` 中存在 `User=<uid>`、`Type=x11`、`Class=user` 的会话。

## S4 X 服务器

- `eval "$(scripts/env.sh acc)"` 后 `xdpyinfo` 的 `dimensions` 等于 `--geometry`。
- `/tmp/.X11-unix/X<display>` 属主是账号 uid。

## S5 窗口管理器

- 根窗口 `_NET_SUPPORTING_WM_CHECK` 指向的窗口 `_NET_WM_NAME` 含 `KWin`。
- 账号 uid 下有一个进程，其 `argv[0]` 就是 `--kwin` 传入的路径（不是系统 `/usr/bin/kwin_x11`）。

## S6 DDE 会话

- 以账号身份 `systemctl --user is-active`：`dde-session-manager.service`、`dde-shell@DDE.service`、`dde-session@x11.service`、`dde-session.target` 全部 active。

## S7 kwin 冒烟

`scripts/smoke.sh acc`：

- 开 `xmessage` 测试窗口，`xdotool search` 能找到，且在 `_NET_CLIENT_LIST` 中。
- `xdotool windowsize 320 240` 后 `xwininfo` 报 `320x240`。
- `xdotool windowactivate` 后 `_NET_ACTIVE_WINDOW` 等于该窗口。
- 桌面数 ≥ 2 时切换工作区并核对 `_NET_CURRENT_DESKTOP`，再切回；只有 1 个桌面时 `SKIP`。

## S8 宿主隔离

- 宿主 uid 的 `kwin_x11` 进程 pid 在验收前后一致（宿主 kwin 没被替换或重启）。
- 宿主显示 `:0` 的 `_NET_CLIENT_LIST` 中没有 `_NET_WM_PID` 等于账号 uid 的窗口；宿主自身活动导致的列表变化忽略（SKIP）。
- 宿主没有 Xauthority 可读时该步 `SKIP`，不算失败。

## S9 清理

- `down.sh --name acc` 退出码 0。
- 账号、家目录、单元、X 套接字、状态文件全部不存在；账号 uid 下没有残留进程。

## S10 失败路径

- `up.sh --name accbad --kwin /bin/false --timeout 15` 必须非 0 退出（kwin 起不来时不能假装就绪）。
- 随后 `down.sh --name accbad` 能把残留账号清掉。

## 人工补充项（自动脚本不覆盖）

- `down.sh --keep` 保留家目录后，确认 `~/.cache/kwin-x11-headless/acc.env` 仍在、再跑 `down.sh` 能删干净。
- 待测 kwin 崩溃后观察 `Restart=always` 是否把 kwin 拉起、`journalctl -u kwh-acc.service` 是否能看到重启记录。
- 宿主桌面在验收期间操作是否正常（脚本只检查窗口列表与 kwin 进程，不覆盖交互）。
