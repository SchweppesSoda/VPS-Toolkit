usage() {
    printf '%s\n' 'PO0 防火墙客户端' \
        'Token、名称与槽位在本机权限 600 的配置文件保存；菜单可编辑。' \
        '--menu / --version / --changelog / --upgrade-self' \
        '--config PATH / --save-config / --run-once / --official-only' \
        '--notify / --no-notify（配合 --save-config 保存）' \
        '--official-status（只读）/ --clear-official-tokens（清除账号并停用自动上报）' \
        '--skip-wifi-ssids LIST / --clear-skip-wifi-ssids / --force-report' \
        '--official-interval-seconds N / --install-cron / --refresh-schedules' \
        '--pause-schedule / --resume-schedule / --schedule-status / --remove-cron' \
        '--show-log 查看上报日志 / --clear-log 确认后清空上报日志'
}

parse_args() {
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --menu)
                SHOW_MENU="1"
                shift
                ;;
            --run-once)
                RUN_ONCE="1"
                shift
                ;;
            --version)
                SHOW_VERSION="1"
                shift
                ;;
            --changelog)
                SHOW_CHANGELOG="1"
                shift
                ;;
            --show-wifi-ssid)
                SHOW_WIFI_SSID="1"
                shift
                ;;
            --diagnose-wifi-ssid)
                SHOW_WIFI_SSID_DIAGNOSTIC="1"
                shift
                ;;
            --open-location-services|--open-location-settings|--open-location-services-settings)
                OPEN_LOCATION_SERVICES_SETTINGS="1"
                shift
                ;;
            --request-location-permission|--request-location-services|--setup-location-services)
                REQUEST_LOCATION_PERMISSION="1"
                shift
                ;;
            --delete-location-permission-helper|--remove-location-permission-helper|--remove-location-helper)
                REMOVE_LOCATION_HELPER="1"
                shift
                ;;
            --upgrade-self)
                UPGRADE_SELF="1"
                shift
                ;;
            --config)
                CONFIG_FILE="${2:-}"
                CONFIG_FILE_EXPLICIT="1"
                shift 2
                ;;
            --config=*)
                CONFIG_FILE="${1#--config=}"
                CONFIG_FILE_EXPLICIT="1"
                shift
                ;;
            --save-config)
                SAVE_CONFIG="1"
                shift
                ;;
            --clear-official-tokens|--clear-po0-firewall-tokens)
                CLEAR_OFFICIAL_TOKENS="1"
                shift
                ;;
            --official-status)
                OFFICIAL_STATUS_ONLY="1"
                shift
                ;;
            --official-report|--official-only)
                OFFICIAL_ONLY="1"
                shift
                ;;
            --notify)
                if [[ "${NOTIFY_ARG}" == "0" ]]; then
                    echo "--notify 与 --no-notify 不能同时使用。" >&2
                    exit 1
                fi
                NOTIFY_ARG="1"
                NOTIFY="1"
                shift
                ;;
            --no-notify)
                if [[ "${NOTIFY_ARG}" == "1" ]]; then
                    echo "--notify 与 --no-notify 不能同时使用。" >&2
                    exit 1
                fi
                NOTIFY_ARG="0"
                NOTIFY="0"
                shift
                ;;
            --skip-wifi-ssid)
                append_skip_wifi_ssid "${2:-}"
                shift 2
                ;;
            --skip-wifi-ssid=*)
                append_skip_wifi_ssid "${1#--skip-wifi-ssid=}"
                shift
                ;;
            --skip-wifi-ssids)
                SKIP_WIFI_SSIDS="$(normalize_wifi_ssid_skip_list "${2:-}")"
                shift 2
                ;;
            --skip-wifi-ssids=*)
                SKIP_WIFI_SSIDS="$(normalize_wifi_ssid_skip_list "${1#--skip-wifi-ssids=}")"
                shift
                ;;
            --clear-skip-wifi-ssids)
                SKIP_WIFI_SSIDS=""
                shift
                ;;
            --force-report)
                FORCE_REPORT="1"
                shift
                ;;
            --scheduled-run)
                SCHEDULED_RUN="1"
                shift
                ;;
            --ip-check-url)
                IP_CHECK_URL="${2:-}"
                shift 2
                ;;
            --ip-check-urls)
                IP_CHECK_URLS="${2:-}"
                shift 2
                ;;
            --install-path)
                INSTALL_PATH="${2:-}"
                shift 2
                ;;
            --install-cron|--install-launchd)
                INSTALL_CRON="1"
                shift
                ;;
            --official-interval-seconds)
                [[ "${2:-}" =~ ^[0-9]+$ ]] && (( $2 >= 60 && $2 <= 86400 && $2 % 60 == 0 )) || { echo '官方周期无效。' >&2; exit 1; }
                OFFICIAL_INTERVAL_SECONDS="$2"; shift 2 ;;
            --timer-trigger)
                TIMER_TRIGGER="1"; SCHEDULED_RUN="1"; shift ;;
            --watch-network)
                WATCH_NETWORK=1; shift ;;
            --network-changed)
                NETWORK_CHANGED=1; SCHEDULED_RUN=1; shift ;;
            --schedule-channel)
                [[ $# -ge 2 ]] || { echo '缺少任务通道。' >&2; exit 1; }
                SCHEDULE_CHANNEL="$2"
                case "$SCHEDULE_CHANNEL" in all|official) ;; *) echo '任务通道仅支持 official / all。' >&2; exit 1 ;; esac
                shift 2
                ;;
            --remove-cron|--remove-launchd)
                REMOVE_SCHEDULES="1"
                shift
                ;;
            --refresh-schedules)
                REFRESH_SCHEDULES="1"
                shift
                ;;
            --pause-schedule)
                PAUSE_SCHEDULE="1"
                shift
                ;;
            --resume-schedule)
                RESUME_SCHEDULE="1"
                shift
                ;;
            --show-log|--clear-log)
                if [[ -n "$LOG_ACTION" && "$LOG_ACTION" != "$1" ]]; then
                    printf '不能同时查看和清空日志。\n' >&2
                    exit 1
                fi
                LOG_ACTION="$1"
                shift
                ;;
            --schedule-status)
                SHOW_SCHEDULE_STATUS="1"
                shift
                ;;
            --help|-h)
                usage
                exit 0
                ;;
            *)
                echo "未知参数：$1" >&2
                usage >&2
                exit 1
                ;;
        esac
    done
}

