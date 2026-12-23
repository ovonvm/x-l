#!/bin/bash
# x-l 离线安装脚本，基于 3x-ui 原版 install.sh 精简。仅安装本地发布包，不访问网络。
red='\033[0;31m'
green='\033[0;32m'
blue='\033[0;34m'
yellow='\033[0;33m'
plain='\033[0m'

xui_folder="${XUI_MAIN_FOLDER:=/usr/local/x-ui}"
xui_service="${XUI_SERVICE:=/etc/systemd/system}"

# 仅允许 root 运行。
[[ $EUID -ne 0 ]] && echo -e "${red}错误：${plain}请使用 root 权限运行本脚本。\n" && exit 1

# 读取发行版类型。
if [[ -f /etc/os-release ]]; then
    source /etc/os-release
    release=$ID
elif [[ -f /usr/lib/os-release ]]; then
    source /usr/lib/os-release
    release=$ID
else
    echo "无法识别操作系统，请检查 /etc/os-release。" >&2
    exit 1
fi
echo "检测到操作系统：$release"

arch() {
    case "$(uname -m)" in
        x86_64 | x64 | amd64) echo 'amd64' ;;
        i*86 | x86) echo '386' ;;
        armv8* | armv8 | arm64 | aarch64) echo 'arm64' ;;
        armv7* | armv7 | arm) echo 'armv7' ;;
        armv6* | armv6) echo 'armv6' ;;
        armv5* | armv5) echo 'armv5' ;;
        s390x) echo 's390x' ;;
        *) echo -e "${green}Unsupported CPU architecture! ${plain}" && rm -f "$(realpath "$0")" && exit 1 ;;
    esac
}

echo "Arch: $(arch)"

# 非交互模式：显式设置 XUI_NONINTERACTIVE=1，或标准输入不是终端时自动启用。
# 非交互模式读取 XUI_* 环境变量及默认值，不会阻塞等待输入。
if [[ "${XUI_NONINTERACTIVE:-0}" == "1" ]] || [[ ! -t 0 ]]; then
    NONINTERACTIVE=1
else
    NONINTERACTIVE=0
fi
export NONINTERACTIVE
# 仅在终端交互安装时提示；无参数脚本函数调用沿用原版行为。
# 所有提示与结果均使用中文。

gen_random_string() {
    local length="$1"
    if command -v openssl > /dev/null 2>&1; then
        openssl rand -base64 $((length * 2)) 2>/dev/null | tr -dc "a-zA-Z0-9" | head -c "$length"
        return 0
    fi
    LC_ALL=C tr -dc "a-zA-Z0-9" < /dev/urandom | head -c "$length"
}

