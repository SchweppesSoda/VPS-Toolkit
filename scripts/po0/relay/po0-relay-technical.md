# PO0 精简版实现边界

转发管理器与官方上报分开维护。完整旧实现的归档标识为 `archive/po0-full-20260907.1`。

## 转发管理器

配置仍在 `/etc/nftables.d/`：`po0-relay.env`、`po0-relay.rules`、`po0-relay.conf`。

规则模型、转发端口检查、SNAT、MSS、BBR、诊断及交互 helper 保留。渲染只写 `po0_relay_nat` 和可选 `po0_relay_mangle`，不创建来源集合或 input chain，不执行 `flush ruleset`。删除旧托管表与创建新表合成一个 batch，先 `nft -c`，正式阶段只调用一次 `nft -f`。主配置只追加托管 include。

迁移 guard 同时检查旧开关、持久化 nft 文件与运行中的托管 NAT 表。保护仍启用时停止，不把有过滤的转发静默变成无限制转发。迁移先压缩备份，再移除已识别的旧 crontab 块/学习服务，并把退役状态移入 `backups/retired-state/`；保留转发文件，不应用 nftables。

新版备份采用 `po0-relay-backup-v2`；恢复在解包前限制成员路径和普通文件类型，再检查保护状态。恢复只落盘，后续应用是独立动作。旧完整备份在归档版中恢复。

## 指定版本更新

下载设置独立保存。转发备份跳过下载设置，旧 v2 的配对文件和更新地址只做兼容过滤。

节点模式按标签只选一个原生 SS 或 VLESS ENC 出站，先经 Xray 配置检查。更新时重新读取受限文件，以标准输入启动只含该出站的临时 Xray，确认本机回环监听属于该进程，完成或失败后停止它。已有代理模式把请求交给用户选择的本机入口，后续路由由该代理负责。

下载限定 VPS-Toolkit 的指定脚本或整包 tag。curl 禁用默认配置、强制使用所选入口，仅允许 HTTPS 和 HTTPS 重定向。校验表中须有唯一的 manager 摘要。检查 SHA-256、内嵌版本、脚本身份、变更说明与 `bash -n`，安装时先备份再同目录替换。摘要和脚本来自同一 Release，可信来源依赖 HTTPS 与发布仓库。

## 官方客户端

