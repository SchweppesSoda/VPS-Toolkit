from pathlib import Path
import io,os,subprocess,sys,tarfile,tempfile
ROOT=Path(__file__).resolve().parents[2]
def archive(path,files,extra=None):
    with tarfile.open(path,'w:gz') as tar:
        for name,data in files.items():
            info=tarfile.TarInfo(name);raw=data.encode();info.size=len(raw);info.mode=0o600;tar.addfile(info,io.BytesIO(raw))
        if extra:tar.addfile(extra)

with tempfile.TemporaryDirectory(prefix='po0-retirement-state-',dir=ROOT/'.tmp') as directory:
    work=Path(directory)
    files={'./manifest.env':'format=po0-relay-backup-v2\n','./files/conf-dir/po0-relay.env':'NODE_NAME="restored"\n','./files/conf-dir/po0-relay.rules':'test|tcp|30080|10.0.0.2|443|1|relay_lan\n','./files/conf-dir/po0-relay.conf':'table ip po0_relay_nat {}\n'}
    archive(work/'manager-good.tar.gz',files)
    archive(work/'manager-missing.tar.gz',{'./manifest.env':files['./manifest.env']})
    bad=dict(files);bad['./files/conf-dir/po0-relay.env']='ENABLE_SRC_ALLOWLIST="1"\n';archive(work/'manager-protected.tar.gz',bad)
    archive(work/'manager-extra.tar.gz',{**files,'./files/conf-dir/po0-relay-resource-task.token':'paired-key\n'})
    archive(work/'manager-foreign.tar.gz',{**files,'./files/conf-dir/po0-relay.env':'MANAGER_UPDATE_URL="other"\n'})
    archive(work/'manager-incomplete.tar.gz',{**files,'./files/conf-dir/po0-relay.rules':'30080|10.0.0.2|443\n'})
    bad=dict(files);bad['../escaped']='bad';archive(work/'manager-path.tar.gz',bad)
    link=tarfile.TarInfo('./files/conf-dir/po0-relay.rules');link.type=tarfile.SYMTYPE;link.linkname='../escaped';archive(work/'manager-link.tar.gz',files,link)
    manager=r'''#!/usr/bin/env bash
set -euo pipefail
export PATH="/usr/bin:/bin:$PATH"
cd "$2"; WORK="$PWD"; ROOT="$1"; PYTHON="$3"
export PO0_CONF_DIR="$WORK/conf" PO0_MAIN_CONF="$WORK/main.conf"
while read -r part; do part="${part%$'\r'}"; [[ "$part" == *990-* || -z "$part" || "$part" == \#* ]] || source "$ROOT/$part"; done < "$ROOT/tools/po0/manifests/manager.txt"
err() { printf '%s\n' "$*" >&2; }; success() { :; }; info() { :; }
nft() { return 1; }; systemctl() { printf 'unexpected systemctl\n' >&2; return 99; }
mkdir -p "$CONF_DIR" "$BACKUP_DIR"
printf 'NODE_NAME="before"\n' > "$SETTINGS_FILE"
printf 'before rules\n' > "$RULES_FILE"; printf 'table ip po0_relay_nat {}\n' > "$NFT_CONF"
printf 'download-setting\n' > "$UPDATE_PROFILE"
for bad in missing protected extra foreign incomplete path link; do
 if do_full_backup_import "$WORK/manager-$bad.tar.gz" > "$WORK/result" 2>&1;then echo "accepted $bad";exit 1;fi
 grep -Fq 'NODE_NAME="before"' "$SETTINGS_FILE"; grep -Fxq download-setting "$UPDATE_PROFILE"
done
PO0_FULL_RESTORE_DRY_RUN=1 do_full_backup_import "$WORK/manager-good.tar.gz" >/dev/null
grep -Fq 'NODE_NAME="before"' "$SETTINGS_FILE"
do_full_backup_import "$WORK/manager-good.tar.gz" >/dev/null
grep -Fq 'NODE_NAME="restored"' "$SETTINGS_FILE"; grep -Fxq download-setting "$UPDATE_PROFILE"
[[ ! -e "$CONF_DIR/po0-relay-resource-task.token" ]]
if grep -q MANAGER_UPDATE_URL "$SETTINGS_FILE"; then exit 1; fi
printf 'stale\n' > "$CONF_DIR/po0-relay-resource-task.token"
do_full_backup_export "$WORK/exported.tar.gz" >/dev/null
validate_full_backup_tar_members "$WORK/exported.tar.gz"
if tar -tzf "$WORK/exported.tar.gz" | grep -E 'token|download'; then exit 1; fi
if tar -xOzf "$WORK/exported.tar.gz" ./files/conf-dir/po0-relay.env | grep MANAGER_UPDATE_URL; then exit 1; fi
printf 'chain input_guard {}\n' > "$NFT_CONF"
if check_relay_protection >/dev/null 2>&1;then exit 1;fi
if parse_rule_line '30080|10.0.0.2|443' || parse_rule_line 'test|tcp|30080|10.0.0.2|443|1'; then exit 1; fi
parse_rule_line 'test|tcp|30080|10.0.0.2|443|1|relay_lan'
parse_rule_line "$PARSED_RULE"
printf 'PASS: manager restore path/type/completeness/protection, dry run and exclusion of obsolete pairings.\n'
'''
    bash='C:/Program Files/Git/bin/bash.exe' if os.name=='nt' else 'bash'
    path=work/'manager.sh'
    path.write_text(manager,'utf-8',newline='\n')
    result=subprocess.run([bash,path.as_posix(),ROOT.as_posix(),work.as_posix(),Path(sys.executable).as_posix()],capture_output=True,text=True,encoding='utf-8')
    if result.returncode:raise RuntimeError('manager: '+result.stdout+result.stderr)
    print(result.stdout.strip())

# Client archives must not contain an entry point or a hidden backup on normal saves.
for platform in ('linux','macos','windows'):
    parts=(ROOT/'tools/po0/manifests'/f'beacon-{platform}.txt').read_text(encoding='utf-8').splitlines()
    client='\n'.join((ROOT/entry).read_text(encoding='utf-8') for entry in parts if entry and not entry.startswith('#'))
    for entry in ('--migrate-retired-state', 'MigrateRetiredState', '--import-worker-official', '--activate-worker-official',
                  'PO0_SELF_REPORT_', 'po0-self-report', 'pre-retirement-', 'beacon_cleanup_backups', 'Get-PreviousDataDir', 'Test-PreviousDefaultLogPath', 'Save-MigratedBeaconLogPath',
                  'retirement_backup', 'Backup-RetiredConfig', '.pre-retirement-', 'migrate_retired_state', 'Invoke-RetiredStateMigration'):
        if entry in client: raise RuntimeError(f'{platform}: obsolete migration still present: {entry}')
print('PASS: desktop clients exclude retired imports, migration actions and snapshots.')

manager_source = '\n'.join(p.read_text('utf-8') for p in (ROOT/'scripts/po0/relay/manager/src').glob('*.sh'))
for entry in ('--migration-check', '--migrate-retired-state', '--cleanup-legacy', 'migrate_retired_manager_state', 'pre-retirement-'):
    if entry in manager_source: raise RuntimeError(f'Unexpected manager migration: {entry}')
