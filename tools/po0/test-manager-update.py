"""Offline tests for the manager's embedded release downloader and Bash install path."""
import contextlib
import hashlib
import io
import json
import os
from pathlib import Path
import signal
import subprocess
import sys
import tempfile
from types import SimpleNamespace
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
SRC = ROOT / 'scripts/po0/relay/manager/src'
transport = (SRC / '335-manager-download.sh').read_text('utf8')
code = compile(transport.split("<<'PY'\n", 1)[1].split('\nPY\n', 1)[0], str(SRC), 'exec')
BASH = 'C:/Program Files/Git/bin/bash.exe' if os.name == 'nt' else 'bash'
TAG = 'po0-scripts-v2030.01.02.2'
VERSION = '2030.01.02+build.1'
BODY = b'''#!/usr/bin/env bash
SCRIPT_NAME="po0-nftables-relay-manager"
SCRIPT_VERSION="2030.01.02+build.2"
# CHANGELOG_BEGIN
# - fixture
# CHANGELOG_END
'''
SECRET = 'fixture-payload-do-not-log'
calls = []


def fake_run(cmd, **kw):
    calls.append(cmd)
    assert SECRET not in str(cmd)
    if cmd[0] == 'curl':
        assert cmd[1] == '-q'
        for flag, value in [('--proxy', expected), ('--noproxy', ''), ('--proto', '=https'),
                            ('--proto-redir', '=https')]:
            assert cmd[cmd.index(flag) + 1] == value
        assert cmd[-1].startswith('https://github.com/SchweppesSoda/VPS-Toolkit/releases/download/' + TAG + '/')
        if cmd[-1].endswith('/checksums.txt'):
            output = checksums
        else:
            assert cmd[-1].endswith('/nftables-relay-manager.sh')
            output = payload
        return subprocess.CompletedProcess(cmd, download_error, stdout=output)
    assert cmd[1:] == ['run', '-test', '-config', 'stdin:']
    config = json.loads(kw['input'])
    assert len(config['outbounds']) == 1 and SECRET in str(config['outbounds'])
    assert config['inbounds'][0]['listen'] == '127.0.0.1'
    return subprocess.CompletedProcess(cmd, 0)


def attempt(*args, ok=True):
    calls.clear()
    stream = io.StringIO()
    with contextlib.ExitStack() as stack:
        # POSIX owner/mode bits aren't available to native Python on Windows.
        if os.name == 'nt':
            original = Path.lstat
            def lstat(path):
                return SimpleNamespace(st_mode=0o100600, st_uid=0, st_size=original(path).st_size)
            stack.enter_context(patch.object(Path, 'lstat', lstat))
            stack.enter_context(patch.object(os, 'geteuid', return_value=0, create=True))
            stack.enter_context(patch.object(signal, 'SIGHUP', 1, create=True))
        stack.enter_context(patch.object(signal, 'signal'))
        stack.enter_context(patch.object(sys, 'argv', ['-', str(profile), VERSION, *args]))
        stack.enter_context(patch('shutil.which', return_value='xray'))
        stack.enter_context(patch('subprocess.run', side_effect=fake_run))
        stack.enter_context(contextlib.redirect_stdout(stream))
        stack.enter_context(contextlib.redirect_stderr(stream))
        try:
            exec(code, {})
        except SystemExit as exc:
            assert not ok and exc.code and SECRET not in str(exc), exc
        else:
            assert ok, 'accepted invalid request'
    assert SECRET not in stream.getvalue()


def checksum(data):
    return hashlib.sha256(data).hexdigest().encode() + b'  nftables-relay-manager.sh\n'


