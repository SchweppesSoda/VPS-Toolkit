normalize_wifi_ssid_skip_list() {
    local raw="$1" rest item out=""
    rest="${raw};"
    while [[ -n "${rest}" ]]; do
        item="${rest%%;*}"
        rest="${rest#*;}"
        item="$(trim "${item}")"
        [[ -n "${item}" ]] || continue
        if [[ -n "${out}" ]]; then
            out="${out};${item}"
        else
            out="${item}"
        fi
    done
    printf '%s' "${out}"
}

append_skip_wifi_ssid() {
    local ssid="$1"
    ssid="$(trim "${ssid}")"
    [[ -n "${ssid}" ]] || return 0
    if [[ -n "${SKIP_WIFI_SSIDS}" ]]; then
        SKIP_WIFI_SSIDS="${SKIP_WIFI_SSIDS};${ssid}"
    else
        SKIP_WIFI_SSIDS="${ssid}"
    fi
    SKIP_WIFI_SSIDS="$(normalize_wifi_ssid_skip_list "${SKIP_WIFI_SSIDS}")"
}


wifi_ssid_read_failure_label() {
    case "${WIFI_SSID_LAST_ERROR:-}" in
        privacy)
            printf '读取失败或被 macOS 隐私权限隐藏（fail-open）\n'
            ;;
        *)
            printf '读取失败或未连接（fail-open）\n'
            ;;
    esac
}

accepted_wifi_ssid_value() {
    local ssid lowered
    ssid="$(trim "${1:-}")"
    lowered="$(to_lower "${ssid}")"
    case "${lowered}" in
        ""|"<none>")
            return 1
            ;;
        "<redacted>"|"redacted")
            return 2
            ;;
    esac
    printf '%s\n' "${ssid}"
}

capture_wifi_ssid_probe() {
    local ssid rc
    WIFI_SSID_PROBE_VALUE=""
    rc=0
    ssid="$("$@" 2>/dev/null)" || rc=$?
    if [[ "${rc}" == "0" && -n "${ssid}" ]]; then
        WIFI_SSID_LAST_ERROR=""
        WIFI_SSID_PROBE_VALUE="${ssid}"
        return 0
    fi
    if [[ "${rc}" == "2" ]]; then
        WIFI_SSID_LAST_ERROR="privacy"
    fi
    return 1
}

macos_location_services_settings_url() {
    printf '%s\n' "x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices"
}

macos_location_services_settings_command() {
    printf '%s\n' 'open "x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices"'
}

open_macos_location_services_settings() {
    local url
    url="$(macos_location_services_settings_url)"
    if command -v open >/dev/null 2>&1; then
        if open "${url}"; then
            printf '已请求打开 macOS 定位服务设置。\n'
            return 0
        fi
        printf '打开 macOS 定位服务设置失败，请手动执行：%s\n' "$(macos_location_services_settings_command)" >&2
        return 1
    fi
    printf '未找到 macOS open 命令，请手动执行：%s\n' "$(macos_location_services_settings_command)" >&2
    return 1
}

macos_location_permission_helper_root() {
    if [[ -n "${PO0_OUTBOUND_IP_REPORT_MACOS_HELPER_DIR:-}" ]]; then
        printf '%s\n' "${PO0_OUTBOUND_IP_REPORT_MACOS_HELPER_DIR}"
    else
        [[ -n "${HOME:-}" ]] || return 1
        printf '%s\n' "${HOME}/Library/Application Support/Beacon"
    fi
}

macos_location_permission_helper_app_path() {
    local root
    root="$(macos_location_permission_helper_root)" || return 1
    printf '%s/Beacon Location Helper.app\n' "$root"
}

