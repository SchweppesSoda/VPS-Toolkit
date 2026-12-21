# Shared by the Linux and macOS single-file clients. Keep keyboard I/O out of
# report and scheduler paths. Each menu owns its local choice and focus.
po0_menu_size() {
    local size=''
    setup_colors
    PO0_MENU_KEYS=0
    PO0_MENU_WIDTH=0
    PO0_MENU_HEIGHT=0
    [[ -t 1 && "${TERM:-dumb}" != dumb && "${SCHEDULED_RUN:-0}" != 1 ]] || return 0
    size="$(stty size 2>/dev/null < /dev/tty)" || return 0
    [[ "$size" =~ ^([1-9][0-9]*)[[:space:]]+([1-9][0-9]*)$ ]] || return 0
    PO0_MENU_HEIGHT="${BASH_REMATCH[1]}"
    PO0_MENU_WIDTH="${BASH_REMATCH[2]}"
    if (( PO0_MENU_WIDTH >= 34 && PO0_MENU_HEIGHT >= 20 )); then PO0_MENU_KEYS=1; fi
}

po0_menu_begin() {
    po0_menu_size
    [[ "${1:-}" != defer ]] || return 0
    po0_menu_clear
}

po0_menu_clear() {
    if (( PO0_MENU_KEYS )) && [[ "${MENU_CLEAR:-1}" != 0 ]]; then printf '\033[H\033[2J'; fi
}

po0_menu_read_key() {
    local tail='' timeout=0.12
    IFS= read -rsn 1 key || return 1
    [[ "$key" == $'\033' ]] || return 0
    # Bash 3.2 accepts only integer timeouts. Consume the entire escape
    # sequence, including modifiers, so its digits never become shortcuts.
    (( BASH_VERSINFO[0] > 3 )) || timeout=1
    if ! IFS= read -rsn 1 -t "$timeout" tail; then key=esc; return 0; fi
    key=ignore
    [[ "$tail" == '[' || "$tail" == O ]] || return 0
    while IFS= read -rsn 1 -t "$timeout" tail; do
        case "$tail" in
            [0-9]|';'|'?') continue ;;
            A) key=up ;; B) key=down ;; H) key=home ;; F) key=end ;;
        esac
        break
    done
    return 0
}

# Keep block characters and indexed color out of basic consoles and plain output.
po0_menu_painted() {
    [[ -n "$C_KEY" && -z "${NO_COLOR+x}" && "${TERM:-dumb}" != dumb ]] || return 1
    case "${LC_ALL:-${LC_CTYPE:-${LANG:-}}}" in *UTF-8*|*utf8*|*utf-8*) ;; *) return 1 ;; esac
    case "${COLORTERM:-}:${TERM:-}" in truecolor:*|24bit:*|*256color*|*direct*) return 0 ;; esac
    return 1
}

# Rows are already padded. Navigating never repeats a status probe or a width calculation.
po0_menu_row() {
    local n="$1"
    if [[ "$n" == "$highlight" && "${painted:-0}" == 1 ]]; then
        printf '%s' "${active[n]}"
    elif [[ "$n" == "$highlight" ]]; then
        printf '  %s> %s  %s%s%s' "$C_KEY" "$n" "${labels[n]}" "${hints[n]}" "$C_RESET"
    else
        printf '    %s%s  %s%s%s%s%s' "$C_DIM" "$n" "$C_RESET" "${labels[n]}" "$C_DIM" "${hints[n]}" "$C_RESET"
    fi
}

po0_menu_controls() {
    if [[ -n "$pending" ]]; then
        if [[ "$highlight" == -1 ]]; then
            printf '  %s请输入 0-%s   Esc 清除%s' "$C_YELLOW" "$max_choice" "$C_RESET"
        else
            printf '  > %s   Enter 确认   Esc 清除' "$pending"
        fi
    else
        printf '%s%s%s' "$C_DIM" "$controls" "$C_RESET"
    fi
}

