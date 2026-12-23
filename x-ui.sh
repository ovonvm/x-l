#!/bin/bash

# x-l 面板管理脚本：基于 3x-ui 原版 x-ui.sh 精简并中文化。
red='\033[0;31m'
green='\033[0;32m'
blue='\033[0;34m'
yellow='\033[0;33m'
plain='\033[0m'


LOGD() { echo -e "${yellow}[调试] $*${plain}"; }
LOGE() { echo -e "${red}[错误] $*${plain}"; }
LOGI() { echo -e "${green}[信息] $*${plain}"; }

is_port_in_use() {
    local port="$1"
    if command -v ss > /dev/null 2>&1; then
        ss -ltn 2> /dev/null | awk -v p=":${port}$" '$4 ~ p {found=1} END {exit !found}'
        return
    fi
    if command -v netstat > /dev/null 2>&1; then
        netstat -lnt 2> /dev/null | awk -v p=":${port} " '$4 ~ p {found=1} END {exit !found}'
        return
    fi
    if command -v lsof > /dev/null 2>&1; then
        lsof -nP -iTCP:${port} -sTCP:LISTEN > /dev/null 2>&1 && return 0
    fi
    return 1
}

# Simple helpers for domain/IP validation

# 读取系统类型与安装目录。
if [[ -f /etc/os-release ]]; then source /etc/os-release; release=$ID; elif [[ -f /usr/lib/os-release ]]; then source /usr/lib/os-release; release=$ID; else echo "无法识别操作系统。" >&2; exit 1; fi
running_in_docker="false"
if [[ -f /.dockerenv ]] || [[ "${XUI_IN_DOCKER}" == "true" ]]; then running_in_docker="true"; fi
if [[ "${running_in_docker}" == "true" ]]; then xui_folder="${XUI_MAIN_FOLDER:=/app}"; else xui_folder="${XUI_MAIN_FOLDER:=/usr/local/x-ui}"; fi
xui_service="${XUI_SERVICE:=/etc/systemd/system}"
ufw_rules_folder="/etc/ufw"