validate_macos_location_permission_helper_app_path() {
    local app_dir="$1" root physical logical
    [[ -n "${app_dir}" ]] || return 1
    case "${app_dir}" in
        /*) ;;
        *) return 1 ;;
    esac
    case "${app_dir}" in
        *$'\n'*|*"/../"*|*"/./"*|*"/..") return 1 ;;
    esac
    case "${app_dir}" in
        *"/Beacon Location Helper.app") ;;
        *) return 1 ;;
    esac
    root="${app_dir%/*}"
    [[ -n "${root}" && "${root}" != "${app_dir}" ]] || return 1
    case "${root}" in
        "/"|"/Applications"|"/Library"|"/System"|"/usr"|"/bin"|"/sbin"|"/private"|"/tmp"|"/var"|"/Users")
            return 1
            ;;
    esac
    if [[ -n "${HOME:-}" && "${root}" == "${HOME}" ]]; then
        return 1
    fi
    [[ ! -L "$root" && ! -L "$app_dir" ]] || return 1
    if [[ -e "${root}" ]]; then
        physical="$(cd -P "${root}" 2>/dev/null && pwd -P)" || return 1
        logical="$(cd "${root}" 2>/dev/null && pwd)" || return 1
        [[ "${physical}" == "${logical}" && -O "$root" ]] || return 1
    fi
    return 0
}

macos_location_permission_helper_schema_version() {
    printf '2026.12.18.15\n'
}

write_macos_location_permission_helper_source() {
    local script_file="$1"
    cat > "${script_file}" <<'APPLESCRIPT'
use framework "CoreLocation"
use framework "CoreWLAN"
use framework "Foundation"
use scripting additions

property locationManager : missing value

on readOutputPath()
    try
        set requestFile to path to resource "po0-location-helper-output.path"
        set requestText to read requestFile
        return paragraph 1 of requestText
    on error
        return ""
    end try
end readOutputPath

on readRequestMode()
    try
        set modeFile to path to resource "po0-location-helper-mode.txt"
        set modeText to read modeFile
        return paragraph 1 of modeText
    on error
        return "probe"
    end try
end readRequestMode

on writeText(theText, outputPath)
    try
        if outputPath is not "" then do shell script "/usr/bin/printf %s " & quoted form of theText & " > " & quoted form of outputPath
    end try
end writeText

on currentWifiSsid()
    try
        set wifiClient to current application's CWWiFiClient's sharedWiFiClient()
        set wifiInterface to wifiClient's interface()
        if wifiInterface is not missing value then
            set ssidObject to wifiInterface's ssid()
            if ssidObject is not missing value then return ssidObject as text
        end if
    end try
    return ""
end currentWifiSsid

on pollWifiSsid(maxLoops)
    set foundSsid to ""
    repeat maxLoops times
        set foundSsid to my currentWifiSsid()
        if foundSsid is not "" then exit repeat
        delay 0.2
    end repeat
    return foundSsid
end pollWifiSsid

on run
    set outputPath to my readOutputPath()
    set requestMode to my readRequestMode()
    set ssidValue to ""
    set statusValue to "requested"
    try
        set locationManager to current application's CLLocationManager's alloc()'s init()
        locationManager's requestWhenInUseAuthorization()
        locationManager's startUpdatingLocation()
        if requestMode is "request" then
            set ssidValue to my pollWifiSsid(40)
        else
            set ssidValue to my pollWifiSsid(10)
        end if
        try
            if locationManager is not missing value then locationManager's stopUpdatingLocation()
        end try
        if outputPath is not "" then my writeText("status=" & statusValue & linefeed & "ssid=" & ssidValue & linefeed, outputPath)
        return statusValue
    on error errMsg number errNum
        try
            if locationManager is not missing value then locationManager's stopUpdatingLocation()
        end try
        if outputPath is not "" then my writeText("status=error" & linefeed & "error=" & errNum & linefeed, outputPath)
        return "error"
    end try
end run
APPLESCRIPT
}

write_macos_location_permission_helper_plist() {
    local plist="$1" schema_version
    schema_version="$(macos_location_permission_helper_schema_version)"
    cat > "${plist}" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key>
    <string>fr.schweppes.po0.location-permission-helper</string>
    <key>CFBundleExecutable</key>
    <string>applet</string>
    <key>CFBundleName</key>
    <string>Beacon Location Helper</string>
    <key>CFBundleDisplayName</key>
    <string>Beacon Location Helper</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleVersion</key>
    <string>${schema_version}</string>
    <key>PO0HelperSchemaVersion</key>
    <string>${schema_version}</string>
    <key>NSLocationWhenInUseUsageDescription</key>
    <string>Beacon Location Helper uses location permission to read the current Wi-Fi name for local skip rules.</string>
    <key>NSLocationUsageDescription</key>
    <string>Beacon Location Helper uses location permission to read the current Wi-Fi name for local skip rules.</string>
    <key>LSUIElement</key>
    <true/>
</dict>
</plist>
PLIST
}

macos_location_permission_helper_app_is_current() {
    local app_dir="$1" plist schema_version
    plist="${app_dir}/Contents/Info.plist"
    schema_version="$(macos_location_permission_helper_schema_version)"
    macos_location_permission_helper_app_has_po0_identity "$app_dir" || return 1
    LC_ALL=C awk -v version="$schema_version" '
        function matches(key,value) {
            return index(xml,"<key>" key "</key><string>" value "</string>")
        }
        { xml=xml $0 }
        END {
            gsub(/>[[:space:]]+</,"><",xml)
            exit !(matches("CFBundleName","Beacon Location Helper") &&
                   matches("CFBundleDisplayName","Beacon Location Helper") &&
                   matches("CFBundleExecutable","applet") && matches("CFBundlePackageType","APPL") &&
                   matches("CFBundleVersion",version) && matches("PO0HelperSchemaVersion",version) &&
                   index(xml,"<key>NSLocationUsageDescription</key><string>") &&
                   index(xml,"<key>NSLocationWhenInUseUsageDescription</key><string>"))
        }' "$plist"
}

macos_location_permission_helper_app_has_po0_identity() {
    local app_dir="$1" plist path applet
    plist="${app_dir}/Contents/Info.plist"
    applet="$app_dir/Contents/MacOS/applet"
    [[ -d "$app_dir" && -O "$app_dir" && -f "$plist" && -O "$plist" ]] || return 1
    [[ -f "$applet" && -x "$applet" && -O "$applet" ]] || return 1
    for path in "$app_dir" "$app_dir/Contents" "$plist" "$app_dir/Contents/MacOS" \
        "$applet" "$app_dir/Contents/Resources"; do
        [[ ! -L "$path" ]] || return 1
    done
    LC_ALL=C awk '
        { xml=xml $0 }
        END {
            gsub(/>[[:space:]]+</,"><",xml)
            exit !(index(xml,"<key>CFBundleIdentifier</key><string>fr.schweppes.po0.location-permission-helper</string>") &&
                   index(xml,"<key>PO0HelperSchemaVersion</key><string>"))
        }' "$plist"
}

macos_location_permission_helper_is_idle() {
    local request mode
    request="$(macos_location_helper_request_file "$1")"
    mode="$(macos_location_helper_mode_file "$1")"
    [[ ! -e "$request" && ! -L "$request" && ! -e "$mode" && ! -L "$mode" ]]
}

install_macos_location_permission_helper() (
    local dest="$1" root stage app_dir script_file
    root="${dest%/*}"
    validate_macos_location_permission_helper_app_path "$dest" || return 1
    if [[ -e "$dest" || -L "$dest" ]]; then
        macos_location_permission_helper_app_is_current "$dest" || {
            printf '目标已被占用，已保留原文件：%s\n' "$dest" >&2
            return 1
        }
        return 0
    fi
    command -v osacompile >/dev/null 2>&1 || {
        printf '未找到 osacompile，无法生成 Beacon Location Helper。\n' >&2
        return 127
    }
    umask 077
    mkdir -p "$root" || return 1
    validate_macos_location_permission_helper_app_path "$dest" || return 1
    stage="$(mktemp -d "$root/.beacon-location.XXXXXX")" || return 1
    trap 'rm -rf -- "$stage"' EXIT
    script_file="$stage/helper.applescript"
    app_dir="$stage/${dest##*/}"
    write_macos_location_permission_helper_source "$script_file" || return 1
    osacompile -o "$app_dir" "$script_file" >/dev/null 2>&1 || {
        printf 'Beacon Location Helper 编译失败。\n' >&2
        return 1
    }
    write_macos_location_permission_helper_plist "$app_dir/Contents/Info.plist" || return 1
    if command -v codesign >/dev/null 2>&1; then
        if ! codesign --force --deep --sign - "${app_dir}" >/dev/null 2>&1 ||
           ! codesign --verify --deep "$app_dir" >/dev/null 2>&1; then
            printf 'Beacon Location Helper 签名或验签失败。\n' >&2
            return 1
        fi
    fi
    macos_location_permission_helper_app_is_current "$app_dir" || {
        printf 'Beacon Location Helper 应用信息校验失败。\n' >&2
        return 1
    }
    validate_macos_location_permission_helper_app_path "$dest" || return 1
    mv -n "$app_dir" "$root/" || return 1
    [[ ! -e "$app_dir" && ! -L "$app_dir" ]] || return 1
    macos_location_permission_helper_app_is_current "$dest"
)