po0_menu_navigate() {
    local key previous old_pending n distance pending=''
    po0_menu_controls
    while po0_menu_read_key; do
        if [[ "$resized" == 1 ]]; then choice=m; break; fi
        previous="$highlight"; old_pending="$pending"
        case "$key" in
            ''|$'\r') choice="${pending:-$focus}"; break ;;
            q|Q|$'\004') choice=0; break ;;
            m|M|'?') choice=m; break ;;
            esc) [[ -n "$pending" ]] || { choice=0; break; }; pending='' ;;
            $'\177'|$'\b') pending="${pending%?}" ;;
            up|k|K) focus=$(( (focus + max_choice) % (max_choice + 1) )); pending='' ;;
            down|j|J) focus=$(( (focus + 1) % (max_choice + 1) )); pending='' ;;
            home) focus=1; pending='' ;;
            end) focus=0; pending='' ;;
            ignore) continue ;;
            *) if (( ${#pending} < 3 )); then pending="$pending$key"; fi ;;
        esac
        highlight="$focus"
        if [[ -n "$pending" ]]; then
            highlight=-1
            if [[ "$pending" == [0-9] ]] && (( pending <= max_choice )); then highlight="$pending"; fi
        fi
        if [[ "$previous" != "$highlight" ]]; then
            for n in "$previous" "$highlight"; do
                (( n >= 0 )) || continue
                distance=$((bottom - rows[n]))
                printf '\r\033[%sA\033[2K' "$distance"
                po0_menu_row "$n"
                printf '\r\033[%sB' "$distance"
            done
        fi
        if [[ "$pending" != "$old_pending" ]]; then
            printf '\r\033[2K'
            po0_menu_controls
        fi
    done
    printf '\n'
}

po0_menu_input() { po0_menu_navigate < /dev/tty; }

# Entries are "section|action|hint". Display order defines the numeric shortcuts.
po0_menu_select() {
    local back="$1" entry section label hint padding n=0 bottom=0 highlight=-1
    local labels=("$back") hints=('') rows=(0) active=('')
    local painted=0 bar cap rule='' pad active_row
    local right=$((PO0_MENU_WIDTH - 2))
    (( right <= 76 )) || right=76
    local cell_width column=26 hint_width=64 controls arrows='J/K' version width_text
    if [[ "$back" == 退出 ]]; then column=20; hint_width=54; fi
    shift
    local max_choice=$#
    choice=0
    if (( PO0_MENU_KEYS )); then
        highlight="$focus"
        if po0_menu_painted; then
            painted=1
            bar=$'\033[48;5;24m'
            cap=$'\033[48;5;236;38;5;117m'
            case "${COLORTERM:-}" in
                truecolor|24bit) bar=$'\033[48;2;24;53;78m'; cap=$'\033[48;2;34;50;72;38;5;117m' ;;
            esac
            cap="$C_RESET$cap"
            printf -v rule '%*s' "$((right - 2))" ''
            rule="  "$'\033[38;5;239m'"${rule// /─}$C_RESET"
            if [[ "$back" == 退出 ]] && (( PO0_MENU_HEIGHT >= 22 )); then
                if (( PO0_MENU_HEIGHT >= 24 )); then printf '\n'; bottom=$((bottom + 1)); fi
                printf '%s\n' "$rule"; bottom=$((bottom + 1))
            fi
        fi
    fi
    for entry in "$@" "||"; do
        n=$(( (n + 1) % (max_choice + 1) ))
        IFS='|' read -r section label hint <<< "$entry"
        if [[ -n "$section" || "$n" == 0 ]]; then
            printf '\n'; bottom=$((bottom + 1))
            if [[ -n "$section" && "$PO0_MENU_KEYS" == 0 ]]; then
                printf '  %s%s%s\n' "$C_SECTION" "$section" "$C_RESET"; bottom=$((bottom + 1))
            fi
        fi
        if (( n == 0 )); then label="$back"; fi
        if (( PO0_MENU_KEYS )); then
            rows[n]="$bottom"
            labels[n]="$label"
            hints[n]=''
            if (( PO0_MENU_WIDTH >= hint_width )) && [[ -n "$hint" ]]; then
                # Bash 3.2 printf -v only supports a scalar destination.
                po0_measure_cell "$label"
                printf -v padding '%*s' "$((column - cell_width))" ''
                hints[n]="$padding$hint"
            elif [[ "$label" == '查看本机配置' ]]; then
                hints[n]='  含 Token'
            elif [[ "$label" == '查询白名单' ]]; then
                hints[n]='  只读'
            fi
            if (( painted )); then
                po0_measure_cell "$label${hints[n]}"
                pad=$((right - 7 - cell_width))
                (( pad >= 0 )) || pad=0
                printf -v active_row '  %s\033[38;5;81m▌ %s  \033[1;38;5;231m%s\033[22;38;5;153m%s%*s%s' \
                    "$bar" "$n" "$label" "${hints[n]}" "$pad" '' "$C_RESET"
                active[n]="$active_row"
            fi
            po0_menu_row "$n"
            printf '\n'
        else
            if [[ "$label" == '查看本机配置' ]]; then label="$label（含完整 Token）"; fi
            if [[ "$label" == '查询白名单' ]]; then label="$label（只读）"; fi
            print_menu_item "$n" "$label"
        fi
        bottom=$((bottom + 1))
    done
    if (( PO0_MENU_KEYS )); then
        if (( painted && PO0_MENU_HEIGHT >= 23 )) && [[ "$back" == 退出 ]]; then
            printf '\n'; bottom=$((bottom + 1))
        fi
        printf '%s\n' "$rule"; bottom=$((bottom + 1))
        if (( painted && PO0_MENU_WIDTH >= 54 )); then
            controls="  ${cap} ↑↓ $C_RESET$C_DIM 移动   ${cap} Enter $C_RESET$C_DIM 确认   ${cap} M $C_RESET$C_DIM 刷新   ${cap} Q $C_RESET$C_DIM ${back%主菜单}"
        elif (( PO0_MENU_WIDTH >= 48 )); then
            case "${LC_ALL:-${LC_CTYPE:-${LANG:-}}}" in *UTF-8*|*utf8*|*utf-8*) arrows='↑↓' ;; esac
            controls="  $arrows 移动    Enter 确认    M 刷新    Q ${back%主菜单}"
        else
            controls="  J/K  Enter  M 刷新  Q ${back%主菜单}"
        fi
        if [[ "$back" == 退出 ]] && (( PO0_MENU_WIDTH >= 70 )); then
            version="$SCRIPT_VERSION"
            if (( ! painted && PO0_MENU_WIDTH >= 78 )); then version="Beacon $version"; fi
            width_text="$controls"
            if (( painted )); then width_text="   ↑↓  移动    Enter  确认    M  刷新    Q  退出"; fi
            po0_measure_cell "$width_text"
            printf -v padding '%*s' "$((right - ${#version} - cell_width))" ''
            controls="$controls$padding$version"
        fi
        local resized=0
        trap 'resized=1' WINCH
        po0_menu_input
        trap - WINCH
    else
        choice="$(read_prompt "请选择 [0-$max_choice]: ")" || return 1
        choice="$(trim "$choice")"
    fi
    case "$choice" in
        q|Q) choice=0 ;;
        M|'?') choice=m ;;
        [1-9]) if (( choice <= max_choice )); then focus="$choice"; fi ;;
    esac
    return 0
}

