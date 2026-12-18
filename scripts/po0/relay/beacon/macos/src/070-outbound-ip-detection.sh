


ip_check_state_file() {
    if [[ -n "${XDG_STATE_HOME:-}" ]]; then
        printf '%s\n' "${XDG_STATE_HOME}/beacon/ip-check-index"
    elif [[ -n "${HOME:-}" ]]; then
        printf '%s\n' "${HOME}/.local/state/beacon/ip-check-index"
    else
        printf '%s\n' "/tmp/beacon-ip-check-index"
    fi
}
