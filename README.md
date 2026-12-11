# VPS Toolkit

简体中文 | [English](./README.en.md)

本仓维护 PO0 转发与官方上报、Debian 重装、REALITY 回落域名查找和 ForwardX NAT 适配器。

## 项目入口

| 要做什么 | 使用指南 |
| --- | --- |
| 管理 PO0 转发、LAN 更新镜像或六端官方上报 | [组件与安装位置](scripts/po0/relay/README.md) · [已有设备迁移](scripts/po0/relay/README.md#已有设备迁移) |
| 配置手机上的 PO0 防火墙 | [Egern](scripts/po0/nftables/clients/egern/README.md) · [Stash](scripts/po0/nftables/clients/stash/README.md) · [Egern 旧入口兼容](scripts/po0/relay/egern/README.md) |
| 重装 PO0 Debian，覆盖系统盘 | [重装指南](scripts/po0/reinstall/README.md) |
| 查找或检查 REALITY 回落域名 | [REALITY finder](scripts/vps/reality_dest_finder/README.md) |
| 记录服务商 NAT 端口映射，或在无 systemd 的主机上保活 | [ForwardX NAT 适配器](scripts/vps/forwardx/README.md) |
| 配置新 VPS 的 OpenSSH、防火墙和原生节点 | [Agent 部署流程](https://github.com/SchweppesSoda/proxy-vps-skills/tree/main/skills/vps-proxy-onboarding) · [端口与防火墙约定](scripts/vps/docs/vps-port-firewall-summary.md) |
| 安装、升级或恢复网关 | [Proxy Gateway Plus](https://github.com/SchweppesSoda/proxy-gateway-plus) |

## 发布与下载

PO0 的五个脚本取 [Latest Release](https://github.com/SchweppesSoda/VPS-Toolkit/releases/latest)，OpenWrt APK 取[指南列出的固定版本](scripts/po0/relay/README.md#下载与构建)。整包、脚本与 APK 可分别发布。[发布范围](scripts/po0/relay/README.md#选择发布范围) · [全部版本](https://github.com/SchweppesSoda/VPS-Toolkit/releases)

- 在能访问 GitHub 的机器上下载脚本和同一版本的 `checksums.txt`，核对摘要并检查内容后再传到目标机。PO0 通过 LAN Worker 的 HTTP 镜像更新，使用 nonce/HMAC 验证。
- Egern、Stash 和独立工具按各自指南使用公开 raw 路径。旧版 PO0 可执行脚本的 raw 入口已停用，GitHub Pages 已关闭。
- 上报客户端先查询官方 API，必要时再上报。迁移前保存账号、槽位、名称、开关、间隔和网络设置。自建白名单、接收器、DDNS、WebAuth、来源学习和资源任务已退役。[旧版完整归档](https://github.com/SchweppesSoda/VPS-Toolkit/releases/tag/archive/po0-full-20260907.1)

## 最短示例

在对应设备上以 root 运行已校验的文件。重装系统或修改 SSH、防火墙、路由前，先确认服务商控制台或其他恢复通道可用。

| 设备 | 首次运行 | 后续操作 |
| --- | --- | --- |
| PO0 | [下载 manager](https://github.com/SchweppesSoda/VPS-Toolkit/releases/latest/download/nftables-relay-manager.sh) 后执行 `bash /root/nftables-relay-manager.sh` | 按菜单管理转发和更新 |
| LAN Worker | [下载 Worker](https://github.com/SchweppesSoda/VPS-Toolkit/releases/latest/download/po0-lan-client.sh) 后执行 `bash ./po0-lan-client.sh` | `po0-lan-client --menu` |

## 文档索引

- [PO0 目录](scripts/po0/README.md) · [管理器实现](scripts/po0/relay/po0-relay-technical.md) · [版本历史](scripts/po0/relay/CHANGELOG.md)
- [仓库维护](./AGENTS.md) · [运行时与客户端](docs/agent-maintenance/po0-runtime.md) · [构建与发布](docs/agent-maintenance/po0-release.md) · [脚本开发与验证](docs/agent-maintenance/script-development.md)
- [CustomRules](https://github.com/SchweppesSoda/CustomRules) 维护公共规则与通用模块。[proxy-vps-skills](https://github.com/SchweppesSoda/proxy-vps-skills) 维护 Agent 流程与审计。

运行源码在 `scripts/`，离线构建与检查工具在 `tools/po0/`，临时输出放 `.tmp/`。凭据、节点链接、订阅、设备配置、导出文件与恢复资料仅存受限位置。

## 许可证

MIT
