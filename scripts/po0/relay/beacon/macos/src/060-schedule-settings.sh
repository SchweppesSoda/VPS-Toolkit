schedule_paused() {
    case "$(to_lower "${SCHEDULE_PAUSED}")" in
        1|true|yes|y) return 0 ;;
        *) return 1 ;;
    esac
}

notify_enabled() {
    case "$(to_lower "${NOTIFY}")" in
        1|true|yes|y|on|enabled) return 0 ;;
        *) return 1 ;;
    esac
}

notify_status_label() {
    if notify_enabled; then
        printf '通知'
    else
        printf '静默'
    fi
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

interval_seconds_label() {
    local seconds="$1"
    [[ "${seconds}" =~ ^[0-9]+$ && "${seconds}" -ge 1 ]] || return 1
    if (( 10#${seconds} % 60 == 0 )); then
        cron_interval_label_from_minutes "$((10#${seconds} / 60))"
    else
        printf '每 %s 秒' "$((10#${seconds}))"
    fi
}
