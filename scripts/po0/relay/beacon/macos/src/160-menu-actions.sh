configure_official_interactive() {
    local previous_tokens="${PO0_FIREWALL_TOKENS}"
    print_panel_section "PO0 防火墙参数"
    po0_firewall_read_tokens_interactive || { PO0_FIREWALL_TOKENS="${previous_tokens}"; return 1; }
    if [[ -z "$PO0_FIREWALL_TOKENS" ]]; then
        PO0_FIREWALL_TOKENS="$previous_tokens"
        clear_official_tokens_interactive
    else
        save_official_accounts "$previous_tokens"
    fi
}

show_current_config() {
    print_title 'PO0 防火墙 · 本机配置'
    show_channel_config official
    print_panel_row '上报通知' "$(notify_status_label)"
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
    local previous_force rc
    if ! config_complete; then
        configure_interactive || return 1
    fi
    if should_skip_wifi_ssid_report; then
        if prompt_yes_no "当前 Wi-Fi SSID \"${WIFI_SKIP_LAST_SSID}\" 在跳过列表中，是否强制上报本次" "n"; then
            previous_force="${FORCE_REPORT}"
            FORCE_REPORT="1"
            report_once
            rc=$?
            FORCE_REPORT="${previous_force}"
            return "${rc}"
        fi
    fi
    report_once
}

official_status_interactive() {
    local previous_status rc
    previous_status="${OFFICIAL_STATUS_ONLY}"
    OFFICIAL_STATUS_ONLY="1"
    report_once
    rc="$?"
    OFFICIAL_STATUS_ONLY="${previous_status}"
    return "${rc}"
}

install_cron_interactive() {
    local channel="${1:-all}"
    if [[ "$channel" == all ]]; then install_cron all; return $?; fi
    schedule_channel_configured "$channel" || { printf '请先在「官方账号与槽位」中保存 Token。\n'; return 1; }
    install_cron "$channel"
}