create_macos_location_helper_output_file() {
    local output_dir output_file
    output_dir="$(mktemp -d "${TMPDIR:-/tmp}/po0-location-helper.XXXXXX")" || return 1
    chmod 700 "${output_dir}" 2>/dev/null || true
    output_file="${output_dir}/output.env"
    : > "${output_file}" || {
        rmdir "${output_dir}" 2>/dev/null || true
        return 1
    }
    chmod 600 "${output_file}" 2>/dev/null || true
    printf '%s\n' "${output_file}"
}

macos_location_helper_request_file() {
    local app_dir="$1"
    printf '%s\n' "${app_dir}/Contents/Resources/po0-location-helper-output.path"
}

macos_location_helper_mode_file() {
    local app_dir="$1"
    printf '%s\n' "${app_dir}/Contents/Resources/po0-location-helper-mode.txt"
}

write_macos_location_helper_request_file() {
    local app_dir="$1" output_file="$2" mode="${3:-probe}" request_file mode_file
    request_file="$(macos_location_helper_request_file "${app_dir}")"
    mode_file="$(macos_location_helper_mode_file "${app_dir}")"
    [[ ! -L "$request_file" && ! -L "$mode_file" ]] || return 1
    # Do not recreate a missing app bundle when probing its resources.
    [[ -d "${request_file%/*}" ]] || mkdir "${request_file%/*}" || return 1
    printf '%s\n' "${output_file}" > "${request_file}" || return 1
    case "${mode}" in
        request|probe) ;;
        *) mode="probe" ;;
    esac
    printf '%s\n' "${mode}" > "${mode_file}" || return 1
    chmod 600 "${request_file}" 2>/dev/null || true
    chmod 600 "${mode_file}" 2>/dev/null || true
}

