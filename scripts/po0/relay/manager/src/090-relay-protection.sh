validate_relay_settings() {
    local file="$1"
    [[ -e "$file" ]] || return 0
    # Do not overwrite settings outside the forwarding manager's scope.
    if ! awk '/^[[:space:]]*(#|$)/ { next }
        /^(NODE_NAME|RELAY_MODE|RELAY_LAN_IP|PUBLIC_IP|PUBLIC_IP_SOURCE|ENABLE_MSS_CLAMP|MSS_VALUE)=/ { next }
        { exit 1 }' "$file"; then
        err "转发设置包含不支持的字段，已停止覆盖。"
        return 1
    fi
}

check_relay_protection() {
    # Never convert an existing input/source filter into an unfiltered relay.
    local runtime=""
    validate_relay_settings "${SETTINGS_FILE}" || return 1
    if [[ -r "${NFT_CONF}" ]] && grep -Eq 'chain input_guard|ip saddr @po0_src|set po0_src' "${NFT_CONF}"; then
        err "托管配置包含保护规则，已停止覆盖。"
        return 1
    fi
    if command -v nft >/dev/null 2>&1; then
        runtime="$(nft list table ip "${NAT_TABLE}" 2>/dev/null || true)"
        if printf '%s\n' "${runtime}" | grep -Eq 'chain input_guard|ip saddr @po0_src|set po0_src'; then
            err "运行中的 PO0 托管表包含保护规则，已停止覆盖。"
            return 1
        fi
    fi
}
