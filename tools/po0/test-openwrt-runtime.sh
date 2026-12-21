#!/usr/bin/env bash
set -euo pipefail
repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd -P)"
work="$(mktemp -d "$repo_root/.tmp/po0-cli.XXXXXX")"
trap 'rm -rf -- "$work"' EXIT
cp "$repo_root/packaging/openwrt/po0-outbound-ip-report/files/usr/sbin/po0-outbound-ip-report" "$work/cli"
cat > "$work/adapter" <<'MOCK'
#!/bin/sh
printf '%s\n' "$*" >> "$CALLS"
MOCK
chmod +x "$work/adapter"
sed -i "s|/usr/libexec/po0-outbound-ip-report-uci|$work/adapter|g" "$work/cli"
export CALLS="$work/calls"
if sh "$work/cli" --worker-only 2>/dev/null; then exit 1; fi
[[ ! -e "$CALLS" ]]
sh "$work/cli" --run-once --official-status
grep -Fqx -- '--official-status' "$CALLS"
[[ $(wc -l < "$CALLS") == 1 ]]
printf 'PASS: APK CLI forwards status to UCI and rejects unsupported commands.\n'
