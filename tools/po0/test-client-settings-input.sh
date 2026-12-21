#!/usr/bin/env bash
set -euo pipefail
repo_root="$(cd "$(dirname "$0")/../.." && pwd -P)"
mkdir -p "$repo_root/.tmp"
test_dir="$(mktemp -d "$repo_root/.tmp/po0-client-settings.XXXXXX")"
test_dir="$(cd "$test_dir" && pwd -P)"
case "$test_dir" in "$repo_root"/.tmp/po0-client-settings.*) ;; *) exit 1 ;; esac
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM
for platform in linux macos; do
    (
        set +e
        while IFS= read -r entry; do
            entry="${entry%$'\r'}"
            case "$entry" in ''|\#*|*/990-*) continue ;; esac
            . "$repo_root/$entry"
        done < "$repo_root/tools/po0/manifests/beacon-$platform.txt"
        set -Eeuo pipefail
        trap 'printf "FAIL: settings test line %s\n" "$LINENO" >&2' ERR
        CONFIG_FILE="$test_dir/settings-$platform.env"
        XDG_STATE_HOME="$test_dir/state-$platform"
        PO0_FIREWALL_TOKENS='pgnfw_visible_fixture@3'
        SECRET='worker-visible-fixture'
        print_panel_section() { :; }
        print_panel_row() { printf '%s=%s\n' "$1" "$2"; }
        eval "$(declare -f save_config_file | sed '1s/save_config_file/real_save_config_file/')"
        save_config_file() { printf '%s\n' "$PO0_FIREWALL_TOKENS" > "$CONFIG_FILE"; }
        schedule_updates=''
        update_channel_schedule_if_installed() { schedule_updates="$schedule_updates $1"; }
        channel_schedule_exists() { return 1; }
        network_event_backend() { printf none; }
        current_wifi_ssid_label() { printf 'Fixture Wi-Fi'; }
        show_current_config > "$test_dir/view-$platform"
        ! grep -Fq '上报密钥=worker-visible-fixture' "$test_dir/view-$platform"
        grep -Fq 'Token / 槽位=pgnfw_visible_fixture@3' "$test_dir/view-$platform"
        if ! { : < /dev/tty; } 2>/dev/null; then
            reader=official_read_secret_prompt
            [[ "$platform" != macos ]] || reader=po0_firewall_read_secret_prompt
            entered="$("$reader" 'Fixture input: ' <<< $'pgnfw_a@0 pgnfw_b@1\npgnfw_c@4\n' 2> "$test_dir/prompt-$platform")"
            [[ "$entered" == $'pgnfw_a@0 pgnfw_b@1\npgnfw_c@4' ]]
        fi
        # Stub the terminal reader only; exercise the real edit/validate/save path.
        official_read_secret_prompt() { printf '%s' "$fixture_input"; }
        po0_firewall_read_secret_prompt() { printf '%s' "$fixture_input"; }
        fixture_input=$'pgnfw_a@0 pgnfw_b@1\tpgnfw_c@4,;\npgnfw_d;,'
        configure_official_interactive > "$test_dir/edit-$platform"
        [[ "$PO0_FIREWALL_TOKENS" == 'pgnfw_a@0,pgnfw_b@1,pgnfw_c@4,pgnfw_d' ]]
        grep -Fq '当前官方 Token=pgnfw_visible_fixture@3' "$test_dir/edit-$platform"
        [[ "$(cat "$CONFIG_FILE")" == "$PO0_FIREWALL_TOKENS" ]]
        previous="$PO0_FIREWALL_TOKENS"
        for sep in '，' '；' '　'; do
            fixture_input="pgnfw_first${sep}pgnfw_second"
            if configure_official_interactive > /dev/null 2>"$test_dir/error-$platform"; then exit 1; fi
            grep -Fq '中文分隔符' "$test_dir/error-$platform"
            ! grep -Fq 'pgnfw_' "$test_dir/error-$platform"
            [[ "$PO0_FIREWALL_TOKENS" == "$previous" && "$(cat "$CONFIG_FILE")" == "$previous" ]]
        done
        fixture_input='bad-token'
        if configure_official_interactive > /dev/null 2>&1; then exit 1; fi
        [[ "$PO0_FIREWALL_TOKENS" == 'pgnfw_a@0,pgnfw_b@1,pgnfw_c@4,pgnfw_d' ]]
        fixture_input=''
        configure_official_interactive > /dev/null
        [[ "$PO0_FIREWALL_TOKENS" == 'pgnfw_a@0,pgnfw_b@1,pgnfw_c@4,pgnfw_d' ]]
        [[ "$schedule_updates" == ' official' ]]
        fixture_input='-'
        prompt_yes_no() { [[ "$2" == n ]] || exit 84; return 1; }
        configure_official_interactive > /dev/null
        [[ "$PO0_FIREWALL_TOKENS" == "$previous" && "$schedule_updates" == ' official' ]]
        prompt_yes_no() { return 0; }
        configure_official_interactive > /dev/null
        [[ "$schedule_updates" == ' official official' && "$OFFICIAL_AUTO_ENABLED" == 0 ]]
        [[ -z "$PO0_FIREWALL_TOKENS" && -z "$(cat "$CONFIG_FILE")" ]]
        # Real persistence and account-label identity, independent of UI input stubs.
        PO0_FIREWALL_TOKENS='pgnfw_second@2,pgnfw_first@0'
        PO0_FIREWALL_NAMES='First office;家庭'
        PO0_FIREWALL_ROUTES='old,cf:321'
        sync_official_account_names 'pgnfw_first,pgnfw_second'
        [[ "$PO0_FIREWALL_NAMES" == '家庭;First office' && "$PO0_FIREWALL_ROUTES" == 'cf:321,old' ]]
        WORKER_URL='https://worker.invalid/report'
        WORKER_NAME='家用接收端'
        WORKER_AUTO_ENABLED=0
        OFFICIAL_AUTO_ENABLED=1
        real_save_config_file > /dev/null
        [[ ! -e "$CONFIG_FILE.pre-retirement-v1" ]]
        WORKER_AUTO_ENABLED=1
        OFFICIAL_AUTO_ENABLED=0
        WORKER_NAME=''
        PO0_FIREWALL_ROUTES=''
        . "$CONFIG_FILE"
        [[ "$PO0_FIREWALL_ROUTES" == 'cf:321,old' ]]
        [[ "$OFFICIAL_AUTO_ENABLED" == 1 ]]
        ! grep -Eq "^(WORKER_|SECRET=)" "$CONFIG_FILE"
        # Installing uses saved settings once. Disabling the timer never asks for a new interval.
        schedule_updates=''
        OFFICIAL_INTERVAL_SECONDS=900
        OFFICIAL_TIMER_ENABLED=1
        WORKER_TIMER_ENABLED=1
        CRON_MINUTES=90
        (
            prompt_yes_no() { exit 81; }
            installs=''
            install_cron() { installs="$installs $1"; }
            install_cron_interactive official > /dev/null
            [[ "$installs" == ' official' && -z "$schedule_updates" ]]
        )
        prompt_yes_no() { return 1; }
        prompt_default() { exit 82; }
        configure_reporting_interactive timer > /dev/null
        configure_reporting_interactive timer > /dev/null
        [[ "$OFFICIAL_INTERVAL_SECONDS" == 900 && "$OFFICIAL_TIMER_ENABLED" == 0 && "$CRON_MINUTES" == 90 && "$WORKER_TIMER_ENABLED" == 1 ]]
        [[ "$schedule_updates" == ' official' && "$(channel_interval_label official)" == *暂不使用* ]]
        prompt_yes_no() { return 0; }
        prompt_default() { printf '%s' "$2"; }
        configure_reporting_interactive timer > /dev/null
        configure_reporting_interactive timer > /dev/null
        [[ "$OFFICIAL_TIMER_ENABLED" == 1 && "$schedule_updates" == ' official official' ]]
        (
            prompt_yes_no() { return 2; }
            if configure_reporting_interactive timer; then exit 83; fi
            [[ "$OFFICIAL_TIMER_ENABLED" == 1 ]]
            prompt_yes_no() { return 0; }
            prompt_default() { printf 61; }
            if configure_reporting_interactive timer >/dev/null; then exit 83; fi
            [[ "$OFFICIAL_INTERVAL_SECONDS" == 900 ]]
            prompt_default() { printf 1200; }
            configure_reporting_interactive timer >/dev/null
            [[ "$OFFICIAL_INTERVAL_SECONDS" == 1200 && "$schedule_updates" == ' official official official' ]]
            SCHEDULE_PAUSED=1
            [[ "$(channel_auto_label official)" == 已暂停* ]]
        )
        save_config_file() { real_save_config_file; }
        SECRET='worker-fixture'
        clear_official_tokens_interactive > /dev/null
        [[ -z "$PO0_FIREWALL_ROUTES" && -z "$PO0_FIREWALL_TOKENS" && -z "$PO0_FIREWALL_NAMES" && "$OFFICIAL_AUTO_ENABLED" == 0 && "$SECRET" == worker-fixture ]]
        # CLI actions end after the requested command. Never invoke a real API or scheduler.
        (
            dispatch="$repo_root/scripts/po0/relay/beacon/$platform/src/990-cli-parse-dispatch.sh"
            default_config_file() { printf '%s/clear-%s.env' "$test_dir" "$platform"; }
            beacon_switch_install() { :; }
            load_saved_config() { :; }
            report_once() { printf '%s\n' 'mocked report'; }
            (set +e; . "$dispatch" --run-once) > "$test_dir/run-once"
            grep -Fxq 'mocked report' "$test_dir/run-once"
            PO0_FIREWALL_TOKENS='pgnfw_fixture'; PO0_FIREWALL_ROUTES='old'; PO0_FIREWALL_NAMES='fixture'; OFFICIAL_AUTO_ENABLED=1
            (set +e; . "$dispatch" --clear-official-tokens) > "$test_dir/clear"
            if grep -Fq 'mocked report' "$test_dir/clear"; then exit 1; fi
            . "$(default_config_file)"
            [[ -z "$PO0_FIREWALL_TOKENS$PO0_FIREWALL_NAMES$PO0_FIREWALL_ROUTES" && "$OFFICIAL_AUTO_ENABLED" == 0 ]]
        )
        # Manual reports must be visible in the selected channel's recent results.
        PO0_FIREWALL_TOKENS='pgnfw_recent_fixture@1'
        self_report_log_path() { printf '%s/report.log' "$test_dir"; }
        run_once_interactive() { printf 'manual-%s-result\n' "$REPORT_MODE"; }
        run_channel_interactive official > /dev/null
        grep -Fq 'manual-official-result' "$(schedule_channel_log_path official)"
        [[ ! -e "$(schedule_channel_log_path worker)" ]]
        for brand in 'PO0 防火墙'; do
            [[ "$(self_report_log_event_summary "$brand 已完成：检查完成")" == '成功：检查完成' ]]
            [[ "$(self_report_log_event_summary "$brand 未完成：网络失败")" == '失败：网络失败' ]]
            [[ "$(self_report_log_event_summary "$brand 已完成：已跳过：Wi-Fi")" == '跳过：Wi-Fi' ]]
        done
        # Only the official log is cleared, with explicit consent.
        (
            log="$(schedule_channel_log_path official)"
            printf 'log-content\n' > "$log"
            printf 'other\n' > "$(self_report_log_path)"
            prompt_yes_no() { [[ "$2" == n ]] || exit 87; return 1; }
            beacon_clear_report_log > /dev/null
            [[ "$(cat "$log")" == log-content ]]
            prompt_yes_no() { printf 'new-entry\n' >> "$log"; return 0; }
            if beacon_clear_report_log >/dev/null 2>&1; then exit 88; fi
            [[ -s "$log" ]]
            prompt_yes_no() { return 0; }
            beacon_clear_report_log > /dev/null
            [[ -f "$log" && ! -s "$log" && "$(cat "$(self_report_log_path)")" == other ]]
            printf 'private-history\n' > "$log"
            cron_status_summary() { printf '未安装'; }
            cron_managed_block_exists() { return 1; }
            launchd_supported() { return 1; }
            network_event_backend() { printf 'none'; }
            show_cron_status official > "$test_dir/status"
            ! grep -Eq '运行日志|private-history' "$test_dir/status"
            CONFIG_FILE="$log"
            if beacon_clear_report_log >/dev/null 2>&1; then exit 89; fi
            [[ -s "$log" ]]
        )
        # Route both CLI actions using the isolated self_report_log_path above.
        (
            dispatch="$repo_root/scripts/po0/relay/beacon/$platform/src/990-cli-parse-dispatch.sh"
            load_saved_config() { :; }
            default_config_file() { printf '%s/cli.env' "$test_dir"; }
            report_once() { exit 91; }
            prompt_yes_no() { [[ "$2" == n ]]; }
            log="$(schedule_channel_log_path official)"
            [[ "$log" == "$test_dir/report.official.log" ]]
            printf 'PO0 防火墙 已完成：离线测试\n' > "$log"
            (set +e; . "$dispatch" --show-log) > "$test_dir/cli-show"
            grep -Fq "$log" "$test_dir/cli-show"
            [[ -s "$log" ]]
            (set +e; . "$dispatch" --clear-log) > "$test_dir/cli-clear"
            grep -Fq '已清空上报日志' "$test_dir/cli-clear"
            [[ ! -s "$log" ]]
        )
        # Read each menu through the actual dispatcher without installing or reporting.
        recent_views=0 recent_logs=0 recent_pauses=0
        po0_display_cached() { [[ "${1:-}" == summary ]] || recent_views=$((recent_views+1)); }
        show_recent_self_report_log() { [[ "$1" == "$(schedule_channel_log_path official)" ]]; recent_logs=$((recent_logs+1)); }
        pause_before_return() { recent_pauses=$((recent_pauses+1)); }
        official_direct_request() { exit 99; }
        po0_firewall_direct_request() { exit 99; }
        # Visit account, automatic-report and maintenance submenus, then recent results.
        printf '4\n0\n5\n0\n8\n0\n3\n0\n0\n' > "$test_dir/menu-input"

        exec 9< "$test_dir/menu-input"
        read_prompt() { local line; printf '%s
' "$1" >> "$test_dir/prompts-$platform"; IFS= read -r line <&9 || return 1; printf '%s' "$line"; }
        cron_status_summary() { printf '未安装'; }
        menu_loop > "$test_dir/menu-$platform"
        exec 9<&-
        [[ "$recent_views" == 1 && "$recent_logs" == 1 && "$recent_pauses" == 0 ]]
        grep -Fq '[1]  清空上报日志' "$test_dir/menu-$platform"
        grep -Fq '[4]  查看任务状态' "$test_dir/menu-$platform"
        ! grep -Fq '查看任务状态与日志' "$test_dir/menu-$platform"
        grep -Fq '[3]  最近上报结果' "$test_dir/menu-$platform"
        grep -Fxq '请选择 [0-8]: ' "$test_dir/prompts-$platform"
        grep -Fxq '请选择 [0-4]: ' "$test_dir/prompts-$platform"
        if [[ "$platform" == macos ]]; then
            grep -Fxq '请选择 [0-6]: ' "$test_dir/prompts-$platform"
            grep -Fq '[6]  上报通知开关' "$test_dir/menu-$platform"
        else
            grep -Fxq '请选择 [0-5]: ' "$test_dir/prompts-$platform"
            if grep -Fq '上报通知开关' "$test_dir/menu-$platform"; then exit 1; fi
        fi
        grep -Fq 'PO0 防火墙' "$test_dir/menu-$platform"
        grep -Fq '编辑 Token 与槽位' "$test_dir/menu-$platform"
        grep -Fq '清除官方账号' "$test_dir/menu-$platform"
        grep -Fq '删除计划任务' "$test_dir/menu-$platform"
        grep -Fq '查看文件位置' "$test_dir/menu-$platform"
        grep -Fq '维护与诊断' "$test_dir/menu-$platform"
        # Each action is reachable once: no report/query/force entries inside settings.
        [[ "$(grep -c '立即上报' "$test_dir/menu-$platform")" == "$(grep -c '\[1\]  立即上报' "$test_dir/menu-$platform")" ]]
        [[ "$(grep -c '查看本机配置' "$test_dir/menu-$platform")" == "$(grep -c '\[7\]  查看本机配置' "$test_dir/menu-$platform")" ]]
        ! grep -Eq '强制上报|本通道|查看最近结果' "$test_dir/menu-$platform"
        if grep -Eq 'pgnfw_|_____' "$test_dir/menu-$platform"; then exit 1; fi
        if grep -q $'\033' "$test_dir/menu-$platform"; then exit 1; fi
        # A network edit must not open the other editor or alter its settings.
        (
            SKIP_WIFI_SSIDS='Old'; IP_CHECK_URL='https://first.invalid'; IP_CHECK_URLS='keep'
            saved=0
            save_config_file() { saved=$((saved+1)); }
            prompt_default() { read_prompt "$1"; }
            prompt_yes_no() { return 1; }
            printf '1\nHome; Cafe\n0\n' > "$test_dir/wifi-input"
            configure_common_interactive 9<"$test_dir/wifi-input" > "$test_dir/wifi-screen"
            [[ "$saved" == 1 && "$SKIP_WIFI_SSIDS" == 'Home;Cafe' && "$IP_CHECK_URL" == 'https://first.invalid' ]]
            OFFICIAL_NETWORK_ENABLED=1; hooks=0; schedule_updates=''
            sync_network_hook() { [[ "$1 $2" == 'official install' ]]; hooks=$((hooks+1)); }
            printf '2\n0\n' > "$test_dir/network-input"
            configure_common_interactive 9<"$test_dir/network-input" > "$test_dir/network-screen"
            grep -Fq '[2]  网络变化触发开关' "$test_dir/network-screen"
            if grep -Fq 'IPv4 探测' "$test_dir/network-screen"; then exit 1; fi
            [[ "$saved" == 2 && "$OFFICIAL_NETWORK_ENABLED" == 0 && "$hooks" == 0 ]]
            [[ "$SKIP_WIFI_SSIDS" == 'Home;Cafe' && "$IP_CHECK_URL" == 'https://first.invalid' && "$IP_CHECK_URLS" == keep ]]
            channel_schedule_exists() { return 0; }
            prompt_yes_no() { return 0; }
            configure_common_interactive 9<"$test_dir/network-input" >/dev/null
            [[ "$hooks" == 1 && "$OFFICIAL_NETWORK_ENABLED" == 1 && -z "$schedule_updates" && "$OFFICIAL_INTERVAL_SECONDS" == 900 ]]
            prompt_yes_no() { return 1; }
            ( save_config_file() { return 1; }
              if configure_reporting_interactive network; then exit 1; fi
              [[ "$OFFICIAL_NETWORK_ENABLED" == 1 && "$hooks" == 1 ]] )
            printf '1\n-\n0\n' > "$test_dir/wifi-clear"
            configure_common_interactive 9<"$test_dir/wifi-clear" >/dev/null
            [[ "$saved" == 4 && -z "$SKIP_WIFI_SSIDS" ]]
        )
        (
            cleared=0
            beacon_clear_report_log() { cleared=$((cleared+1)); }
            printf '3\n1\n0\n' > "$test_dir/log-actions"
            menu_loop 9<"$test_dir/log-actions" >/dev/null
            [[ "$cleared" == 1 && "$recent_pauses" == 1 ]]
        )
        # Feed real escape sequences to the key reader without opening /dev/tty.
        (
            NO_COLOR=1; setup_colors
            PO0_MENU_KEYS=1 PO0_MENU_WIDTH=80 PO0_MENU_HEIGHT=24
            po0_menu_begin() { :; }
            po0_menu_input() { po0_menu_navigate <&8; }
            po0_display_cached() { print_panel_row '最近检查' '尚无记录'; }
            run_channel_interactive() { exit 93; }
            show_channel_status() { exit 94; }
            show_current_config() { exit 95; }
            show_recent_report_results() { recent_views=$((recent_views+1)); }
            printf 'k\033[B7\177\n\nm0\n' > "$test_dir/keys"
            menu_loop 8<"$test_dir/keys" > "$test_dir/wide"
            [[ "$recent_views" == 2 && "$recent_pauses" == 0 ]]
            grep -Fq "| __ )  ___  __ _" "$test_dir/wide"
            grep -Fq '  > 3  最近上报结果' "$test_dir/wide"
            grep -Fq '最近上报结果        本地槽位与日志' "$test_dir/wide"
            grep -Fq "Beacon $SCRIPT_VERSION" "$test_dir/wide"
            grep -Fq '只读查询官方记录' "$test_dir/wide"
            if grep -Fq '日常' "$test_dir/wide"; then exit 1; fi
            (
                C_KEY=$'\033[36m' C_RESET=$'\033[0m'
                labels=('' '立即上报') hints=('' '  检查出口') highlight=1
                [[ "$(po0_menu_row 1)" == $'  \033[36m> 1  立即上报  检查出口\033[0m' ]]
            )
            [[ "$(grep -c '检查出口，按需放行' "$test_dir/wide")" == 3 ]]
            if grep -q 'pgnfw_' "$test_dir/wide"; then exit 1; fi
            # Redirected output never switches buffers. Exercise the TTY branch
            # separately with the same key reader and a deterministic screen.
            if grep -Fq $'\033[?1049' "$test_dir/wide"; then exit 1; fi
            (
                enter=$'\033[?1049h' leave=$'\033[0m\033[?1049l'
                printf 'm8\nq0\n' > "$test_dir/keys"
                screen="$(po0_menu_fullscreen 8<"$test_dir/keys")"
                [[ "$screen" == "$enter"*'维护与诊断'*"$leave" ]]
                body="${screen#"$enter"}"; body="${body%"$leave"}"
                [[ "$body" != *$'\033[?1049'* && "$body" != *$'\033[3J'* ]]
                po0_menu_loop() { printf failure; exit 23; }
                rc=0
                screen="$(po0_menu_fullscreen)" || rc=$?
                [[ "$rc" == 23 && "$screen" == "${enter}failure${leave}" ]]
                po0_menu_loop() { po0_menu_leave; printf reopened; }
                [[ "$(po0_menu_fullscreen)" == "${enter}${leave}reopened" ]]
                PO0_MENU_SCREEN=1
                read_prompt() { printf '%s\n' "$1" >> "$test_dir/pages-$platform"; }
                long_view() { printf '\033[32mrow-%s\033[0m\n' {1..19}; }
                po0_menu_view 6 long_view > "$test_dir/paged"
                [[ "$(grep -c 'row-' "$test_dir/paged")" == 19 ]]
                [[ "$(grep -c '下一页' "$test_dir/pages-$platform")" == 1 ]]
            )
            (
                unset NO_COLOR
                TERM=xterm-256color COLORTERM=truecolor LANG=en_US.UTF-8
                unset LC_ALL LC_CTYPE
                po0_color_enabled() { return 0; }
                setup_colors
                printf 'jq' > "$test_dir/keys"
                menu_loop 8<"$test_dir/keys" > "$test_dir/painted"
                grep -Fq $'\033[38;5;86m██▀▀█▄' "$test_dir/painted"
                grep -Fq $'\033[48;2;24;53;78m\033[38;5;81m▌ 3' "$test_dir/painted"
                grep -Fq $'\033[48;2;34;50;72;38;5;117m Enter ' "$test_dir/painted"
                grep -Fq $'\033[10A\033[2K' "$test_dir/painted"
                grep -Fq '▌ 4' "$test_dir/painted"
                if grep -q 'pgnfw_' "$test_dir/painted"; then exit 1; fi
            )
            PO0_FIREWALL_TOKENS='' PO0_MENU_WIDTH=36 PO0_MENU_HEIGHT=21
            printf 'q' > "$test_dir/keys"
            menu_loop 8<"$test_dir/keys" > "$test_dir/narrow"
            grep -Fq '  > 4  官方账号与槽位' "$test_dir/narrow"
            grep -Fq 'Beacon' "$test_dir/narrow"
            grep -Fq '查询白名单  只读' "$test_dir/narrow"
            grep -Fq '含 Token' "$test_dir/narrow"
            if grep -Eq '本地槽位与日志|__ \)  ___' "$test_dir/narrow"; then exit 1; fi
            choice='' focus=2
            for test_case in $'\033[A\n:1' $'jj\n:1' $'12\n:12' $'2\177\n:2' $'\033:0' 'M:m' 'q:0'; do
                printf '%s' "${test_case%:*}" > "$test_dir/keys"
                focus=2
                po0_menu_select '返回' '选择|一|一' '|二|二' 8<"$test_dir/keys" >/dev/null
                [[ "$choice" == "${test_case#*:}" ]]
            done
        )
        menu_actions=''
        run_channel_interactive() { menu_actions="$menu_actions report"; }
        show_channel_status() { menu_actions="$menu_actions query"; }
        configure_common_interactive() { menu_actions="$menu_actions network"; }
        show_current_config() { menu_actions="$menu_actions config"; }
        printf '1\n2\n6\n7\n9\n0\n' > "$test_dir/actions-input"
        exec 9< "$test_dir/actions-input"
        menu_loop > "$test_dir/actions-menu-$platform"
        exec 9<&-
        [[ "$menu_actions" == ' report query network config' ]]
        grep -Fq '无效选择：请输入 0-8。' "$test_dir/actions-menu-$platform"
        schedule_actions=''
        install_cron_interactive() { schedule_actions="$schedule_actions install"; }
        toggle_schedule_interactive() { schedule_actions="$schedule_actions toggle"; }
        if [[ "$platform" == macos ]]; then
            (
                NOTIFY=0; schedule_updates=''
                prompt_yes_no() { return 0; }
                printf '6\n0\n' > "$test_dir/notify-input"
                automatic_reporting_menu 9<"$test_dir/notify-input" >/dev/null
                [[ "$NOTIFY" == 1 && "$schedule_updates" == ' official' ]]
                NOTIFY=0
                . "$CONFIG_FILE"
                [[ "$NOTIFY" == 1 ]]
            )
        fi
        configure_reporting_interactive() { schedule_actions="$schedule_actions $1"; }
        show_cron_status() { schedule_actions="$schedule_actions status"; }
        update_channel_schedule_if_installed() { schedule_actions="$schedule_actions refresh"; }
        printf '1\n2\n3\n4\n7\n0\n' > "$test_dir/schedule-input"
        exec 9< "$test_dir/schedule-input"
        automatic_reporting_menu > "$test_dir/schedule-menu-$platform"
        exec 9<&-
        # Pausing refreshes tasks itself; the menu must not add a second refresh.
        [[ "$schedule_actions" == ' install toggle timer status' ]]
        max=5
        [[ "$platform" != macos ]] || max=6
        grep -Fq "无效选择：请输入 0-$max。" "$test_dir/schedule-menu-$platform"
        # Select a route, validate IDs, and return to auto without touching tokens or schedules.
        PO0_FIREWALL_TOKENS='pgnfw_a@0,pgnfw_b@1'
        PO0_FIREWALL_NAMES='A;B'
        PO0_FIREWALL_ROUTES=''
        prompt_default() { read_prompt "$1"; }
        printf '1\n3\n2\n4\nbad\n2\n4\n123\n2\n1\n' > "$test_dir/route-input"
        exec 9< "$test_dir/route-input"
        select_official_api > "$test_dir/route-view"
        grep -Fq '[1]  自动' "$test_dir/route-view"
        grep -Fq '[2]  43.142.1.200' "$test_dir/route-view"
        grep -Fq '[3]  124.221.69.228' "$test_dir/route-view"
        grep -Fq '[4]  Cloudflare' "$test_dir/route-view"
        grep -Fq 'A · 124.221.69.228' "$test_dir/route-view"
        [[ "$PO0_FIREWALL_ROUTES" == 'old,auto' ]]
        if select_official_api >> "$test_dir/route-view"; then exit 1; fi
        [[ "$PO0_FIREWALL_ROUTES" == 'old,auto' ]]
        select_official_api >> "$test_dir/route-view"
        [[ "$PO0_FIREWALL_ROUTES" == 'old,cf:123' ]]
        select_official_api >> "$test_dir/route-view"
        [[ "$PO0_FIREWALL_ROUTES" == 'old,auto:123' && "$PO0_FIREWALL_TOKENS" == 'pgnfw_a@0,pgnfw_b@1' ]]
        ! grep -Fq 'pgnfw_' "$test_dir/route-view" || exit 1
        exec 9<&-
        account_actions=''
        select_official_api() { account_actions="$account_actions route"; }
        configure_official_interactive() { account_actions="$account_actions edit"; }
        set_channel_names_interactive() { account_actions="$account_actions names"; }
        clear_official_tokens_interactive() { account_actions="$account_actions clear"; }
        update_channel_schedule_if_installed() { account_actions="$account_actions refresh"; }
        printf '1\n2\n3\n4\n0\n' > "$test_dir/account-input"
        exec 9< "$test_dir/account-input"
        official_account_menu > "$test_dir/account-menu-$platform"
        exec 9<&-
        [[ "$account_actions" == ' edit names route clear' ]]
        maintenance_actions=''
        upgrade_self_from_download() { maintenance_actions="$maintenance_actions upgrade"; }
        uninstall_self_report_interactive() { maintenance_actions="$maintenance_actions uninstall"; }
        printf '1\n2\n3\n' > "$test_dir/maintenance-input"
        exec 9< "$test_dir/maintenance-input"
        client_maintenance_menu > "$test_dir/maintenance-menu-$platform"
        exec 9<&-
        grep -Fq '配置文件=' "$test_dir/maintenance-menu-$platform"
        grep -Fq '日志位置=' "$test_dir/maintenance-menu-$platform"
        # A completed uninstall leaves the maintenance menu and tells the main menu to exit.
        [[ "$maintenance_actions" == ' upgrade uninstall' && "$CLIENT_MENU_UNINSTALLED" == 1 ]]
        if [[ "$platform" == macos ]]; then
            grep -Fq '[5]  删除 Beacon Location Helper' "$test_dir/maintenance-menu-$platform"
            [[ "$(tail -n 1 "$test_dir/prompts-$platform")" == '请选择 [0-5]: ' ]]
        else
            ! grep -Fq 'Wi-Fi SSID 权限诊断' "$test_dir/maintenance-menu-$platform"
            [[ "$(tail -n 1 "$test_dir/prompts-$platform")" == '请选择 [0-3]: ' ]]
        fi

        printf 'PASS: %s local settings visibility, multiline save, invalid input retention and clear\n' "$platform"
    )
done
