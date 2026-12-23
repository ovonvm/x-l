#!/usr/bin/env bash
# x-l 本地运维脚本（简体中文）
# 仅管理本机已有安装，不访问网络，不包含在线更新、证书、证书续期、SSH 转发、数据库服务或测速功能。
set -u

RED="\033[31m"; GREEN="\033[32m"; YELLOW="\033[33m"; BLUE="\033[34m"; PLAIN="\033[0m"
INS_DIR="${XUI_MAIN_FOLDER:-/usr/local/x-ui}"
BIN="$INS_DIR/x-ui"
LOG_DIR="${XUI_LOG_FOLDER:-/var/log/x-ui}"
CONF_DIR="${XUI_DB_FOLDER:-/etc/x-ui}"
SERVICE="x-ui"

say() { echo -e "$*"; }
ok() { echo -e "${GREEN}$*${PLAIN}"; }
warn() { echo -e "${YELLOW}$*${PLAIN}"; }
err() { echo -e "${RED}$*${PLAIN}" >&2; }
need_root() { [[ ${EUID:-$(id -u)} -eq 0 ]] || { err "请使用 root 权限运行。"; exit 1; }; }

have_systemd() { command -v systemctl >/dev/null 2>&1 && [[ -d /run/systemd/system ]]; }
have_openrc() { command -v rc-service >/dev/null 2>&1; }
check_bin() { [[ -x "$BIN" ]] || { err "未找到可执行文件：$BIN"; err "请先在解压的离线包目录运行 sudo ./install.sh。"; exit 1; }; }

