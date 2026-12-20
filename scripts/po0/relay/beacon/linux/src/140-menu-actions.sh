official_read_secret_prompt() {
    local prompt="$1" value="" line="" separator=""
    while true; do
        if [[ -r /dev/tty && -w /dev/tty ]] && { : < /dev/tty; } 2>/dev/null; then
            printf '%s' "${prompt}" > /dev/tty || return 1
            IFS= read -r line < /dev/tty || break
        else
            printf '%s' "${prompt}" >&2
            IFS= read -r line || break
        fi
        [[ -n "$(trim "${line}")" ]] || break
        value="${value}${separator}${line}"
        [[ "${value}" == "-" ]] && break
        separator=$'\n'
        prompt='继续输入（空行结束）: '
    done
    printf '%s\n' "${value}"
}

configure_official_interactive() {
    local token_input previous_tokens="${PO0_FIREWALL_TOKENS:-}"
    print_panel_section "PO0 防火墙参数"
    print_panel_row "当前官方 Token" "${PO0_FIREWALL_TOKENS:-未设置}"
    print_official_account_help
    token_input="$(official_read_secret_prompt '输入官方 Token（空行结束）: ')" || return 1
    token_input="$(trim "${token_input}")"
    case "${token_input}" in
        "") return 0 ;;
        "-") clear_official_tokens_interactive; return $? ;;
    esac
    PO0_FIREWALL_TOKENS="$(official_normalize_tokens "$token_input")"
    if [[ -z "$PO0_FIREWALL_TOKENS" ]] || ! official_validate_tokens; then
        PO0_FIREWALL_TOKENS="$previous_tokens"
        return 1
    fi
    save_official_accounts "$previous_tokens"
}

show_current_config() {
    print_title 'PO0 防火墙 · 本机配置'
    show_channel_config official
    print_panel_section '网络与 Wi-Fi'
    print_panel_row '网络变化触发' "$(network_trigger_label)"
    print_panel_row 'SSID 跳过' "${SKIP_WIFI_SSIDS:-未设置}"
    print_panel_section '文件位置'
    print_panel_row '配置文件' "$CONFIG_FILE"
}

configure_interactive() {
    configure_official_interactive
}

run_once_interactive() {
    local rc previous_force skip_ssid
    if ! config_complete; then
        configure_interactive || return 1
    fi
    skip_ssid="$(wifi_ssid_report_skip_match 2>/dev/null || true)"
    if [[ -n "${skip_ssid}" ]] && ! force_report_enabled; then
        if prompt_yes_no "当前 Wi-Fi SSID \"${skip_ssid}\" 在跳过列表中，是否强制上报一次" "n"; then
            previous_force="${FORCE_REPORT:-}"
            FORCE_REPORT="1"
            report_once
            rc=$?
            FORCE_REPORT="${previous_force}"
            return "${rc}"
        fi
    fi
    report_once
}

install_cron_interactive() {
    local channel="${1:-all}"
    if [[ "$channel" == all ]]; then install_cron all; return $?; fi
    schedule_channel_configured "$channel" || { printf '请先在「官方账号与槽位」中保存 Token。\n'; return 1; }
    install_cron "$channel"
}
