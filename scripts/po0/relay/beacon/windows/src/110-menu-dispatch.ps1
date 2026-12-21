function Pause-Menu {
    Read-Host "按回车返回菜单" | Out-Null
}

# Alternate screens have no scrollback. Collect only display writes, leaving
# interactive questions live and releasing the report lock before any paging.
function Show-Po0MenuView {
    param([scriptblock]$Action, [int]$FooterRows = 2)
    Start-Po0Menu
    if (-not $script:Po0MenuScreenActive -or -not (Get-Po0MenuHeight)) { & $Action; return }
    $writes = [Collections.Generic.List[object]]::new()
    $script:Po0MenuOutput = $writes
    try { & $Action }
    finally {
        $script:Po0MenuOutput = $null
        foreach ($write in $writes) {
            if ([Console]::CursorLeft -eq 0 -and [Console]::CursorTop -ge ([Console]::WindowHeight - $FooterRows)) {
                Read-Host '按回车查看下一页' | Out-Null
                Start-Po0Menu
            }
            Write-Po0UiText @write
        }
    }
}

function Show-RecentReportResults {
    $focus = 0
    while ($true) {
        Show-Po0MenuView -FooterRows 6 -Action {
            Write-Title 'Beacon / 最近上报结果'
            Show-Po0FirewallCached
            Write-PanelSection '近期运行记录'
            Show-SelfReportLogTail -Path (Get-ChannelLogPath official)
        }
        $choice = Read-Po0Menu ([ref]$focus) '返回主菜单' @(
            '日志|清空上报日志|保留最近一次检查结果'
        )
        if ($choice -eq 'm') { continue }
        if ($choice -notin @('0','1','')) { Write-Host '无效选择：请输入 0-1。'; Pause-Menu; $focus=0; continue }
        if ($choice -eq '1') {
            try { Clear-BeaconReportLog } catch { Write-Warning $_.Exception.Message }
            Pause-Menu
        }
        return
    }
}

function Show-ClientOverview {
    param($Snapshot)
    $height = Get-Po0MenuHeight
    $width = Get-Po0DisplayWidth
    $wide = $height -gt 0 -and $width -ge 78
    $room = if ($wide) { $width - 38 } else { $width }
    # Match the compact dashboard on large terminals. Item 3 keeps the full timestamp.
    if ($height) { $room = [Math]::Min(42, $room) }
    $palette = if ($wide) { Get-BeaconPalette }
    $logo = if ($palette) {
        # 38 display cells, including the margins. Each glyph has its own ink.
        $ink = @(86,80,81,75,111,105) | ForEach-Object { '{0}[38;5;{1}m' -f [char]27, $_ }
        @(
            ''
            ('  {0}██▀▀█▄' -f $ink) + (' ' * 30)
            ('  {0}██▄▄█▀ {1}▄█▀█▄  {2}▀▀█▄ {3}▄█▀▀ {4}▄█▀█▄ {5}██▀█▄ ' -f $ink)
            ('  {0}██  ██ {1}██▀▀▀ {2}▄█▀██ {3}██   {4}██ ██ {5}██ ██ ' -f $ink)
            ('  {0}██▄▄█▀ {1}▀█▄▄▄ {2}▀█▄██ {3}▀█▄▄ {4}▀█▄█▀ {5}██ ██ ' -f $ink)
        )
    } else {
        @(
            '   ____'
            '  | __ )  ___  __ _  ___ ___  _ __'
            '  |  _ \ / _ \/ _` |/ __/ _ \| ''_ \'
            '  | |_) |  __/ (_| | (_| (_) | | | |'
            '  |____/ \___|\__,_|\___\___/|_| |_|'
        )
    }
    try { $count = @(Get-Po0FirewallTokenItems).Count } catch { $count = -1 }
    $task = (Get-ScheduledReporterSummary official -Snapshot $Snapshot) -replace '；周期 .*$', ''
    if ($task -eq '未安装' -and $count -gt 0) { $task += ' · 选 5 设置' }
    $taskTone = Get-Po0StatusTone $task
    if ($taskTone -eq 'ok') { $taskTone = 'plain' }
    $auto = '已停用'
    if ($script:OfficialAutoEnabled) {
        $period = if ($script:OfficialTimerEnabled) { Get-ChannelPeriodicLabel official } else { '定时关闭' }
        $auto = if ((Get-Po0CellWidth $period) + 22 -lt $room) { "已启用  $period" } else { $period }
    }
    $autoTone = if ($script:OfficialAutoEnabled) { 'plain' } else { 'warn' }
    Start-Po0Menu
    if ($height -ge 22) { Write-Po0UiText '' }
    if ($wide -and -not $palette) { Write-Po0UiText $logo[0] Cyan -Bold }
    for ($line = 1; $line -le 4; $line++) {
        if ($palette) {
            Write-Po0UiText ($logo[$line] + $palette.Reset) -NoNewline
        } elseif ($wide) { Write-Po0UiText $logo[$line].PadRight(38) Cyan -Bold -NoNewline }
        switch ($line) {
            1 {
                if (-not $wide) { Write-Po0UiText '  Beacon ' Cyan -NoNewline }
                Write-Po0UiText '  PO0 防火墙' -Bold -NoNewline
                if ($wide -or $width -ge 48) { Write-Po0UiText '   Windows' -Dim -NoNewline }
                if ($count -gt 0) { Write-Po0UiText "   $count 个账号" }
                elseif ($count -lt 0) { Write-Po0UiText '   配置无效' Red }
                else { Write-Po0UiText '   未配置' Yellow }
            }
            2 {
                if ($count -gt 0) { Show-Po0FirewallCached -Summary -Width $room }
                else { Write-PanelStatusRow '官方账号' '选 4 添加或检查账号' warn }
            }
            3 { Write-PanelStatusRow '自动上报' $auto $autoTone }
            4 { Write-PanelStatusRow '计划任务' $task $taskTone }
        }
    }
    if (-not $height) { Write-PanelRow '客户端版本' $ScriptVersion }
}

