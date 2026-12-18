REPORT_LOCK_DIR=""
REPORT_LOCK_HELD="0"

report_run_lock_path() {
    local dir tmp_root uid
    if [[ -n "${XDG_RUNTIME_DIR:-}" && "${XDG_RUNTIME_DIR}" != "/" ]]; then
        dir="${XDG_RUNTIME_DIR}/beacon"
    elif [[ -n "${XDG_STATE_HOME:-}" && "${XDG_STATE_HOME}" != "/" ]]; then
        dir="${XDG_STATE_HOME}/beacon"
    elif [[ -n "${HOME:-}" ]]; then
        dir="${HOME}/.local/state/beacon"
    else
        tmp_root="${TMPDIR:-/tmp}"
        [[ -n "${tmp_root}" && "${tmp_root}" != "/" ]] || tmp_root="/tmp"
        uid="$(id -u 2>/dev/null || printf 0)"
        dir="${tmp_root%/}/beacon-${uid}"
    fi
    while [[ "${dir}" == */ && "${dir}" != "/" ]]; do
        dir="${dir%/}"
    done
    [[ -n "${dir}" && "${dir}" != "/" ]] || return 1
    official_secure_state_dir "$dir" || return 1
    printf '%s/.%s.lock\n' "${dir%/}" "beacon"
}

report_run_lock_release() {
    local lock="${REPORT_LOCK_DIR:-}"
    if [[ "${REPORT_LOCK_HELD:-0}" == "1" && -n "${lock}" && -d "${lock}" && ! -L "${lock}" ]]; then
        if [[ -f "${lock}/pid" && ! -L "${lock}/pid" ]]; then
            rm -f -- "${lock}/pid" 2>/dev/null || true
        fi
        rmdir -- "${lock}" 2>/dev/null || true
    fi
    REPORT_LOCK_HELD="0"
    REPORT_LOCK_DIR=""
}

report_run_lock_acquire() {
    local lock pid attempt
    lock="$(report_run_lock_path 2>/dev/null || true)"
    [[ -n "${lock}" ]] || return 1
    for attempt in 1 2; do
        if mkdir -- "${lock}" 2>/dev/null; then
            if ! printf '%s\n' "$$" > "${lock}/pid"; then
                rmdir -- "${lock}" 2>/dev/null || true
                return 1
            fi
            chmod 600 "${lock}/pid" 2>/dev/null || true
            REPORT_LOCK_DIR="${lock}"
            REPORT_LOCK_HELD="1"
            # Do not capture or replace the caller's traps here.  In Bash a
            # command substitution around `trap -p` can execute an inherited
            # EXIT trap in its helper shell, unexpectedly deleting the
            # caller's temporary directory before the report starts.  Normal
            # returns explicitly release this lock; an interrupted process
            # leaves a pid marker that the next invocation safely reaps when
            # the pid is dead.
            return 0
        fi
        [[ -L "${lock}" ]] && return 1
        if [[ -f "${lock}/pid" && ! -L "${lock}/pid" ]]; then
            pid="$(sed -n '1p' "${lock}/pid" 2>/dev/null || true)"
            if [[ "${pid}" =~ ^[0-9]+$ ]] && kill -0 "${pid}" 2>/dev/null; then
                return 2
            fi
            rm -f -- "${lock}/pid" 2>/dev/null || return 2
            rmdir -- "${lock}" 2>/dev/null || return 2
        else
            # A directory without our non-symlink pid marker is treated as
            # busy; never remove an unrecognized pre-existing directory.
            return 2
        fi
    done
    return 2
}

report_once() {
    PO0_UI_RENDERED=0
    local lock_rc official_rc=0
    if [[ "${SCHEDULED_RUN:-0}" == 1 ]]; then
        schedule_paused && return 0
        channel_auto_enabled official || return 0
        if [[ "${NETWORK_CHANGED:-0}" == 1 ]]; then
            case "${OFFICIAL_NETWORK_ENABLED:-1}" in 0|false|no|off) return 0 ;; esac
        else
            case "${OFFICIAL_TIMER_ENABLED:-1}" in 0|false|no|off) return 0 ;; esac
        fi
    fi
    official_channel_enabled || { self_report_completed '尚未配置官方上报目标，本轮跳过。'; return 0; }
    skip_report_for_wifi_ssid_if_needed && return 0
    report_run_lock_acquire; lock_rc=$?
    if (( lock_rc == 2 )); then self_report_completed '已有上报正在执行，本轮跳过。'; return 0; fi
    (( lock_rc == 0 )) || { self_report_incomplete '上报互斥状态不可用，本轮未执行。'; return 1; }
    official_report_once || official_rc=$?
    report_run_lock_release
    return "$official_rc"
}
