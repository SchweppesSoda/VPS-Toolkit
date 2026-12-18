validate_manager_update_candidate() {
    local file="$1"
    local name version
    [[ -s "${file}" ]] || { err "下载到的 manager 脚本为空。"; return 1; }
    name="$(script_file_var "${file}" "SCRIPT_NAME" 2>/dev/null || true)"
    [[ "${name}" == "${SCRIPT_NAME}" ]] || {
        err "下载到的脚本不是 ${SCRIPT_NAME}：SCRIPT_NAME=${name:-missing}"
        return 1
    }
    version="$(script_file_var "${file}" "SCRIPT_VERSION" 2>/dev/null || true)"
    [[ -n "${version}" ]] || { err "下载到的脚本缺少 SCRIPT_VERSION。"; return 1; }
    script_changelog_lines "${file}" >/dev/null || {
        err "下载到的脚本缺少 CHANGELOG 更新内容。"
        return 1
    }
    bash -n "${file}" || {
        err "下载到的脚本未通过 bash -n。"
        return 1
    }
}

install_manager_update_candidate() {
    local candidate="$1"
    local old_version="$2"
    local new_version="$3"
    local target="${MANAGER_INSTALL_PATH}"
    local backup changelog line
    mkdir -p "$(dirname "${target}")" "${BACKUP_DIR}" || return 1
    if [[ -f "${target}" ]]; then
        backup="${BACKUP_DIR}/nftables-relay-manager.sh.${old_version}.$(date '+%Y%m%d_%H%M%S')"
        cp -p -- "${target}" "${backup}" 2>/dev/null || {
            err "备份当前 manager 脚本失败：${target}"
            return 1
        }
    fi
    chmod 0755 "${candidate}" || return 1
    mv -f -- "${candidate}" "${target}" || return 1
    printf 'PO0 manager 已更新：%s\n' "${target}"
    if [[ -n "${backup:-}" ]]; then
        printf '旧脚本备份：%s\n' "${backup}"
    fi
    if [[ "${old_version}" == "${new_version}" ]]; then
        printf '版本：%s（与当前执行脚本相同）\n' "${new_version}"
    else
        printf '版本：%s -> %s\n' "${old_version}" "${new_version}"
    fi
    changelog="$(script_changelog_lines "${target}" 2>/dev/null || true)"
    if [[ -n "${changelog}" ]]; then
        printf '更新内容：\n'
        while IFS= read -r line || [[ -n "${line}" ]]; do
            printf '  %s\n' "${line}"
        done <<< "${changelog}"
    fi
}

configure_update_route() {
    local choice file tag proxy binary
    print_menu_item 1 "选择 SS / VLESS ENC 节点（Xray JSON）"
    print_menu_item 2 "使用本机 HTTP / SOCKS5H 代理"
    print_menu_item 3 "清除下载出口"
    print_menu_item 0 "返回"
    read_menu_choice_or_return choice "请选择 [0-3]: " || return
    case "$choice" in
        1)
            file="$(read_prompt "节点 JSON 文件路径: ")" || return 1
            tag="$(read_prompt "出站标签（单节点可留空）: ")" || return 1
            binary="$(read_prompt "Xray 程序路径（回车使用环境设置）: ")" || return 1
            PO0_XRAY_BIN="${binary:-${PO0_XRAY_BIN:-}}" update_transport node "$file" "$tag"
            ;;
        2)
            proxy="$(read_prompt "本机代理地址（含 http:// 或 socks5h://）: ")" || return 1
            update_transport proxy "$proxy"
            ;;
        3) confirm_yes "清除下载出口" && update_transport clear ;;
        0) return ;;
        *) err "请选择 0-3。" ;;
    esac
}

do_manager_update() {
    local action="$1" tag="$2" tmp candidate_version
    [[ -n "$tag" ]] || { err "请指定 Release 标签。"; return 1; }
    make_temp_file "$MANAGER_INSTALL_PATH" || return 1
    tmp="$TEMP_FILE_RESULT"
    update_transport "$action" "$tag" "$tmp" || return 1
    validate_manager_update_candidate "$tmp" || return 1
    candidate_version="$(script_file_var "$tmp" SCRIPT_VERSION)" || return 1
    if [[ "$action" == check ]]; then
        printf '校验通过 %s（SHA-256、脚本身份、版本及语法），未安装。\n' "$candidate_version"
        rm -f -- "$tmp"
        return
    fi
    install_manager_update_candidate "$tmp" "$SCRIPT_VERSION" "$candidate_version"
}

