trim() {
    local value="$1"
    value="${value#"${value%%[![:space:]]*}"}"
    value="${value%"${value##*[![:space:]]}"}"
    printf '%s' "${value}"
}

sh_quote() {
    local value="$1"
    value="${value//\'/\'\\\'\'}"
    printf "'%s'" "${value}"
}

path_dirname() {
    local path="$1"
    case "${path}" in
        */*) printf '%s\n' "${path%/*}" ;;
        *) printf '.\n' ;;
    esac
}

canonical_config_file() {
    if [[ "${EUID:-$(id -u 2>/dev/null || printf 1)}" -eq 0 ]]; then
        printf '%s\n' "/etc/beacon/settings.env"
    elif [[ -n "${XDG_CONFIG_HOME:-}" ]]; then
        printf '%s\n' "${XDG_CONFIG_HOME}/beacon/settings.env"
    elif [[ -n "${HOME:-}" ]]; then
        printf '%s\n' "${HOME}/.config/beacon/settings.env"
    else
        printf '%s\n' "./beacon.env"
    fi
}

default_config_file() {
    if [[ -n "${CONFIG_FILE}" && "${CONFIG_FILE_EXPLICIT}" == "1" ]]; then
        printf '%s\n' "${CONFIG_FILE}"
    else
        canonical_config_file
    fi
}

prime_config_path_from_args() {
    local arg next
    while [[ $# -gt 0 ]]; do
        arg="$1"
        case "${arg}" in
            --config)
                next="${2:-}"
                if [[ -n "${next}" ]]; then
                    CONFIG_FILE="${next}"
                    CONFIG_FILE_EXPLICIT="1"
                fi
                shift 2 2>/dev/null || shift
                ;;
            --config=*)
                CONFIG_FILE="${arg#--config=}"
                CONFIG_FILE_EXPLICIT="1"
                shift
                ;;
            *)
                shift
                ;;
        esac
    done
}