po0_menu_logo() {
    (( wide )) || return 0
    if (( painted )); then
        printf '  %s%s ' "$2" "$C_RESET"
    else
        printf '%s%-38s%s' "$C_KEY$C_BOLD" "$1" "$C_RESET"
    fi
}

show_client_overview() {
    local b=$'\033[38;5;86m' e=$'\033[38;5;80m' a=$'\033[38;5;81m'
    local c=$'\033[38;5;75m' o=$'\033[38;5;111m' n=$'\033[38;5;105m'
    local count task cell_width wide=0 painted=0 room="$PO0_MENU_WIDTH" auto='已停用' period auto_tone=warn task_tone
    if (( PO0_MENU_KEYS && PO0_MENU_WIDTH >= 78 )); then wide=1; room=$((room - 38)); fi
    # Keep the dashboard compact even on very wide terminals. Full times are in item 3.
    if (( PO0_MENU_KEYS && room > 42 )); then room=42; fi
    if declare -F official_tokens_count >/dev/null; then count="$(official_tokens_count)"; else count="$(po0_firewall_token_count)"; fi
    task="$(cron_status_summary official)"
    case "$task" in
        *不一致*) task="${task%%，*} · 设置不一致" ;;
        未安装) if (( count )); then task='未安装 · 选 5 设置'; fi ;;
        运行中，*|已暂停，*) task="${task%%，*}" ;;
    esac
    task_tone="$(po0_status_tone "$task")"
    if [[ "$task_tone" == ok ]]; then task_tone=plain; fi
    if schedule_channel_paused official; then
        auto='已暂停'
    elif ! schedule_timer_enabled official && ! schedule_network_enabled official; then
        auto='未开启任何触发'
    else
        auto_tone=plain
        if schedule_timer_enabled official; then
            period="$(channel_periodic_label official)"
        else
            case "$(network_event_label official)" in
                已启用*) period='仅网络变化' ;;
                *) period='网络监听未就绪'; auto_tone=warn ;;
            esac
        fi
        po0_measure_cell "$period"
        if [[ "$auto_tone" == plain ]] && (( room == 0 || cell_width + 22 < room )); then auto="已启用  $period"; else auto="$period"; fi
    fi
    po0_menu_clear
    if (( PO0_MENU_HEIGHT >= 22 )); then printf '\n'; fi
    if (( wide )) && po0_menu_painted; then
        painted=1
    elif (( wide )); then
        printf '%s   ____%s\n' "$C_KEY$C_BOLD" "$C_RESET"
    else
        printf '  %sBeacon %s' "$C_KEY" "$C_RESET"
    fi
    po0_menu_logo '  | __ )  ___  __ _  ___ ___  _ __' "${b}██▀▀█▄                             "
    printf '  %sPO0 防火墙%s' "$C_TITLE" "$C_RESET"
    if (( wide || PO0_MENU_WIDTH >= 48 || ! PO0_MENU_KEYS )); then printf '   %s%s%s' "$C_DIM" "$PO0_PLATFORM" "$C_RESET"; fi
    if (( count )); then printf '   %s 个账号\n' "$count"; else printf '   %s未配置%s\n' "$C_YELLOW" "$C_RESET"; fi
    po0_menu_logo '  |  _ \ / _ \/ _` |/ __/ _ \| '\''_ \' "${b}██▄▄█▀ ${e}▄█▀█▄  ${a}▀▀█▄ ${c}▄█▀▀ ${o}▄█▀█▄ ${n}██▀█▄"
    if (( count )); then
        po0_display_cached summary "$room"
    else
        print_panel_status_row '官方账号' '选 4 添加或检查账号' warn
    fi
    po0_menu_logo '  | |_) |  __/ (_| | (_| (_) | | | |' "${b}██  ██ ${e}██▀▀▀ ${a}▄█▀██ ${c}██   ${o}██ ██ ${n}██ ██"
    print_panel_status_row '自动上报' "$auto" "$auto_tone"
    po0_menu_logo '  |____/ \___|\__,_|\___\___/|_| |_|' "${b}██▄▄█▀ ${e}▀█▄▄▄ ${a}▀█▄██ ${c}▀█▄▄ ${o}▀█▄█▀ ${n}██ ██"
    print_panel_status_row '定时任务' "$task" "$task_tone"
    if (( ! PO0_MENU_KEYS )); then print_panel_row '客户端版本' "$SCRIPT_VERSION"; fi
}

