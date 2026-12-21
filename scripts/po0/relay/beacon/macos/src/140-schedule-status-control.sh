channel_schedule_exists() {
    local channel="$1"
    cron_managed_block_exists "$channel" && return 0
    if declare -F launchd_supported >/dev/null && launchd_supported; then [[ -f "$(launchd_plist_path "$channel")" ]] && return 0; fi
    return 1
}

read_cron_status_snapshot() {
    local channel="${1:-official}" block line job='' state=uninstalled minutes='' paused=0 consistency=ok
    { schedule_channel_paused "$channel" || ! schedule_timer_enabled "$channel"; } && paused=1
    block="$(cron_channel_block "$channel")"
    if [[ -z "$block" ]]; then
        if declare -F launchd_supported >/dev/null && launchd_supported && [[ -f "$(launchd_plist_path "$channel")" ]]; then
            read_launchd_status_snapshot "$channel"; return
        fi
        printf 'uninstalled||%s||ok\n' "$paused"
        return
    fi
    state=invalid
    while IFS= read -r line; do
        case "$line" in
            '# interval_minutes='*) minutes="${line#*=}" ;;
            '# '*"--${channel}-only"*) job="${line#\# }"; state=paused ;;
            *"--${channel}-only"*) job="$line"; state=running ;;
        esac
    done <<< "$block"
    if [[ "$state" == running && "$paused" == 1 || "$state" == paused && "$paused" == 0 ]]; then consistency=drift; fi
    printf '%s|%s|%s|%s|%s\n' "$state" "$(cron_interval_label_from_minutes "$minutes" 2>/dev/null || true)" "$paused" "$job" "$consistency"
}

cron_state_label() {
    case "$1" in running) printf '运行中' ;; paused) printf '已暂停' ;; uninstalled) printf '未安装' ;; *) printf '异常：任务配置不完整' ;; esac
}

cron_status_summary() {
    local channel="${1:-official}" state interval paused job consistency
    if [[ "$channel" == all ]]; then
        cron_status_summary official; return
    fi
    IFS='|' read -r state interval paused job consistency < <(read_cron_status_snapshot "$channel")
    cron_state_label "$state"
    [[ -z "$interval" ]] || printf '，%s' "$interval"
    [[ "$consistency" != drift ]] || printf '（与保存设置不一致，需更新任务）'
    return 0
}

network_event_label() {
    local plist
    if ! schedule_network_enabled "$1"; then printf '已关闭'; return; fi
    if [[ "$(network_event_backend)" != scutil ]] || ! launchd_supported; then
        printf '当前环境不可用，跳过检测'
        return
    fi
    plist="$(launchd_plist_path "$1.network")"
    if [[ ! -f "$plist" ]]; then printf '可用，尚未安装'
    elif ! managed_network_plist "$plist" "$1"; then
        printf '监听文件与设置不一致'
    elif schedule_channel_paused "$1"; then printf '已暂停'
    elif [[ "$(launchd_disabled_from_plist "$plist")" == 1 ]] || ! beacon_job_loaded "$(launchd_label "$1.network")"; then
        printf '未加载，请更新任务'
    else printf '已启用（launchd）'; fi
}

show_cron_status() {
    local target="${1:-${SCHEDULE_CHANNEL:-official}}" channel
    for channel in official; do
        [[ "$target" == all || "$target" == "$channel" ]] || continue
        print_panel_section "$(schedule_channel_label "$channel") · 任务状态"
        print_panel_row '定时任务' "$(cron_status_summary "$channel")"
        if declare -F launchd_supported >/dev/null && launchd_supported && [[ -f "$(launchd_plist_path "$channel")" ]]; then
            print_panel_row '任务名称' "$(launchd_label "$channel")"
        elif cron_managed_block_exists "$channel"; then
            print_panel_row '任务来源' 'crontab'
        fi
        print_panel_row '网络变化监听' "$(network_event_label "$channel")"
    done
}

refresh_channel_schedules() {
    local target="${1:-all}"
    if declare -F launchd_supported >/dev/null && launchd_supported; then
        apply_launchd_schedules refresh "$target"
    else
        apply_channel_cron refresh "$target"
    fi
}

update_channel_schedule_if_installed() {
    local channel="${1:-all}"
    if [[ "$channel" == all ]] || channel_schedule_exists "$channel"; then
        refresh_channel_schedules "$channel" || return 1
    fi
    return 0
}

set_schedule_paused() {
    local value="$1" channel="${2:-${SCHEDULE_CHANNEL:-all}}" old_paused="$SCHEDULE_PAUSED" old_official="$OFFICIAL_AUTO_ENABLED"
    if [[ "$channel" == all ]]; then
        SCHEDULE_PAUSED="$value"
    else
        if schedule_paused; then OFFICIAL_AUTO_ENABLED=0; SCHEDULE_PAUSED=0; fi
        OFFICIAL_AUTO_ENABLED=$((1 - value))
    fi
    if ! save_config_file || ! update_channel_schedule_if_installed "$channel"; then
        SCHEDULE_PAUSED="$old_paused"; OFFICIAL_AUTO_ENABLED="$old_official"
        save_config_file >/dev/null 2>&1 || true
        return 1
    fi
    printf '已%s%s自动上报；手动上报仍可使用。\n' "$([[ "$value" == 1 ]] && printf '暂停' || printf '恢复')" "$([[ "$channel" == all ]] && printf '全部' || schedule_channel_label "$channel")"
}

toggle_schedule_interactive() {
    local channel="${1:-all}" value=1
    if [[ "$channel" == all ]]; then schedule_paused && value=0; else schedule_channel_paused "$channel" && value=0; fi
    set_schedule_paused "$value" "$channel"
}

channel_schedules_current() {
    local script="$1" channel any=0 state interval paused job consistency expected
    for channel in official; do
        channel_schedule_exists "$channel" || continue
        any=1
        schedule_channel_configured "$channel" || return 1
        IFS='|' read -r state interval paused job consistency < <(read_cron_status_snapshot "$channel")
        [[ "$consistency" == ok && ( "$state" == running || "$state" == paused ) ]] || return 1
        if [[ "$job" == launchd:* ]]; then
            launchd_plist_matches_desired "$(launchd_plist_path "$channel")" "$script" "$channel" || return 1
        else
            expected="$(channel_expected_cron_job "$script" "$channel")"
            [[ "$job" == "$expected" ]] || return 1
        fi
    done
    [[ "$any" == 1 ]]
}

linux_expected_cron_job() { channel_expected_cron_job "$1" "${2:-official}"; }
linux_schedule_refresh_current() { channel_schedules_current "$1"; }
macos_expected_cron_job() { channel_expected_cron_job "$1" "${2:-official}"; }
macos_cron_refresh_current() { channel_schedules_current "$1"; }
macos_launchd_refresh_current() { channel_schedules_current "$1"; }
macos_schedule_refresh_current() { channel_schedules_current "$1"; }