cleanup_macos_location_helper_request_file() {
    local app_dir="$1" request_file mode_file
    [[ -n "${app_dir}" ]] || return 0
    request_file="$(macos_location_helper_request_file "${app_dir}")"
    mode_file="$(macos_location_helper_mode_file "${app_dir}")"
    rm -f "${request_file}" 2>/dev/null || true
    rm -f "${mode_file}" 2>/dev/null || true
}

cleanup_macos_location_helper_output_file() {
    local output_file="$1" output_dir
    [[ -n "${output_file}" ]] || return 0
    output_dir="${output_file%/*}"
    case "${output_dir}" in
        */po0-location-helper.*)
            rm -f "${output_file}" 2>/dev/null || true
            rmdir "${output_dir}" 2>/dev/null || true
            ;;
        *)
            rm -f "${output_file}" 2>/dev/null || true
            ;;
    esac
}

ensure_macos_location_permission_helper_app() {
    local app_dir
    app_dir="$(macos_location_permission_helper_app_path)" || return 1
    install_macos_location_permission_helper "$app_dir" || return $?
    printf '%s\n' "$app_dir"
}

remove_macos_location_permission_helper_app() {
    local app_dir
    app_dir="$(macos_location_permission_helper_app_path)" || return 1
    if [[ ! -e "$app_dir" && ! -L "$app_dir" ]]; then
        printf 'Beacon Location Helper 不存在：%s\n' "$app_dir"
        return 0
    fi
    if ! validate_macos_location_permission_helper_app_path "${app_dir}" ||
       ! macos_location_permission_helper_app_has_po0_identity "${app_dir}" ||
       ! macos_location_permission_helper_is_idle "$app_dir"; then
        printf '定位辅助程序正在使用或无法确认归属，已保留：%s\n' "$app_dir" >&2
        return 1
    fi
    if ! rm -rf -- "${app_dir}"; then
        printf '删除 Beacon Location Helper 失败：%s\n' "$app_dir" >&2
        return 1
    fi
    if [[ -z "${PO0_OUTBOUND_IP_REPORT_MACOS_HELPER_DIR:-}" ]]; then
        rmdir "${app_dir%/*}" 2>/dev/null || true
    fi
    printf '已删除 Beacon Location Helper：%s\n' "$app_dir"
    printf '注意：删除 Helper 只移除本地 app 文件，不会修改 macOS 定位授权记录；如需撤销授权，请到系统设置 > 隐私与安全性 > 定位服务 中处理。\n'
}