beacon_show_report_log() {
    local path
    path="$(schedule_channel_log_path official)" || return 1
    if [[ -L "$path" || ( -e "$path" && ! -f "$path" ) || "$path" -ef "$CONFIG_FILE" ]]; then
        printf '上报日志路径无效。\n' >&2
        return 1
    fi
    show_recent_self_report_log "$path"
}

beacon_clear_report_log() {
    local path before after tmp
    path="$(schedule_channel_log_path official)" || return 1
    if [[ ! -e "$path" && ! -L "$path" ]]; then printf '暂无上报日志。\n'; return 0; fi
    if ! beacon_owned_file "$path" || [[ "$path" -ef "$CONFIG_FILE" ]]; then
        printf '无法确认日志归属或路径与配置冲突，已取消。\n' >&2
        return 1
    fi
    if [[ ! -s "$path" ]]; then printf '上报日志已为空。\n'; return 0; fi
    before="$(beacon_file_fingerprint "$path")" || return 1
    print_panel_row '上报日志' "$path"
    prompt_yes_no '清空这份日志？保留最近检查结果和计划任务' n || { printf '已取消。\n'; return 0; }
    if ! beacon_owned_file "$path" || ! after="$(beacon_file_fingerprint "$path")" || [[ "$before" != "$after" ]]; then
        printf '上报日志已变化，请重新查看后再清空。\n' >&2
        return 1
    fi
    # Replace the directory entry, never truncate a target through a link in /tmp.
    tmp="$(mktemp "$path.XXXXXXXX")" || return 1
    if ! mv -f "$tmp" "$path"; then rm -f "$tmp"; return 1; fi
    printf '已清空上报日志。\n'
}

