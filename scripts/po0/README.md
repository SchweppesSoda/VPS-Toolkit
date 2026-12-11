# PO0 工具

按实际运行位置选择组件。[转发与官方上报指南](./relay/README.md)列出安装、迁移、账号管理和恢复步骤。

| 运行位置 | 组件与职责 |
| --- | --- |
| PO0 中转机 | manager 管理转发与更新。需要重装 Debian 时使用[重装指南](./reinstall/README.md)，先确认覆盖系统盘的范围及恢复通道 |
| 能访问 GitHub 的 LAN Worker | 为 PO0 提供经过鉴权的 manager 更新镜像 |
| Windows、macOS、Linux、OpenWrt、Egern、Stash | 使用对应客户端管理官方账号、查询与上报 |

构建机使用 `tools/po0/` 生成并检查发布文件。[下载与构建](./relay/README.md#下载与构建) · [端口与防火墙](../vps/docs/vps-port-firewall-summary.md)
