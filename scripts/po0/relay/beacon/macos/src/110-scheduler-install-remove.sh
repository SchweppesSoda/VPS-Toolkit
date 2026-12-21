apply_launchd_schedules() {
    local action="$1" target="${2:-all}" channel=official script='' plist todo='' remove='' stage
    case "$target" in official|all) ;; *) return 1 ;; esac
    launchd_supported || return 1
    case "$action" in
        install) todo=official ;;
        refresh)
            channel_schedule_exists official || return 0
            if schedule_channel_configured official; then todo=official; else remove=official; fi ;;
        remove) remove=official ;;
        *) return 1 ;;
    esac
    for channel in $todo; do schedule_channel_validate "$channel" || return 1; done
    if [[ -n "$todo" ]]; then script="$(install_self)" || return 1; fi
    stage="$(mktemp -d "${TMPDIR:-/tmp}/po0-launchd-stage.XXXXXX")" || return 1
    for channel in $todo; do
        if ! write_launchd_plist "$stage/$channel.plist" "$script" "$(($(schedule_channel_minutes "$channel") * 60))" "$channel"; then rm -f "$stage"/*.plist; rmdir "$stage"; return 1; fi
    done
    for channel in $remove; do
        sync_network_hook "$channel" remove || return 1
        if cron_managed_block_exists "$channel"; then apply_channel_cron remove "$channel" || return 1; fi
        plist="$(launchd_plist_path "$channel")"
        if [[ -f "$plist" ]]; then launchd_unload "$plist"; rm -f "$plist" || return 1; fi
    done
    for channel in $todo; do
        if cron_managed_block_exists "$channel"; then apply_channel_cron remove "$channel" || return 1; fi
        plist="$(launchd_plist_path "$channel")"
        mkdir -p "$(path_dirname "$plist")" || return 1
        launchd_unload "$plist"
        mv -f "$stage/$channel.plist" "$plist" || return 1
        chmod 644 "$plist" || return 1
        sync_network_hook "$channel" install || return 1
        if ! schedule_channel_paused "$channel" && schedule_timer_enabled "$channel"; then launchd_load "$plist" "$channel" || return 1; fi
    done
    rmdir "$stage"
}

install_cron() {
    local channel="${1:-${SCHEDULE_CHANNEL:-all}}"
    save_config_file || return 1
    if launchd_supported; then apply_launchd_schedules install "$channel"; else apply_channel_cron install "$channel"; fi || return 1
    self_report_completed '已应用 Beacon 计划任务设置。'
    show_cron_status "$channel"
}

install_launchd() { install_cron "${1:-${SCHEDULE_CHANNEL:-all}}"; }
install_cron_backend() { apply_channel_cron install "${1:-all}"; }
remove_cron_backend() { apply_channel_cron remove "${1:-all}"; }
remove_launchd() { apply_launchd_schedules remove "${1:-all}"; }

remove_cron() {
    local channel="${1:-${SCHEDULE_CHANNEL:-all}}"
    if launchd_supported; then apply_launchd_schedules remove "$channel"; else apply_channel_cron remove "$channel"; fi || return 1
    self_report_completed '已删除计划任务，账号与设置保留。'
}

managed_network_plist() {
    local path="$1" channel="$2"
    [[ -f "$path" && -O "$path" && ! -L "$path" ]] &&
        grep -Fq -- "<string>$(xml_escape "$CONFIG_FILE")</string>" "$path" &&
        grep -Fq -- "<string>--watch-network</string><string>--$channel-only</string>" "$path"
}

sync_macos_network_task() {
    local channel="$1" action="$2" plist script label disabled=false
    label="$(launchd_label "$channel.network")"
    plist="$(launchd_plist_path "$channel.network")"
    if [[ -e "$plist" || -L "$plist" ]] && ! managed_network_plist "$plist" "$channel"; then
        printf '网络监听文件与本机配置不匹配，已保留原文件。\n' >&2
        return 1
    fi
    if [[ "$action" == remove ]] || ! schedule_network_enabled "$channel"; then
        if [[ -f "$plist" ]]; then launchd_unload "$plist"; rm -f "$plist" || return 1; fi
        return 0
    fi
    script="$(default_install_path)"
    if schedule_channel_paused "$channel"; then disabled=true; fi
    mkdir -p "$(path_dirname "$plist")" || return 1
    launchd_unload "$plist"
    cat > "$plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "https://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>Label</key><string>$(xml_escape "$label")</string>
<key>ProgramArguments</key><array><string>/bin/bash</string><string>$(xml_escape "$script")</string><string>--config</string><string>$(xml_escape "$CONFIG_FILE")</string><string>--watch-network</string><string>--$channel-only</string></array>
<key>RunAtLoad</key><true/>
<key>KeepAlive</key><true/>
<key>ThrottleInterval</key><integer>10</integer>
<key>Disabled</key><$disabled/>
<key>StandardOutPath</key><string>$(xml_escape "$(schedule_channel_log_path "$channel")")</string>
<key>StandardErrorPath</key><string>$(xml_escape "$(schedule_channel_log_path "$channel")")</string>
</dict></plist>
EOF
    chmod 644 "$plist" || return 1
    if [[ "$disabled" == false ]]; then launchd_load "$plist" "$channel.network" || return 1; fi
}