# Finish the action (and release its lock) before waiting for page turns.
# Only display output is buffered. Questions continue to use /dev/tty.
po0_menu_view() {
    local footer="$1" text line visible cell_width rows used=0 rc=0
    local sgr=$'\033''\[[0-9;]*m'
    shift
    if [[ "${PO0_MENU_SCREEN:-0}" != 1 || "$PO0_MENU_KEYS" != 1 ]]; then "$@"; return $?; fi
    po0_menu_clear
    local PO0_MENU_VIEW=1 COLUMNS="$PO0_MENU_WIDTH"
    text="$("$@")" || rc=$?
    while [[ -n "$text" ]]; do
        line="${text%%$'\n'*}"
        if [[ "$text" == *$'\n'* ]]; then text="${text#*$'\n'}"; else text=''; fi
        visible="$line"
        while [[ "$visible" =~ $sgr ]]; do visible="${visible/"${BASH_REMATCH[0]}"/}"; done
        po0_measure_cell "$visible"
        rows=$(( (cell_width + PO0_MENU_WIDTH - 1) / PO0_MENU_WIDTH ))
        (( rows > 0 )) || rows=1
        if (( used && used + rows > PO0_MENU_HEIGHT - footer )); then
            read_prompt '按回车查看下一页...' >/dev/null || break
            po0_menu_clear
            used=0
        fi
        printf '%s\n' "$line"
        used=$((used + rows))
    done
    return "$rc"
}

po0_menu_recent_results() {
    print_title 'Beacon / 最近上报结果'
    show_recent_report_results
}

recent_report_menu() {
    local choice focus=0
    while true; do
        po0_menu_begin defer
        po0_menu_view 6 po0_menu_recent_results
        po0_menu_select '返回主菜单' '日志|清空上报日志|保留最近一次检查结果' || return 0
        case "$choice" in
            m) continue ;;
            1) beacon_clear_report_log; pause_before_return ;;
            0|'') return 0 ;;
            *) printf '无效选择：请输入 0-1。\n'; pause_before_return; focus=0; continue ;;
        esac
        return 0
    done
}

# Keep the shell's scrollback intact. The subshell owns the traps, so a
# caller's cleanup handlers survive both a normal return and an interruption.
po0_menu_leave() {
    [[ "${PO0_MENU_SCREEN:-0}" == 1 ]] || return 0
    PO0_MENU_SCREEN=0
    printf '\033[0m\033[?1049l'
}

po0_menu_fullscreen() (
    trap 'po0_menu_leave' EXIT
    trap 'exit 129' HUP
    trap 'exit 130' INT
    trap 'exit 143' TERM
    PO0_MENU_SCREEN=1
    printf '\033[?1049h'
    po0_menu_loop
)

menu_loop() {
    local PO0_MENU_SCREEN=0
    po0_menu_begin defer
    if (( PO0_MENU_KEYS )) && [[ -t 1 && "${MENU_CLEAR:-1}" != 0 ]]; then
        po0_menu_fullscreen
    else
        po0_menu_loop
    fi
}

