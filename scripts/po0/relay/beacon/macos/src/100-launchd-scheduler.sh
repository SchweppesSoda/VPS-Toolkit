is_macos() {
    [[ "$(uname -s 2>/dev/null || printf '')" == "Darwin" ]]
}

launchd_label() {
    printf 'beacon.%s\n' "${1:-official}"
}

beacon_job_loaded() {
    launchctl print "$(launchd_domain)/$1" >/dev/null 2>&1
}

launchd_supported() {
    is_macos || return 1
    command -v launchctl >/dev/null 2>&1 || return 1
    if [[ "${EUID:-$(id -u 2>/dev/null || printf 1)}" -eq 0 ]]; then
        return 0
    fi
    [[ -n "${HOME:-}" ]]
}

launchd_plist_path() {
    launchd_plist_path_for_label "$(launchd_label "${1:-official}")"
}

launchd_plist_path_for_label() {
    local label
    label="$1"
    if [[ "${EUID:-$(id -u 2>/dev/null || printf 1)}" -eq 0 ]]; then
        printf '/Library/LaunchDaemons/%s.plist\n' "${label}"
    else
        printf '%s/Library/LaunchAgents/%s.plist\n' "${HOME}" "${label}"
    fi
}

launchd_domain() {
    if [[ "${EUID:-$(id -u 2>/dev/null || printf 1)}" -eq 0 ]]; then
        printf 'system\n'
    else
        printf 'gui/%s\n' "$(id -u)"
    fi
}

xml_escape() {
    local value="$1"
    value="${value//&/&amp;}"
    value="${value//</&lt;}"
    value="${value//>/&gt;}"
    value="${value//\"/&quot;}"
    printf '%s' "${value}"
}

write_launchd_plist() {
    local plist="$1" script="$2" interval_seconds="$3" channel="${4:-official}" log_path disabled
    log_path="$(schedule_channel_log_path "$channel")"
    if schedule_channel_paused "$channel" || ! schedule_timer_enabled "$channel"; then
        disabled="true"
    else
        disabled="false"
    fi
    {
        cat <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "https://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>$(xml_escape "$(launchd_label "$channel")")</string>
    <key>ProgramArguments</key>
    <array>
        <string>/bin/bash</string>
        <string>$(xml_escape "${script}")</string>
        <string>--config</string>
        <string>$(xml_escape "${CONFIG_FILE}")</string>
        <string>--scheduled-run</string>
        <string>--${channel}-only</string>
        <string>--timer-trigger</string>
EOF
        if notify_enabled; then
            printf '        <string>--notify</string>\n'
        fi
        cat <<EOF
    </array>
    <key>StartInterval</key>
    <integer>${interval_seconds}</integer>
    <key>Disabled</key>
    <${disabled}/>
    <key>StandardOutPath</key>
    <string>$(xml_escape "${log_path}")</string>
    <key>StandardErrorPath</key>
    <string>$(xml_escape "${log_path}")</string>
</dict>
</plist>
EOF
    } > "${plist}"
}

launchd_unload() {
    local plist="$1" domain
    domain="$(launchd_domain)"
    launchctl bootout "${domain}" "${plist}" >/dev/null 2>&1 || launchctl unload "${plist}" >/dev/null 2>&1 || true
}

launchd_load() {
    local plist="$1" channel="${2:-official}" domain label
    domain="$(launchd_domain)"; label="$(launchd_label "$channel")"
    launchctl enable "$domain/$label" >/dev/null 2>&1 || true
    launchctl bootstrap "$domain" "$plist" >/dev/null 2>&1 || launchctl load "$plist" >/dev/null 2>&1
}

launchd_interval_seconds_from_plist() {
    local plist="$1"
    awk '/<key>StartInterval<\/key>/{getline; gsub(/.*<integer>|<\/integer>.*/, ""); print; exit}' "${plist}" 2>/dev/null
}

launchd_disabled_from_plist() {
    awk '/<key>Disabled<\/key>/ {
        if ($0 !~ /<(true|false)\/>/) getline
        print ($0 ~ /<true\/>/ ? "1" : "0"); found=1; exit
    } END {if (!found) print "0"}' "$1" 2>/dev/null
}

launchd_plist_matches_desired() {
    local plist="$1" script="$2" channel="${3:-official}" tmp rc=0
    [[ -f "$plist" ]] || return 1
    tmp="$(mktemp "${TMPDIR:-/tmp}/po0-launchd-desired.XXXXXX")" || return 1
    write_launchd_plist "$tmp" "$script" "$(($(schedule_channel_minutes "$channel") * 60))" "$channel" && cmp -s "$plist" "$tmp" || rc=1
    rm -f "$tmp"
    return "$rc"
}

read_launchd_status_snapshot() {
    local channel="${1:-official}" plist paused=0 disabled state consistency=ok interval
    plist="$(launchd_plist_path "$channel")"
    { schedule_channel_paused "$channel" || ! schedule_timer_enabled "$channel"; } && paused=1
    [[ -f "$plist" ]] || { printf 'uninstalled||%s||ok\n' "$paused"; return; }
    disabled="$(launchd_disabled_from_plist "$plist")"
    if [[ "$disabled" == 1 ]]; then state=paused; else state=running; fi
    if [[ "$disabled" != "$paused" ]]; then consistency=drift; fi
    interval="$(interval_seconds_label "$(launchd_interval_seconds_from_plist "$plist")")"
    printf '%s|%s|%s|launchd: %s|%s\n' "$state" "$interval" "$paused" "$plist" "$consistency"
}