function Set-ChannelNamesInteractive {
    param([ValidateSet('official')][string]$Channel)
        $items = @(Get-Po0FirewallTokenItems)
        if ($items.Count -eq 0) { throw "请先在「官方账号与槽位」中保存 Token，再设置账号名称。" }
        $names = @()
        for ($index = 1; $index -le $items.Count; $index++) {
            $name = Read-Default "账号 $index 名称（仅本机显示；- 恢复默认）" (Get-OfficialAccountName $index)
            if ($name -match '[;；\r\n]') { throw "单个名称不能包含分号或换行。" }
            if ($name -eq '-') { $name = '' }
            $names += $name
        }
        $script:Po0FirewallNames = $names -join ';'
    Save-ClientConfig
    Write-Host '账号名称已保存。'
}

function Invoke-ChannelInteractive {
    param([ValidateSet('all', 'official')][string]$Channel)
    $oldOfficial = $script:Po0FirewallOfficialOnly
    $oldScheduled = $script:Po0FirewallScheduledRun
    $oldLogPath = $script:LogPath
    try {
        if ($Channel -ne 'all') { $script:LogPath = Get-ChannelLogPath $Channel }
        $script:Po0FirewallOfficialOnly = $Channel -eq 'official'
        $script:Po0FirewallScheduledRun = $false
        if ($Channel -eq 'official' -and -not (Test-Po0FirewallConfigured)) { throw '尚未保存官方账号，请先在「官方账号与槽位」中保存 Token。' }
        if (-not (Test-ClientConfigComplete)) { throw '本机配置不完整，请先检查「官方账号与槽位」。' }
        Invoke-SelfReport -PromptForForceOnSkip
    } catch {
        Write-SelfReportLogLine 'ERROR' '手动上报未完成。'
        throw
    } finally {
        $script:LogPath = $oldLogPath
        $script:Po0FirewallOfficialOnly = $oldOfficial
        $script:Po0FirewallScheduledRun = $oldScheduled
    }
}

function Invoke-OfficialAccountMenu {
    $focus = 1
    while ($true) {
        Start-Po0Menu
        Write-Title 'Beacon / 官方账号与槽位'
        Write-PanelStatusRow '配置状态' $(if (Test-ChannelConfigured official) { '已配置' } else { '未配置' })
        Show-OfficialTargetNames
        $choice = Read-Po0Menu ([ref]$focus) '返回主菜单' @(
            '账号|编辑 Token 与槽位|添加账号或修改槽位'
            '|设置账号名称|仅在本机显示'
            '|选择上报通道|自动、指定 IP 或 Cloudflare'
            '移除|清除官方账号|清空全部账号，停用自动上报'
        )
        if ($choice -eq 'm') { continue }
        try {
            switch ($choice) {
                '1' { Set-OfficialConfigInteractive; Update-ChannelScheduleIfInstalled official }
                '2' { Set-ChannelNamesInteractive official }
                '3' { Select-OfficialApi }
                '4' { Clear-OfficialConfigInteractive; Update-ChannelScheduleIfInstalled official }
                '0' { return }
                default { throw '无效选择：请输入 0-4。' }
            }
        } catch { Write-Po0UiText $_.Exception.Message -Color Red }
        Pause-Menu
    }
}

function Invoke-AutomaticReportingMenu {
    $focus = 4
    while ($true) {
        Start-Po0Menu
        Write-Title 'Beacon / 自动上报'
        Write-PanelStatusRow '自动上报' (Get-ChannelAutoLabel official)
        Write-PanelStatusRow '定期上报' (Get-ChannelPeriodicLabel official)
        Write-PanelStatusRow '计划任务' (Get-ScheduledReporterSummary official)
        $choice = Read-Po0Menu ([ref]$focus) '返回主菜单' @(
            '计划|安装 / 更新计划任务|应用当前上报设置'
            '|暂停 / 恢复自动上报|手动上报仍可使用'
            '|定期上报开关与间隔|不影响网络变化触发'
            '管理|查看任务状态|定时任务与网络监听'
            '|删除计划任务|保留账号与设置'
        )
        if ($choice -eq 'm') { continue }
        try {
            switch ($choice) {
                '1' { Install-ScheduledReporterInteractive -Channel official }
                '2' { Toggle-ScheduledReporterPaused -Channel official }
                '3' { Set-ChannelPeriodicInteractive official }
                '4' { Show-ScheduledReporter -Channel official }
                '5' { if (Read-YesNoDefault '删除计划任务（账号与设置保留）' $false) { Remove-ScheduledReporter -Channel official; Save-ClientConfig } }
                '0' { return }
                default { Write-Host '无效选择：请输入 0-5。' }
            }
        } catch { Write-SelfReportIncomplete $_.Exception.Message }
        Pause-Menu
    }
}