po0_menu_loop() {
    local choice focus=3
    [[ -n "${PO0_FIREWALL_TOKENS:-}" ]] || focus=4
    CLIENT_MENU_UNINSTALLED=0
    while true; do
        show_client_overview
        po0_menu_select '退出' \
            '日常|立即上报|检查出口，按需放行' \
            '|查询白名单|只读查询官方记录' \
            '|最近上报结果|本地槽位与日志' \
            '设置|官方账号与槽位|Token、名称和通道' \
            '|自动上报|间隔与计划任务' \
            '|网络与 Wi-Fi|跳过列表与网络触发' \
            '客户端|查看本机配置|含完整 Token，请勿分享' \
            '|维护与诊断|更新、清理与卸载' || return 0
        case "$choice" in
            1) po0_menu_view 2 run_channel_interactive official; pause_before_return ;;
            2) po0_menu_view 2 show_channel_status official; pause_before_return ;;
            3) recent_report_menu ;;
            4) official_account_menu ;;
            5) automatic_reporting_menu ;;
            6) configure_common_interactive ;;
            7) po0_menu_view 2 show_current_config; pause_before_return ;;
            8) client_maintenance_menu; [[ "${CLIENT_MENU_UNINSTALLED:-0}" != 1 ]] || return 0 ;;
            0) return 0 ;;
            m) : ;;
            *) printf '无效选择：请输入 0-8。\n'; pause_before_return ;;
        esac
        po0_menu_begin defer
    done
}

save_official_accounts() {
    local previous="$1" names="$PO0_FIREWALL_NAMES" routes="$PO0_FIREWALL_ROUTES" auto="$OFFICIAL_AUTO_ENABLED"
    if [[ -z "$PO0_FIREWALL_TOKENS" ]]; then
        PO0_FIREWALL_NAMES=''
        PO0_FIREWALL_ROUTES=''
        OFFICIAL_AUTO_ENABLED=0
    elif [[ "$PO0_FIREWALL_TOKENS" == "$previous" ]]; then
        return 0
    else
        sync_official_account_names "$previous"
    fi
    if ! save_config_file; then
        PO0_FIREWALL_TOKENS="$previous"; PO0_FIREWALL_NAMES="$names"; PO0_FIREWALL_ROUTES="$routes"; OFFICIAL_AUTO_ENABLED="$auto"
        return 1
    fi
    update_channel_schedule_if_installed official
}

clear_official_accounts() {
    local previous="${PO0_FIREWALL_TOKENS:-}"
    PO0_FIREWALL_TOKENS=''
    save_official_accounts "$previous"
}

clear_official_tokens_interactive() {
    [[ -n "${PO0_FIREWALL_TOKENS:-}" ]] || { printf '没有已保存的官方账号。\n'; return 0; }
    prompt_yes_no '确认清除全部官方账号并停用自动上报' n || { printf '已取消。\n'; return 0; }
    clear_official_accounts
}

official_account_menu() {
    local choice focus=1
    while true; do
        po0_menu_begin
        print_title 'Beacon / 官方账号与槽位'
        print_panel_status_row '配置状态' "$(schedule_channel_configured official && printf '已配置' || printf '未配置')"
        print_official_target_names
        po0_menu_select '返回主菜单' \
            '账号|编辑 Token 与槽位|添加账号或修改槽位' \
            '|设置账号名称|仅在本机显示' \
            '|选择上报通道|自动、指定 IP 或 Cloudflare' \
            '移除|清除官方账号|清空全部账号，停用自动上报' || return 0
        case "$choice" in
            1) configure_official_interactive ;;
            2) set_channel_names_interactive official ;;
            3) select_official_api ;;
            4) clear_official_tokens_interactive ;;
            0) return 0 ;;
            m) continue ;;
            *) printf '无效选择：请输入 0-4。\n' ;;
        esac
        pause_before_return
    done
}