prime_config_path_from_args "$@"
CONFIG_FILE="$(default_config_file)"
load_saved_config
apply_env_overrides
parse_args "$@"
if [[ "$SHOW_VERSION" != 1 && "$SHOW_CHANGELOG" != 1 ]]; then
    case "$LOG_ACTION" in
        --show-log) beacon_show_report_log; exit $? ;;
        --clear-log) beacon_clear_report_log; exit $? ;;
    esac
fi
REPORT_MODE=official
OFFICIAL_ONLY=0
[[ "${OFFICIAL_STATUS_ONLY:-0}" == 1 ]] || OFFICIAL_ONLY=1
SCHEDULE_CHANNEL="${SCHEDULE_CHANNEL:-official}"
CONFIG_FILE="$(default_config_file)"

if [[ "${SHOW_VERSION}" == "1" ]]; then
    show_version
elif [[ "${SHOW_CHANGELOG}" == "1" ]]; then
    show_changelog
elif [[ "${SHOW_WIFI_SSID}" == "1" ]]; then
    show_current_wifi_ssid_once
elif [[ "${SHOW_WIFI_SSID_DIAGNOSTIC}" == "1" ]]; then
    show_wifi_ssid_permission_help
elif [[ "${OPEN_LOCATION_SERVICES_SETTINGS}" == "1" ]]; then
    open_macos_location_services_settings
elif [[ "${REQUEST_LOCATION_PERMISSION}" == "1" ]]; then
    request_macos_location_permission
elif [[ "${REMOVE_LOCATION_HELPER}" == "1" ]]; then
    remove_macos_location_permission_helper_app
elif [[ "${UPGRADE_SELF}" == "1" ]]; then
    upgrade_self_from_download
elif [[ "$CLEAR_OFFICIAL_TOKENS" == 1 ]]; then
    clear_official_accounts || exit 1
    if [[ "$SHOW_MENU" == 1 ]]; then menu_loop; fi
elif [[ "${SAVE_CONFIG}" == "1" && "${SHOW_MENU}" == "1" ]]; then
    save_config_file || exit 1
    menu_loop
elif [[ "${SAVE_CONFIG}" == "1" ]]; then
    save_config_file
elif [[ "${WATCH_NETWORK:-0}" == "1" ]]; then
    watch_network_changes
elif [[ "${REMOVE_SCHEDULES:-0}" == "1" ]]; then
    remove_cron "${SCHEDULE_CHANNEL:-all}"
elif [[ "${REFRESH_SCHEDULES:-0}" == "1" ]]; then
    refresh_channel_schedules "${SCHEDULE_CHANNEL:-all}"
elif [[ "${PAUSE_SCHEDULE}" == "1" ]]; then
    set_schedule_paused "1"
elif [[ "${RESUME_SCHEDULE}" == "1" ]]; then
    set_schedule_paused "0"
elif [[ "${SHOW_SCHEDULE_STATUS}" == "1" ]]; then
    show_cron_status
elif [[ "${RUN_ONCE}" == "1" ]]; then
    report_once
elif [[ "${SHOW_MENU}" == "1" || ( "${HAD_ARGS}" == "0" && -r /dev/tty && -w /dev/tty ) ]]; then
    menu_loop
elif [[ "${INSTALL_CRON}" == "1" ]]; then
    install_cron
else
    report_once
fi
