---
name: kwin-x11-headless
license: MIT
description: 用临时账号 + systemd user override + Xvnc 搭一套隔离的无头 X11 DDE 桌面，在其中测试 kwin_x11。需要在无头或隔离环境里跑通、验证 kwin 功能（窗口管理、工作区、补丁改动）且不影响宿主桌面时使用。
---

# kwin-x11-headless

纯 shell 脚本搭一套一次性的 X11 桌面：新建临时账号 `kwh_<name>`，在它的家目录里给 `dde-session@x11.service` 写 drop-in 把 `ExecStart` 换成待测的 kwin_x11，再用 `systemd-run` 以该账号启动 `Xvnc` + `dde-session`。宿主自己的 `dde-session@x11`、kwin 进程和显示 `:0` 都不碰。

## 前置

- 需要 root：先执行 `sudo -v`，脚本用 `sudo -n` 重入，不会停在password提示。
- 依赖：`useradd`/`userdel`、`systemd-run`、`Xvnc`（tigervnc）、`dde-session`、`xauth`、`mcookie`、`xdotool`、`xprop`、`xdpyinfo`、`xmessage`、`ss`、`runuser`。

## 流程

```bash
sudo -v
scripts/up.sh --name kwh --kwin /usr/bin/kwin_x11
eval "$(scripts/env.sh kwh)"
scripts/status.sh kwh
scripts/smoke.sh kwh
scripts/down.sh --name kwh
```

- `up.sh` 选项：`--name`、`--kwin PATH`、`--geometry WxH`（默认 1280x800）、`--dpi N`、`--env KEY=VALUE`（追加给 kwin 的环境变量，可重复）、`--timeout 秒`（默认 90）、`--dry-run`。
- `env.sh` 只导出 `DISPLAY` 和 `XAUTHORITY`，宿主 shell 直接可用 xdotool/xprop 等工具。账号自己的会话总线在 `/run/user/<uid>/bus`，宿主无法穿过 0700 目录，需要 D-Bus 时用 `runuser -u kwh_<name> -- env XDG_RUNTIME_DIR=/run/user/<uid> ...`。
- `down.sh --keep` 保留家目录与状态文件，方便看日志；再跑一次不带 `--keep` 的 `down.sh` 完成清理。

## 脚本

| 脚本 | 作用 |
| --- | --- |
| `scripts/up.sh` | 建账号、写 override、mask 宿主相关单元、生成 Xauthority、启动单元并等就绪 |
| `scripts/session.sh` | 单元内运行：起用户总线、`Xvnc`、`dde-session` |
| `scripts/env.sh` | 输出 `eval` 用的 `DISPLAY` / `XAUTHORITY` |
| `scripts/status.sh` | 检查单元、X 套接字、屏幕几何、WM 身份、kwin 进程、DDE 单元、logind 会话 |
| `scripts/smoke.sh` | 开测试窗口，验证窗口管理、缩放、激活、工作区切换 |
| `scripts/down.sh` | 停单元、杀残留、删账号与家目录 |
| `scripts/accept.sh` | 按 `references/acceptance.md` 跑完整验收 |

## 落盘位置

- 账号：`kwh_<name>`（口令锁定，shell `/bin/bash`）
- 家目录：`/var/lib/kwin-x11-headless/<name>/home`（0700）
- override：`<家目录>/.config/systemd/user/dde-session@x11.service.d/10-kwin-under-test.conf`
- 单元：`kwh-<name>.service`（transient，`Type=simple`、`PAMName=runuser-l`）
- 显示号：`:100`–`:199` 中第一个空闲的；RFB 端口 `5900+N`
- 宿主可读 Xauthority：`~/.cache/kwin-x11-headless/<name>.Xauthority`
- 状态文件：`~/.cache/kwin-x11-headless/<name>.env`

## 注意

- 显示号从 100 起，避开宿主 `:0`；`Xvnc` 只监听本机，`-SecurityTypes None`，不要暴露到网络。
- `dde-session@x11.service` 带 `Restart=always`，待测 kwin 崩溃会被自动拉起，失败会体现在 `journalctl -u kwh-<name>.service`。
- 账号的 `~/.config/systemd/user` 里 mask 了 `dde-lock`、`dde-quick-login@x11`、`dde-blackwidget`、`podman-*`、`udcp-*`、`dde-polkit-agent` 等单元，并隐藏了 `udcp-*` 的 autostart：无头会话没人应答 polkit 认证弹窗，屏蔽后不会弹框干扰。
- 一个环境占用一个显示号与一个账号；同名环境未清理时 `up.sh` 会拒绝启动，先 `down.sh`。
- 环境名只允许小写字母、数字、`-`、`_`（最长 20 字符），所有脚本都会校验；状态文件按白名单键解析、从不 source，清理路径必须落在 `/var/lib/kwin-x11-headless` 内。
- `Xvnc` 只监听 `127.0.0.1` 且 `-SecurityTypes None`，仅供本机验收使用，不要暴露到网络。