# A closed input stream cancels the edit. Only an explicit "no" disables a setting.
configure_reporting_interactive() {
    local kind="$1" prompt default=n enabled=0 old seconds="$OFFICIAL_INTERVAL_SECONDS"
    case "$kind" in
        timer) prompt='启用定期上报（关闭时保留间隔，不影响网络触发）'; schedule_timer_enabled official && default=y ;;
        network) prompt='网络变化时自动上报（不改变定期上报）'; schedule_network_enabled official && default=y ;;
        notify) prompt='上报完成或失败时发送系统通知'; notify_enabled && default=y ;;
        *) return 1 ;;
    esac
    if prompt_yes_no "$prompt" "$default"; then
        enabled=1
        if [[ "$kind" == timer ]]; then
            seconds="$(prompt_default '上报间隔（秒，60..86400，60 的倍数）' "$seconds")" || return 1
            [[ "$seconds" =~ ^[1-9][0-9]{1,4}$ ]] && (( seconds >= 60 && seconds <= 86400 && seconds % 60 == 0 )) || { printf '无效上报间隔。\n'; return 1; }
        fi
        if [[ "$default" == y && "$seconds" == "$OFFICIAL_INTERVAL_SECONDS" ]]; then return 0; fi
    else
        [[ $? == 1 ]] || return 1
        [[ "$default" != n ]] || return 0
    fi
    local old_seconds="$OFFICIAL_INTERVAL_SECONDS"
    case "$kind" in
        timer) old="$OFFICIAL_TIMER_ENABLED"; OFFICIAL_TIMER_ENABLED="$enabled"; OFFICIAL_INTERVAL_SECONDS="$seconds" ;;
        network) old="$OFFICIAL_NETWORK_ENABLED"; OFFICIAL_NETWORK_ENABLED="$enabled" ;;
        notify) old="$NOTIFY"; NOTIFY="$enabled" ;;
    esac
    if ! save_config_file; then
        case "$kind" in
            timer) OFFICIAL_TIMER_ENABLED="$old"; OFFICIAL_INTERVAL_SECONDS="$old_seconds" ;;
            network) OFFICIAL_NETWORK_ENABLED="$old" ;;
            notify) NOTIFY="$old" ;;
        esac
        return 1
    fi
    # Changing only the listener must not unload or restart a working timer.
    if [[ "$kind" == network ]]; then
        channel_schedule_exists official || return 0
        sync_network_hook official install && return 0
    else
        update_channel_schedule_if_installed official && return 0
    fi
    printf '设置已保存，任务未更新。请检查错误后从「自动上报」重新安装或更新任务。\n' >&2
    return 1
}

network_trigger_label() {
    if schedule_network_enabled official; then printf '已开启'; else printf '已关闭'; fi
}

automatic_reporting_menu() {
    local choice focus=4 max_choice=5
    set -- '计划|安装 / 更新计划任务|应用当前上报设置' \
        '|暂停 / 恢复自动上报|手动上报仍可使用' \
        '|定期上报开关与间隔|不影响网络变化触发' \
        '管理|查看任务状态|定时任务与网络监听' \
        '|删除计划任务|保留账号与设置'
    if declare -F notify_enabled >/dev/null; then
        max_choice=6
        set -- "$@" '通知|上报通知开关|上报完成或失败时通知'
    fi
    while true; do
        po0_menu_begin
        print_title 'Beacon / 自动上报'
        print_panel_status_row '自动上报' "$(channel_auto_label official)"
        print_panel_status_row '定期上报' "$(channel_periodic_label official)"
        print_panel_status_row '定时任务' "$(cron_status_summary official)"
        print_panel_row '网络变化触发' "$(network_trigger_label)（在 6 → 2 设置）"
        if [[ "$max_choice" == 6 ]]; then print_panel_row '上报通知' "$(notify_status_label)"; fi
        po0_menu_select '返回主菜单' "$@" || return 0
        case "$choice" in
            1) install_cron_interactive official ;;
            2) toggle_schedule_interactive official ;;
            3) configure_reporting_interactive timer ;;
            4) show_cron_status official ;;
            5) if prompt_yes_no '删除计划任务（账号与设置保留）' n; then remove_cron official; fi ;;
            0) return 0 ;;
            m) continue ;;
            6) if [[ "$max_choice" == 6 ]]; then configure_reporting_interactive notify; else printf '无效选择：请输入 0-5。\n'; fi ;;
            *) printf '无效选择：请输入 0-%s。\n' "$max_choice" ;;
        esac
        pause_before_return
    done
}