start_panel() {
    need_root; check_bin
    if have_systemd; then systemctl start "$SERVICE"
    elif have_openrc; then rc-service "$SERVICE" start
    else nohup "$BIN" >"$LOG_DIR/stdout.log" 2>&1 & fi
    ok "x-l 已启动。"
}
stop_panel() {
    need_root
    if have_systemd; then systemctl stop "$SERVICE"
    elif have_openrc; then rc-service "$SERVICE" stop
    else pkill -x x-ui >/dev/null 2>&1 || true; fi
    ok "x-l 已停止。"
}
restart_panel() { need_root; check_bin; if have_systemd; then systemctl restart "$SERVICE"; elif have_openrc; then rc-service "$SERVICE" restart; else pkill -x x-ui >/dev/null 2>&1 || true; sleep 1; nohup "$BIN" >"$LOG_DIR/stdout.log" 2>&1 & fi; ok "x-l 已重启。"; }
status_panel() {
    if have_systemd; then systemctl status "$SERVICE" --no-pager;
    elif have_openrc; then rc-service "$SERVICE" status;
    elif pgrep -x x-ui >/dev/null 2>&1; then ok "x-l 正在运行（进程号：$(pgrep -x x-ui | tr '\n' ' ')）。";
    else warn "x-l 未在运行。"; return 1; fi
}
enable_boot() { need_root; if have_systemd; then systemctl enable "$SERVICE"; elif have_openrc; then rc-update add "$SERVICE" default; else err "未检测到受支持的服务管理器。"; exit 1; fi; ok "已开启开机自启。"; }
disable_boot() { need_root; if have_systemd; then systemctl disable "$SERVICE"; elif have_openrc; then rc-update del "$SERVICE" default; else err "未检测到受支持的服务管理器。"; exit 1; fi; ok "已关闭开机自启。"; }
show_log() {
    if have_systemd && systemctl list-unit-files "$SERVICE.service" >/dev/null 2>&1; then journalctl -u "$SERVICE" -n 100 --no-pager; return; fi
    local files=()
    shopt -s nullglob; files=("$LOG_DIR"/*.log); shopt -u nullglob
    if ((${#files[@]})); then tail -n 100 "${files[@]}"; else warn "未找到日志文件。"; fi
}
show_settings() {
    say "程序目录：$INS_DIR"
    say "配置目录：$CONF_DIR"
    say "日志目录：$LOG_DIR"
    say "程序版本：$([[ -f "$INS_DIR/version" ]] && cat "$INS_DIR/version" || echo '随离线包提供')"
    say "服务器时间：$(date '+%Y-%m-%d %H:%M:%S %Z')"
    local port=2053
    if [[ -f "$CONF_DIR/x-ui.db" ]] && command -v sqlite3 >/dev/null 2>&1; then port="$(sqlite3 "$CONF_DIR/x-ui.db" "select value from settings where key='webPort' limit 1;" 2>/dev/null || echo 2053)"; fi
    say "面板端口：${port:-2053}"
    say "提示：账号、监听地址及其他面板参数请在网页“设置”中修改。"
}
run_migrate() { need_root; check_bin; "$BIN" migrate && ok "数据库迁移完成。" || { err "数据库迁移失败。"; exit 1; }; }
uninstall_panel() {
    need_root
    read -rp "确认卸载 x-l 程序及其系统服务？数据库不会删除。[y/N]：" ans
    [[ "$ans" == "y" || "$ans" == "Y" ]] || { warn "已取消。"; return; }
    if have_systemd; then systemctl disable --now "$SERVICE" >/dev/null 2>&1 || true; fi
    if have_openrc; then rc-service "$SERVICE" stop >/dev/null 2>&1 || true; rc-update del "$SERVICE" default >/dev/null 2>&1 || true; fi
    if have_systemd; then rm -f "/etc/systemd/system/$SERVICE.service"; systemctl daemon-reload; fi
    rm -f /usr/bin/x-ui; rm -rf "$INS_DIR"
    ok "程序及服务已卸载；配置、数据库与日志已保留。"
}
install_local() { need_root; local here; here="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"; if [[ -f "$here/install.sh" ]]; then bash "$here/install.sh"; elif [[ -f "$INS_DIR/install.sh" ]]; then bash "$INS_DIR/install.sh"; else err "未找到本地 install.sh，请进入解压后的离线包目录执行。"; exit 1; fi; }

show_menu() {
    echo -e "${BLUE}──────────────── x-l 管理菜单 ────────────────${PLAIN}"
    say "  ${GREEN}1${PLAIN}. 启动面板"
    say "  ${GREEN}2${PLAIN}. 停止面板"
    say "  ${GREEN}3${PLAIN}. 重启面板"
    say "  ${GREEN}4${PLAIN}. 查看运行状态"
    say "  ${GREEN}5${PLAIN}. 查看最近日志"
    say "  ${GREEN}6${PLAIN}. 开启开机自启"
    say "  ${GREEN}7${PLAIN}. 关闭开机自启"
    say "  ${GREEN}8${PLAIN}. 查看目录与端口设置"
    say "  ${GREEN}9${PLAIN}. 执行数据库迁移"
    say "  ${GREEN}10${PLAIN}. 从本地离线包安装或覆盖升级"
    say "  ${GREEN}11${PLAIN}. 卸载程序（保留数据库）"
    say "  ${GREEN}0${PLAIN}. 退出"
    echo -e "${BLUE}──────────────────────────────────────────────${PLAIN}"
}
main_menu() {
    while true; do
        show_menu
        read -rp "请选择操作编号：" choice || exit 0
        case "$choice" in
            1) start_panel ;; 2) stop_panel ;; 3) restart_panel ;; 4) status_panel || true ;;
            5) show_log ;; 6) enable_boot ;; 7) disable_boot ;; 8) show_settings ;;
            9) run_migrate ;; 10) install_local ;; 11) uninstall_panel ;; 0|q|Q) exit 0 ;;
            *) warn "无效选项，请输入菜单中的编号。" ;;
        esac
        echo
        read -rp "按回车键返回菜单..." _ || exit 0
    done
}

show_help() {
    cat <<'EOF'
x-l 本地运维命令
  x-ui                打开中文交互菜单
  x-ui start          启动面板
  x-ui stop           停止面板
  x-ui restart        重启面板
  x-ui status         查看运行状态
  x-ui log            查看最近日志
  x-ui enable         开启开机自启
  x-ui disable        关闭开机自启
  x-ui settings       查看目录、端口等基础设置
  x-ui migrate        执行数据库迁移
  x-ui install        从当前本地离线包安装或覆盖升级
  x-ui uninstall      卸载程序（保留数据库）
所有操作均在本机完成，不会联网下载或检查版本。
EOF
}

case "${1:-menu}" in
    menu) main_menu ;; start) start_panel ;; stop) stop_panel ;; restart) restart_panel ;; status) status_panel ;; log) show_log ;; enable) enable_boot ;; disable) disable_boot ;; settings) show_settings ;; migrate) run_migrate ;; install) install_local ;; uninstall) uninstall_panel ;; help|-h|--help) show_help ;;
    *) err "未知命令：$1"; show_help; exit 2 ;;
esac