[入口与限频设置](README.md#api-与限频)与 Token 分开。Egern 从 `OFFICIAL_API_CHANNEL` 读取所有网络共用的实时选择，`PO0_FIREWALL_SERVICE_IDS` 随账号保存。Stash 本机设置页用同源 POST 写入 `/save-channel`，只传配置版本、通道和编号。Linux 与 macOS 使用 `PO0_FIREWALL_ROUTES`，Windows 使用 `Po0FirewallRoutes`。账号编辑时按 Token 身份重排通道和服务编号。OpenWrt 使用 `channel=auto|new|old|cf` 和可选的 `service_id`。控制台只接受固定 HTTPS 主机、十进制服务编号与经过校验的 Token。查询始终使用 `action=status`，缺失时才访问 `action=add` 并重新查询。固定槽位在加速入口使用 `?slot=N`，显式选控制台时使用 `&slot=N`，后者写入语义尚未实测。写入禁止跨入口重放。限频记录只含写入时间与冷却截止时间。

Linux、macOS 的清单与 OpenWrt APK 共用 [POSIX 请求实现](../../../packaging/openwrt/po0-outbound-ip-report/files/usr/libexec/po0-official-transport)。自动模式只读请求的退出码 75 表示从 `43.142.1.200` 切换到 `124.221.69.228`，76 表示尝试控制台。后续写入沿用选中的入口和 WAN。源地址模式使用探测 DNS 获取控制台真实 IPv4，拒绝 Fake-IP，保留主机名和证书校验。OpenWrt 的计数保存在运行目录，重启后从空窗口开始。

[插件升级程序](../../../packaging/openwrt/po0-outbound-ip-report/files/usr/libexec/po0-apk-upgrade)使用本地控制入口，LuCI 只传操作与已检查的发行标签。后台从受限目录运行临时脚本副本，避免升级覆盖运行文件。发行源固定为 `SchweppesSoda/VPS-Toolkit`，按 `apk version -t` 比较 APK 与整包标签。安装前重新核对标签、正式状态、当前版本与两份资产摘要，再对照 `checksums.txt` 中唯一的包摘要。信任基础是 GitHub HTTPS 与发布仓库，没有独立的软件包签名。校验成功后以 `--no-network --allow-untrusted` 预检本地包，只接受对应版本的单包升级。安装持有上报锁，保留配置副本，写入定时任务静默启动标记。完成后核对本机安装版本、配置摘要与原先运行的服务。结果保存在本机，不自动回滚。

六端接受整数 `limit` 1～10（官方账号默认 5、扩容最多 10，1～4 保留旧响应兼容），固定参数为 `@0`～`@9`。响应白名单条数不超过账号额度；非空槽位必须为整数、互不重复且小于该额度。GET 后先验证用户指定槽位是否在额度内，越界不写入、不自动改槽位。写入后仍按各端原命中规则确认。Egern 大组件最多五行并提示剩余数量，LuCI 不将扩容额度截成五个，未取得额度时显示占用未知。

[Beacon 源码](beacon/) 由 [Linux](../../../tools/po0/manifests/beacon-linux.txt)、[macOS](../../../tools/po0/manifests/beacon-macos.txt) 和 [Windows](../../../tools/po0/manifests/beacon-windows.txt) 清单组装。旧版更新器按固定附件名下载并检查脚本身份，发布沿用 `po0-outbound-ip-report*`。三端继续使用官方 GET-first 请求引擎及日志脱敏。只读状态不消耗定期 due，自动开关与凭据分开。保存使用临时文件替换。客户端不接管已退役的 Worker 任务。

[Unix 安装检查](beacon/beacon-install.sh)和 [Windows 安装检查](beacon/windows/src/075-beacon-installation.ps1)核对文件归属和脚本身份。当前更新器只使用 Beacon 路径。Windows 路径函数内的发布签名注释供已安装的更新器识别下载文件，不参与路径解析。三端只读当前配置或显式指定的配置，不再探测其他目录。

Linux、macOS 只更新当前配置对应的 `BEACON_OFFICIAL` 托管片段。macOS 使用 launchd 时沿用 `beacon.official` 和 `beacon.official.network`。Windows [任务检查](beacon/windows/src/076-beacon-task-names.ps1)核对根目录任务及其启动器，同名冲突时保留原状。网络监听以当前账户 SID 创建登录触发器。

macOS [Beacon Location Helper](beacon/macos/src/075-wifi-ssid-skip.sh) 使用固定 Bundle ID `fr.schweppes.po0.location-permission-helper`。主动请求授权时在临时目录编译应用，存在 codesign 时签名并验签，校验名称、标识、版本和可执行文件后安装。只删除当前目录内身份可确认且空闲的应用。后台探测不编译应用，无法读取时继续上报。

三端上报记录使用当前官方通道的日志。最近结果页只读本机缓存和日志摘要，清空日志须另行确认。任务状态页只检查定时和网络任务。查看和清空日志都不会向官方发起请求或重置检查记录。

Windows 首页复用一次查询中的任务状态，刷新或设置变更后重新查询。菜单绘制时合并输出，移动高亮只更新涉及的两行。Linux 和 macOS 使用 Bash 内建操作计算常用菜单文字的列宽，其余字符回退到已有的 Unicode 宽度计算。

OpenWrt APK 使用独立的 POSIX shell 官方 runner/request；不再打包通用 Linux 自建引擎。启动命令直接调用 UCI 适配器。APK 安装保留现有 UCI，检查文件类型并设置 0600 权限。procd/hotplug 只有官方实例，手动与查询仍可在自动总开关关闭时运行。真实 DNS 解析、WAN/源地址绑定、无故障回退、限长响应和互斥处理保持原有行为。

LuCI 使用 JSON 表单暂存增删、排序及各页签输入，唯一保存入口将全部受管字段提交到本包 UCI 并 reload。目标 section 顺序是分组依据，绑定按目标顺序及组内顺序持久化；状态按已保存的绑定投影缓存，新增结果携带 binding ID，旧缓存按目标/WAN/槽位兼容匹配，变更后的绑定不继承旧成功结果。保存只重排已有缓存，不调用状态查询或上报。

保存时 control 写入独立的 `.official.apply` 时间戳，再 reload。新启动的 timer 进程在该时刻加一个当前周期之后才开始检查 due；未重启的 timer 不读取此标记，继续原截止点。标记不伪造上报时间、不修改 `.timer.state`，也不阻止独立的 network/manual 动作。启动延迟结束后仍检查自动开关；普通开机及已有标记过期后的启动沿用原 due 逻辑。

Egern / Stash 保持 Token、槽位及按网络选择的本机保存契约。新活动状态只含官方字段，读写时不创建旧状态快照。旧动作返回退役结果；缓存 Tile 无副作用。Stash 原 provider 标识中的 `worker-v2` 只是脚本执行身份，继续保留以避免缓存绑定变化。

Egern SSID guard 覆盖所有普通上报入口，包括状态组件与 Widget 刷新；只允许非 Widget 的明确手动强制入口绕过。匹配前从当前模块参数读取跳过列表，使用 ctx.device.wifi.ssid；命中后不进入官方请求引擎，只保存本机跳过提示，官方结果和 due 保持不变。只读查询仍允许 GET，绝不 POST。

## 验证与发布

两种 checker 保持 manifest 全覆盖、编码/换行、精确资产清单、raw URL 策略、版本/tag、Egern/Stash 兼容副本、标准路径和 SSID/定位 helper 检查。专项回归覆盖官方请求错误/槽位/锁、调度、手机本机配置保留、APK UCI/服务/LuCI、nft 原子应用，以及自选出口、发布摘要与版本检查。测试不访问真实官方 API，不操作实际设备。

四个脚本与 APK 按组件 tag 独立发布，全部资产校验完成后公开。主线只使用 `main`；旧版恢复依赖单独保存的副本。
