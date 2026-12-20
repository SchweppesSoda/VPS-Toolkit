print_script_info_panel() {
    print_panel_row "脚本版本" "${SCRIPT_VERSION}"
    print_panel_row "更新方式" "GitHub Release（自选出口）"
}

main_menu() {
    local choice
    while true; do
        menu_clear_screen
        print_title "PO0 转发管理"
        print_script_info_panel
        print_status_panel
        print_menu_section "转发"
        print_menu_pair 1 "安装 / 应用转发" 2 "刷新中转机 IP"
        print_menu_pair 3 "查看规则" 4 "新增规则"
        print_menu_pair 5 "编辑规则" 6 "调整顺序"
        print_menu_pair 7 "启用 / 停用" 8 "删除规则"
        print_menu_pair 9 "导入规则" 10 "导出规则"
        print_menu_section "维护"
        print_menu_pair 11 "中转参数" 12 "诊断 / 自检"
        print_menu_pair 13 "版本 / 更新" 14 "可选开启 BBR + fq"
        print_menu_pair 15 "备份 / 恢复" 16 "设置下载出口"
        print_menu_item 0 "退出"
        read_menu_choice_or_return choice "请选择 [0-16]: " || return
        case "${choice}" in
            0) return ;;
            1) do_install ;;
            2) do_refresh_public_ip ;;
            3) do_list ;;
            4) do_add ;;
            5) do_edit_rule ;;
            6) do_reorder_rules ;;
            7) do_toggle_rules ;;
            8) do_delete ;;
            9) do_import_rules ;;
            10) do_export_rules ;;
            11) do_edit_settings ;;
            12) do_diagnose ;;
            13) do_manage_version_update ;;
            14) enable_bbr_fq ;;
            15) do_full_backup_restore_interactive ;;
            16) configure_update_route ;;
            *) err "请选择 0-16。" ;;
        esac
        pause_before_return
    done
}

case "${1:-}" in
    --help|-h) print_cli_usage; exit 0 ;;
    --version|-V) do_show_version; exit 0 ;;
    --changelog|--changes) do_show_changelog; exit 0 ;;
esac
check_root
case "${1:-}" in
    --render) do_render ;;
    --backup-export) do_full_backup_export "${2:-}" ;;
    --backup-import) do_full_backup_import "${2:-}" ;;
    --configure-update-node) update_transport node "${2:-}" "${3:-}" ;;
    --configure-update-proxy) update_transport proxy "${2:-}" ;;
    --clear-update-route) update_transport clear ;;
    --check-manager-update) do_manager_update check "${2:-}" ;;
    --upgrade-manager) do_manager_update install "${2:-}" ;;
    "") main_menu ;;
    *) err "无效操作，请使用 --help 查看命令。"; exit 2 ;;
esac