(ROOT / '.tmp').mkdir(exist_ok=True)
with tempfile.TemporaryDirectory(prefix='po0-manager-download-', dir=ROOT / '.tmp') as tmp:
    directory = Path(tmp)
    profile = directory / 'route.json'
    node = directory / 'node.json'
    target = directory / 'candidate'
    ss = {'tag': 'ss', 'protocol': 'shadowsocks', 'settings': {'servers': [
        {'method': 'aes-128-gcm', 'password': SECRET}]}}
    vless = {'tag': 'enc', 'protocol': 'vless', 'settings': {'id': 'fixture', 'encryption': SECRET}}
    node.write_text(json.dumps({'outbounds': [ss, vless, {'tag': 'bad', 'protocol': 'freedom', 'settings': {}}]}))
    node.chmod(0o600)
    attempt('check', TAG, str(target), ok=False)
    assert not calls
    for tag in ('ss', 'enc'):
        attempt('node', str(node), tag)
        assert json.loads(profile.read_text())['tag'] == tag and SECRET not in profile.read_text()
    previous = profile.read_bytes()
    for tag in ('', 'bad', 'missing'):
        attempt('node', str(node), tag, ok=False)
    vless['settings']['encryption'] = 'none'
    node.write_text(json.dumps(vless))
    attempt('node', str(node), '', ok=False)
    for bad in ('http://example.org', 'socks5://127.0.0.1:80', 'http://127.0.0.1:65536', ''):
        attempt('proxy', bad, ok=False)
    assert profile.read_bytes() == previous
    payload = BODY
    checksums = checksum(payload)
    download_error = 0
    for expected in ('socks5h://127.0.0.1:12345', 'http://127.0.0.1:1234'):
        attempt('proxy', expected)
        attempt('check', TAG, str(target))
        assert target.read_bytes() == payload and len(calls) == 2
        target.unlink()
    for bad in ('latest', 'po0-apk-v2030.01.02.2', TAG + '/other', TAG[:-1] + '1'):
        attempt('install', bad, str(target), ok=False)
        assert not calls
    download_error = 7
    attempt('install', TAG, str(target), ok=False)
    assert len(calls) == 1 and not target.exists()
    download_error = 0
    for checksums in (checksum(b'wrong'), checksum(payload) * 2, b'bad'):
        attempt('install', TAG, str(target), ok=False)
        assert not target.exists()
    payload = BODY.replace(b'build.2', b'build.3')
    checksums = checksum(payload)
    attempt('install', TAG, str(target), ok=False)
    assert not target.exists()
    attempt('clear')
    assert not profile.exists()

    # Exercise real shell validation, atomic replacement and backup in a sandbox.
    target.write_bytes(BODY)
    harness = directory / 'test.sh'
    harness.write_text(r'''set -eu
export PATH="/usr/bin:/bin:$PATH"
cd "$2"
export PO0_CONF_DIR="$PWD/conf" PO0_MANAGER_INSTALL_PATH="$PWD/manager"
while read -r part; do
    part="${part%$'\r'}"
    [[ "$part" == *990-* || -z "$part" || "$part" == \#* ]] || source "$1/$part"
done < "$1/tools/po0/manifests/manager.txt"
update_transport() { cp candidate "$3"; }
printf 'original\n' > manager
do_manager_update check fixture >/dev/null
grep -Fxq original manager
cp candidate good
for bad in name syntax changelog; do
    case "$bad" in
        name) sed 's/po0-nftables-relay-manager/other/' good > candidate ;;
        syntax) printf 'if\n' >> candidate ;;
        changelog) sed '/CHANGELOG_BEGIN/,$d' good > candidate ;;
    esac
    if do_manager_update install fixture >/dev/null 2>&1; then exit 1; fi
    grep -Fxq original manager
    cp good candidate
done
do_manager_update install fixture > result
grep -Fq fixture result
cmp manager good
grep -Fxq original "$BACKUP_DIR"/nftables-relay-manager.sh.*
''', encoding='utf8', newline='\n')
    subprocess.run([BASH, harness.as_posix(), ROOT.as_posix(), directory.as_posix()], check=True)
print('PASS: SS/VLESS ENC selection, proxy-only HTTPS, pinned release, integrity, backups and installation.')
