# VPS 端口分层与防火墙约定

## 转发入口

| 操作 | 端口选择 |
| --- | --- |
| [PO0 manager](../../po0/relay/README.md) 新增规则、编辑时换端口、从文件导入新规则 | 使用 `24576–49151`。新增时可接受随机推荐，也可手动指定，检查协议与端口冲突。 |
| 保留旧规则或从运行状态导入 | 原入口端口可超出上述范围。编辑时沿用原端口即可。 |
| [ForwardX NAT 适配器](../forwardx/README.md) | 在服务商后台建立映射，ForwardX 面板填写内部端口，外部客户端连接分配的公网端口。适配器负责本地记录和进程保活。 |

## 历史端口

旧部署曾将 `1024–16383` 用于 Argosbx，`16384–24575` 用于 Xray 入站，`49152–65535` 用于高位 SSH。排查冲突时以实际监听和转发为准。端口 `0` 保留，低位端口按服务核对，例如 HY2 可用 `443/udp`。

## 检查监听与访问路径

在目标主机上核对服务监听、DNAT 和过滤规则、系统临时端口范围。

```bash
ss -tulpen
nft list ruleset
sysctl net.ipv4.ip_local_port_range
```

- 按[主机角色](https://github.com/SchweppesSoda/proxy-vps-skills/tree/main/skills/vps-proxy-onboarding)核对 IPv4、IPv6、来源、协议、云防火墙和主机规则。转发还须核对转换前后的地址、端口与回程。
- SSH 由 OpenSSH 直接配置。变更入口时保留当前会话，先核实新监听和两层放行，再用指定密钥另开连接验收。
- 已有整机入站策略时，[Proxy Gateway Plus](https://github.com/SchweppesSoda/proxy-gateway-plus) 使用 `PDG_FIREWALL_MODE=external`，所需入口由主机防火墙放行。