check_dependencies() {
    local cmd missing=()
    for cmd in tar gzip mktemp awk sed grep tr head tail cp mv rm mkdir chmod chown dirname hostname ps; do
        command -v "$cmd" > /dev/null 2>&1 || missing+=("$cmd")
    done
    if [[ ${#missing[@]} -gt 0 ]]; then
        echo -e "${red}缺少离线安装所需的基础命令：${missing[*]}${plain}" >&2
        exit 1
    fi
}

normalize_panel_port() {
    local port="${1//[[:space:]]/}"
    while [[ "$port" == 0* && "$port" != "0" ]]; do port="${port#0}"; done
    echo "$port"
}

is_port_in_use() {
    local port="$1"
    if command -v ss > /dev/null 2>&1; then
        ss -ltn 2>/dev/null | awk '{print $4}' | grep -Eq "(^|:)$port$"
    elif command -v netstat > /dev/null 2>&1; then
        netstat -lnt 2>/dev/null | awk '{print $4}' | grep -Eq "(^|:)$port$"
    elif command -v lsof > /dev/null 2>&1; then
        lsof -nP -iTCP:"$port" -sTCP:LISTEN > /dev/null 2>&1
    else
        return 1
    fi
}

select_panel_port() {
    local config_port=""
    if [[ "$NONINTERACTIVE" == "1" ]]; then
        if [[ -z "${XUI_PANEL_PORT:-}" ]]; then
            echo "54321"
            return 0
        fi
        config_port=$(normalize_panel_port "$XUI_PANEL_PORT")
        if ! [[ "$config_port" =~ ^[0-9]+$ ]] || ((config_port < 1 || config_port > 65535)); then
            echo "无效的面板端口：$XUI_PANEL_PORT（应为 1-65535）" >&2
            return 1
        fi
        if [[ "$config_port" == "2096" ]]; then
            echo "无效的面板端口：2096 是订阅服务默认端口，请更换其他端口。" >&2
            return 1
        fi
        echo "$config_port"
        return 0
    fi
    read -rp "是否自定义面板端口？（输入 y 自定义，默认随机生成）[y/N] " custom_port
    custom_port=${custom_port,,}
    if [[ "$custom_port" != "y" && "$custom_port" != "yes" ]]; then
        local rnd=""
        if command -v shuf > /dev/null 2>&1; then
            rnd=$(shuf -i 1024-62000 -n 1)
        else
            rnd=$((1024 + ($(od -An -N2 -tu2 /dev/urandom | tr -d "[:space:]") % 60977)))
        fi
        while is_port_in_use "$rnd" || [[ "$rnd" == "2096" ]]; do rnd=$((rnd + 1)); ((rnd > 62000)) && rnd=1024; done
        echo "已随机生成面板端口：$rnd" >&2
        echo "$rnd"
        return 0
    fi
    read -rp "请输入自定义面板端口（1-65535）：" config_port
    config_port=$(normalize_panel_port "$config_port")
    if ! [[ "$config_port" =~ ^[0-9]+$ ]] || ((config_port < 1 || config_port > 65535)); then
        echo "无效端口号：$config_port（应为 1-65535）" >&2
        return 1
    fi
    if [[ "$config_port" == "2096" ]]; then
        echo "无效端口号：2096 是订阅服务默认端口，请更换其他端口。" >&2
        return 1
    fi
    echo "$config_port"
}

load_xui_env() {
    local xui_env_file=""
    if [[ -n "${XUI_ENV_FILE:-}" ]]; then
        xui_env_file="$XUI_ENV_FILE"
    elif [[ -f /etc/default/x-ui ]]; then
        xui_env_file="/etc/default/x-ui"
    elif [[ -f /etc/sysconfig/x-ui ]]; then
        xui_env_file="/etc/sysconfig/x-ui"
    fi
    if [[ -n "$xui_env_file" ]]; then
        echo "读取已有 x-l 环境配置：$xui_env_file" >&2
        set -a; source "$xui_env_file"; set +a
    fi
}

normalize_xui_folder() {
    local folder="$1"
    while [[ "$folder" == */ && "$folder" != "/" ]]; do folder="${folder%/}"; done
    echo "$folder"
}

validate_host() {
    local host="$1"
    [[ "$host" =~ ^(localhost|([A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?))$ ]]
}

detect_local_ipv4() {
    local ip=""
    if command -v hostname > /dev/null 2>&1; then
        for candidate in $(hostname -I 2>/dev/null); do
            if [[ "$candidate" =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ && "$candidate" != 127.* ]]; then ip="$candidate"; break; fi
        done
    fi
    if [[ -z "$ip" ]] && command -v ip > /dev/null 2>&1; then
        ip=$(ip -4 -o addr show scope global 2>/dev/null | awk '{split($4,a,"/"); print a[1]; exit}')
    fi
    echo "${ip:-127.0.0.1}"
}

write_install_result() {
    local scheme="$1" host="$2" port="$3" wbp="$4" user="$5" pass="$6" token="$7" result_file="/etc/x-ui/install-result.env" tmp_file
    mkdir -p "$(dirname "$result_file")" || return 1
    tmp_file="${result_file}.tmp.$$"
    (
        umask 077
        {
            printf 'XUI_USERNAME=%q\n' "$user"
            printf 'XUI_PASSWORD=%q\n' "$pass"
            printf 'XUI_PANEL_PORT=%q\n' "$port"
            printf 'XUI_WEB_BASE_PATH=%q\n' "$wbp"
            printf 'XUI_ACCESS_URL=%q\n' "${scheme}://${host}:${port}/${wbp}"
            printf 'XUI_API_TOKEN=%q\n' "$token"
            printf 'XUI_DB_TYPE=%q\n' "sqlite"
        } > "$tmp_file"
    ) || return 1
    chmod 600 "$tmp_file" && mv -f "$tmp_file" "$result_file"
}

show_access_details() {
    local host="${xui_access_host:-$(detect_local_ipv4)}" port="${xui_live_port:-}" wbp="${xui_live_webpath:-}"
    local saved_user="" saved_pass="" saved_token="" saved_url="" saved_port="" saved_path=""
    local result_file="/etc/x-ui/install-result.env"
    if [[ -r "$result_file" ]]; then
        local saved_out
        saved_out=$(source "$result_file" >/dev/null 2>&1; printf "%s\n%s\n%s\n%s\n%s\n%s" "${XUI_USERNAME:-}" "${XUI_PASSWORD:-}" "${XUI_API_TOKEN:-}" "${XUI_ACCESS_URL:-}" "${XUI_PANEL_PORT:-}" "${XUI_WEB_BASE_PATH:-}")
        { IFS= read -r saved_user; IFS= read -r saved_pass; IFS= read -r saved_token; IFS= read -r saved_url; IFS= read -r saved_port; IFS= read -r saved_path; } <<< "$saved_out"
        [[ -z "$port" ]] && port="$saved_port"
        [[ -z "$wbp" ]] && wbp="$saved_path"
    fi
    echo ""
    echo -e "${green}============================================================${plain}"
    echo -e "${green}                  x-l 面板访问信息${plain}"
    echo -e "${green}============================================================${plain}"
    echo -e "  服务器地址：${green}${host}${plain}"
    echo -e "  面板端口：${green}${port}${plain}"
    echo -e "  WebBasePath：${green}${wbp}${plain}"
    local access_url="http://${host}:${port}/"
    [[ -n "$wbp" ]] && access_url+="${wbp}/"
    echo -e "  访问地址：${green}${access_url}${plain}"
    if [[ -n "$saved_user" && -n "$saved_pass" ]]; then
        echo -e "  用户名：${green}${saved_user}${plain}"
        echo -e "  密码：${green}${saved_pass}${plain}"
    else
        echo -e "  用户名/密码：${yellow}沿用已有凭据，脚本无法读取已有密码明文。${plain}"
        echo -e "                如忘记，请在 x-ui 管理菜单中重置用户名和密码。"
    fi
    [[ -n "$saved_token" ]] && echo -e "  API Token：${green}${saved_token}${plain}"
    echo -e "  数据库：${green}SQLite${plain}（/etc/x-ui/x-ui.db）"
    echo -e "${green}============================================================${plain}"
    echo -e "${yellow}请妥善保存以上登录信息，立即修改默认凭据。${plain}"
    echo ""
}

run_xui_setting() {
    local output=""
    if ! output=$("${xui_folder}/x-ui" setting "$@" 2>&1); then
        echo -e "${red}写入面板配置失败：${plain}$*" >&2
        printf "%s\n" "$output" >&2
        return 1
    fi
    printf "%s\n" "$output"
}

config_after_install() {
    echo -e "${yellow}正在读取当前面板配置……${plain}"
    local is_fresh="${xui_is_fresh_install:-1}"
    local settings="" parsed="" existing_hasDefaultCredential="" existing_port="" existing_webBasePath=""
    if ! settings=$("${xui_folder}/x-ui" setting -show 2>&1); then
        echo -e "${red}读取面板初始配置失败：${plain}" >&2; printf "%s\n" "${settings}" >&2; return 1
    fi
    parsed=$(printf "%s\n" "${settings}" | awk '$1=="hasDefaultCredential:" { if ($2=="true" || $2=="false") {c=$2; cc++} } $1=="port:" { if ($2 ~ /^[0-9]+$/) {p=$2; pc++} } $1=="webBasePath:" {w=$2; wc++} END { if (cc==1 && pc==1 && wc==1) printf "%s|%s|%s\n", c, p, w }')
    IFS="|" read -r existing_hasDefaultCredential existing_port existing_webBasePath <<< "${parsed}"
    existing_webBasePath="${existing_webBasePath#/}"; existing_webBasePath="${existing_webBasePath%/}"
    if [[ -z "${parsed}" || ( "${existing_hasDefaultCredential}" != "true" && "${existing_hasDefaultCredential}" != "false" ) || -z "${existing_port}" ]]; then
        echo -e "${red}面板初始配置输出格式异常，无法继续自动配置。${plain}" >&2; printf "%s\n" "${settings}" >&2; return 1
    fi

    local detected_ip="" server_ip=""
    detected_ip=$(detect_local_ipv4)
    if [[ "${NONINTERACTIVE}" == "1" ]]; then
        server_ip="${XUI_SERVER_IP:-${detected_ip}}"
        if ! validate_host "${server_ip}"; then echo -e "${red}无效的 XUI_SERVER_IP：${server_ip}${plain}" >&2; return 1; fi
        echo "访问地址中使用的主机：${server_ip}"
    else
        echo -e "${blue}第 1 步：确认访问面板使用的服务器 IP 或域名${plain}"
        echo "检测到本机内网地址：${detected_ip}"
        echo "云服务器请填写公网 IP 或已解析到本机的域名；本机测试可直接回车使用检测值。"
        while true; do
            read -rp "服务器 IP 或域名 [回车使用 ${detected_ip}]：" server_ip
            server_ip="${server_ip:-${XUI_SERVER_IP:-${detected_ip}}}"
            if validate_host "${server_ip}"; then break; fi
            echo -e "${red}地址格式不正确，请输入 IPv4、IPv6 以外的普通域名或 localhost。${plain}" >&2; unset server_ip
        done
    fi

    local final_port="${existing_port}" final_path="${existing_webBasePath}" final_user="" final_pass="" final_token=""
    local output="" changed_credentials="false" result_port="" result_path="" result_file="/etc/x-ui/install-result.env"
    local saved_user="" saved_pass="" saved_token="" saved_url="" saved_port="" saved_path="" saved_out=""
    if [[ "${is_fresh}" == "1" ]]; then
        echo -e "${blue}第 2 步：选择面板端口${plain}"
        if ! final_port=$(select_panel_port); then echo -e "${red}获取面板端口失败。${plain}" >&2; return 1; fi
        final_path="${XUI_WEB_BASE_PATH:-$(gen_random_string 18)}"
        final_path="${final_path#/}"; final_path="${final_path%/}"
        if [[ -z "${final_path}" || ! "${final_path}" =~ ^[A-Za-z0-9._~-]+$ ]]; then echo -e "${red}WebBasePath 只能包含字母、数字及 . _ ~ -，且不能为空。${plain}" >&2; return 1; fi
        if ! output=$(run_xui_setting -port "${final_port}") || ! grep -Fq "Port set successfully: ${final_port}" <<< "${output}"; then echo -e "${red}设置面板端口失败。${plain}" >&2; return 1; fi
        if [[ "${existing_hasDefaultCredential}" == "true" ]]; then
            echo -e "${blue}第 3 步：生成安全的登录凭据与 WebBasePath${plain}"
            final_user="${XUI_USERNAME:-$(gen_random_string 10)}"
            final_pass="${XUI_PASSWORD:-$(gen_random_string 10)}"
            if [[ -z "${final_user}" || -z "${final_pass}" ]]; then echo -e "${red}生成登录凭据失败。${plain}" >&2; return 1; fi
            if ! output=$(run_xui_setting -username "${final_user}" -password "${final_pass}") || ! grep -Fq "Username and password updated successfully" <<< "${output}"; then echo -e "${red}设置用户名和密码失败。${plain}" >&2; return 1; fi
            changed_credentials="true"
        fi
        if ! output=$(run_xui_setting -webBasePath "${final_path}") || ! grep -Fq "Base URI path set successfully" <<< "${output}"; then echo -e "${red}设置 WebBasePath 失败。${plain}" >&2; return 1; fi
        result_port="${final_port}"; result_path="${final_path}"
    else
        echo -e "${blue}第 2 步：保留已有面板端口与 WebBasePath${plain}"
        echo "面板端口：${existing_port}"
        echo "WebBasePath：${existing_webBasePath:-/（根路径）}"
        result_port="${existing_port}"; result_path="${existing_webBasePath}"
        if [[ "${existing_hasDefaultCredential}" == "true" ]]; then
            echo -e "${blue}第 3 步：检测到默认登录凭据，生成新的用户名和密码${plain}"
            final_user="${XUI_USERNAME:-$(gen_random_string 10)}"
            final_pass="${XUI_PASSWORD:-$(gen_random_string 10)}"
            if [[ -z "${final_user}" || -z "${final_pass}" ]]; then echo -e "${red}生成登录凭据失败。${plain}" >&2; return 1; fi
            if ! output=$(run_xui_setting -username "${final_user}" -password "${final_pass}") || ! grep -Fq "Username and password updated successfully" <<< "${output}"; then echo -e "${red}设置用户名和密码失败。${plain}" >&2; return 1; fi
            changed_credentials="true"
        else
            echo "检测到非默认登录凭据，保留已有用户名和密码。"
        fi
    fi

    # 仅首次安装尚无令牌时由 CLI 生成一次；重装或升级绝不调用会轮换令牌的接口。
    if [[ "${is_fresh}" == "1" && "${changed_credentials}" == "true" ]]; then
        final_token=$("${xui_folder}/x-ui" setting -getApiToken 2>/dev/null | grep -m1 "^apiToken: " | cut -d" " -f2- || true)
        if [[ -z "${final_token}" ]]; then echo -e "${yellow}警告：未能生成初始 API Token，可稍后在面板中创建。${plain}" >&2; fi
    fi
    # 已有安装从安装信息文件保留令牌；升级旧版且没有该文件时无法读取明文令牌，不会擅自轮换。
    if [[ "${is_fresh}" != "1" && -r "${result_file}" ]]; then
        saved_out=$(source "${result_file}" >/dev/null 2>&1; printf "%s\n%s\n%s\n%s\n%s\n%s" "${XUI_USERNAME:-}" "${XUI_PASSWORD:-}" "${XUI_API_TOKEN:-}" "${XUI_ACCESS_URL:-}" "${XUI_PANEL_PORT:-}" "${XUI_WEB_BASE_PATH:-}")
        { IFS= read -r saved_user; IFS= read -r saved_pass; IFS= read -r saved_token; IFS= read -r saved_url; IFS= read -r saved_port; IFS= read -r saved_path; } <<< "${saved_out}"
        final_token="${saved_token}"
        if [[ "${changed_credentials}" != "true" ]]; then final_user="${saved_user}"; final_pass="${saved_pass}"; fi
    fi
    if [[ "${is_fresh}" != "1" && -z "${final_token}" ]]; then echo -e "${yellow}提示：未找到可保留的 API Token，本次不写入令牌；已有数据库中的令牌保持不变。${plain}" >&2; fi
    if [[ "${changed_credentials}" == "true" || -r "${result_file}" || -n "${final_token}" ]]; then
        if ! write_install_result "http" "${server_ip}" "${result_port}" "${result_path}" "${final_user}" "${final_pass}" "${final_token}"; then echo -e "${red}保存安装结果失败：${result_file}${plain}" >&2; return 1; fi
    fi
    xui_access_host="${server_ip}"; xui_live_port="${result_port}"; xui_live_webpath="${result_path}"
    show_access_details
    echo -e "${green}面板基础配置完成，数据库使用 SQLite。${plain}"
    return 0
}

# 从本地发布包安装 x-l 服务；全流程不下载任何文件。
install_x-ui() {
    load_xui_env
    xui_folder="$(normalize_xui_folder "${XUI_MAIN_FOLDER:-/usr/local/x-ui}")"
    local script_dir="" pkg_dir=""
    script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" >/dev/null 2>&1 && pwd -P)" || { echo -e "${red}无法确定安装脚本所在目录。${plain}" >&2; exit 1; }
    if [[ -f "${script_dir}/x-ui" && -x "${script_dir}/x-ui" ]]; then
        pkg_dir="${script_dir}"
    elif [[ -f "${script_dir}/x-ui/x-ui" && -x "${script_dir}/x-ui/x-ui" ]]; then
        pkg_dir="${script_dir}/x-ui"
    else
        echo -e "${red}未找到本地发布包。${plain}" >&2
        echo "请先解压 x-l-linux-amd64.tar.gz，再进入解压得到的 x-ui 目录运行：sudo bash ./install.sh" >&2
        exit 1
    fi
    if [[ "$(arch)" != "amd64" && "$(uname -m)" != "x86_64" ]]; then
        echo -e "${red}当前安装包仅支持 Linux x86_64（amd64）。${plain}" >&2; exit 1
    fi
    if [[ "${pkg_dir}" == "${xui_folder}" ]]; then
        echo -e "${red}请不要直接在 /usr/local/x-ui 中运行安装脚本，请先将压缩包解压到临时目录。${plain}" >&2; exit 1
    fi
    if [[ ! -f "${pkg_dir}/x-ui.sh" || ! -s "${pkg_dir}/x-ui" ]]; then
        echo -e "${red}发布包不完整：缺少可执行文件 x-ui 或管理脚本 x-ui.sh。${plain}" >&2; exit 1
    fi
    local unit_source=""
    if [[ "${release}" == "alpine" ]]; then
        [[ -s "${pkg_dir}/x-ui.rc" ]] || { echo -e "${red}Alpine 发布包缺少 OpenRC 脚本 x-ui.rc。${plain}" >&2; exit 1; }
    else
        case "${release}" in
            ubuntu | debian | armbian) unit_source="x-ui.service.debian" ;;
            arch | manjaro | parch) unit_source="x-ui.service.arch" ;;
            *) unit_source="x-ui.service.rhel" ;;
        esac
        [[ -s "${pkg_dir}/${unit_source}" ]] || { echo -e "${red}发布包缺少 systemd 服务文件：${unit_source}${plain}" >&2; exit 1; }
        command -v systemctl > /dev/null 2>&1 || { echo -e "${red}未找到 systemctl，当前系统无法安装为 systemd 服务。${plain}" >&2; exit 1; }
    fi

    echo -e "${blue}开始离线安装 x-l……${plain}"
    local install_parent="" stage="" backup="" transaction_active=0
    local xui_is_fresh_install=1 had_etc=0 had_cli=0 had_log=0 had_unit=0 old_active=0 old_enabled=0
    local unit_file="/etc/systemd/system/x-ui.service"
    [[ "${release}" == "alpine" ]] && unit_file="/etc/init.d/x-ui"

    # 任一步失败都恢复原程序、CLI、数据库、安装结果文件及服务状态。
    rollback_install() {
        echo -e "${yellow}安装未完成，正在回滚已做的更改……${plain}" >&2
        if [[ "${release}" == "alpine" ]]; then rc-service x-ui stop >/dev/null 2>&1 || true; else systemctl stop x-ui >/dev/null 2>&1 || true; fi
        if [[ "${transaction_active}" == "1" ]]; then
            rm -rf "${xui_folder}"
            if [[ -n "${backup}" && -d "${backup}" ]]; then
                mv "${backup}" "${xui_folder}" || echo -e "${red}回滚提示：旧安装备份位于 ${backup}${plain}" >&2
            fi
            if [[ "${had_etc}" == "1" && -d "${stage}/previous-etc" ]]; then
                rm -rf /etc/x-ui; mv "${stage}/previous-etc" /etc/x-ui || echo -e "${red}回滚提示：旧数据库备份位于 ${stage}/previous-etc${plain}" >&2
            elif [[ "${had_etc}" == "0" ]]; then rm -rf /etc/x-ui; fi
            rm -f /usr/bin/x-ui
            if [[ "${had_cli}" == "1" && -e "${stage}/previous-cli" ]]; then cp -a "${stage}/previous-cli" /usr/bin/x-ui || true; fi
            if [[ "${had_log}" == "0" ]]; then rm -rf /var/log/x-ui; fi
        fi
        if [[ "${release}" == "alpine" ]]; then
            rc-service x-ui stop >/dev/null 2>&1 || true
            if [[ "${had_unit}" == "1" && -e "${stage}/previous-unit" ]]; then cp -a "${stage}/previous-unit" "${unit_file}" || true; else rm -f "${unit_file}"; rc-update del x-ui default >/dev/null 2>&1 || true; fi
            [[ "${old_active}" == "1" && "${had_unit}" == "1" ]] && rc-service x-ui start >/dev/null 2>&1 || true
        else
            if [[ "${had_unit}" == "1" && -e "${stage}/previous-unit" ]]; then cp -a "${stage}/previous-unit" "${unit_file}" || true; else rm -f "${unit_file}"; rm -f /etc/systemd/system/multi-user.target.wants/x-ui.service; fi
            systemctl daemon-reload >/dev/null 2>&1 || true
            if [[ "${had_unit}" == "1" ]]; then
                if [[ "${old_enabled}" == "1" ]]; then systemctl enable x-ui >/dev/null 2>&1 || true; else systemctl disable x-ui >/dev/null 2>&1 || true; fi
                if [[ "${old_active}" == "1" ]]; then systemctl restart x-ui >/dev/null 2>&1 || true; fi
            else systemctl reset-failed x-ui >/dev/null 2>&1 || true; fi
        fi
        rm -rf "${stage}"
        rm -f "/etc/systemd/system/x-ui.service.tmp."* 2>/dev/null || true
    }
    fail_install() {
        echo -e "${red}${1}${plain}" >&2
        rollback_install
        exit 1
    }

    install_parent="$(dirname "${xui_folder}")"
    mkdir -p "${install_parent}" || { echo -e "${red}无法创建目录：${install_parent}${plain}" >&2; exit 1; }
    stage="$(mktemp -d)" || { echo -e "${red}无法创建临时目录。${plain}" >&2; exit 1; }
    if ! cp -a "${pkg_dir}" "${stage}/x-ui"; then echo -e "${red}复制本地发布包失败。${plain}" >&2; rm -rf "${stage}"; exit 1; fi

    if [[ -d "${xui_folder}" || -e /etc/x-ui/x-ui.db ]]; then xui_is_fresh_install=0; fi
    if [[ -e /etc/x-ui ]]; then cp -a /etc/x-ui "${stage}/previous-etc" || { echo -e "${red}无法备份数据库目录。${plain}" >&2; rm -rf "${stage}"; exit 1; }; had_etc=1; fi
    if [[ -e /usr/bin/x-ui ]]; then cp -a /usr/bin/x-ui "${stage}/previous-cli" || { echo -e "${red}无法备份现有管理脚本。${plain}" >&2; rm -rf "${stage}"; exit 1; }; had_cli=1; fi
    if [[ -e "${unit_file}" ]]; then cp -a "${unit_file}" "${stage}/previous-unit" || { echo -e "${red}无法备份现有服务文件。${plain}" >&2; rm -rf "${stage}"; exit 1; }; had_unit=1; fi
    [[ -d /var/log/x-ui ]] && had_log=1

    if [[ -d "${xui_folder}" ]]; then
        echo -e "${yellow}检测到已有安装，正在停止旧服务并备份……${plain}"
        if [[ "${release}" == "alpine" ]]; then
            rc-service x-ui status >/dev/null 2>&1 && old_active=1
            rc-service x-ui stop >/dev/null 2>&1 || true
        else
            systemctl is-active --quiet x-ui && old_active=1
            systemctl is-enabled --quiet x-ui && old_enabled=1
            systemctl stop x-ui >/dev/null 2>&1 || true
        fi
        backup="${stage}/previous-install"
        if ! mv "${xui_folder}" "${backup}"; then
            [[ "${old_active}" == "1" ]] && systemctl start x-ui >/dev/null 2>&1 || true
            rm -rf "${stage}"; echo -e "${red}无法备份已有安装目录：${xui_folder}${plain}" >&2; exit 1
        fi
    fi
    transaction_active=1
    if ! mv "${stage}/x-ui" "${xui_folder}"; then
        transaction_active=0
        [[ -n "${backup}" && -d "${backup}" ]] && mv "${backup}" "${xui_folder}"
        rm -rf "${stage}"; [[ "${old_active}" == "1" ]] && systemctl start x-ui >/dev/null 2>&1 || true
        echo -e "${red}写入安装目录失败，已保留原版本。${plain}" >&2; exit 1
    fi
    if [[ -n "${backup}" && -d "${backup}/bin" ]]; then
        shopt -s nullglob
        for old_file in "${backup}/bin"/*; do
            old_name="$(basename "${old_file}")"
            case "${old_name}" in xray-linux-* | mtg-linux-* | xray | mtg | xui | x-ui) continue ;; esac
            [[ -e "${xui_folder}/bin/${old_name}" ]] || { mkdir -p "${xui_folder}/bin"; cp -a "${old_file}" "${xui_folder}/bin/${old_name}"; }
        done
        shopt -u nullglob
    fi
    chown -R root:root "${xui_folder}"
    chmod +x "${xui_folder}/x-ui" "${xui_folder}/x-ui.sh" "${xui_folder}/bin/"* 2>/dev/null || true
    mkdir -p /var/log/x-ui /etc/x-ui
    cp -f "${xui_folder}/x-ui.sh" /usr/bin/x-ui.tmp.@$ && chown root:root /usr/bin/x-ui.tmp.@$ && chmod +x /usr/bin/x-ui.tmp.@$ && mv -f /usr/bin/x-ui.tmp.@$ /usr/bin/x-ui || { rm -f /usr/bin/x-ui.tmp.@$; fail_install "安装管理脚本到 /usr/bin/x-ui 失败。"; }

    config_after_install || fail_install "面板基础配置失败，已停止安装。"
    echo -e "${yellow}正在初始化 SQLite 数据库……${plain}"
    (cd "${xui_folder}" && ./x-ui migrate) || fail_install "数据库初始化失败，已停止安装。"

    if [[ "${release}" == "alpine" ]]; then
        cp -f "${xui_folder}/x-ui.rc" "${unit_file}" && chmod +x "${unit_file}" || fail_install "安装 OpenRC 服务失败。"
        rc-update add x-ui default >/dev/null 2>&1 || true
        rc-service x-ui restart || fail_install "启动 x-ui 服务失败，请运行 rc-service x-ui status 查看原因。"
        sleep 2
        rc-service x-ui status >/dev/null 2>&1 || fail_install "服务启动后未能保持运行，请运行 rc-service x-ui status 查看原因。"
    else
        local unit_tmp="/etc/systemd/system/x-ui.service.tmp.@$"
        sed "s#/usr/local/x-ui#${xui_folder}#g" "${xui_folder}/${unit_source}" > "${unit_tmp}" && chown root:root "${unit_tmp}" && chmod 644 "${unit_tmp}" && mv -f "${unit_tmp}" "${unit_file}" || { rm -f "${unit_tmp}"; fail_install "安装 systemd 服务文件失败。"; }
        systemctl daemon-reload || fail_install "重新加载 systemd 配置失败。"
        systemctl enable x-ui || fail_install "设置 x-ui 开机自启失败。"
        systemctl restart x-ui || fail_install "启动 x-ui 服务失败，请运行 journalctl -u x-ui -n 80 --no-pager 查看原因。"
        sleep 2
        systemctl is-active --quiet x-ui || fail_install "服务启动后未能保持运行，请运行 journalctl -u x-ui -n 80 --no-pager 查看原因。"
    fi
    transaction_active=0
    rm -rf "${stage}"
    echo -e "${green}x-l 安装完成，服务已启动。${plain}"
    show_access_details
    echo -e "${blue}管理命令${plain}：x-ui（管理菜单）、x-ui start | stop | restart | status | log | settings | enable | disable | uninstall"
    echo -e "首次登录后请立即修改登录凭据，并将面板收尾配置为仅使用受信任网络访问。"
}

echo -e "${green}正在检查离线安装环境……${plain}"
check_dependencies
install_x-ui "$@"
