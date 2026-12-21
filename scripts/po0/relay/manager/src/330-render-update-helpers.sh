do_render() {
    local render_dir render_conf render_cache
    make_temp_dir "${TMPDIR:-/tmp}" "po0-relay-render" || return 1
    render_dir="${TEMP_DIR_RESULT}"
    render_conf="${render_dir}/po0-relay.conf"
    render_cache="${render_dir}/po0-relay-src-allowlist.txt"
    write_nft_conf "${render_conf}" "${render_cache}" || return 1
    cat "${render_conf}"
}

script_changelog_lines() {
    local file="${1:-}"
    local line in_block=0 found=0
    [[ -r "${file}" ]] || return 1
    while IFS= read -r line || [[ -n "${line}" ]]; do
        if [[ "${line}" == "# CHANGELOG_BEGIN" ]]; then
            in_block=1
            continue
        fi
        if [[ "${line}" == "# CHANGELOG_END" ]]; then
            break
        fi
        [[ "${in_block}" == "1" ]] || continue
        line="${line#\# }"
        line="${line#\#}"
        line="$(trim "${line}")"
        [[ -n "${line}" ]] || continue
        found=1
        printf '%s\n' "${line}"
    done < "${file}"
    [[ "${found}" == "1" ]]
}

script_file_var() {
    local file="$1"
    local name="$2"
    local line value
    [[ -r "${file}" ]] || return 1
    while IFS= read -r line || [[ -n "${line}" ]]; do
        [[ "${line}" == "${name}="* ]] || continue
        value="${line#*=}"
        value="${value%\"}"
        value="${value#\"}"
        printf '%s\n' "${value}"
        return 0
    done < "${file}"
    return 1
}
