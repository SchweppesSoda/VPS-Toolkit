# Local channel controls. Missing values preserve existing automatic reporting.
OFFICIAL_TIMER_ENABLED="${OFFICIAL_TIMER_ENABLED:-1}"
OFFICIAL_NETWORK_ENABLED="${OFFICIAL_NETWORK_ENABLED:-1}"
OFFICIAL_INTERVAL_SECONDS="${OFFICIAL_INTERVAL_SECONDS:-600}"
OFFICIAL_AUTO_ENABLED="${OFFICIAL_AUTO_ENABLED:-1}"
PO0_FIREWALL_NAMES="${PO0_FIREWALL_NAMES:-}"
PO0_FIREWALL_ROUTES=""

channel_auto_enabled() {
    local value
    case "$1" in
        official) value="${OFFICIAL_AUTO_ENABLED:-1}" ;;
        *) return 1 ;;
    esac
    case "$value" in 0|false|no|off) return 1 ;; *) return 0 ;; esac
}

channel_auto_label() {
    if schedule_channel_paused "$1"; then printf '已暂停（保留配置）'
    elif ! schedule_timer_enabled "$1" && ! schedule_network_enabled "$1"; then printf '未开启任何触发'
    else printf '已启用'; fi
}

official_account_name() {
    local ordinal="$1" names="${PO0_FIREWALL_NAMES:-}" current=1 name
    names="${names//$'\r'/}"
    names="${names//$'\n'/;}"
    names="${names//；/;}"
    names="${names};"
    while [[ "$names" == *';'* ]]; do
        name="${names%%;*}"
        names="${names#*;}"
        if [[ "$current" == "$ordinal" ]]; then
            name="$(trim "$name")"
            [[ -z "$name" ]] || { printf '%s' "$name"; return 0; }
            break
        fi
        current=$((current + 1))
    done
    printf '官方账号 %s' "$ordinal"
}

print_official_target_names() {
    local count=0 index=1
    if declare -F official_tokens_count >/dev/null; then count="$(official_tokens_count)"; else count="$(po0_firewall_token_count)"; fi
    while (( index <= count )); do
        print_panel_row "账号 $index" "$(official_account_name "$index") · $(official_api_label "$(official_api_route "$index")")"
        index=$((index + 1))
    done
}

set_channel_names_interactive() {
    local channel="$1" name raw count=0 index=1 names=''
        if declare -F official_tokens_count >/dev/null; then count="$(official_tokens_count)"; else count="$(po0_firewall_token_count)"; fi
        [[ "$count" -gt 0 ]] || { printf '请先在「官方账号与槽位」中保存 Token，再设置账号名称。\n'; return 1; }
        printf '按当前 Token 的顺序逐个设置名称；名称只在本机显示，输入 - 恢复默认名称。\n'
        while (( index <= count )); do
            name="$(prompt_default "账号 ${index} 名称" "$(official_account_name "$index")")" || return 1
            case "$name" in *';'*|*'；'*|*$'\n'*|*$'\r'*) printf '单个名称不能包含分号或换行。\n' >&2; return 1 ;; esac
            [[ "$index" == 1 ]] || names="$names;"
            [[ "$name" != - ]] || name=""
            names="$names$name"
            index=$((index + 1))
        done
        PO0_FIREWALL_NAMES="$names"
    save_config_file
}

run_channel_interactive() {
    local channel="$1" rc old_mode="${REPORT_MODE:-all}" old_official="${OFFICIAL_ONLY:-0}" old_scheduled="${SCHEDULED_RUN:-0}"
    REPORT_MODE="$channel"
    OFFICIAL_ONLY=0
    SCHEDULED_RUN=0
    [[ "$channel" != official ]] || OFFICIAL_ONLY=1
    if ! config_complete; then
        printf "尚未保存官方账号，请先在「官方账号与槽位」中保存 Token。\n"
        rc=1
    else
        local result_log
        result_log="$(schedule_channel_log_path "$channel")"
        if [[ -L "$result_log" ]]; then
            printf '上报日志路径无效。\n' >&2
            rc=1
        else
            (umask 077; exec 3>&1 4>>"$result_log"; (setup_colors; PO0_DISPLAY_FD=3 PO0_DISPLAY_LOG_FD=4 run_once_interactive) 2>&1 | tee -a "$result_log"; exit "${PIPESTATUS[0]}")
            rc=$?
        fi
    fi
    REPORT_MODE="$old_mode"
    OFFICIAL_ONLY="$old_official"
    SCHEDULED_RUN="$old_scheduled"
    return "$rc"
}

show_recent_report_results() {
    po0_display_cached
    beacon_show_report_log
}

show_channel_status() {
    if declare -F official_status_interactive >/dev/null; then official_status_interactive; else official_status_once; fi
}


channel_interval_label() {
    printf '%s 秒' "$(($(schedule_channel_minutes "$1") * 60))"
    schedule_timer_enabled "$1" || printf '（暂不使用）'
}

channel_periodic_label() {
    local interval
    interval="$(po0_duration "$(( $(schedule_channel_minutes "$1") * 60 ))")"
    if schedule_timer_enabled "$1"; then printf '每 %s' "$interval"; else printf '已关闭（保留间隔 %s）' "$interval"; fi
}

show_channel_config() {
    print_panel_section '官方账号'
    print_official_target_names
    print_panel_row 'Token / 槽位' "${PO0_FIREWALL_TOKENS:-未配置}"
    print_panel_section '自动上报'
    print_panel_status_row '自动上报' "$(channel_auto_label official)"
    print_panel_status_row '定期上报' "$(channel_periodic_label official)"
}

# Preserve names and API preferences by account identity when tokens are reordered or slots change.
sync_official_account_names() {
    local routes='' route
    local old_tokens="$1" new_tokens old_item new_item old_index label result='' separator=''
    if declare -F official_normalize_tokens >/dev/null; then
        old_tokens="$(official_normalize_tokens "$old_tokens")"
        new_tokens="$(official_normalize_tokens "${PO0_FIREWALL_TOKENS:-}")"
    else
        old_tokens="$(po0_firewall_normalize_tokens "$old_tokens")"
        new_tokens="$(po0_firewall_normalize_tokens "${PO0_FIREWALL_TOKENS:-}")"
    fi
    while [[ -n "$new_tokens" ]]; do
        new_item="${new_tokens%%,*}"
        if [[ "$new_tokens" == *','* ]]; then new_tokens="${new_tokens#*,}"; else new_tokens=''; fi
        local remaining="$old_tokens"
        old_index=1
        route=auto
        label=''
        while [[ -n "$remaining" ]]; do
            old_item="${remaining%%,*}"
            if [[ "$remaining" == *','* ]]; then remaining="${remaining#*,}"; else remaining=''; fi
            if [[ "${old_item%%[:@]*}" == "${new_item%%[:@]*}" ]]; then
                label="$(official_account_name "$old_index")"
                route="$(official_api_route "$old_index")"
                break
            fi
            old_index=$((old_index + 1))
        done
        result="$result$separator$label"
        routes="${routes}${routes:+,}$route"
        separator=';'
    done
    PO0_FIREWALL_NAMES="$result"
    PO0_FIREWALL_ROUTES="$routes"
}
