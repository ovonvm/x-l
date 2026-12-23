#!/usr/bin/env bash
# x-l 离线安装脚本（简体中文）
# 只使用本地发行包，不下载程序、不检查版本、不调用远程接口。
set -Eeuo pipefail

RED="\033[31m"; GREEN="\033[32m"; YELLOW="\033[33m"; PLAIN="\033[0m"
info() { echo -e "${GREEN}$*${PLAIN}"; }
warn() { echo -e "${YELLOW}$*${PLAIN}"; }
fail() { echo -e "${RED}$*${PLAIN}" >&2; exit 1; }

[[ ${EUID:-$(id -u)} -eq 0 ]] || fail "请使用 root 权限运行安装脚本。"
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"

# 既支持在解压后的 x-ui 目录内执行，也支持在源码根目录执行。
if [[ -f "$SCRIPT_DIR/x-ui" && ! -d "$SCRIPT_DIR/x-ui" ]]; then
    SRC_DIR="$SCRIPT_DIR"
elif [[ -f "$SCRIPT_DIR/x-ui/x-ui" ]]; then
    SRC_DIR="$SCRIPT_DIR/x-ui"
else
    fail "未找到本地发行文件。请先解压 x-l 离线包，再进入包含 x-ui 的目录运行本脚本。"
fi

case "$(uname -m)" in
    x86_64|amd64) HOST_ARCH="amd64" ;;
    aarch64|arm64) HOST_ARCH="arm64" ;;
    *) fail "当前离线包不支持此架构：$(uname -m)。仅提供 Linux amd64 与 arm64 发行包。" ;;
esac
if [[ -f "$SRC_DIR/x-ui.sh" ]]; then
    :
else
    fail "本地发行包缺少 x-ui.sh，请重新解压完整压缩包。"
fi
[[ -s "$SRC_DIR/x-ui" ]] || fail "本地可执行文件 x-ui 缺失或为空。"
chmod +x "$SRC_DIR/x-ui" "$SRC_DIR/x-ui.sh" 2>/dev/null || true

INS_DIR="${XUI_MAIN_FOLDER:-/usr/local/x-ui}"
LOG_DIR="${XUI_LOG_FOLDER:-/var/log/x-ui}"
[[ "$INS_DIR" == /* && "$INS_DIR" != "/" ]] || fail "安装目录必须是有效的绝对路径。"

info "正在安装 x-l（架构：${HOST_ARCH}，仅使用本地文件）..."
mkdir -p "$INS_DIR" "$LOG_DIR"
chmod 700 "$LOG_DIR" 2>/dev/null || true

# 单独记录一次安装开始时间，不进行任何远程版本检查。
info "正在复制本地程序文件到 ${INS_DIR} ..."
if [[ "$SRC_DIR" != "$INS_DIR" ]]; then
    cp -a "$SRC_DIR/." "$INS_DIR/"
fi
chmod +x "$INS_DIR/x-ui"
[[ -f "$INS_DIR/x-ui.sh" ]] && chmod +x "$INS_DIR/x-ui.sh"
if [[ -d "$INS_DIR/bin" ]]; then
    find "$INS_DIR/bin" -maxdepth 1 -type f \( -name "xray-linux-*" -o -name "mtg-linux-*" \) -exec chmod +x {} + 2>/dev/null || true
fi
install -m 0755 "$INS_DIR/x-ui.sh" /usr/bin/x-ui

# 安装随离线包提供的 systemd 服务单元。
UNIT_SRC="$INS_DIR/x-ui.service.debian"
if command -v systemctl >/dev/null 2>&1 && [[ -d /run/systemd/system && -f "$UNIT_SRC" ]]; then
    sed "s#/usr/local/x-ui#${INS_DIR}#g" "$UNIT_SRC" > /etc/systemd/system/x-ui.service
    chmod 0644 /etc/systemd/system/x-ui.service
    systemctl daemon-reload
    systemctl enable x-ui >/dev/null 2>&1 || true
    if ! systemctl restart x-ui; then
        warn "服务启动失败，请执行 journalctl -u x-ui -n 100 查看原因。"
        exit 1
    fi
    info "systemd 服务 x-ui 已启用并启动。"
else
    warn "未检测到可用的 systemd，已复制文件但未注册服务。可手动运行：${INS_DIR}/x-ui"
fi

info "安装完成。面板默认监听端口通常为 2053；若更改过配置，请以实际端口为准。"
info "管理命令：输入 x-ui 打开中文菜单，或使用 x-ui status 查看状态。"
warn "如需升级：停止服务后，在解压出的新版本目录再次运行本脚本即可；配置文件与数据库位于 /etc/x-ui，不会随程序覆盖。"