current_script_changelog() {
    local script_path
    script_path="$(current_script_path 2>/dev/null || true)"
    script_changelog_lines "${script_path}"
}

script_build_label() {
    local version="${1:-${SCRIPT_VERSION}}"
    if [[ "${version}" == *"+"* ]]; then
        printf '%s\n' "${version#*+}"
    else
        printf '未标识\n'
    fi
}

do_show_version() {
    local script_path build_label
    script_path="$(current_script_path 2>/dev/null || true)"
    build_label="$(script_build_label)"
    print_panel_section "脚本版本"
    print_panel_row "脚本名称" "${SCRIPT_NAME}"
    print_panel_row "版本" "${SCRIPT_VERSION}"
    print_panel_row "构建标识" "${build_label}"
    print_panel_row "发布日期" "${SCRIPT_RELEASE_DATE}"
    print_panel_row "当前脚本" "${script_path:-unknown}"
    print_panel_row "默认安装路径" "${MANAGER_INSTALL_PATH}"
    print_panel_row "下载出口" "$(if [[ -s "$UPDATE_PROFILE" ]]; then printf 已设置; else printf 未设置; fi)"
}

do_show_changelog() {
    local changes line build_label
    changes="$(current_script_changelog 2>/dev/null || true)"
    build_label="$(script_build_label)"
    printf '%s\n' \
        "script_name=${SCRIPT_NAME}" \
        "version=${SCRIPT_VERSION}" \
        "build=${build_label}" \
        "release_date=${SCRIPT_RELEASE_DATE}" \
        "changes:"
    if [[ -n "${changes}" ]]; then
        while IFS= read -r line || [[ -n "${line}" ]]; do
            printf '  %s\n' "${line}"
        done <<< "${changes}"
    else
        printf '  未提供当前版本更新内容。\n'
    fi
}

do_show_version_panel() {
    local changes line
    print_title "脚本版本"
    print_panel_section "版本信息"
    print_panel_row "脚本名称" "${SCRIPT_NAME}"
    print_panel_row "版本" "${C_GREEN}${SCRIPT_VERSION}${C_RESET}"
    print_panel_row "构建标识" "$(script_build_label)"
    print_panel_row "发布日期" "${SCRIPT_RELEASE_DATE}"
    print_panel_row "安装路径" "${MANAGER_INSTALL_PATH}"
    print_panel_row "下载出口" "$(if [[ -s "$UPDATE_PROFILE" ]]; then printf 已设置; else printf 未设置; fi)"
    print_panel_section "当前版本更新内容"
    changes="$(current_script_changelog 2>/dev/null || true)"
    if [[ -n "${changes}" ]]; then
        while IFS= read -r line || [[ -n "${line}" ]]; do
            print_panel_note "${line}"
        done <<< "${changes}"
    else
        print_panel_note "未提供当前版本更新内容"
    fi
}

do_manage_version_update() {
    local choice tag
    while true; do
        menu_clear_screen
        do_show_version_panel
        print_menu_section "更新"
        print_menu_pair 1 "只校验 Release" 2 "校验并安装新版"
        print_menu_item 3 "显示当前版本更新内容"
        print_menu_item 0 "返回"
        print_menu_footer
        read_menu_choice_or_return choice "请选择操作 [0-3]: " || return 0
        case "$choice" in
            1|2)
                tag="$(read_prompt "Release 标签（po0-scripts-vYYYY.MM.DD.N 或 po0-vYYYY.MM.DD.N）: ")" || return 1
                if [[ "$choice" == 1 ]]; then
                    do_manager_update check "$tag"
                elif confirm_yes "确认安装指定版本" && do_manager_update install "$tag"; then
                    read_prompt "更新完成。按回车打开新版菜单..." >/dev/null || true
                    cleanup_temp_files
                    exec "${BASH:-bash}" "$MANAGER_INSTALL_PATH"
                    return 1
                fi
                ;;
            3) do_show_changelog ;;
            0) return 0 ;;
            *) err "请选择 0-3。" ;;
        esac
        pause_before_return
    done
}
