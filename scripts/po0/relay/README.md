# PO0 转发管理与官方上报

从 `2026.09.08+build.1` 起，PO0 自建防火墙、来源白名单、DDNS 上报、SSH/HTTP 接收器、WebAuth、来源学习及 iplist/ipdb 任务退出主线。旧版恢复需自行保管归档副本。

## 组件与安装位置

| 组件 | 运行位置 | 保留职责 |
| --- | --- | --- |
| `nftables-relay-manager.sh` | PO0 | 转发规则、NAT/SNAT、可选 MSS/BBR、诊断、备份恢复、指定版本更新 |
| Linux / macOS / Windows 上报器 | 访问设备 | 官方账号上报、只读查询、定期与网络触发、本机配置 |
| OpenWrt APK | 主路由或旁路设备 | 官方 WAN/源地址绑定、UCI、procd、LuCI |
| Egern / Stash | 手机客户端 | 官方上报与本机状态界面 |

```mermaid
flowchart LR
  P[PO0 转发管理器] --> E[自选 SS / VLESS ENC 或本机代理]
  E -->|HTTPS| R[GitHub Release]
  C[六端官方上报客户端] -->|GET 检查 / 必要时 POST| O[官方防火墙 API]
```

manager 的下载出口只负责脚本更新。转发规则和官方上报各自独立。旧 LAN Worker 已退役。

## 下载与构建

