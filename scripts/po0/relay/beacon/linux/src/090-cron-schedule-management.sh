schedule_channel_label() { printf '官方防火墙'; }
schedule_channel_configured() { [[ -n "${PO0_FIREWALL_TOKENS:-}" ]]; }

schedule_channel_validate() {
    local seconds="${OFFICIAL_INTERVAL_SECONDS:-600}"
    if [[ ! "$seconds" =~ ^[0-9]+$ ]] || (( seconds < 60 || seconds > 86400 || seconds % 60 != 0 )); then
        printf '官方周期须为 60..86400 秒且为 60 的倍数。\n' >&2
        return 1
    fi
    schedule_channel_configured || { printf '官方防火墙尚未配置。\n' >&2; return 1; }
    if declare -F official_validate_tokens >/dev/null; then official_validate_tokens; else po0_firewall_validate_tokens; fi
}

schedule_channel_minutes() { printf '%s' "$((${OFFICIAL_INTERVAL_SECONDS:-600} / 60))"; }

schedule_channel_paused() {
    schedule_paused || ! channel_auto_enabled "$1"
}

schedule_channel_log_path() {
    local path
    path="$(self_report_log_path)"
    case "$path" in *."$1".log) printf '%s' "$path" ;; *) printf '%s.%s.log' "${path%.log}" "$1" ;; esac
}

cron_begin_marker() { printf '# BEACON_OFFICIAL_BEGIN %s\n' "$CONFIG_FILE"; }
cron_end_marker() { printf '# BEACON_OFFICIAL_END %s\n' "$CONFIG_FILE"; }

cron_channel_block() {
    crontab -l 2>/dev/null | BEGIN_MARK="$(cron_begin_marker)" END_MARK="$(cron_end_marker)" awk '
        $0==ENVIRON["BEGIN_MARK"] {inside=1}
        inside {print}
        $0==ENVIRON["END_MARK"] {inside=0}'
}

cron_managed_block_exists() {
    [[ -n "$(cron_channel_block)" ]]
}

# Refuse to rewrite an incomplete block that might include unrelated jobs.
write_cron_without_managed_block() {
    BEGIN_MARK="$(cron_begin_marker)" END_MARK="$(cron_end_marker)" awk '
        $0==ENVIRON["BEGIN_MARK"] {if (inside) exit 1; inside=1; next}
        $0==ENVIRON["END_MARK"] {if (!inside) exit 1; inside=0; next}
        !inside {print}
        END {if (inside) exit 1}'
}

channel_expected_cron_job() {
    local script="$1" channel="$2" run_cmd
    run_cmd="bash $(sh_quote "$script") --config $(sh_quote "$CONFIG_FILE") --scheduled-run --${channel}-only --timer-trigger"
    if declare -F notify_enabled >/dev/null && notify_enabled; then run_cmd="$run_cmd --notify"; fi
    run_cmd="$run_cmd >$(sh_quote "$(schedule_channel_log_path "$channel")") 2>&1"
    build_cron_job "$(schedule_channel_minutes "$channel")" "$run_cmd"
}

write_channel_cron_block() {
    local script="$1" channel="$2" job paused=0
    { schedule_channel_paused "$channel" || ! schedule_timer_enabled "$channel"; } && paused=1
    job="$(channel_expected_cron_job "$script" "$channel")" || return 1
    cron_begin_marker "$channel"
    printf '# channel=%s\n# paused=%s\n# interval_minutes=%s\n' "$channel" "$paused" "$(schedule_channel_minutes "$channel")"
    if [[ "$paused" == 1 ]]; then printf '# %s\n' "$job"; else printf '%s\n' "$job"; fi
    cron_end_marker "$channel"
}

apply_channel_cron() {
    local action="$1" target="${2:-all}" script="${3:-}" tmp old put=0
    case "$target" in all|official) ;; *) return 1 ;; esac
    command -v crontab >/dev/null 2>&1 || return 1
    case "$action" in
        install) put=1 ;;
        refresh)
            cron_managed_block_exists || return 0
            if schedule_channel_configured; then put=1; fi ;;
        remove) ;;
        *) return 1 ;;
    esac
    if [[ "$put" == 1 ]]; then
        schedule_channel_validate || return 1
        [[ -n "$script" ]] || script="$(install_self)" || return 1
    fi
    tmp="$(mktemp "${TMPDIR:-/tmp}/beacon-cron.XXXXXX")" || return 1
    old="$(crontab -l 2>/dev/null || true)"
    printf '%s\n' "$old" | write_cron_without_managed_block > "$tmp" || { rm -f "$tmp"; return 1; }
    if [[ "$put" == 1 ]]; then
        write_channel_cron_block "$script" official >> "$tmp" || { rm -f "$tmp"; return 1; }
    fi
    crontab "$tmp" || { rm -f "$tmp"; return 1; }
    rm -f "$tmp"
    if [[ "$put" == 1 ]]; then sync_network_hook official install; else sync_network_hook official remove; fi
}