confirm() {
    local temp=""
    if [[ $# -gt 1 ]]; then
        echo; read -rp "$1 [默认 $2]: " temp
        [[ -z "$temp" ]] && temp="$2"
    else
        read -rp "$1 [y/n]: " temp
    fi
    [[ "$temp" == "y" || "$temp" == "Y" || "$temp" == "yes" || "$temp" == "YES" ]]
}

confirm_restart() {
    if confirm "是否立即重启面板？（注意：重启面板也会重启 xray）" "y"; then restart; else [[ $# == 0 ]] && show_menu; fi
}

before_show_menu() {
    echo; read -rp "按回车键返回主菜单……" _xui_dummy || true; show_menu
}

delete_script() { rm -f "$0"; exit 0; }

xui_env_file_path() {
    case "${release}" in ubuntu | debian | armbian) echo "/etc/default/x-ui" ;; arch | manjaro | parch | alpine) echo "/etc/conf.d/x-ui" ;; *) echo "/etc/sysconfig/x-ui" ;; esac
}

gen_random_string() {
    local length="$1" result=""
    if command -v openssl >/dev/null 2>&1; then result=$(openssl rand -base64 $((length * 2)) 2>/dev/null | tr -dc "a-zA-Z0-9" | head -c "$length"); fi
    if [[ -z "$result" ]]; then result=$(LC_ALL=C tr -dc "a-zA-Z0-9" < /dev/urandom | head -c "$length"); fi
    printf "%s" "$result"
}

refresh_install_result() {
    local new_user="${1:-}" new_pass="${2:-}" result_file="/etc/x-ui/install-result.env" old_user="" old_pass="" old_token="" old_port="" old_path="" old_url="" settings="" port="" path="" token="" host="" url="" tmp_file=""
    if [[ -r "$result_file" ]]; then
        local saved_out; saved_out=$(source "$result_file" >/dev/null 2>&1; printf "%s\n%s\n%s\n%s\n%s\n%s" "${XUI_USERNAME:-}" "${XUI_PASSWORD:-}" "${XUI_API_TOKEN:-}" "${XUI_PANEL_PORT:-}" "${XUI_WEB_BASE_PATH:-}" "${XUI_ACCESS_URL:-}")
        { IFS= read -r old_user; IFS= read -r old_pass; IFS= read -r old_token; IFS= read -r old_port; IFS= read -r old_path; IFS= read -r old_url; } <<< "$saved_out"
    fi
    settings=$("${xui_folder}/x-ui" setting -show 2>/dev/null) || return 1
    port=$(printf "%s\n" "$settings" | awk '$1=="port:" {print $2}')
    path=$(printf "%s\n" "$settings" | awk '$1=="webBasePath:" {print $2}')
    new_user="${new_user:-$old_user}"; new_pass="${new_pass:-$old_pass}"; token="${old_token}"; port="${port:-$old_port}"; path="${path:-$old_path}"
    path="${path#/}"; path="${path%/}"
    host=$(printf "%s" "$old_url" | sed -E 's#^https?://##; s#[:/].*$##')
    [[ -z "$host" ]] && host=$(hostname -I 2>/dev/null | awk '{print $1}'); [[ -z "$host" ]] && host="127.0.0.1"
    url="http://${host}:${port}/${path}"
    mkdir -p /etc/x-ui || return 1; tmp_file="${result_file}.tmp.$$"
    ( umask 077; { printf 'XUI_USERNAME=%q\n' "$new_user"; printf 'XUI_PASSWORD=%q\n' "$new_pass"; printf 'XUI_PANEL_PORT=%q\n' "$port"; printf 'XUI_WEB_BASE_PATH=%q\n' "$path"; printf 'XUI_ACCESS_URL=%q\n' "$url"; printf 'XUI_API_TOKEN=%q\n' "$token"; printf 'XUI_DB_TYPE=%q\n' "sqlite"; } > "$tmp_file" ) && chmod 600 "$tmp_file" && mv -f "$tmp_file" "$result_file"
}

uninstall() {
    confirm "确定要卸载 x-l 面板吗？面板配置、数据库及相关服务都会被移除。" "n" || { [[ $# == 0 ]] && show_menu; return 0; }
    if [[ "$release" == "alpine" ]]; then rc-service x-ui stop >/dev/null 2>&1 || true; rc-update del x-ui >/dev/null 2>&1 || true; rm -f /etc/init.d/x-ui; else systemctl stop x-ui >/dev/null 2>&1 || true; systemctl disable x-ui >/dev/null 2>&1 || true; rm -f "${xui_service}/x-ui.service"; rm -rf -- "${xui_service}/x-ui.service.d"; systemctl daemon-reload >/dev/null 2>&1 || true; systemctl reset-failed >/dev/null 2>&1 || true; fi
    rm -rf /etc/x-ui /usr/local/x-ui /var/log/x-ui; rm -f /usr/bin/x-ui
    echo ""; echo -e "${green}x-l 已成功卸载。${plain}"; echo "如需重新安装，请解压离线发布包后运行：sudo bash ./install.sh"; echo ""
    trap delete_script SIGTERM; delete_script
}

reset_user() {
    confirm "确定要重置面板的用户名和密码吗？" "n" || { [[ $# == 0 ]] && show_menu; return 0; }
    local config_account="" config_password="" twoFactorConfirm="" output="" reset_twofa=false
    read -rp "请输入新的登录用户名 [留空则随机生成]：" config_account || return 1
    [[ -z "$config_account" ]] && config_account=$(gen_random_string 10)
    read -rp "请输入新的登录密码 [留空则随机生成]：" config_password || return 1
    [[ -z "$config_password" ]] && config_password=$(gen_random_string 18)
    read -rp "是否同时关闭当前已配置的两步验证？(y/n)：" twoFactorConfirm || return 1
    [[ "$twoFactorConfirm" == "y" || "$twoFactorConfirm" == "Y" ]] && reset_twofa=true
    if [[ "$reset_twofa" == "true" ]]; then
        if ! output=$("${xui_folder}/x-ui" setting -username "$config_account" -password "$config_password" -resetTwoFactor=true 2>&1); then LOGE "重置用户名和密码失败：$output"; return 1; fi
    else
        if ! output=$("${xui_folder}/x-ui" setting -username "$config_account" -password "$config_password" 2>&1); then LOGE "重置用户名和密码失败：$output"; return 1; fi
    fi
    # CLI 会逐项打印失败信息，但退出码仍为 0；只有确认凭据更新成功才写入安装信息。
    if ! grep -Fxq "Username and password updated successfully" <<< "$output"; then
        LOGE "重置用户名和密码失败：$output"
        return 1
    fi
    refresh_install_result "$config_account" "$config_password" || LOGD "未能同步更新安装信息文件，请自行妥善保存新凭据。"
    echo -e "新的登录用户名：${green}${config_account}${plain}"
    echo -e "新的登录密码：${green}${config_password}${plain}"
    echo -e "${yellow}请妥善保存以上凭据！${plain}"
    if [[ "$reset_twofa" == "true" ]]; then
        if grep -Fxq "Two-factor authentication reset successfully" <<< "$output"; then
            echo -e "${green}两步验证已关闭。${plain}"
        else
            LOGE "用户名和密码已更新，但关闭两步验证失败，请检查日志：$output"
        fi
    fi
    confirm_restart
}

normalize_menu_webbasepath() {
    local path="$1" LC_ALL=C
    [[ "$path" =~ ^/?[A-Za-z0-9_-]+(/[A-Za-z0-9_-]+)*/?$ ]] || return 1
    path="/${path#/}"; printf "%s/\n" "${path%/}"
}

confirm_menu_webbasepath() {
    local answer
    while true; do
        IFS= read -rp "$1 (y/N): " answer || return 1
        answer="${answer#"${answer%%[![:space:]]*}"}"; answer="${answer%"${answer##*[![:space:]]}"}"
        case "$answer" in [yY] | [yY][eE][sS]) return 0 ;; [nN] | [nN][oO] | "") return 1 ;; *) echo "请输入 y 或 n（直接回车默认否）。" >&2 ;; esac
    done
}

read_menu_webbasepath() {
    local settings path
    settings=$("${xui_folder}/x-ui" setting -show 2>&1) || return 1
    path=$(awk '/^(Database initialization failed:|get .* failed, error info:)/ {failed = 1} /^webBasePath: / {count++; value = $0; sub(/^webBasePath: /, "", value)} END {if (failed || count != 1) exit 1; print value}' <<< "$settings") || return 1
    printf "%s\n" "$path"
}

reset_webbasepath() {
    echo -e "${yellow}正在修改 WebBasePath（面板访问路径）${plain}"
    confirm_menu_webbasepath "确定要更改面板 WebBasePath 吗？" || { echo -e "${yellow}操作已取消。${plain}"; return 0; }
    local selection="" config_webBasePath="" current_path="" saved_path="" settings_output=""
    echo "请选择 WebBasePath 的设置方式："; echo "  1. 随机生成"; echo "  2. 自定义输入"; echo "  0. 取消";
    while true; do
        read -rp "请输入选项 [0-2]：" selection || { echo "操作已取消。"; return 0; }
        case "$selection" in
            1) config_webBasePath=$(gen_random_string 18); if [[ ! "$config_webBasePath" =~ ^[A-Za-z0-9]{18}$ ]]; then echo "生成随机 WebBasePath 失败。" >&2; return 1; fi; config_webBasePath=$(normalize_menu_webbasepath "$config_webBasePath") || return 1; break ;;
            2) while true; do read -rp "请输入自定义 WebBasePath：" config_webBasePath || { echo "操作已取消。"; return 0; }; if config_webBasePath=$(normalize_menu_webbasepath "$config_webBasePath"); then break; fi; echo "格式无效：只能使用字母、数字、连字符或下划线，各段之间用单个斜杠分隔。" >&2; done; break ;;
            0) echo "操作已取消。"; return 0 ;;
            *) echo "无效选项，请输入 0、1 或 2。" >&2 ;;
        esac
    done
    if ! current_path=$(read_menu_webbasepath); then echo "无法读取当前 WebBasePath，配置未修改。" >&2; return 1; fi
    if [[ "$current_path" == "$config_webBasePath" ]]; then echo "新的 WebBasePath 与当前配置相同，无需修改。"; return 0; fi
    echo -e "新的 WebBasePath 将为：${green}${config_webBasePath}${plain}"
    confirm_menu_webbasepath "确认应用此 WebBasePath 吗？" || { echo "操作已取消。"; return 0; }
    if ! settings_output=$("${xui_folder}/x-ui" setting -webBasePath "$config_webBasePath" 2>&1) || ! grep -Fxq "Base URI path set successfully" <<< "$settings_output"; then printf "%s\n" "$settings_output" >&2; echo "更新 WebBasePath 失败，面板尚未重启。" >&2; return 1; fi
    if ! saved_path=$(read_menu_webbasepath) || [[ "$saved_path" != "$config_webBasePath" ]]; then echo "无法验证已保存的 WebBasePath，面板尚未重启。" >&2; return 1; fi
    refresh_install_result || true
    echo -e "${green}WebBasePath 更新成功，请使用 /${config_webBasePath#/} 访问面板。${plain}"
    restart
}

reset_config() {
    confirm "确定要重置所有面板设置吗？账号数据不会丢失，用户名和密码不会改变。" "n" || { [[ $# == 0 ]] && show_menu; return 0; }
    local output
    if ! output=$("${xui_folder}/x-ui" setting -reset 2>&1) || ! grep -Fxq "Settings successfully reset." <<< "$output"; then
        LOGE "重置面板设置失败：$output"
        [[ $# == 0 ]] && before_show_menu
        return 1
    fi
    refresh_install_result || LOGD "未能同步更新安装信息文件，请选择“查看当前设置”获取最新的端口和访问路径。"
    echo -e "${green}所有面板设置已恢复默认值，账号数据未丢失。${plain}"
    if grep -q "^Warning:" <<< "$output"; then
        LOGE "检测到默认监听端口与现有入站冲突，重启后面板或 Xray 可能无法正常启动。"
        LOGE "请先通过“查看当前设置”确认端口，并修改冲突的入站或调整面板端口。"
        [[ $# == 0 ]] && before_show_menu
        return 0
    fi
    confirm_restart
}

check_config() {
    local info="" port="" wbp="" default_flag="" saved_user="" saved_pass="" saved_token="" saved_url="" saved_db="" server_ip="" result_file="/etc/x-ui/install-result.env"
    echo -e "${yellow}正在读取当前面板设置……${plain}"
    if ! info=$("${xui_folder}/x-ui" setting -show 2>&1); then LOGE "读取当前设置失败，请检查日志。"; [[ $# == 0 ]] && before_show_menu; return 1; fi
    port=$(printf "%s\n" "$info" | awk '$1=="port:" {print $2; exit}')
    wbp=$(printf "%s\n" "$info" | awk '$1=="webBasePath:" {print $2; exit}')
    default_flag=$(printf "%s\n" "$info" | awk '$1=="hasDefaultCredential:" {print $2; exit}')
    wbp="${wbp#/}"; wbp="${wbp%/}"
    if [[ -r "$result_file" ]]; then
        local saved_out; saved_out=$(source "$result_file" >/dev/null 2>&1; printf "%s\n%s\n%s\n%s\n%s" "${XUI_USERNAME:-}" "${XUI_PASSWORD:-}" "${XUI_API_TOKEN:-}" "${XUI_ACCESS_URL:-}" "${XUI_DB_TYPE:-}")
        { IFS= read -r saved_user; IFS= read -r saved_pass; IFS= read -r saved_token; IFS= read -r saved_url; IFS= read -r saved_db; } <<< "$saved_out"
        server_ip=$(printf "%s" "$saved_url" | sed -E 's#^https?://##; s#[:/].*$##')
    fi
    [[ -z "$server_ip" ]] && server_ip="${XUI_SERVER_IP:-$(hostname -I 2>/dev/null | awk '{print $1}')}"; [[ -z "$server_ip" ]] && server_ip="127.0.0.1"
    echo -e "${green}================ 当前面板设置 ================${plain}"
    echo -e "安装目录：${xui_folder}"
    echo -e "数据库：SQLite（/etc/x-ui/x-ui.db）"
    echo -e "面板端口：${green}${port}${plain}"
    echo -e "WebBasePath：${green}${wbp}${plain}"
    local access_url="http://${server_ip}:${port}/"
    [[ -n "$wbp" ]] && access_url+="${wbp}/"
    echo -e "访问地址：${green}${access_url}${plain}"
    if [[ -n "$saved_user" && -n "$saved_pass" ]]; then
        echo -e "登录用户名：${green}${saved_user}${plain}"
        echo -e "登录密码：${green}${saved_pass}${plain}"
    else
        echo -e "${yellow}登录用户名/密码：当前没有可显示的明文凭据，可使用下方重置功能。${plain}"
    fi
    [[ -n "$saved_token" ]] && echo -e "API Token：${green}${saved_token}${plain}"
    if [[ "$default_flag" == "true" ]]; then echo -e "${red}警告：当前仍在使用默认登录凭据，请立即通过管理菜单重置！${plain}"; fi
    echo -e "${green}==============================================${plain}"
    show_status
    [[ $# == 0 ]] && before_show_menu || true
}
set_port() {
    echo -n "请输入端口号 [1-65535]："
    read -r port || return 1
    if [[ -z "${port}" ]]; then
        LOGD "已取消"
        [[ $# == 0 ]] && before_show_menu
        return 0
    fi
    local output
    if ! [[ "$port" =~ ^[1-9][0-9]{0,4}$ ]] || (( 10#$port < 1 || 10#$port > 65535 )); then
        LOGE "端口号无效，请输入 1-65535 之间的整数。"
        [[ $# == 0 ]] && before_show_menu
        return 0
    fi
    if (( 10#$port == 2096 )); then
        LOGE "2096 是订阅服务的默认端口，请更换其他端口。"
        [[ $# == 0 ]] && before_show_menu
        return 0
    fi
    if is_port_in_use "$port"; then
        LOGE "端口 ${port} 已被占用，请更换其他端口。"
        [[ $# == 0 ]] && before_show_menu
        return 0
    fi
    output=$(${xui_folder}/x-ui setting -port "${port}" 2>&1)
    echo "${output}"
    # 面板会拒绝与订阅端口或已启用入站冲突的端口。
    if ! grep -Fxq "Port set successfully: ${port}" <<< "${output}"; then
        LOGE "端口未更改。"
        [[ $# == 0 ]] && before_show_menu
        return 0
    fi
    refresh_install_result || LOGD "未能同步更新安装信息文件，请记录新的面板端口：${port}"
    echo -e "端口已设置，请立即重启面板，然后使用新端口 ${green}${port}${plain} 访问网页面板。"
    confirm_restart
}

start() {
    check_status
    if [[ $? == 0 ]]; then
        echo ""
        LOGI "面板正在运行，无需重复启动；如需重启，请选择“重启面板”。"
    else
        if [[ "${running_in_docker}" == "true" ]]; then
            LOGE "容器内面板进程未运行。"
            LOGI "Docker 中面板是容器主进程，请在宿主机重启容器："
            LOGI "  docker restart <container_name>"
            if [[ $# == 0 ]]; then
                before_show_menu
            fi
            return 0
        fi
        if [[ $release == "alpine" ]]; then
            rc-service x-ui start
        else
            systemctl start x-ui
        fi
        sleep 2
        check_status
        if [[ $? == 0 ]]; then
            LOGI "x-ui 启动成功。"
        else
            LOGE "面板启动失败，可能启动耗时超过两秒，请稍后检查日志。"
        fi
    fi

    if [[ $# == 0 ]]; then
        before_show_menu
    fi
}

stop() {
    check_status
    if [[ $? == 1 ]]; then
        echo ""
        LOGI "面板已停止，无需重复停止！"
    else
        if [[ "${running_in_docker}" == "true" ]]; then
            LOGI "Docker 中面板作为容器主进程运行。"
            LOGI "请在宿主机停止容器："
            LOGI "  docker stop <container_name>"
            if [[ $# == 0 ]]; then
                before_show_menu
            fi
            return 0
        fi
        if [[ $release == "alpine" ]]; then
            rc-service x-ui stop
        else
            systemctl stop x-ui
        fi
        sleep 2
        check_status
        if [[ $? == 1 ]]; then
            LOGI "x-ui 与 xray 已成功停止。"
        else
            LOGE "停止面板失败，可能停止耗时超过两秒，请稍后检查日志。"
        fi
    fi

    if [[ $# == 0 ]]; then
        before_show_menu
    fi
}

restart() {
    if [[ "${running_in_docker}" == "true" ]]; then
        if signal_xui HUP; then
            sleep 1
            signal_xui USR1
            LOGI "已向面板与 xray-core 发送重启信号。"
        else
            LOGE "未找到可发送信号的面板进程。"
        fi
        sleep 2
        check_status
        if [[ $? == 0 ]]; then
            LOGI "x-ui 与 xray 重启成功。"
        else
            LOGE "面板重启失败，请稍后检查日志。"
        fi
        if [[ $# == 0 ]]; then
            before_show_menu
        fi
        return 0
    fi
    if [[ $release == "alpine" ]]; then
        rc-service x-ui restart
    else
        systemctl restart x-ui
    fi
    sleep 2
    check_status
    if [[ $? == 0 ]]; then
        LOGI "x-ui 与 xray 重启成功。"
    else
        LOGE "面板重启失败，可能启动耗时超过两秒，请稍后检查日志。"
    fi
    if [[ $# == 0 ]]; then
        before_show_menu
    fi
}

restart_xray() {
    if [[ "${running_in_docker}" == "true" ]]; then
        if signal_xui USR1; then
            LOGI "已成功发送 xray-core 重启信号，请查看日志确认是否重启成功。"
        else
            LOGE "未找到可发送信号的面板进程。"
        fi
        sleep 2
        show_xray_status
        if [[ $# == 0 ]]; then
            before_show_menu
        fi
        return 0
    fi
    if [[ $release == "alpine" ]]; then
        rc-service x-ui reload
    else
        systemctl reload x-ui
    fi
    LOGI "已成功发送 xray-core 重启信号，请查看日志确认是否重启成功。"
    sleep 2
    show_xray_status
    if [[ $# == 0 ]]; then
        before_show_menu
    fi
}

status() {
    if [[ "${running_in_docker}" == "true" ]]; then
        show_status
        if [[ $# == 0 ]]; then
            before_show_menu
        fi
        return 0
    fi
    if [[ $release == "alpine" ]]; then
        rc-service x-ui status
    else
        systemctl status x-ui -l
    fi
    if [[ $# == 0 ]]; then
        before_show_menu
    fi
}

enable() {
    if [[ "${running_in_docker}" == "true" ]]; then
        LOGI "容器自启由 Docker 重启策略控制（例如 docker-compose.yml 中的 restart: unless-stopped）。"
        LOGI "容器内没有可设置开机自启的服务。"
        if [[ $# == 0 ]]; then
            before_show_menu
        fi
        return 0
    fi
    if [[ $release == "alpine" ]]; then
        rc-update add x-ui default
    else
        systemctl enable x-ui
    fi
    if [[ $? == 0 ]]; then
        LOGI "x-ui 已成功设置开机自启。"
    else
        LOGE "x-ui 设置开机自启失败。"
    fi

    if [[ $# == 0 ]]; then
        before_show_menu
    fi
}

disable() {
    if [[ "${running_in_docker}" == "true" ]]; then
        LOGI "容器自启由 Docker 重启策略控制（例如 docker-compose.yml 中的 restart: unless-stopped）。"
        LOGI "如需禁用自启，请在宿主机为容器设置 restart: no。"
        if [[ $# == 0 ]]; then
            before_show_menu
        fi
        return 0
    fi
    if [[ $release == "alpine" ]]; then
        rc-update del x-ui
    else
        systemctl disable x-ui
    fi
    if [[ $? == 0 ]]; then
        LOGI "x-ui 已成功取消开机自启。"
    else
        LOGE "x-ui 取消开机自启失败。"
    fi

    if [[ $# == 0 ]]; then
        before_show_menu
    fi
}

show_log() {
    if [[ $release == "alpine" ]]; then
        echo -e "${green}\t1.${plain} 调试日志"
        echo -e "${green}\t0.${plain} 返回主菜单"
        read -rp "请选择：" choice || return 0

        case "$choice" in
            0)
                show_menu
                ;;
            1)
                grep -F 'x-ui[' /var/log/messages
                if [[ $# == 0 ]]; then
                    before_show_menu
                fi
                ;;
            *)
                echo -e "${red}无效选项，请输入有效数字。${plain}\n"
                show_log
                ;;
        esac
    else
        echo -e "${green}\t1.${plain} 调试日志"
        echo -e "${green}\t2.${plain} 清空全部日志"
        echo -e "${green}\t0.${plain} 返回主菜单"
        read -rp "请选择：" choice || return 0

        case "$choice" in
            0)
                show_menu
                ;;
            1)
                journalctl -u x-ui -e --no-pager -f -p debug
                if [[ $# == 0 ]]; then
                    before_show_menu
                fi
                ;;
            2)
                sudo journalctl --rotate
                sudo journalctl --vacuum-time=1s
                echo "全部日志已清空。"
                restart
                ;;
            *)
                echo -e "${red}无效选项，请输入有效数字。${plain}\n"
                show_log
                ;;
        esac
    fi
}

bbr_menu() {
    echo -e "${green}\t1.${plain} 启用 BBR"
    echo -e "${green}\t2.${plain} 关闭 BBR"
    echo -e "${green}\t0.${plain} 返回主菜单"
    read -rp "请选择：" choice || return 0
    case "$choice" in
        0)
            show_menu
            ;;
        1)
            enable_bbr
            bbr_menu
            ;;
        2)
            disable_bbr
            bbr_menu
            ;;
        *)
            echo -e "${red}无效选项，请输入有效数字。${plain}\n"
            bbr_menu
            ;;
    esac
}

disable_bbr() {

    if [[ $(sysctl -n net.ipv4.tcp_congestion_control) != "bbr" ]] || [[ ! $(sysctl -n net.core.default_qdisc) =~ ^(fq|cake)$ ]]; then
        echo -e "${yellow}当前未启用 BBR。${plain}"
        before_show_menu
        return 0
    fi

    if [ -f "/etc/sysctl.d/99-bbr-x-ui.conf" ]; then
        old_settings=$(head -1 /etc/sysctl.d/99-bbr-x-ui.conf | tr -d '#')
        # sysctl -w already restores the live values, so no `sysctl --system`
        # afterwards — it would re-apply every sysctl file on the host and
        # surface unrelated errors from the distro's own defaults (see issue #5160)
        sysctl -w net.core.default_qdisc="${old_settings%:*}"
        sysctl -w net.ipv4.tcp_congestion_control="${old_settings#*:}"
        rm /etc/sysctl.d/99-bbr-x-ui.conf
    else
        # Replace BBR with CUBIC configurations
        if [ -f "/etc/sysctl.conf" ]; then
            sed -i 's/net.core.default_qdisc=fq/net.core.default_qdisc=pfifo_fast/' /etc/sysctl.conf
            sed -i 's/net.ipv4.tcp_congestion_control=bbr/net.ipv4.tcp_congestion_control=cubic/' /etc/sysctl.conf
            sysctl -p
        fi
    fi

    if [[ $(sysctl -n net.ipv4.tcp_congestion_control) != "bbr" ]]; then
        echo -e "${green}已成功将 BBR 恢复为 CUBIC。${plain}"
    else
        echo -e "${red}恢复 CUBIC 失败，请检查系统配置。${plain}"
    fi
}

enable_bbr() {
    if [[ $(sysctl -n net.ipv4.tcp_congestion_control) == "bbr" ]] && [[ $(sysctl -n net.core.default_qdisc) =~ ^(fq|cake)$ ]]; then
        echo -e "${green}BBR 已经启用！${plain}"
        before_show_menu
        return 0
    fi

    # 启用 BBR
    if [ -d "/etc/sysctl.d/" ]; then
        {
            echo "#$(sysctl -n net.core.default_qdisc):$(sysctl -n net.ipv4.tcp_congestion_control)"
            echo "net.core.default_qdisc = fq"
            echo "net.ipv4.tcp_congestion_control = bbr"
        } > "/etc/sysctl.d/99-bbr-x-ui.conf"
        if [ -f "/etc/sysctl.conf" ]; then
            # Backup old settings from sysctl.conf, if any
            sed -i 's/^net.core.default_qdisc/# &/' /etc/sysctl.conf
            sed -i 's/^net.ipv4.tcp_congestion_control/# &/' /etc/sysctl.conf
        fi
        # Apply only our config file; `sysctl --system` would re-apply every
        # sysctl file on the host and surface unrelated errors from the distro's
        # own defaults (see issue #5160)
        sysctl -p /etc/sysctl.d/99-bbr-x-ui.conf
    else
        sed -i '/net.core.default_qdisc/d' /etc/sysctl.conf
        sed -i '/net.ipv4.tcp_congestion_control/d' /etc/sysctl.conf
        echo "net.core.default_qdisc=fq" | tee -a /etc/sysctl.conf
        echo "net.ipv4.tcp_congestion_control=bbr" | tee -a /etc/sysctl.conf
        sysctl -p
    fi

    # Verify that BBR is enabled
    if [[ $(sysctl -n net.ipv4.tcp_congestion_control) == "bbr" ]]; then
        echo -e "${green}BBR 启用成功。${plain}"
    else
        echo -e "${red}启用 BBR 失败，请检查系统配置。${plain}"
    fi
}


xui_pid() {
    ps -ef 2> /dev/null | grep -F "${xui_folder}/x-ui" | grep -v grep | awk 'NR==1 {print $1}'
}

signal_xui() {
    local sig="$1" pid
    pid="$(xui_pid)"
    if [[ -z "${pid}" ]]; then
        return 1
    fi
    kill -"${sig}" "${pid}" 2> /dev/null
}

# 0: running, 1: not running, 2: not installed
check_status() {
    if [[ "${running_in_docker}" == "true" ]]; then
        if [[ ! -x "${xui_folder}/x-ui" ]]; then
            return 2
        fi
        if [[ -n "$(xui_pid)" ]]; then
            return 0
        else
            return 1
        fi
    fi
    if [[ $release == "alpine" ]]; then
        if [[ ! -f /etc/init.d/x-ui ]]; then
            return 2
        fi
        if [[ $(rc-service x-ui status | grep -F 'status: started' -c) == 1 ]]; then
            return 0
        else
            return 1
        fi
    else
        if [[ ! -f ${xui_service}/x-ui.service ]]; then
            return 2
        fi
        temp=$(systemctl show --property=SubState x-ui)
        temp=${temp#SubState=}
        if [[ "${temp}" == "running" ]]; then
            return 0
        else
            return 1
        fi
    fi
}

check_enabled() {
    if [[ $release == "alpine" ]]; then
        if [[ $(rc-update show | grep -F 'x-ui' | grep default -c) == 1 ]]; then
            return 0
        else
            return 1
        fi
    else
        temp=$(systemctl is-enabled x-ui)
        if [[ "${temp}" == "enabled" ]]; then
            return 0
        else
            return 1
        fi
    fi
}

check_uninstall() {
    check_status
    if [[ $? != 2 ]]; then
        echo ""
        LOGE "面板已安装，请勿重复安装。"
        if [[ $# == 0 ]]; then
            before_show_menu
        fi
        return 1
    else
        return 0
    fi
}

check_install() {
    check_status
    if [[ $? == 2 ]]; then
        echo ""
        LOGE "请先安装面板。"
        if [[ $# == 0 ]]; then
            before_show_menu
        fi
        return 1
    else
        return 0
    fi
}

show_status() {
    check_status
    case $? in
        0)
            echo -e "面板状态：${green}运行中${plain}"
            show_enable_status
            ;;
        1)
            echo -e "面板状态：${yellow}未运行${plain}"
            show_enable_status
            ;;
        2)
            echo -e "面板状态：${red}未安装${plain}"
            ;;
    esac
    show_xray_status
    show_mtproto_status
}

show_enable_status() {
    if [[ "${running_in_docker}" == "true" ]]; then
        echo -e "开机自启：${green}由 Docker 管理${plain}"
        return
    fi
    check_enabled
    if [[ $? == 0 ]]; then
        echo -e "开机自启：${green}是${plain}"
    else
        echo -e "开机自启：${red}否${plain}"
    fi
}

check_xray_status() {
    count=$(ps -ef | grep "xray-linux" | grep -v "grep" | wc -l)
    if [[ $count -ne 0 ]]; then
        return 0
    else
        return 1
    fi
}

show_xray_status() {
    check_xray_status
    if [[ $? == 0 ]]; then
        echo -e "xray 状态：${green}运行中${plain}"
    else
        echo -e "xray 状态：${red}未运行${plain}"
    fi
}

# show_mtproto_status reports each mtproto inbound's mtg sidecar (one process per
# inbound, run outside xray). Silent when no mtproto inbound is configured.
show_mtproto_status() {
    local cfg_dir="${xui_folder}/bin/mtproto"
    local cfgs=()
    if [[ -d "${cfg_dir}" ]]; then
        for f in "${cfg_dir}"/mtg-*.toml; do
            [[ -e "$f" ]] && cfgs+=("$f")
        done
    fi
    [[ ${#cfgs[@]} -eq 0 ]] && return

    local running
    running=$(ps -ef | grep "mtg-linux" | grep -v "grep" | grep -oE 'mtg-[0-9]+\.toml')
    for f in "${cfgs[@]}"; do
        local name id bind
        name=$(basename "$f")
        id=$(echo "${name}" | sed -E 's/mtg-([0-9]+)\.toml/\1/')
        bind=$(grep -E '^[[:space:]]*bind-to' "$f" | head -1 | cut -d'"' -f2)
        if echo "${running}" | grep -qx "${name}"; then
            echo -e "mtproto 入站 ${id}（${bind}）：${green}运行中${plain}"
        else
            echo -e "mtproto 入站 ${id}（${bind}）：${red}未运行${plain}"
        fi
    done
}

firewall_menu() {
    echo -e "${green}\t1.${plain} 安装防火墙"
    echo -e "${green}\t2.${plain} 查看防火墙端口规则（带编号）"
    echo -e "${green}\t3.${plain} 开放端口"
    echo -e "${green}\t4.${plain} 删除端口规则"
    echo -e "${green}\t5.${plain} 启用防火墙"
    echo -e "${green}\t6.${plain} 关闭防火墙"
    echo -e "${green}\t7.${plain} 查看防火墙状态"
    echo -e "${green}\t8.${plain} 允许/禁止 Ping（ICMP）"
    echo -e "${green}\t0.${plain} 返回主菜单"
    read -rp "请选择：" choice || return 0
    case "$choice" in
        0)
            show_menu
            ;;
        1)
            install_firewall
            firewall_menu
            ;;
        2)
            ufw status numbered
            firewall_menu
            ;;
        3)
            open_ports
            firewall_menu
            ;;
        4)
            delete_ports
            firewall_menu
            ;;
        5)
            ufw enable
            firewall_menu
            ;;
        6)
            ufw disable
            firewall_menu
            ;;
        7)
            ufw status verbose
            firewall_menu
            ;;
        8)
            toggle_ping
            firewall_menu
            ;;
        *)
            echo -e "${red}无效选项，请输入有效数字。${plain}\n"
            firewall_menu
            ;;
    esac
}

install_firewall() {
    if ! command -v ufw &> /dev/null; then
        echo "尚未安装 ufw 防火墙，正在安装……"
        apt-get update
        apt-get install -y ufw
    else
        echo "ufw 防火墙已安装。"
    fi

    # Check if the firewall is inactive
    if ufw status | grep -q "Status: active"; then
        echo "防火墙已处于启用状态。"
    else
        echo "正在启用防火墙……"
        # 开放 the necessary ports
        ufw allow ssh
        ufw allow http
        ufw allow https
        ufw allow 2053/tcp #webPort
        ufw allow 2096/tcp #subport

        # 启用 the firewall
        ufw --force enable
    fi
}

open_ports() {
    # Prompt the user to enter the ports they want to open
    read -rp "请输入要开放的端口（例如 80,443,2053 或范围 400-500）：" ports

    # Check if the input is valid
    if ! [[ $ports =~ ^([0-9]+|[0-9]+-[0-9]+)(,([0-9]+|[0-9]+-[0-9]+))*$ ]]; then
        echo "错误：输入无效，请输入以英文逗号分隔的端口列表或端口范围（例如 80,443,2053 或 400-500）。" >&2
        exit 1
    fi

    # 开放 the specified ports using ufw
    IFS=',' read -ra PORT_LIST <<< "$ports"
    for port in "${PORT_LIST[@]}"; do
        if [[ $port == *-* ]]; then
            # Split the range into start and end ports
            start_port=$(echo $port | cut -d'-' -f1)
            end_port=$(echo $port | cut -d'-' -f2)
            # 开放 the port range
            ufw allow $start_port:$end_port/tcp
            ufw allow $start_port:$end_port/udp
        else
            # 开放 the single port
            ufw allow "$port"
        fi
    done

    # Confirm that the ports are opened
    echo "已开放以下端口："
    for port in "${PORT_LIST[@]}"; do
        if [[ $port == *-* ]]; then
            start_port=$(echo $port | cut -d'-' -f1)
            end_port=$(echo $port | cut -d'-' -f2)
            # Check if the port range has been successfully opened
            (ufw status | grep -q "$start_port:$end_port") && echo "$start_port-$end_port"
        else
            # Check if the individual port has been successfully opened
            (ufw status | grep -q "$port") && echo "$port"
        fi
    done
}

delete_ports() {
    # Display current rules with numbers
    echo "当前 UFW 规则："
    ufw status numbered

    # Ask the user how they want to delete rules
    echo "请选择删除规则的方式："
    echo "1) 按规则编号"
    echo "2) 端口"
    read -rp "请输入选项（1 或 2）：" choice

    if [[ $choice -eq 1 ]]; then
        # Deleting by rule numbers
        read -rp "请输入要删除的规则编号（例如 1,2）：" rule_numbers

        # Validate the input
        if ! [[ $rule_numbers =~ ^([0-9]+)(,[0-9]+)*$ ]]; then
            echo "错误：输入无效，请输入英文逗号分隔的规则编号。" >&2
            exit 1
        fi

        # Split numbers into an array
        IFS=',' read -ra RULE_NUMBERS <<< "$rule_numbers"
        for rule_number in "${RULE_NUMBERS[@]}"; do
            # 删除 the rule by number
            ufw delete "$rule_number" || echo "删除规则编号 $rule_number 失败"
        done

        echo "所选规则已删除。"

    elif [[ $choice -eq 2 ]]; then
        # Deleting by ports
        read -rp "请输入要删除的端口（例如 80,443,2053 或范围 400-500）：" ports

        # Validate the input
        if ! [[ $ports =~ ^([0-9]+|[0-9]+-[0-9]+)(,([0-9]+|[0-9]+-[0-9]+))*$ ]]; then
            echo "错误：输入无效，请输入以英文逗号分隔的端口列表或端口范围（例如 80,443,2053 或 400-500）。" >&2
            exit 1
        fi

        # Split ports into an array
        IFS=',' read -ra PORT_LIST <<< "$ports"
        for port in "${PORT_LIST[@]}"; do
            if [[ $port == *-* ]]; then
                # Split the port range
                start_port=$(echo $port | cut -d'-' -f1)
                end_port=$(echo $port | cut -d'-' -f2)
                # 删除 the port range
                ufw delete allow $start_port:$end_port/tcp
                ufw delete allow $start_port:$end_port/udp
            else
                # 删除 a single port
                ufw delete allow "$port"
            fi
        done

        # Confirmation of deletion
        echo "已删除以下端口规则："
        for port in "${PORT_LIST[@]}"; do
            if [[ $port == *-* ]]; then
                start_port=$(echo $port | cut -d'-' -f1)
                end_port=$(echo $port | cut -d'-' -f2)
                # Check if the port range has been deleted
                (ufw status | grep -q "$start_port:$end_port") || echo "$start_port-$end_port"
            else
                # Check if the individual port has been deleted
                (ufw status | grep -q "$port") || echo "$port"
            fi
        done
    else
        echo "错误：选项无效，请输入 1 或 2。" >&2
        exit 1
    fi
}

# ufw has no command for ping: the echo-request rules in its before.rules
# files accept it, so toggling ping flips their target between ACCEPT and DROP.
ufw_ping_rule() {
    case "$1" in
        before.rules) echo "-A ufw-before-input -p icmp --icmp-type echo-request -j" ;;
        before6.rules) echo "-A ufw6-before-input -p icmpv6 --icmpv6-type echo-request -j" ;;
    esac
}

# Prints ACCEPT or DROP for the echo-request rule in the given rules file.
ufw_ping_target() {
    local rule
    rule=$(ufw_ping_rule "$1")
    grep -E "^${rule} (ACCEPT|DROP)[[:space:]]*$" "${ufw_rules_folder}/$1" 2>/dev/null | head -n 1 | awk '{print $NF}'
}

toggle_ping() {
    if ! command -v ufw &>/dev/null || [[ ! -f "${ufw_rules_folder}/before.rules" ]]; then
        LOGE "未安装 ufw，请先通过菜单选项 1 安装防火墙。"
        return 1
    fi
    local current
    current=$(ufw_ping_target before.rules)
    if [[ -z "${current}" ]]; then
        LOGE "未在 ${ufw_rules_folder}/before.rules 中找到 echo-request 规则，配置保持不变。"
        return 1
    fi

    local target
    if [[ "${current}" == "ACCEPT" ]]; then
        echo "服务器当前响应 Ping。"
        confirm "是否在 IPv4 和 IPv6 上禁止 Ping（ICMP echo 请求）？" "n" || return 0
        target="DROP"
    else
        echo "服务器当前忽略 Ping。"
        confirm "是否在 IPv4 和 IPv6 上允许 Ping（ICMP echo 请求）？" "n" || return 0
        target="ACCEPT"
    fi

    local file rule failed=0
    for file in before.rules before6.rules; do
        [[ -f "${ufw_rules_folder}/${file}" ]] || continue
        rule=$(ufw_ping_rule "${file}")
        # -i.bak, not a bare -i: BSD sed takes the argument after -i as the backup suffix.
        sed -E -i.bak "s/^(${rule}) (ACCEPT|DROP)([[:space:]]*)$/\1 ${target}\3/" "${ufw_rules_folder}/${file}"
        rm -f "${ufw_rules_folder}/${file}.bak"
        if [[ "$(ufw_ping_target "${file}")" != "${target}" ]]; then
            LOGE "无法更新 ${ufw_rules_folder}/${file} 中的 echo-request 规则。"
            failed=1
        fi
    done

    # ufw translates its status line, so read it in the C locale.
    if grep -q "Status: active" <<<"$(LC_ALL=C ufw status)"; then
        if ! ufw reload; then
            LOGE "ufw 重载失败：规则文件已更新，但运行中的防火墙仍在使用旧规则。"
            return 1
        fi
    else
        echo "防火墙当前未启用，将在启用后应用此更改。"
    fi
    [[ ${failed} == 0 ]] || return 1
    if [[ "${target}" == "DROP" ]]; then
        LOGI "现已禁止 Ping。"
    else
        LOGI "现已允许 Ping。"
    fi
}


show_usage() {
    echo "x-l 面板管理脚本（x-ui 技术名称及内部命令保持兼容）"
    echo ""
    echo "用法：x-ui [子命令]"
    echo "  x-ui                 进入中文交互管理菜单"
    echo "  x-ui start           启动面板服务"
    echo "  x-ui stop            停止面板服务"
    echo "  x-ui restart         重启面板服务与 xray"
    echo "  x-ui restart-xray    仅重启 xray 内核"
    echo "  x-ui status          查看服务运行状态"
    echo "  x-ui settings        查看面板端口、访问路径、凭据与运行状态"
    echo "  x-ui enable          设置开机自启"
    echo "  x-ui disable         取消开机自启"
    echo "  x-ui log             查看/清理日志"
    echo "  x-ui uninstall       卸载面板"
    echo "  x-ui help            显示此帮助"
}

show_menu() {
    echo -e ""
    echo -e "${green}╔════════════════════ x-l 面板管理菜单 ════════════════════╗${plain}"
    echo -e "  服务状态："
    show_status
    echo -e "${green}──────────────────── 账号与面板配置 ────────────────────────${plain}"
    echo -e "   ${green}1.${plain} 卸载面板"
    echo -e "   ${green}2.${plain} 重置用户名和密码"
    echo -e "   ${green}3.${plain} 修改 WebBasePath（访问路径）"
    echo -e "   ${green}4.${plain} 重置全部面板设置"
    echo -e "   ${green}5.${plain} 修改面板端口"
    echo -e "   ${green}6.${plain} 查看当前设置和访问信息"
    echo -e "${green}──────────────────────── 服务管理 ──────────────────────────${plain}"
    echo -e "   ${green}7.${plain} 启动面板"
    echo -e "   ${green}8.${plain} 停止面板"
    echo -e "   ${green}9.${plain} 重启面板"
    echo -e "   ${green}10.${plain} 重启 xray"
    echo -e "   ${green}11.${plain} 查看运行状态"
    echo -e "   ${green}12.${plain} 日志管理"
    echo -e "   ${green}13.${plain} 设置开机自启"
    echo -e "   ${green}14.${plain} 取消开机自启"
    echo -e "${green}──────────────────────── 系统维护 ──────────────────────────${plain}"
    echo -e "   ${green}15.${plain} 防火墙管理"
    echo -e "   ${green}16.${plain} BBR 网络拥塞控制管理"
    echo -e "   ${green}0.${plain} 退出脚本"
    echo -e "${green}╚═══════════════════════════════════════════════════════════╝${plain}"
    echo ""
    read -rp "请输入功能编号 [0-16]：" num || exit 0
    case "${num}" in
        0) exit 0 ;;
        1) check_install && uninstall ;;
        2) check_install && reset_user ;;
        3) check_install && reset_webbasepath ;;
        4) check_install && reset_config ;;
        5) check_install && set_port ;;
        6) check_install && check_config ;;
        7) check_install && start ;;
        8) check_install && stop ;;
        9) check_install && restart ;;
        10) check_install && restart_xray ;;
        11) check_install && status ;;
        12) check_install && show_log ;;
        13) check_install && enable ;;
        14) check_install && disable ;;
        15) firewall_menu ;;
        16) bbr_menu ;;
        *) LOGE "请输入正确的功能编号 [0-16]。" ;;
    esac
}

if [[ $# -gt 0 ]]; then
    case "$1" in
        start) check_install 0 && start 0 ;;
        stop) check_install 0 && stop 0 ;;
        restart) check_install 0 && restart 0 ;;
        restart-xray) check_install 0 && restart_xray 0 ;;
        status) check_install 0 && status 0 ;;
        settings) check_install 0 && check_config 0 ;;
        enable) check_install 0 && enable 0 ;;
        disable) check_install 0 && disable 0 ;;
        log) check_install 0 && show_log 0 ;;
        uninstall) check_install 0 && uninstall 0 ;;
        help|-h|--help) show_usage ;;
        *) LOGE "未知子命令：$1"; show_usage; exit 1 ;;
    esac
else
    show_menu
fi