四个脚本的正式下载入口是 [GitHub Latest Release](https://github.com/SchweppesSoda/VPS-Toolkit/releases/latest)。下载后核对该 Release 的 `checksums.txt`，再上传或安装。脚本名称保持不变：

- `nftables-relay-manager.sh`
- `po0-outbound-ip-report.sh`
- `po0-outbound-ip-report-macos.sh`
- `po0-outbound-ip-report.ps1`

OpenWrt 首次安装或从旧版升级时，下载 [整包中的 APK 2026.12.18-r16](https://github.com/SchweppesSoda/VPS-Toolkit/releases/tag/po0-v2026.12.18.16) 和同版 `checksums.txt`，安装文件名为 `po0-outbound-ip-report.apk`。安装后可在 [LuCI 插件升级页](#openwrt-插件升级)检查并安装后续版本。脚本走 Latest，APK 从指定整包或插件版本下载。升级前请保存当前安装包和同版校验文件，回退时从这份副本恢复。

Linux、macOS 和 Windows 的客户端名为 **Beacon**。[三端源码](beacon/) 和本机安装都使用 Beacon 名称。Release 附件仍用 `po0-outbound-ip-report*`，用于安装与自更新校验。OpenWrt 包名和手机模块入口不变。

### 更新已安装的 Beacon

用安装时的系统账户和权限打开 Beacon，选择 **8 → 1** 更新。更新后按回车打开新版，用 **8 → 2** 查看脚本、配置和日志位置。命令行更新完成后可直接从下表的入口打开菜单。

| 平台 | 更新后的默认入口 | 默认配置 |
| --- | --- | --- |
| Windows 当前用户 | `powershell -ExecutionPolicy Bypass -File "$env:LOCALAPPDATA\Beacon\beacon.ps1" -Menu` | `%LOCALAPPDATA%\Beacon\beacon.json` |
| Windows 管理员 | `powershell -ExecutionPolicy Bypass -File "$env:ProgramData\Beacon\beacon.ps1" -Menu` | `%ProgramData%\Beacon\beacon.json` |
| Linux、macOS 当前用户 | `~/.local/bin/beacon --menu` | `~/.config/beacon/settings.env`，支持 `XDG_CONFIG_HOME` |
| Linux、macOS root | `/usr/local/sbin/beacon --menu` | `/etc/beacon/settings.env` |

在 PATH 中可直接运行 `beacon --menu`。已安装的 Beacon 继续使用原有官方账号、槽位、间隔、暂停状态、Wi-Fi 跳过设置和检查记录。指定配置或安装路径时请继续使用同一参数。客户端只管理当前安装，不查找、导入或删除其他目录下的旧安装和备份。

在 **5 → 4** 检查定时任务和网络监听。Windows 任务为 `Beacon` 和 `Beacon - Network`，同名任务归属不符时会停止操作。定时任务首次执行前可显示“尚未运行”（`0x00041303`）。Linux 的定时任务标记为 `BEACON_OFFICIAL`，网络钩子为 `90-beacon-official`。macOS 使用 `beacon.official` 和 `beacon.official.network`。保存设置只更新已安装的任务。

macOS 定位辅助程序位于 `~/Library/Application Support/Beacon/Beacon Location Helper.app`，也可通过 `PO0_OUTBOUND_IP_REPORT_MACOS_HELPER_DIR` 指定目录。**8 → 4** 诊断 Wi-Fi 读取与定位权限，**8 → 5** 删除当前辅助程序。首次使用可运行 `beacon --request-location-permission` 创建并打开应用。删除应用不会修改系统授权记录。

手机标准入口为 Egern 的 `PO0-Firewall.yaml` 与 Stash 的 `PO0-Firewall.stoverride`，脚本均为各自目录中的 `po0-firewall.js`。使用方式分别见 [Egern](../nftables/clients/egern/README.md)与 [Stash](../nftables/clients/stash/README.md)。

本地按 manifest 构建和检查：

```bash
bash tools/po0/check-po0-assets.sh
```

Windows 对应入口：

```powershell
./tools/po0/check-po0-assets.ps1
```

检查需要 Bash、Node.js、Python 3、PowerShell。Windows 使用 Git Bash；构建输出仅放在仓库 `.tmp/po0-*` 下。

手机标准文件是唯一维护源。修改后用 `bash tools/po0/build-po0-assets.sh .tmp/po0-assets --sync-client-compat`，或 PowerShell 的 `./tools/po0/build-po0-assets.ps1 -SyncClientCompatibility`，按照 `tools/po0/manifests/client-compat.txt` 同步旧公开入口。普通构建与两种 checker 只检查副本一致性，不自动改写源文件。

### 选择发布范围

`po0-scripts-vYYYY.MM.DD.N` 发布四个脚本和校验文件，并可成为 Latest；`po0-apk-vYYYY.MM.DD.N` 只发布 APK 与校验文件，保持非 Latest。整包 tag `po0-vYYYY.MM.DD.N` 仍受支持。内部版本必须对应 tag；流程先创建 draft、上传全部资产并回下载校验，再公开。

## 更新 manager

首次升级请核验同一版本的脚本和校验表，再用 SSH 上传替换原脚本。运行中的转发无需重载。新版在菜单 **16** 设置下载出口，在菜单 **13** 校验或安装指定版本。也可使用命令行。

1. 选择一个 SS 或 VLESS ENC 节点。准备 root 所有、权限 0600 的 Xray JSON 文件，内容可以是一条出站，或含 `outbounds` 的完整配置。多出站时指定唯一标签，只取选中项。保留节点的完整加密参数。程序不在 PATH 时用 `PO0_XRAY_BIN` 指定路径。

   ```bash
   bash /root/nftables-relay-manager.sh --configure-update-node /root/download.json my-node
   ```

2. 已有专用代理时，也可改用本机入口。下例中的端口按实际设置替换。支持 `http` 和 `socks5h`，仅限 `127.0.0.1`。

   ```bash
   bash /root/nftables-relay-manager.sh --configure-update-proxy http://127.0.0.1:18080
   ```

3. 从[发布页](https://github.com/SchweppesSoda/VPS-Toolkit/releases)选择脚本或整包标签。将下例的日期与序号替换为已发布的版本。第一条命令只校验，第二条仅允许升级到更高版本。

   ```bash
   bash /root/nftables-relay-manager.sh --check-manager-update po0-scripts-vYYYY.MM.DD.N
   bash /root/nftables-relay-manager.sh --upgrade-manager po0-scripts-vYYYY.MM.DD.N
   ```

更新需要 Python 3、curl 和 Bash。选节点时还需要 Xray，下载期间只临时监听回环。设置保存在 `/etc/nftables.d/po0-manager-download.json`，仅记录文件路径与标签或代理地址。请保留节点源文件。重选即可切换，`--clear-update-route` 可清除选择。未设置、出口不可用或校验失败时停止。安装前在转发备份目录保存旧脚本。

## 已有设备迁移

源码更新不会自动迁移设备。按下面顺序在各设备迁移；每一步保留本机备份，失败可修正后重试。

1. 核实 PO0 已退出旧输入保护和来源白名单。新版 `--migration-check` 检查配置与运行中的托管表；发现保护仍启用时拒绝转换。需用固定归档版退出旧保护，再检查，不能靠删除配置字段绕过。
2. 如仍有旧镜像机在运行，先核实已有账号和任务。通过 **4 官方账号与槽位** 设置官方账号，避免新旧任务同时运行。
3. 上传新版 manager，执行 `--migrate-retired-state` 清理旧任务和活动状态。此操作保留转发，不重新应用 nftables。
4. 更新设备上的官方客户端，在 **5 自动上报** 检查任务状态、间隔及停用选择。
5. 更新手机模块及配置，确认只留下官方操作和状态组件。不要同时启用内置与独立 Stash override。

### 客户端更新范围

已完成切换的设备按[更新已安装的 Beacon](#更新已安装的-beacon)操作。仍使用旧安装的设备需要先自行核对并停用原任务，在 Beacon 中配置官方账号，防止两套任务重复运行。

OpenWrt APK 由包管理器保留 UCI 配置。安装时收紧配置文件权限并按已保存的总开关恢复服务，只启动 `official` 实例。安装不复制配置、不删除字段。Egern 和 Stash 沿用本机存储，首次运行不生成迁移快照。清空 Token 后保留停用记录，同步参数不能重新启用已清空的账号。

## 官方上报与界面

### API 与限频

OpenWrt 在 **PO0 防火墙 → 目标与上报** 里逐行填写账号、选择“上报通道”。每行只填一个 Token 和对应的服务编号。可直接粘贴加速或控制台链接，后者能提取服务编号。WAN 和槽位在下方单独绑定。保存并应用后可先点“查询白名单”，这一步只读取状态。结果区显示本次请求实际选用的通道。两个加速 IP 和控制台都要从指定的真实出口直连。

Egern、Stash 和三端脚本的多账号列表均支持混用空格、制表符、换行、英文逗号和英文分号。使用中文逗号或分号时会提示修改，原配置保持不变。切换通道不必重填 Token。

- Egern 在模块中选择“上报通道”，全部账号立即生效。服务编号列表与账号使用相同的分隔方式，填写顺序见 [Egern 账号与服务编号](../nftables/clients/egern/README.md#账号与服务编号)。
- [Stash](../nftables/clients/stash/README.md) 在本机设置页逐个账号选择通道，服务编号填在对应账号旁，再点“保存通道”。
- Linux、macOS 和 Windows 打开 **4 官方账号与槽位 → 3 选择上报通道**，多账号时先选账号。选择 Cloudflare 时缺少服务编号会提示输入。第 5 项可修改当前账号的编号。要清空编号，请先切到其他通道，再输入 `-`。

| 上报通道 | 行为 |
| --- | --- |
| 自动（默认） | 优先 `43.142.1.200`，连接失败、超时或 HTTP 502、503、504 时尝试 `124.221.69.228`。已填服务编号且两个加速入口均临时不可用时，再经 Cloudflare 查询。此时自动槽位可添加，固定槽位只查不写 |
| `43.142.1.200` | 仅使用此加速入口 |
| `124.221.69.228` | 仅使用此过渡期加速入口 |
| Cloudflare | 仅用 `console.po0.io`。用 `action=status` 查询，必要时才调用 `action=add` 并重新查询 |

手机和桌面脚本的账号可填 `Token` 或 `Token@0`，`@0` 表示第一个槽位，省略槽位则自动分配。Egern 和 Stash 可在末尾加 `|名称`。服务编号取同一实例控制台链接的 `serviceId`，手选 Cloudflare 时必填，其他通道可留空。只在本机填写凭据，不要把完整链接放进日志、公开配置或命令行。

**固定槽位建议保留自动或国内加速。** 控制台只读查询能够返回槽位。手选 Cloudflare 并绑定固定槽位时，客户端会在需要写入时带上 `&slot=N` 并核对回读结果。服务器是否按该参数写入尚未实测，忽略参数可能改变其他记录。回读只能发现偏差，无法自动撤销写入。

写入沿用查询成功的入口。控制台的 `action=add` 即使用 GET 访问也会改变白名单。客户端拒绝跟随重定向，写入失败时不跨通道重放。查询无有效结果时停止并提示核对。

每个客户端在最近 600 秒内最多发起 10 次添加，所有目标和入口共用本机计数。为防止超时后重复写入，发出前就计数。查询不消耗添加次数，手动强制也受限。收到 HTTP 429 后暂停请求至少 600 秒，更长的 `Retry-After` 秒数优先。不同设备独立计数，家庭已有网关负责上报时，手机可跳过家庭 Wi-Fi。

### OpenWrt 插件升级

从 `2026.12.17-r2` 起，进入 **PO0 防火墙 → 插件升级**，先保存设置，再点“检查更新”。确认版本后在 15 分钟内点“确认升级”。页面只会在点击时联网检查或发起安装。升级期间请勿断电，完成后刷新页面。未提供升级页的旧版需先按[下载与构建](#下载与构建)安装一次带此功能的正式 APK。

仅支持使用 apk 的 OpenWrt。插件从 VPS-Toolkit 最近 100 个 GitHub Release 中选择版本更高且包含本包的正式发行，跳过脚本包和预发布版。若无法访问 GitHub、文件摘要缺失或安装预检包含其他软件包，升级会停止。安装前在路由器的 `/var/run/po0-outbound-ip-report/update/config.before` 暂存受限配置副本，重启会丢失，请另行保留常规备份。若安装或回读失败，先核对已安装版本和服务状态，再决定是否按原版本恢复。

### 账号与调度

Windows、macOS、Linux/OpenWrt 单文件上报器的手动终端结果按账号展示完整 IP / 网段和容量，当前出口行以绿色和符号突出。编号完整时按实际额度列出所有槽位与空位；接口缺少部分编号时列出全部真实记录，以“未编号”标注，不再重复展开无法确认的位置，也不将其视为空闲。固定槽位与实际命中分别显示；占满但已命中仍为已放行。窄窗口逐条换行，多个账号连续展示。

Linux 和 macOS 用 `--menu`，Windows 用 `-Menu` 打开 **Beacon**。首页显示账号数量、上次检查结果、自动上报和计划任务状态。暂停自动上报后，可在 **5** 查看保留的定期间隔。**自动开关已启用时也要看计划任务是否已安装。** 进入菜单时，未配置账号默认选中 **4**，已有账号默认选中 **3**。打开首页、移动选项和刷新本机摘要都不会发起官方请求。

| 分组 | 入口 | 用途 |
| --- | --- | --- |
| 日常 | 1 立即上报 | 先检查当前出口，按需放行。命中 Wi-Fi 跳过列表时可确认强制上报一次 |
| | 2 查询白名单（只读） | 向官方查询并更新本机记录，保留原上报截止时间 |
| | 3 最近上报结果 | 离线查看上次槽位表、检查时间和上报日志。按 **1** 可确认清空日志，回车默认返回主菜单 |
| 设置 | 4 官方账号与槽位 | 编辑 Token 与槽位、设置名称、[选择上报通道](#api-与限频)或清除账号 |
| | 5 自动上报 | 安装或更新计划任务、暂停或恢复、设置定期间隔、查看定时任务和网络监听状态、删除任务 |
| | 6 网络与 Wi-Fi | 编辑 Wi-Fi 跳过列表，回车保留，输入 `-` 清空。第二项在 Linux 和 macOS 设置网络变化触发，在 Windows 设置 IPv4 探测地址 |
| 客户端 | 7 查看本机配置 | 会显示完整 Token，请勿分享屏幕或截图 |
| | 8 维护与诊断 | **1** 更新客户端，**2** 查看文件位置，**3** 卸载。macOS 另有 **4** 诊断 Wi-Fi 定位权限和 **5** 删除定位辅助程序 |

在 Linux 和 macOS 上，**5 → 1** 直接按已保存的设置安装或更新任务。**5 → 3** 关闭定期上报时会保留间隔。**6 → 2** 单独开关网络变化触发，原有 IPv4 探测参数仍保存在配置中，官方上报通过官方接口核对出口。修改开关不会自动安装定时任务。用 **5 → 4** 检查定时任务和网络监听是否就绪。macOS 还可在 **5 → 6** 开关上报成功或失败时的系统通知。

两端在 **4 → 1** 输入 `-` 和选择 **4 → 4** 都要确认清除全部账号，默认取消。命令行 `--clear-official-tokens` 直接清除账号、名称和通道设置，停用自动上报，不发起上报。只想临时停用时选 **5 → 2**，即可保留账号。

用 **↑ / ↓** 或 **K / J** 移动，按 **Enter** 确认。也可输入编号后按 **Enter**。**Backspace** 可修改编号，**Esc** 取消输入。**M** 刷新当前页，**Q**、未输入编号时的 **Esc** 或 **0 + Enter** 返回上一级，在首页退出。执行操作后按回车回到菜单，保留刚才的选择。

支持虚拟终端颜色的 Windows 控制台、支持 UTF-8 和 256 色或真彩色的 Linux 与 macOS 终端会显示渐变字标、选中条和快捷键。窗口至少 78 列时显示大字标，主菜单至少 54 列时显示两列。窄屏保留只读和 Token 提醒。设置 `NO_COLOR` 可关闭颜色，窗口小于 34 列或 20 行时使用数字菜单。

**3 → 1** 只清空当前官方上报日志，保留上次检查结果、账号、上报周期和请求限额记录。**5 → 4** 只查看任务状态。命令行也可独立执行这些操作。

| 操作 | Windows | Linux / macOS |
| --- | --- | --- |
| 查看上报日志摘要 | `-ShowLog` | `--show-log` |
| 清空上报日志，默认取消 | `-ClearLog` | `--clear-log` |
| 查看计划任务状态 | `-ScheduleStatus` | `--schedule-status` |

检查时间采用设备本地时间。命令行可用 `--force-report` / `-ForceReport` 强制上报一次。成功结果集中展示一次，日志保留运行摘要。

手动终端支持状态颜色和符号；设置 `NO_COLOR` 可关闭颜色。标题和分组用粗体区分，标签、说明和版本号使用终端默认前景色，不用暗灰色，深色与浅色背景都清晰可读；状态值按含义着色：绿色为已放行/已启用，黄色为提示、未放行或已暂停，红色为失败。重定向、后台任务及日志使用纯文本，不输出表格装饰或控制码；终端不支持 Unicode 时使用 ASCII 标记。无需额外安装界面库。

官方账号默认 5 个槽位，扩容后最多 10 个；以接口返回的实际额度为准，保留旧版 1～4 个额度响应兼容。固定槽位支持 `@0`～`@9`（界面 1～10），超出当前账号额度会报错且不写入，不自动换槽位。始终先 GET。缺失或指定槽位不匹配时才 POST；查询入口只读。Egern 和 Stash 的同 `/24` 网段可共用已占槽位，HTTP 403 后只复查一次，不重复写入。名称仅用于显示，不改变账号和槽位。

定期上报默认 600 秒，可调整或关闭；停用定期保留原间隔，网络触发单独设置。支持 SSID 读取的设备使用本机跳过规则，读取失败继续；强制操作只绕过本机条件。SSID 不随官方请求上传。Stash 5 在网络变化时触发核对，定时任务到期时查询官方接口；Stash 5 在本机读取网络类型和 SSID，跳过名单同时适用于切网、定时和普通手动上报。

Egern、Stash 的按网络选择默认关闭。启用后原目标用于蜂窝，Wi-Fi 使用另填列表，用户保存的槽位不变。Egern 小组件按尺寸显示官方账号、槽位、占用和当前 IP。Stash 的「第三方服务」显示本机白名单摘要，点开可查看各账号的槽位、占用及官方出口。

主 OpenWrt 使用 mwan3 选择 WAN，旁路 OpenWrt 使用本机专用源地址并保留上游 WAN-only 分流。地址缺失或指定 WAN 故障不回退。其它客户端保持现有官方请求网络行为。Token 只在受保护的配置和主动打开的本机编辑页中出现，不进入日志、通知、运行状态或命令参数。

OpenWrt LuCI 的“目标”决定整体顺序，“WAN 与槽位”按目标分组，同一目标内可拖动或用上下箭头调整 WAN。排序不改变目标身份、Token、WAN 或槽位；保存后状态区立即按新顺序展示已有结果，尚未查询的新配置显示“未知”。

“保存并应用配置”一次保存所有页签、总开关和顺序，不主动查询或上报。新启动或因间隔变化重启的定期任务先等待一个周期；已经运行且未重启的任务保留原计划，网络变化触发仍独立生效。“立即上报”“强制上报”和“查询白名单”使用已保存配置，不代替保存；“最近结果”只读缓存。

## 备份与恢复

manager 备份只含转发配置和规则。导入旧 v2 备份时忽略旧更新地址与密钥，保留本机下载设置。恢复后须另行应用规则。

旧版 `archive/po0-full-20260907.1` 已下架。持有归档副本时，先校验 `checksums.txt`，按 `RESTORE.md` 恢复到单独目录核对。私有配置和凭据须单独保管，不能写入公开资产。

实现边界见 [技术说明](po0-relay-technical.md)，变更记录见 [CHANGELOG](CHANGELOG.md)。
