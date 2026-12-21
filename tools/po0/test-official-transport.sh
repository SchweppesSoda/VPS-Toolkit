#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd -P)"
mkdir -p "$root/.tmp"
work="$(mktemp -d "$root/.tmp/po0-transport.XXXXXX")"
trap 'rm -rf "$work"' EXIT
source "$root/packaging/openwrt/po0-outbound-ip-report/files/usr/libexec/po0-official-transport"
body_file="$work/body"
header_file="$work/header"
budget="$work/window"
tick=1000000
date() { printf '%s\n' "$tick"; }
env() {
    while [[ "$1" == -u ]]; do shift 2; done
    "$@"
}
curl() {
    [[ "$*" != *pgnfw* && "$*" != *--retry* ]] || return 2
    cat >> "$work/log"
    printf '%s\n' 'Retry-After: 900' > "$header_file"
    printf '%s' "$code"
}
run() {
    : > "$work/log"
    rc=0
    po0_exchange "${credential:-pgnfw_test:123}" "$1" "${2:-}" "$budget" 192.0.2.1 "${dns:-}" 2>"$work/err" || rc=$?
    ! grep -q pgnfw "$work/err" || exit 1
}
code=503
run status
[[ "$rc" == 75 && ! -e "$budget" ]]
PO0_READ_ROUTE=old
run status
[[ "$rc" == 76 ]]
grep -Fq '124.221.69.228/api/firewall/pgnfw_test"' "$work/log"
PO0_READ_ROUTE=cf
code=200
nslookup() { printf 'Address: 192.0.2.53:53\nName: console.po0.io\nAddress: 198.18.0.5\nAddress: 192.0.2.23\n'; }
dns=192.0.2.53
run status
grep -Fq 'resolve = "console.po0.io:443:192.0.2.23"' "$work/log"
grep -Fq 'action=status&serviceId=123' "$work/log"
run add 0
[[ "$rc" == 1 && ! -s "$work/log" ]]
run add
[[ "$rc" == 0 && "$(grep -c 'request = "GET"' "$work/log")" == 2 ]]
grep -Fq 'console.po0.io/modules/servers/penguin/api/firewall.php?action=add&serviceId=123&token=pgnfw_test"' "$work/log"
grep -Fq 'action=status&serviceId=123&token=pgnfw_test"' "$work/log"
[[ "$(grep -c 'interface = "192.0.2.1"' "$work/log")" == 2 ]]
credential=pgnfw_test:123:cf
run add 0
grep -Fq 'action=add&serviceId=123&token=pgnfw_test&slot=0"' "$work/log"
grep -Fq 'action=status&serviceId=123&token=pgnfw_test"' "$work/log"
credential=pgnfw_test:old
run add 0
grep -Fq '124.221.69.228/api/firewall/pgnfw_test/add?slot=0' "$work/log"
grep -Fq 'request = "POST"' "$work/log"
PO0_READ_ROUTE=new
credential=pgnfw_test:new
code=503
run add
[[ "$rc" == 1 && "$(grep -c '^url' "$work/log")" == 1 ]]
for n in {1..6}; do po0_write_window "$budget" add; done
code=200
run add
[[ "$rc" == 1 && ! -s "$work/log" ]]
run status
[[ "$rc" == 0 && -s "$work/log" ]]
tick=$((tick+600))
code=429
run add
[[ "$rc" == 1 && "$(grep -c '^url' "$work/log")" == 1 ]]
tick=$((tick+601))
run status
[[ "$rc" == 1 && ! -s "$work/log" ]]
tick=$((tick+300))
code=200
run status
[[ "$rc" == 0 && -s "$work/log" ]]
! grep -q pgnfw "$budget" || exit 1
for platform in linux macos; do
    (
        src="$root/scripts/po0/relay/beacon/$platform/src"
        source "$src/010-core-string-path-config.sh"
        source "$src/076-channel-settings.sh"
        source "$src/../../official-api-settings.sh"
        if [[ "$platform" == linux ]]; then
            source "$src/125-official-report.sh"
            validate=official_validate_tokens
        else
            source "$src/078-official-firewall.sh"
            validate=po0_firewall_validate_tokens
        fi
        PO0_FIREWALL_TOKENS='pgnfw_b,pgnfw_a@0'
        PO0_FIREWALL_NAMES='A;B'
        PO0_FIREWALL_ROUTES='old,cf:123'
        "$validate"
        sync_official_account_names 'pgnfw_a,pgnfw_b'
        [[ "$PO0_FIREWALL_NAMES" == 'B;A' && "$PO0_FIREWALL_ROUTES" == 'cf:123,old' ]]
        [[ "$(official_api_credential pgnfw_a)" == pgnfw_a:old ]]
        [[ "$(official_api_credential pgnfw_b)" == pgnfw_b:123:cf ]]
        for bad in 'pgnfw_b:cf' 'pgnfw_b:123:cf' 'pgnfw_b:old@0' 'pgnfw_b:0' 'pgnfw_b:123&other' 'pgnfw_b,pgnfw_b@0'; do
            PO0_FIREWALL_TOKENS="$bad"
            if "$validate" 2>/dev/null; then exit 1; fi
        done
    )
done
printf 'PASS: official host selection, WAN, console, fixed slot and shared rate window.\n'
