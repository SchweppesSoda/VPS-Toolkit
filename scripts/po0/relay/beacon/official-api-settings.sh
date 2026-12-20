# Account settings use the same order as the Token list. Reorder by identity on edit.
official_api_route() {
    local index="$1" routes="${PO0_FIREWALL_ROUTES:-},"
    while (( index > 1 )); do
        routes="${routes#*,}"
        index=$((index - 1))
    done
    local route="${routes%%,*}"
    printf '%s' "${route:-auto}"
}

official_api_label() {
    case "${1%%:*}" in
        auto) printf '自动' ;;
        new) printf '43.142.1.200' ;;
        old) printf '124.221.69.228' ;;
        cf) printf 'Cloudflare' ;;
        *) printf '设置有误' ;;
    esac
}

# Only the shared transport needs an encoded credential, in memory.
official_api_credential() {
    local token="$1" raw item index=1 route id=''
    if declare -F official_normalize_tokens >/dev/null; then
        raw="$(official_normalize_tokens "$PO0_FIREWALL_TOKENS")"
    else
        raw="$(po0_firewall_normalize_tokens "$PO0_FIREWALL_TOKENS")"
    fi
    raw="$raw,"
    while [[ "$raw" == *,* ]]; do
        item="${raw%%,*}"
        raw="${raw#*,}"
        if [[ "${item%%@*}" == "$token" ]]; then
            route="$(official_api_route "$index")"
            [[ "$route" =~ ^(auto|new|old|cf)(:[1-9][0-9]{0,11})?$ && "$route" != cf ]] || return 1
            if [[ "$route" == *:* ]]; then id="${route#*:}"; fi
            printf '%s' "${token}${id:+:${id}}:${route%%:*}"
            return 0
        fi
        index=$((index + 1))
    done
    return 1
}

print_official_account_help() {
    printf '%s\n' '填写完整 Token。固定槽位可写 Token@0，@0 到 @9 对应第 1 到第 10 个槽位。' \
        '多个账号可用空格、制表符、换行、英文逗号或英文分号分隔。' \
        '输入空行结束。直接回车保留原账号，单独输入 - 可确认清除全部账号并停用自动上报。' \
        '保存后可在“选择上报通道”中为每个账号设置通道和 Cloudflare 服务编号。'
}

select_official_api() {
    local count selected=1 current channel id='' choice index=1 route routes='' previous="${PO0_FIREWALL_ROUTES:-}"
    if declare -F official_tokens_count >/dev/null; then count="$(official_tokens_count)"; else count="$(po0_firewall_token_count)"; fi
    if (( count == 0 )); then printf '请先保存官方账号。\n'; return 1; fi
    if (( count > 1 )); then
        selected="$(read_prompt "选择账号 [1-$count，0 返回]: ")" || return 1
        [[ "$selected" != 0 ]] || return 0
        [[ "$selected" =~ ^[1-9][0-9]?$ && "$selected" -le "$count" ]] || { printf '无效账号编号。\n'; return 1; }
    fi
    current="$(official_api_route "$selected")"
    channel="${current%%:*}"
    if [[ "$current" == *:* ]]; then id="${current#*:}"; fi
    local focus=0
    while true; do
        po0_menu_begin
        print_panel_section "$(official_account_name "$selected") · $(official_api_label "$current")"
        print_panel_note '自动按顺序尝试两个 IP。填入服务编号后，两者都不可用时可通过 Cloudflare 查询。'
        print_panel_note '固定槽位建议选自动。自动切到 Cloudflare 时只查询，手选 Cloudflare 写入时可能覆盖其他槽位。'
        po0_menu_select '返回' \
            "上报通道|$(official_api_label auto)|按顺序尝试可用入口" \
            "|$(official_api_label new)|仅用此加速入口" \
            "|$(official_api_label old)|仅用此加速入口" \
            "|$(official_api_label cf)|使用控制台服务编号" \
            '账号设置|设置 Cloudflare 服务编号|修改或清空当前编号' || return 1
        [[ "$choice" == m ]] || break
    done
    case "$choice" in
        0) return 0 ;;
        1) channel=auto ;;
        2) channel=new ;;
        3) channel=old ;;
        4) channel=cf ;;
        5) : ;;
        *) printf '无效选择：请输入 0-5。\n'; return 1 ;;
    esac
    if [[ "$choice" == 5 || ( "$channel" == cf && -z "$id" ) ]]; then
        id="$(prompt_default '填写该账号控制台链接中的 serviceId（输入 - 清空）' "$id")" || return 1
        if [[ "$id" == - ]]; then id=''; fi
        [[ -z "$id" || "$id" =~ ^[1-9][0-9]{0,11}$ ]] || { printf '服务编号应为 1 至 12 位正整数。\n'; return 1; }
        [[ "$channel" != cf || -n "$id" ]] || { printf 'Cloudflare 需要服务编号。若要清空编号，请先切换通道。\n'; return 1; }
    fi
    while (( index <= count )); do
        if (( index == selected )); then route="${channel}${id:+:${id}}"; else route="$(official_api_route "$index")"; fi
        routes="${routes}${routes:+,}$route"
        index=$((index + 1))
    done
    PO0_FIREWALL_ROUTES="$routes"
    save_config_file || { PO0_FIREWALL_ROUTES="$previous"; return 1; }
    printf '上报设置已保存 · %s · %s。本次未上报。\n' "$(official_account_name "$selected")" "$(official_api_label "$channel")"
}
