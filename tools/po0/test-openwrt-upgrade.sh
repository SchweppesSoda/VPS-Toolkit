#!/usr/bin/env bash
set -euo pipefail
repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd -P)"
mkdir -p "$repo/.tmp"
mock="$(mktemp -d "$repo/.tmp/po0-upgrade.XXXXXX")"
trap 'rm -rf "$mock"' EXIT
cd "$mock"
export PATH="$mock:$PATH"
export mock
export tag_name=po0-apk-v2026.12.17.2
pkg=po0-outbound-ip-report
src="$repo/packaging/openwrt/$pkg/files/usr/libexec"
sed -e "s|^base=.*|base=$mock/runtime|" -e "s|^conf=.*|conf=$mock/config|" \
    -e "s|^apply=.*|apply=$mock/quiet|" -e "s|^daemon=.*|daemon=$mock/daemon|" \
    -e "s|^self=.*|self=$mock/helper|" -e "s|/etc/init.d/$pkg|$mock/service|g" \
    "$src/po0-apk-upgrade" > helper
sed "s|/usr/libexec/po0-apk-upgrade|$mock/helper|g" "$src/po0-outbound-ip-report-control" > control
printf 'fixture\n' > config
echo 2026.10.30-r1 > installed
echo package > "$pkg.apk"
sha256sum "$pkg.apk" | sed 's/ \*/  /' > checksums.txt
cat > ls <<'EOF'
#!/bin/sh
echo 'drwx------ 2 0 0 0 update'
EOF
cat > daemon <<'EOF'
#!/bin/sh
while [ "$1" != -- ]; do shift; done
shift
sh "$@" || :
EOF
cat > apk <<'EOF'
#!/bin/sh
case "$*" in
    '--no-network query --installed '*) cat installed ;;
    'version -t '*)
        if [ "$3" = "$4" ]; then echo '='
        elif [ "$3" = 2026.12.17-r2 ]; then echo '>'; else echo '<'; fi ;;
    '--no-network --allow-untrusted add --simulate '*)
        echo "(1/1) Upgrading po0-outbound-ip-report (2026.10.30-r1 -> ${plan:-2026.12.17-r2})" ;;
    "--no-network --allow-untrusted add $mock/runtime/update/po0-outbound-ip-report.apk")
        echo install >> installed-log
        echo 2026.12.17-r2 > installed ;;
    *) exit 1 ;;
esac
EOF
cat > curl <<'EOF'
#!/bin/sh
while [ "$1" != --output ]; do shift; done
case "$3" in
    'https://api.github.com/repos/SchweppesSoda/VPS-Toolkit/releases?per_page=100'|\
    "https://api.github.com/repos/SchweppesSoda/VPS-Toolkit/releases/tags/$tag_name") echo fixture > "$2" ;;
    "https://github.com/SchweppesSoda/VPS-Toolkit/releases/download/$tag_name/"*)
        cp "${3##*/}" "$2"
        if [ "${bad:-}" = "${3##*/}" ]; then echo changed >> "$2"; fi ;;
    *) exit 1 ;;
esac
EOF
cat > jsonfilter <<'EOF'
#!/bin/sh
case "$*" in
    *'@[0].version') cat ;;
    *'@[*].tag_name') printf '%s\n' po0-scripts-v2027.01.01.1 po0-apk-v2027.01.01.1 po0-v2026.10.01.1 "$tag_name" ;;
    *'@[1].prerelease') echo true ;;
    *'.draft'|*'.prerelease') echo false ;;
    *'.tag_name') echo "$tag_name" ;;
    *'.assets[@.name="po0-outbound-ip-report.apk"].name') echo po0-outbound-ip-report.apk ;;
    *'.assets[@.name="po0-outbound-ip-report.apk"].digest') echo "sha256:$(sha256sum po0-outbound-ip-report.apk | cut -d' ' -f1)" ;;
    *'.assets[@.name="checksums.txt"].digest') echo "sha256:$(sha256sum checksums.txt | cut -d' ' -f1)" ;;
    *) exit 1 ;;
esac
EOF
cat > uci <<'EOF'
#!/bin/sh
echo "${dirty:-}"
EOF
printf '#!/bin/sh\nexit 0\n' > service
chmod +x helper apk daemon ls curl jsonfilter uci service
for tool in curl apk uci jsonfilter; do [[ "$(command -v "$tool")" == "$mock/$tool" ]]; done
expect() {
    local want=$1
    shift
    sh control "upgrade-$@" > result
    grep -Fxq "status=$want" result || { cat result; exit 1; }
}
expect idle progress
mkdir runtime/update/busy
echo $$ > runtime/update/busy/pid
expect busy check
echo 99999999 > runtime/update/busy/pid
expect available check
rm -f runtime/update/candidate
if sh control upgrade-install 'https://invalid.test/' ; then exit 1; fi
expect error install "$tag_name"
expect available check
grep -Fxq "tag=$tag_name" result
expect error install po0-v2026.10.01.1
echo modified >> checksums.txt
expect error install "$tag_name"
grep -Fq '发行文件已变更' result
sha256sum "$pkg.apk" | sed 's/ \*/  /' > checksums.txt
bad=checksums.txt expect error install "$tag_name"
grep -Fq '校验清单' result
bad="$pkg.apk" expect error install "$tag_name"
grep -Fq 'APK 下载' result
plan=2027.01.01-r1 expect error install "$tag_name"
grep -Fq '预检包含' result
dirty=yes expect error install "$tag_name"
grep -Fq '未提交' result
mkdir runtime/official.lock
expect error install "$tag_name"
rmdir runtime/official.lock
sed -i 's/ [0-9]*$/ 1/' runtime/update/candidate
expect error install "$tag_name"
expect available check
[[ ! -e installed-log && ! -e quiet ]]
expect done install "$tag_name"
cmp config runtime/update/config.before
[[ -s quiet && ! -e runtime/official.lock && ! -e runtime/update/candidate ]]
expect current check
[[ "$(cat installed-log)" == install ]]
echo 'OpenWrt offline upgrade checks passed.'