remove_macos_location_permission_helper_app_interactive() {
    local app_dir
    app_dir="$(macos_location_permission_helper_app_path)" || return 1
    printf '将删除 Beacon Location Helper：%s\n' "$app_dir"
    printf '此操作不会修改 macOS 定位授权记录，也不会写入 TCC 数据库。\n'
    if ! prompt_yes_no "确认删除 Beacon Location Helper" "n"; then
        printf '已取消。\n'
        return 2
    fi
    remove_macos_location_permission_helper_app
}

macos_location_helper_wifi_ssid() {
    local app_dir output_file output ssid rc line
    app_dir="$(macos_location_permission_helper_app_path)" || return 1
    validate_macos_location_permission_helper_app_path "$app_dir" || return 1
    macos_location_permission_helper_app_has_po0_identity "$app_dir" || return 1
    command -v open >/dev/null 2>&1 || return 1
    output_file="$(create_macos_location_helper_output_file)" || return 1
    write_macos_location_helper_request_file "${app_dir}" "${output_file}" "probe" || {
        cleanup_macos_location_helper_output_file "${output_file}"
        return 1
    }
    rc=0
    open -W -n "${app_dir}" >/dev/null 2>&1 || rc=$?
    cleanup_macos_location_helper_request_file "${app_dir}"
    if [[ "${rc}" != "0" ]]; then
        cleanup_macos_location_helper_output_file "${output_file}"
        return "${rc}"
    fi
    output="$(cat "${output_file}" 2>/dev/null || true)"
    cleanup_macos_location_helper_output_file "${output_file}"
    ssid=""
    while IFS= read -r line || [[ -n "${line}" ]]; do
        case "${line}" in
            ssid=*)
                ssid="${line#ssid=}"
                break
                ;;
        esac
    done <<< "${output}"
    accepted_wifi_ssid_value "${ssid}"
}

