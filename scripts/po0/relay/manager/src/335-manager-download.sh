# Keep download preferences independent of relay settings and backups.
update_transport() {
    command -v python3 >/dev/null || { err "下载设置和更新需要 Python 3。"; return 1; }
    python3 -I - "$UPDATE_PROFILE" "$SCRIPT_VERSION" "$@" <<'PY'
import contextlib
import datetime
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import signal
import socket
import stat
import subprocess
import sys
import tempfile
import time

profile, current, action, *args = sys.argv[1:]
profile = Path(profile)
asset = 'nftables-relay-manager.sh'


def require(ok, message):
    if not ok:
        raise SystemExit(message)


def read_json(path):
    # Credentials and executable choices must come from private local files.
    info = path.lstat()
    require(stat.S_ISREG(info.st_mode) and info.st_uid == os.geteuid() and
            not info.st_mode & 0o077 and info.st_size <= 1048576,
            '配置须为本人所有的普通 JSON 文件，请检查权限（0600）。')
    data = json.loads(path.read_bytes())
    require(isinstance(data, dict), '配置必须是 JSON 对象。')
    return data


def selected_outbound(route):
    data = read_json(Path(route['file']))
    tag = route['tag']
    choices = data.get('outbounds', [data])
    matches = [o for o in choices if not tag or o.get('tag') == tag]
    require(len(matches) == 1, '请用唯一标签选定一个节点。')
    node = matches[0]
    settings = node['settings']
    if node['protocol'] == 'shadowsocks':
        servers = settings.get('servers', [settings])
        require(len(servers) == 1 and servers[0].get('password') and
                servers[0].get('method', '').lower() not in ('', 'none', 'plain'),
                'SS 需要一个启用加密的节点。')
    else:
        require(node['protocol'] == 'vless', '只支持 SS 和 VLESS ENC。')
        servers = settings.get('vnext', [settings])
        require(len(servers) == 1, '请只配置一个 VLESS 服务器。')
        users = servers[0].get('users', [servers[0]])
        require(len(users) == 1 and users[0].get('id') and
                users[0].get('encryption', '').strip().lower() not in ('', 'none'),
                '请使用完整的 VLESS ENC 配置。')
    require(not node.get('proxySettings') and
            not node.get('streamSettings', {}).get('sockopt', {}).get('dialerProxy'),
            '请选择无需前置代理的独立出站。')
    return node


def local_proxy(address):
    match = re.fullmatch(r'(?:http|socks5h)://127\.0\.0\.1:([1-9][0-9]{0,4})', address)
    require(match and int(match[1]) <= 65535,
            '请填写 http://127.0.0.1:端口 或 socks5h://127.0.0.1:端口。')
    return address


def xray_config(route, port):
    return json.dumps({
        'log': {'loglevel': 'none'},
        'inbounds': [{'listen': '127.0.0.1', 'port': port, 'protocol': 'http'}],
        'outbounds': [selected_outbound(route)],
    }).encode()


def save():
    if action == 'proxy':
        route = {'proxy': local_proxy(args[0])}
    else:
        require(args[0], '请填写 Xray JSON 路径。')
        binary = shutil.which(os.getenv('PO0_XRAY_BIN') or 'xray')
        require(binary, '请安装 Xray 或用 PO0_XRAY_BIN 指定程序路径。')
        route = {'file': os.path.abspath(args[0]), 'tag': args[1], 'xray': os.path.abspath(binary)}
        test = subprocess.run([binary, 'run', '-test', '-config', 'stdin:'],
                              input=xray_config(route, 10800), timeout=12,
                              stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        require(test.returncode == 0, 'Xray 未通过配置检查，已保留原设置。')
    profile.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(dir=profile.parent, delete=False) as tmp:
        try:
            tmp.write(json.dumps(route).encode())
            tmp.close()
            os.replace(tmp.name, profile)
        finally:
            if os.path.exists(tmp.name):
                os.unlink(tmp.name)
    print('已保存下载出口。')


def owns_listener(pid, port):
    # Do not mistake an unrelated process winning the port race for our Xray.
    for line in Path('/proc/net/tcp').read_text().splitlines()[1:]:
        fields = line.split()
        if fields[1] == f'0100007F:{port:04X}' and fields[3] == '0A':
            for fd in Path(f'/proc/{pid}/fd').iterdir():
                with contextlib.suppress(FileNotFoundError):
                    if os.readlink(fd) == f'socket:[{fields[9]}]':
                        return True
    return False


@contextlib.contextmanager
def connect(route):
    if 'proxy' in route:
        yield local_proxy(route['proxy'])
        return
    with socket.socket() as sock:
        sock.bind(('127.0.0.1', 0))
        port = sock.getsockname()[1]
    config = xray_config(route, port)
    proc = subprocess.Popen([route['xray'], 'run', '-config', 'stdin:'], stdin=subprocess.PIPE,
                            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    try:
        proc.stdin.write(config)
        proc.stdin.close()
        for _ in range(100):
            if proc.poll() is not None:
                break
            if owns_listener(proc.pid, port):
                yield f'http://127.0.0.1:{port}'
                return
            time.sleep(0.05)
        raise SystemExit('临时 Xray 入口启动失败。')
    finally:
        proc.terminate()
        try:
            proc.wait(timeout=3)
        except subprocess.TimeoutExpired:
            proc.kill()
            proc.wait()


def download():
    tag, destination = args
    match = re.fullmatch(r'po0-(?:scripts-)?v([0-9]{4}\.[0-9]{2}\.[0-9]{2})\.([1-9][0-9]*)', tag)
    require(match, '请指定脚本或整包 Release 标签。')
    datetime.datetime.strptime(match[1], '%Y.%m.%d')
    version = match[1] + '+build.' + match[2]
    if action == 'install':
        def order(v):
            return tuple(map(int, re.findall(r'[0-9]+', v)))
        require(order(version) > order(current), '只能安装更高版本，当前脚本保持不变。')
    require(profile.exists(), '请先在菜单 16 设置下载出口。')
    base = 'https://github.com/SchweppesSoda/VPS-Toolkit/releases/download/' + tag + '/'

    def fetch(name, limit):
        result = subprocess.run(
            ['curl', '-q', '-fsSL', '--proto', '=https', '--proto-redir', '=https',
             '--proxy', proxy, '--noproxy', '', '--connect-timeout', '15', '--max-time', '120',
             '--max-filesize', str(limit), base + name],
            stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, timeout=125)
        require(result.returncode == 0 and 0 < len(result.stdout) <= limit,
                '下载失败，请检查所选出口和发布版本。')
        return result.stdout

    with connect(read_json(profile)) as proxy:
        rows = fetch('checksums.txt', 65536).decode('ascii').splitlines()
        entries = [row.split() for row in rows if row.split() and row.split()[-1].lstrip('*') == asset]
        require(len(entries) == 1 and len(entries[0]) == 2 and entries[0][1] == asset,
                '发布清单缺少唯一的 manager 摘要。')
        body = fetch(asset, 2097152)
        require(hashlib.sha256(body).hexdigest() == entries[0][0], 'SHA-256 校验失败。')
        require(re.findall(rb'^SCRIPT_VERSION=(.*)$', body, re.M) == [f'"{version}"'.encode()],
                '脚本版本与 Release 标签不一致。')
        Path(destination).write_bytes(body)


def interrupted(*_):
    raise SystemExit('更新已中止。')


signal.signal(signal.SIGTERM, interrupted)
signal.signal(signal.SIGHUP, interrupted)
try:
    if action in ('node', 'proxy'):
        save()
    elif action == 'clear':
        if profile.exists():
            profile.unlink()
        print('已清除下载出口。')
    elif action in ('check', 'install'):
        download()
    else:
        raise SystemExit('无效的更新操作。')
except (OSError, ValueError, KeyError, TypeError, AttributeError, IndexError, subprocess.SubprocessError):
    raise SystemExit('请检查节点配置、文件权限和下载工具。')
PY
}