build_cron_job() {
    local minutes="$1"
    local run_cmd="$2"
    local schedule hours
    if (( minutes < 60 && 60 % minutes == 0 )); then
        schedule="*/${minutes} * * * *"
        printf '%s %s\n' "${schedule}" "${run_cmd}"
    elif (( minutes == 60 )); then
        printf '0 * * * * %s\n' "${run_cmd}"
    elif (( minutes < 1440 && minutes % 60 == 0 && 1440 % minutes == 0 )); then
        hours=$((minutes / 60))
        printf '0 */%s * * * %s\n' "${hours}" "${run_cmd}"
    elif (( minutes == 1440 )); then
        printf '0 0 * * * %s\n' "${run_cmd}"
    elif (( minutes % 60 == 0 )); then
        hours=$((minutes / 60))
        printf '0 * * * * now=$(date +\\%%s); if [ $((now / 3600 \\%% %s)) -eq 0 ]; then %s; fi\n' "${hours}" "${run_cmd}"
    else
        printf '* * * * now=$(date +\\%%s); if [ $((now / 60 \\%% %s)) -eq 0 ]; then %s; fi\n' "${minutes}" "${run_cmd}"
    fi
}

install_cron() {
    local channel="${1:-${SCHEDULE_CHANNEL:-all}}"
    save_config_file || return 1
    apply_channel_cron install "$channel" || { self_report_incomplete '定时任务安装失败。'; return 1; }
    self_report_completed '已应用 Beacon 计划任务设置。'
    show_cron_status "$channel"
}

remove_cron() {
    apply_channel_cron remove "${1:-${SCHEDULE_CHANNEL:-all}}" || return 1
    self_report_completed '已删除计划任务，账号与设置保留。'
}

schedule_timer_enabled() {
    local value="${OFFICIAL_TIMER_ENABLED:-1}"
    case "$value" in 0|false|no|off) return 1 ;; *) return 0 ;; esac
}

network_event_backend() {
    if declare -F is_macos >/dev/null && is_macos && command -v scutil >/dev/null 2>&1; then printf 'scutil'; return; fi
    if [[ "${EUID:-$(id -u)}" == 0 && -d /etc/NetworkManager/dispatcher.d ]] && command -v nmcli >/dev/null 2>&1; then printf 'NetworkManager'; return; fi
    if [[ "${EUID:-$(id -u)}" == 0 && -d /etc/hotplug.d/iface ]] && command -v ubus >/dev/null 2>&1; then printf 'OpenWrt'; return; fi
    printf 'none'
}

schedule_network_enabled() {
    local value="${OFFICIAL_NETWORK_ENABLED:-1}"
    case "$value" in 0|false|no|off) return 1 ;; *) return 0 ;; esac
}

network_hook_paths() {
    printf '%s\n' /etc/NetworkManager/dispatcher.d/90-beacon-official /etc/hotplug.d/iface/90-beacon-official
}

managed_network_hook() {
    beacon_owned_file "$1" &&
        grep -Fxq -e '# Beacon managed network hook' "$1" &&
        grep -Fq -- "--config $(sh_quote "$CONFIG_FILE") --scheduled-run --network-changed " "$1"
}

sync_network_hook() {
    local channel="$1" action="${2:-install}" backend path script
    backend="$(network_event_backend)"
    if [[ "$backend" == scutil ]]; then sync_macos_network_task "$channel" "$action"; return; fi
    if [[ "$action" == remove ]]; then
        while IFS= read -r path; do
            if managed_network_hook "$path"; then rm -f "$path" || return 1; fi
        done < <(network_hook_paths "$channel")
        return 0
    fi
    if ! schedule_network_enabled "$channel" || ! schedule_channel_configured "$channel"; then sync_network_hook "$channel" remove; return; fi
    [[ "$backend" != none ]] || return 0
    script="$(default_install_path)"
    if [[ "$backend" == NetworkManager ]]; then path="$(network_hook_paths "$channel" | head -n 1)"; else path="$(network_hook_paths "$channel" | tail -n 1)"; fi
    if [[ -e "$path" || -L "$path" ]] && ! managed_network_hook "$path"; then printf '网络事件文件已被其它程序占用，未覆盖。\n' >&2; return 1; fi
    {
        printf '#!/bin/sh\n# Beacon managed network hook\n'
        printf 'case "${2:-${ACTION:-}}" in up|dhcp4-change|connectivity-change|ifup|ifupdate) ;; *) exit 0 ;; esac\n'
        printf 'exec /bin/bash %s --config %s --scheduled-run --network-changed --%s-only >>%s 2>&1\n' "$(sh_quote "$script")" "$(sh_quote "$CONFIG_FILE")" "$channel" "$(sh_quote "$(schedule_channel_log_path "$channel")")"
    } > "$path" || return 1
    chmod 700 "$path"
}

watch_network_changes() {
    local channel script changed
    channel="${REPORT_MODE:-all}"
    [[ "${OFFICIAL_ONLY:-0}" != 1 ]] || channel=official
    case "$channel" in official) ;; *) printf '网络监听必须选择一个通道。\n' >&2; return 1 ;; esac
    [[ "$(network_event_backend)" == scutil ]] || return 1
    script="$(default_install_path)"
    while true; do
        changed="$(printf 'n.add State:/Network/Global/IPv4\nn.add State:/Network/Global/IPv6\nn.add State:/Network/Interface/.*/IPv4 pattern\nn.wait\nn.changes\nquit\n' | scutil)" || return 1
        [[ "$changed" == *changedKey* ]] || return 1
        sleep 2
        bash "$script" --config "$CONFIG_FILE" --scheduled-run --network-changed "--$channel-only" >>"$(schedule_channel_log_path "$channel")" 2>&1 || true
    done
}