request_macos_location_permission() {
    local app_dir output_file output rc ssid accepted_ssid helper_error line
    printf '将创建并打开 Beacon Location Helper 来触发 macOS 定位权限请求。\n'
    printf '如果系统弹窗出现，请允许 Beacon Location Helper 访问位置。\n'
    printf '本操作不会自动授予权限，不会运行 sudo，不会调用 tccutil，不会写入 TCC 数据库。\n'
    rc=0
    app_dir="$(ensure_macos_location_permission_helper_app 2>&1)" || rc=$?
    if [[ "${rc}" != "0" ]]; then
        if [[ "${rc}" == "127" ]]; then
            printf '未找到 osacompile，无法生成 Beacon Location Helper。\n' >&2
        else
            printf '生成 Beacon Location Helper 失败：%s\n' "${app_dir:-osacompile 返回失败。}" >&2
        fi
        printf '请确认系统包含 /usr/bin/osacompile，然后重试 --request-location-permission；也可手动执行：%s\n' "$(macos_location_services_settings_command)" >&2
        return 1
    fi
    output_file="$(create_macos_location_helper_output_file)" || return 1
    write_macos_location_helper_request_file "${app_dir}" "${output_file}" "request" || {
        cleanup_macos_location_helper_output_file "${output_file}"
        return 1
    }
    rc=0
    open -W -n "${app_dir}" >/dev/null 2>&1 || rc=$?
    cleanup_macos_location_helper_request_file "${app_dir}"
    output="$(cat "${output_file}" 2>/dev/null || true)"
    cleanup_macos_location_helper_output_file "${output_file}"
    if [[ "${rc}" == "0" ]]; then
        printf '已尝试触发 macOS 定位权限请求。\n'
        ssid=""
        helper_error=""
        while IFS= read -r line || [[ -n "${line}" ]]; do
            case "${line}" in
                ssid=*) ssid="${line#ssid=}" ;;
                error=*) helper_error="${line#error=}" ;;
            esac
        done <<< "${output}"
        if [[ -n "${helper_error}" ]]; then
            printf 'Helper 返回错误：%s\n' "${helper_error}" >&2
            return 1
        fi
        accepted_ssid="$(accepted_wifi_ssid_value "${ssid}" 2>/dev/null || true)"
        if [[ -n "${accepted_ssid}" ]]; then
            printf 'Helper 当前读取到的 Wi-Fi SSID：%s\n' "${accepted_ssid}"
        fi
        printf '请打开定位服务设置确认 Beacon Location Helper 是否已经出现在列表中：%s\n' "$(macos_location_services_settings_command)"
        printf '授权后请重新运行 --show-wifi-ssid 验证 SSID 是否可读。\n'
        return 0
    fi
    printf '打开 Beacon Location Helper 未完成：%s\n' "${output:-open 返回失败。}" >&2
    printf '请确认 macOS 定位服务已开启，然后重试 --request-location-permission；也可手动执行：%s\n' "$(macos_location_services_settings_command)" >&2
    return 1
}

print_wifi_ssid_permission_guidance() {
    printf '%s\n' \
        "权限说明：macOS 可能把 Wi-Fi SSID/BSSID 作为定位相关信息保护。" \
        "Location Services：当前状态显示“macOS 隐私权限隐藏”时，通常是系统把 redacted/<redacted> 占位符返回给网络命令；本脚本已将其归类为读取失败，不会当作真实 SSID。" \
        "触发授权弹窗：beacon --request-location-permission（会创建并打开 Beacon Location Helper）" \
        "打开定位服务设置：$(macos_location_services_settings_command)" \
        "在 系统设置 > 隐私与安全性 > 定位服务 中允许 Beacon Location Helper 访问位置。" \
        "如果列表里没有 Terminal/iTerm，这是正常限制；macOS 26+ 更可靠的授权主体是带用途声明的 Helper App。" \
        "授权后 Helper 会在本机读取 Wi-Fi SSID；不会将 SSID 上传到服务器。" \
        "launchd 后台任务和手动 Terminal/iTerm 可能是不同运行环境；授权后请重新运行 --show-wifi-ssid 验证。" \
        "no auto-grant：本脚本只做诊断和提示，不会自动授予 macOS 隐私权限。" \
        "本脚本不会自动获取或修改系统权限，不会写入 TCC 数据库，不会使用 sudo 缓存凭据。" \
        "读取不到 SSID 时仍会 fail-open 继续正常上报。"
}