prompt_skip_wifi_ssids_interactive() {
    local input
    SKIP_WIFI_SSIDS="$(normalize_wifi_ssid_skip_list "${SKIP_WIFI_SSIDS:-}")"
    if [[ -n "${SKIP_WIFI_SSIDS}" ]]; then
        input="$(read_prompt "跳过上报的 Wi-Fi SSID（分号 ; 分隔，精确大小写匹配；回车保留，输入 - 清空）[${SKIP_WIFI_SSIDS}]: ")" || input=""
        input="$(trim "${input}")"
        case "${input}" in
            "") ;;
            "-") SKIP_WIFI_SSIDS="" ;;
            *) SKIP_WIFI_SSIDS="$(normalize_wifi_ssid_skip_list "${input}")" ;;
        esac
    else
        input="$(read_prompt "跳过上报的 Wi-Fi SSID（分号 ; 分隔，留空不跳过）: ")" || input=""
        SKIP_WIFI_SSIDS="$(normalize_wifi_ssid_skip_list "${input}")"
    fi
}

configure_common_interactive() {
    local choice focus=1
    while true; do
        po0_menu_begin
        print_title 'Beacon / 网络与 Wi-Fi'
        print_panel_row '跳过 Wi-Fi' "${SKIP_WIFI_SSIDS:-未设置}"
        print_panel_row '网络变化触发' "$(network_trigger_label)"
        print_panel_row '网络监听状态' "$(network_event_label official)"
        po0_menu_select '返回主菜单' \
            '网络|Wi-Fi 跳过列表|命中时跳过，读取失败继续上报' \
            '|网络变化触发开关|不影响定期上报' || return 0
        case "$choice" in
            1) prompt_skip_wifi_ssids_interactive && save_config_file ;;
            2) configure_reporting_interactive network ;;
            0) return 0 ;;
            m) continue ;;
            *) printf '无效选择：请输入 0-2。\n' ;;
        esac
        pause_before_return
    done
}

client_maintenance_menu() {
    local choice focus=0 rc max_choice=3
    set -- '客户端|更新客户端脚本|校验并安装新版' \
        '|查看文件位置|脚本、配置与日志' \
        '维护|卸载客户端|移除脚本与计划任务'
    if declare -F show_wifi_ssid_permission_help_interactive >/dev/null; then
        max_choice=5
        set -- "$@" 'Wi-Fi 定位权限|Wi-Fi SSID 权限诊断|检查定位授权与网络名称' \
            '|删除 Beacon Location Helper|保留系统授权记录'
    fi
    while true; do
        po0_menu_begin
        print_title 'Beacon / 维护与诊断' "$SCRIPT_VERSION"
        po0_menu_select '返回主菜单' "$@" || return 0
        case "$choice" in
            1) upgrade_self_from_download --reopen-menu ;;
            2)
                print_panel_section '文件位置'
                print_panel_row '当前脚本' "$(current_script_path)"
                print_panel_row '安装位置' "$(default_install_path)"
                print_panel_row '配置文件' "$CONFIG_FILE"
                print_panel_row '日志位置' "$(schedule_channel_log_path official)"
                if declare -F macos_location_permission_helper_app_path >/dev/null; then
                    print_panel_row '定位辅助程序' "$(macos_location_permission_helper_app_path)"
                fi
                ;;
            3) uninstall_self_report_interactive; rc=$?; [[ "$rc" != 0 ]] || { CLIENT_MENU_UNINSTALLED=1; return 0; } ;;
            4) if declare -F show_wifi_ssid_permission_help_interactive >/dev/null; then show_wifi_ssid_permission_help_interactive; else printf '无效选择：请输入 0-%s。\n' "$max_choice"; fi ;;
            5) if declare -F remove_macos_location_permission_helper_app_interactive >/dev/null; then remove_macos_location_permission_helper_app_interactive; else printf '无效选择：请输入 0-%s。\n' "$max_choice"; fi ;;
            0) return 0 ;;
            m) continue ;;
            *) printf '无效选择：请输入 0-%s。\n' "$max_choice" ;;
        esac
        pause_before_return
    done
}
