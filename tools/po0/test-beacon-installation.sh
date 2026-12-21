#!/usr/bin/env bash
set -euo pipefail
repo="$(cd "$(dirname "$0")/../.." && pwd -P)"
assets="${1:?provide asset directory}"
prior="${2:-}"
mkdir -p "$repo/.tmp"
sandbox="$(mktemp -d "$repo/.tmp/beacon-install.XXXXXX")"
trap 'case "$sandbox" in "$repo"/.tmp/beacon-install.??????) rm -rf -- "$sandbox" ;; esac' EXIT
for platform in linux macos; do
(
    name=po0-outbound-ip-report.sh
    [[ "$platform" != macos ]] || name=po0-outbound-ip-report-macos.sh
    fixture="$sandbox/$platform user"
    mkdir -p "$fixture/config/po0-outbound-ip-report" "$fixture/state/po0-outbound-ip-report" "$fixture/config/beacon"
    export TMPDIR="$fixture"
    . <(sed '/^prime_config_path_from_args "\$@"/,$d' "$assets/$name")
    set -Eeuo pipefail
    trap 'printf "FAIL: %s Beacon installation line %s\n" "$platform" "$LINENO" >&2' ERR
    XDG_STATE_HOME="$fixture/state"
    XDG_RUNTIME_DIR="$fixture/runtime"
    OFFICIAL_STATE_FILE=''
    export HOME="$fixture" XDG_CONFIG_HOME="$fixture/config"
    canonical_install_path() { printf '%s/beacon\n' "$fixture"; }
    canonical_config_file() { printf '%s/config/beacon/settings.env\n' "$fixture"; }
    CONFIG_FILE="$(default_config_file)"
    [[ "$CONFIG_FILE" == "$fixture/config/beacon/settings.env" ]]
    old="$fixture/config/po0-outbound-ip-report/settings.env"
    printf 'exit 41\n' > "$old"
    cp "$old" "$old.pre-retirement-v1"
    printf 'unrelated\n' > "$fixture/po0-outbound-ip-report"
    load_saved_config
    [[ ! -e "$CONFIG_FILE" && -z "$PO0_FIREWALL_TOKENS" ]]
    printf 'OFFICIAL_INTERVAL_SECONDS=900\nOFFICIAL_TIMER_ENABLED=0\nSCHEDULE_PAUSED=1\n' > "$CONFIG_FILE"
    load_saved_config
    [[ "$OFFICIAL_INTERVAL_SECONDS:$OFFICIAL_TIMER_ENABLED:$SCHEDULE_PAUSED" == 900:0:1 ]]
    [[ "$(schedule_channel_log_path official)" == /tmp/beacon.official.log ]]
    curl() { cp "$assets/$name" "${!#}"; }
    refresh_schedule_after_script_update() { :; }
    ensure_install_path_visible() { :; }
    if [[ -n "$prior" ]]; then
        (
            . <(sed -n '/^upgrade_self_from_download() {/,/^}/p' "$prior/$name")
            upgrade_self_from_download > "$fixture/upgrade"
        )
        cmp "$assets/$name" "$(default_install_path)"
    fi
    upgrade_self_from_download > "$fixture/upgrade"
    cmp "$assets/$name" "$(default_install_path)"
    printf 'foreign script\n' > "$(default_install_path)"
    if upgrade_self_from_download >/dev/null 2>&1; then exit 1; fi
    grep -Fxq 'foreign script' "$(default_install_path)"
    cmp "$old" "$old.pre-retirement-v1"
    grep -Fxq unrelated "$fixture/po0-outbound-ip-report"
    CONFIG_FILE="$fixture/custom.env"; CONFIG_FILE_EXPLICIT=1
    printf 'OFFICIAL_INTERVAL_SECONDS=1200\n' > "$CONFIG_FILE"
    load_saved_config
    [[ "$OFFICIAL_INTERVAL_SECONDS" == 1200 ]]
    if [[ "$platform" == linux ]]; then
        [[ "$(network_hook_paths official)" == *90-beacon-official* ]]
    else
        [[ "$(launchd_label official)" == beacon.official && "$(launchd_label official.network)" == beacon.official.network ]]
    fi
    printf 'PASS: %s Beacon installation and isolated upgrade\n' "$platform"
)
done
