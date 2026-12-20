write_env_assignment() {
    local name="$1"
    local value="$2"
    printf '%s=%s\n' "${name}" "$(sh_quote "${value}")"
}

load_saved_config() {
    [[ -r "$CONFIG_FILE" ]] || return 0
    # This file is created by this script with chmod 600 and may contain secrets.
    # shellcheck disable=SC1090
    . "$CONFIG_FILE" || return 1
}

apply_env_overrides() {
    [[ -n "${ENV_IP_CHECK_URL}" ]] && IP_CHECK_URL="${ENV_IP_CHECK_URL}"
    [[ -n "${ENV_IP_CHECK_URLS}" ]] && IP_CHECK_URLS="${ENV_IP_CHECK_URLS}"
    [[ -n "${ENV_NOTIFY}" ]] && NOTIFY="${ENV_NOTIFY}"
    [[ "${ENV_SKIP_WIFI_SSIDS_SET}" == "1" ]] && SKIP_WIFI_SSIDS="${ENV_SKIP_WIFI_SSIDS}"
    if [[ "${ENV_FIREWALL_TOKENS_SET}" == "1" ]]; then
        if [[ "$ENV_FIREWALL_TOKENS" != "$PO0_FIREWALL_TOKENS" ]]; then PO0_FIREWALL_ROUTES=""; fi
        PO0_FIREWALL_TOKENS="${ENV_FIREWALL_TOKENS}"
    fi
    [[ -n "${PO0_OUTBOUND_IP_REPORT_IP_CHECK_URL+x}" ]] && IP_CHECK_URL="${PO0_OUTBOUND_IP_REPORT_IP_CHECK_URL}"
    [[ -n "${PO0_OUTBOUND_IP_REPORT_IP_CHECK_URLS+x}" ]] && IP_CHECK_URLS="${PO0_OUTBOUND_IP_REPORT_IP_CHECK_URLS}"
    if [[ -n "${PO0_OUTBOUND_IP_REPORT_INSTALL_PATH+x}" ]]; then
        INSTALL_PATH="${PO0_OUTBOUND_IP_REPORT_INSTALL_PATH}"
    fi
    [[ -n "${PO0_OUTBOUND_IP_REPORT_PAUSED+x}" ]] && SCHEDULE_PAUSED="${PO0_OUTBOUND_IP_REPORT_PAUSED}"
    [[ -n "${PO0_OUTBOUND_IP_REPORT_NOTIFY+x}" ]] && NOTIFY="${PO0_OUTBOUND_IP_REPORT_NOTIFY}"
    [[ -n "${PO0_OUTBOUND_IP_REPORT_SKIP_WIFI_SSIDS+x}" ]] && SKIP_WIFI_SSIDS="${PO0_OUTBOUND_IP_REPORT_SKIP_WIFI_SSIDS}"
    SKIP_WIFI_SSIDS="$(normalize_wifi_ssid_skip_list "${SKIP_WIFI_SSIDS:-}")"
}

save_config_file() {
    local dir tmp old_umask
    [[ ! -L "$CONFIG_FILE" ]] || { printf '不能保存到符号链接。\n' >&2; return 1; }
    if notify_enabled; then
        NOTIFY="1"
    else
        NOTIFY="0"
    fi
    SKIP_WIFI_SSIDS="$(normalize_wifi_ssid_skip_list "${SKIP_WIFI_SSIDS:-}")"
    dir="$(path_dirname "${CONFIG_FILE}")"
    mkdir -p "${dir}" || return 1
    tmp="${CONFIG_FILE}.tmp.$$"
    old_umask="$(umask)"
    umask 077
    {
        printf '# PO0 official firewall settings. Private local configuration.\n'
        write_env_assignment "OFFICIAL_TIMER_ENABLED" "${OFFICIAL_TIMER_ENABLED:-1}"
        write_env_assignment "OFFICIAL_NETWORK_ENABLED" "${OFFICIAL_NETWORK_ENABLED:-1}"
        write_env_assignment "OFFICIAL_INTERVAL_SECONDS" "${OFFICIAL_INTERVAL_SECONDS:-600}"
        write_env_assignment "OFFICIAL_AUTO_ENABLED" "${OFFICIAL_AUTO_ENABLED:-1}"
        write_env_assignment "PO0_FIREWALL_ROUTES" "${PO0_FIREWALL_ROUTES:-}"
        write_env_assignment "PO0_FIREWALL_NAMES" "${PO0_FIREWALL_NAMES:-}"
        write_env_assignment "IP_CHECK_URL" "${IP_CHECK_URL}"
        write_env_assignment "IP_CHECK_URLS" "${IP_CHECK_URLS}"
        write_env_assignment "INSTALL_PATH" "${INSTALL_PATH}"
        write_env_assignment "SCHEDULE_PAUSED" "${SCHEDULE_PAUSED}"
        write_env_assignment "NOTIFY" "${NOTIFY}"
        write_env_assignment "SKIP_WIFI_SSIDS" "${SKIP_WIFI_SSIDS}"
        write_env_assignment "PO0_FIREWALL_TOKENS" "${PO0_FIREWALL_TOKENS}"
    } > "${tmp}" || {
        umask "${old_umask}"
        rm -f "${tmp}" 2>/dev/null || true
        return 1
    }
    umask "${old_umask}"
    mv -f "${tmp}" "${CONFIG_FILE}" || return 1
    chmod 600 "${CONFIG_FILE}" 2>/dev/null || true
    self_report_completed "配置已保存：${CONFIG_FILE}"
}