current_wifi_ssid() {
    WIFI_SSID_LAST_ERROR=""
    WIFI_SSID_PROBE_VALUE=""
    if capture_wifi_ssid_probe macos_location_helper_wifi_ssid; then
        printf '%s\n' "${WIFI_SSID_PROBE_VALUE}"
        return 0
    fi
    [[ -n "${WIFI_SSID_LAST_ERROR:-}" ]] || WIFI_SSID_LAST_ERROR="privacy"
    return 1
}


show_current_wifi_ssid_once() {
    if current_wifi_ssid >/dev/null 2>&1; then
        printf '当前 Wi-Fi SSID：%s\n' "${WIFI_SSID_PROBE_VALUE}"
        return 0
    fi
    printf '当前 Wi-Fi SSID：%s\n' "$(wifi_ssid_read_failure_label)"
    return 1
}

show_wifi_ssid_permission_help() {
    if current_wifi_ssid >/dev/null 2>&1; then
        printf '当前 Wi-Fi SSID：%s\n\n' "${WIFI_SSID_PROBE_VALUE}"
    else
        printf '当前 Wi-Fi SSID：%s\n\n' "$(wifi_ssid_read_failure_label)"
    fi
    print_wifi_ssid_permission_guidance
}

show_wifi_ssid_permission_help_interactive() {
    show_wifi_ssid_permission_help
    printf '\n'
    if prompt_yes_no "是否现在尝试触发 macOS 定位权限请求" "y"; then
        request_macos_location_permission
    else
        printf '已跳过定位权限请求。\n'
    fi
}

wifi_ssid_in_skip_list() {
    local ssid="$1" list="${2:-${SKIP_WIFI_SSIDS:-}}" rest item
    list="$(normalize_wifi_ssid_skip_list "${list}")"
    [[ -n "${ssid}" && -n "${list}" ]] || return 1
    rest="${list};"
    while [[ -n "${rest}" ]]; do
        item="${rest%%;*}"
        rest="${rest#*;}"
        item="$(trim "${item}")"
        [[ -n "${item}" ]] || continue
        [[ "${item}" == "${ssid}" ]] && return 0
    done
    return 1
}

force_report_enabled() {
    case "$(to_lower "${FORCE_REPORT:-0}")" in
        1|true|yes|y|on|enabled) return 0 ;;
        *) return 1 ;;
    esac
}

should_skip_wifi_ssid_report() {
    local list ssid
    force_report_enabled && return 1
    list="$(normalize_wifi_ssid_skip_list "${SKIP_WIFI_SSIDS:-}")"
    [[ -n "${list}" ]] || return 1
    current_wifi_ssid >/dev/null 2>&1 || return 1
    ssid="${WIFI_SSID_PROBE_VALUE:-}"
    [[ -n "${ssid}" ]] || return 1
    if wifi_ssid_in_skip_list "${ssid}" "${list}"; then
        WIFI_SKIP_LAST_SSID="${ssid}"
        return 0
    fi
    return 1
}

wifi_ssid_skip_message() {
    local ssid="${1:-${WIFI_SKIP_LAST_SSID:-}}"
    if [[ -n "${ssid}" ]]; then
        printf '已跳过：当前 Wi-Fi SSID "%s" 命中跳过列表。' "${ssid}"
    else
        printf '已跳过：当前 Wi-Fi SSID 命中跳过列表。'
    fi
}
