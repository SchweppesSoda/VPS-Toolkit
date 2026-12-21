beacon_owned_file() {
    local path="$1" dir="${1%/*}"
    [[ -f "$path" && -O "$path" && ! -L "$path" && ( ! -L "$dir" || "$dir" == /tmp ) ]]
}

beacon_check_destination() {
    local dest="$1"
    [[ ! -L "$dest" && ! -e "$dest" ]] && return 0
    if beacon_owned_file "$dest" && grep -Fqx 'SCRIPT_NAME="po0-outbound-ip-report"' "$dest" &&
        grep -Fqx "PO0_PLATFORM=\"$PO0_PLATFORM\"" "$dest"; then return 0; fi
    printf '目标已被其它文件占用：%s\n' "$dest" >&2
    return 1
}

beacon_file_fingerprint() {
    # Check the file identity and contents again after the user has confirmed.
    ls -id "$1" && cksum < "$1"
}
