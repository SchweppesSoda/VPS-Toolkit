schedule_paused() {
    case "$(to_lower "${SCHEDULE_PAUSED}")" in
        1|true|yes|y) return 0 ;;
        *) return 1 ;;
    esac
}

config_complete() {
    [[ -n "${PO0_FIREWALL_TOKENS:-}" ]]
}

pause_before_return() {
    read_prompt "按回车返回菜单..." >/dev/null || true
}

cron_interval_label() {
    local minutes="$1"
    if [[ "${minutes}" =~ ^[0-9]+$ ]]; then
        printf '每 %s 分钟' "$((10#${minutes}))"
    else
        printf '每 %s 分钟' "${minutes}"
    fi
}

cron_interval_label_from_minutes() {
    local minutes="$1"
    [[ "${minutes}" =~ ^[0-9]+$ && "${minutes}" -ge 1 ]] || return 1
    cron_interval_label "$((10#${minutes}))"
}
