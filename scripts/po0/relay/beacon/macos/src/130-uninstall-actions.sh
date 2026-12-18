remove_file_if_exists() {
    local label="$1"
    local path="$2"
    [[ -n "${path}" ]] || return 0
    if [[ -e "${path}" || -L "${path}" ]]; then
        if rm -f -- "${path}"; then
            printf '已删除%s：%s\n' "${label}" "${path}"
        else
            printf '删除%s失败：%s\n' "${label}" "${path}" >&2
            return 1
        fi
    else
        printf '%s不存在：%s\n' "${label}" "${path}"
    fi
}

remove_cron_for_uninstall() {
    if command -v crontab >/dev/null 2>&1 || launchd_supported; then
        remove_cron
    else
        echo "未找到 crontab 命令，且当前环境不能使用 macOS launchd，跳过定时上报删除。"
    fi
}

uninstall_self_report_interactive() {
    local install_path config_path log_path official_log remove_data errors=0
    install_path="$(canonical_install_path)"
    beacon_check_destination "$install_path" || return 1
    config_path="$(canonical_config_file)"
    log_path="$(self_report_log_path)"
    official_log="$(schedule_channel_log_path official)"
    echo "卸载会删除本脚本管理的定时上报、本机安装脚本和 Beacon Location Helper。"
    echo "本机安装脚本：${install_path}"
    echo "配置文件和日志默认保留，后续可选择是否一起删除。"
    if ! prompt_yes_no "确认卸载 PO0 防火墙 客户端" "n"; then
        echo "已取消。"
        return 2
    fi
    remove_cron_for_uninstall || { self_report_incomplete "计划任务删除失败，已保留客户端与配置。"; return 1; }
    remove_macos_location_permission_helper_app || errors=1
    remove_file_if_exists "本机脚本" "${install_path}" || errors=1
    if prompt_yes_no "是否同时删除配置文件和日志" "n"; then
        remove_data="1"
    else
        remove_data="0"
    fi
    if [[ "${remove_data}" == "1" ]]; then
        remove_file_if_exists "配置文件" "${config_path}" || errors=1
        if [[ "$official_log" != "$log_path" && ( -e "$official_log" || -L "$official_log" ) ]]; then
            if beacon_owned_file "$official_log" && [[ ! "$official_log" -ef "$CONFIG_FILE" ]]; then
                remove_file_if_exists "上报日志" "$official_log" || errors=1
            else
                printf '无法确认上报日志归属，已保留：%s\n' "$official_log" >&2
                errors=1
            fi
        fi
        remove_file_if_exists "日志文件" "${log_path}" || errors=1
        remove_file_if_exists "IP 探测状态" "$(ip_check_state_file)" || errors=1
    else
        echo "已保留配置文件：${config_path}"
        echo "已保留上报日志：${official_log}"
    fi
    if [[ "${CONFIG_FILE_EXPLICIT:-0}" == "1" && "${CONFIG_FILE}" != "${config_path}" ]]; then
        echo "自定义配置文件未删除：${CONFIG_FILE}"
    fi
    if [[ "${errors}" == "1" ]]; then
        self_report_incomplete "卸载已执行，但有项目删除失败。"
        return 1
    fi
    self_report_completed "卸载已完成。"
}