function Set-CommonConfigInteractive {
    $focus = 1
    while ($true) {
        Start-Po0Menu
        Write-Title 'Beacon / 网络与 Wi-Fi'
        Write-PanelRow '跳过 Wi-Fi' $(if (@($script:SkipWifiSsids).Count) { $script:SkipWifiSsids -join ';' } else { '未设置' })
        Write-PanelRow 'IPv4 探测' $(if ($script:IpCheckUrl) { $script:IpCheckUrl } else { '默认' })
        $choice = Read-Po0Menu ([ref]$focus) '返回主菜单' @(
            '网络|Wi-Fi 跳过列表|命中时跳过，读取失败继续上报'
            '|IPv4 探测地址|设置首选地址与完整列表'
        )
        if ($choice -eq 'm') { continue }
        switch ($choice) {
            '1' { Read-WifiSsidPolicySetting; Save-ClientConfig }
            '2' { Set-IpProbeInteractive }
            '0' { return }
            default { Write-Host '无效选择：请输入 0-2。' }
        }
        Pause-Menu
    }
}

function Invoke-ClientMaintenanceMenu {
    $focus = 0
    while ($true) {
        Start-Po0Menu
        Write-Title 'Beacon / 维护与诊断' $ScriptVersion
        $choice = Read-Po0Menu ([ref]$focus) '返回主菜单' @(
            '客户端|更新客户端脚本|校验并安装新版'
            '|查看文件位置|脚本、配置与日志'
            '卸载|卸载客户端|移除脚本与计划任务'
        )
        if ($choice -eq 'm') { continue }
        switch ($choice) {
            '1' { Upgrade-SelfFromDownload -ReopenMenu }
            '2' {
                Write-PanelSection '文件位置'
                Write-PanelRow '当前脚本' $PSCommandPath
                Write-PanelRow '配置文件' $script:ConfigPath
                Write-PanelRow '上报日志' (Get-ChannelLogPath official)
            }
            '3' {
                if (Read-YesNoDefault '卸载客户端与自动上报计划' $false) {
                    $removeData = Read-YesNoDefault '同时删除本机配置和日志' $false
                    Uninstall-SelfReportClient -RemoveData:$removeData
                    $script:ClientMenuUninstalled = $true
                    Pause-Menu
                    return
                }
            }
            '0' { return }
            default { Write-Host '无效选择：请输入 0-3。' }
        }
        Pause-Menu
    }
}

function Invoke-InteractiveMenu {
    param($Snapshot)
    try { Invoke-Po0MenuLoop -Snapshot $Snapshot }
    finally { Exit-Po0MenuScreen }
}

function Invoke-Po0MenuLoop {
    param($Snapshot)
    $script:ClientMenuUninstalled = $false
    $focus = if ($script:Po0FirewallTokens) { 3 } else { 4 }
    $refresh = $false
    while ($true) {
        if ($Snapshot -and ($refresh -or ([DateTime]::UtcNow - $Snapshot.ReadAt).TotalSeconds -ge 10)) {
            $Snapshot = Get-BeaconTaskSnapshot
        }
        Show-ClientOverview -Snapshot $Snapshot
        $choice = Read-Po0Menu ([ref]$focus) '退出' @(
            '日常|立即上报|检查出口，按需放行'
            '|查询白名单|只读查询官方记录'
            '|最近上报结果|本地槽位与日志'
            '设置|官方账号与槽位|Token、名称和通道'
            '|自动上报|间隔与计划任务'
            '|网络与 Wi-Fi|跳过列表与 IPv4 探测'
            '客户端|查看本机配置|含完整 Token，请勿分享'
            '|维护与诊断|更新、清理与卸载'
        )
        $refresh = $choice -notin @('1','2','3','7')
        try {
            switch ($choice) {
                '1' { Show-Po0MenuView { Invoke-ChannelInteractive official }; Pause-Menu }
                '2' { Show-Po0MenuView { Show-OfficialStatusInteractive }; Pause-Menu }
                '3' { Show-RecentReportResults }
                '4' { Invoke-OfficialAccountMenu }
                '5' { Invoke-AutomaticReportingMenu }
                '6' { Set-CommonConfigInteractive }
                '7' { Show-Po0MenuView { Show-ClientConfig }; Pause-Menu }
                '8' { Invoke-ClientMaintenanceMenu; if ($script:ClientMenuUninstalled) { return } }
                '0' { return }
                'm' {}
                default { Write-Host '无效选择：请输入 0-8。'; Pause-Menu }
            }
        } catch { Write-SelfReportIncomplete $_.Exception.Message; Pause-Menu }
    }
}
