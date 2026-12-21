#!/usr/bin/env bash
set -euo pipefail
repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd -P)"
pkg="$repo_root/packaging/openwrt/po0-outbound-ip-report"
work="$(mktemp -d "$repo_root/.tmp/po0-postinst.XXXXXX")"
trap 'rm -rf -- "$work"' EXIT
[[ ! -e "$pkg/files/usr/libexec/po0-outbound-ip-report-migrate" ]]
if grep -Eq 'legacy/|outbound-ip-report-migrate|uci (set|delete|commit)' "$pkg/Makefile"; then exit 1; fi
sed -n '/^define Package\/po0-outbound-ip-report\/postinst$/,/^endef$/p' "$pkg/Makefile" |
    sed '1d;$d;s/\$\$/\$/g;s|/etc/config/po0_outbound_ip_report|"$work/config"|g;s|/etc/init.d/po0-outbound-ip-report|service|g;s|/tmp/luci-|"$work"/luci-|g' > "$work/postinst"
grep -Fq 'chmod 600 "$config"' "$work/postinst"
service() { echo "$1" >> "$work/actions"; }
uci() { [[ "$*" == "-q get po0_outbound_ip_report.main.enabled" ]] && printf '%s' "$enabled"; }
for enabled in 0 1; do
    printf 'config report main\n option enabled %s\n option official_interval_seconds 1800\n option official_timer_enabled 0\n' "$enabled" > "$work/original"
    cp "$work/original" "$work/config"
    : > "$work/actions"
    (source "$work/postinst")
    cmp "$work/original" "$work/config"
    if [[ "$enabled" == 1 ]]; then
        [[ "$(cat "$work/actions")" == $'enable\nrestart' ]]
    else
        [[ "$(cat "$work/actions")" == enable ]]
    fi
done
printf 'PASS: APK installation preserves UCI and respects the enabled switch.\n'
