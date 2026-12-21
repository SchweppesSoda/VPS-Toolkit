# Local controls and scheduler entries are independent for each channel.
$script:OfficialIntervalSeconds = $OfficialIntervalSeconds
$script:OfficialTimerEnabled = $true
$script:OfficialNetworkEnabled = $true
$script:OfficialAutoEnabled = $true
$script:Po0FirewallNames = ""
$script:Po0FirewallRoutes = ""
$script:Po0ApiLabels = @{auto='自动'; new='43.142.1.200'; old='124.221.69.228'; cf='Cloudflare'}

function Get-OfficialApiRoute {
    param([int]$Index)
    $entries = $script:Po0FirewallRoutes.Split(',')
    $value = if ($Index -ge 0 -and $Index -lt $entries.Length -and $entries[$Index]) { $entries[$Index] } else { 'auto' }
    if ($value -cnotmatch '^(auto|new|old|cf)(?::([1-9][0-9]{0,11}))?$' -or $value -eq 'cf') {
        throw '请重新选择上报通道并核对服务编号。'
    }
    return $value
}

function Select-OfficialApi {
    $items = @(Get-Po0FirewallTokenItems)
    if (!$items.Count) { throw '请先保存官方账号。' }
    $selected = 1
    if ($items.Count -gt 1) {
        $number = Read-Host "选择账号 [1-$($items.Count)，0 返回]"
        if ($number -eq '0') { return }
        if ($number -notmatch '^[1-9][0-9]?$' -or [int]$number -gt $items.Count) { throw '无效账号编号。' }
        $selected = [int]$number
    }
    $routes = @(for ($i = 0; $i -lt $items.Count; $i++) { Get-OfficialApiRoute $i })
    $channel, $serviceId = $routes[$selected - 1].Split(':')
    $focus = 0
    do {
        Start-Po0Menu
        Write-PanelSection "$(Get-OfficialAccountName $selected) · $($script:Po0ApiLabels[$channel])"
        Write-PanelNote '自动按顺序尝试两个 IP。填入服务编号后，两者都不可用时可通过 Cloudflare 查询。'
        Write-PanelNote '固定槽位建议选自动。自动切到 Cloudflare 时只查询，手选 Cloudflare 写入时可能覆盖其他槽位。'
        $choice = Read-Po0Menu ([ref]$focus) '返回' @(
            "上报通道|$($script:Po0ApiLabels.auto)|按顺序尝试可用入口"
            "|$($script:Po0ApiLabels.new)|仅用此加速入口"
            "|$($script:Po0ApiLabels.old)|仅用此加速入口"
            "|$($script:Po0ApiLabels.cf)|使用控制台服务编号"
            '账号设置|设置 Cloudflare 服务编号|修改或清空当前编号'
        )
    } while ($choice -eq 'm')
    switch ($choice) {
        '0' { return }
        '1' { $channel = 'auto' }
        '2' { $channel = 'new' }
        '3' { $channel = 'old' }
        '4' { $channel = 'cf' }
        '5' {}
        default { throw '无效选择：请输入 0-5。' }
    }
    if ($choice -eq '5' -or ($channel -eq 'cf' -and !$serviceId)) {
        $serviceId = Read-Default '填写该账号控制台链接中的 serviceId（输入 - 清空）' ([string]$serviceId)
        if ($serviceId -eq '-') { $serviceId = '' }
        if ($serviceId -and $serviceId -notmatch '^[1-9][0-9]{0,11}$') { throw '服务编号应为 1 至 12 位正整数。' }
        if ($channel -eq 'cf' -and !$serviceId) { throw 'Cloudflare 需要服务编号。若要清空编号，请先切换通道。' }
    }
    $routes[$selected - 1] = if ($serviceId) { $channel + ':' + $serviceId } else { $channel }
    $previous = $script:Po0FirewallRoutes
    $script:Po0FirewallRoutes = $routes -join ','
    try { Save-ClientConfig } catch { $script:Po0FirewallRoutes = $previous; throw }
    Write-Host "上报设置已保存 · $(Get-OfficialAccountName $selected) · $($script:Po0ApiLabels[$channel])。本次未上报。"
}

function Get-ChannelAutoLabel {
    param([ValidateSet("official")][string]$Channel)
    $enabled = $script:OfficialAutoEnabled
    if ($enabled) { return "已启用" }
    return "已停用（保留配置）"
}

function Get-OfficialAccountName {
    param([int]$Index)
    $names = @(([string]$script:Po0FirewallNames) -split '[;；\r\n]')
    if ($Index -gt 0 -and $Index -le $names.Count -and $names[$Index - 1].Trim()) { return $names[$Index - 1].Trim() }
    return "官方账号 $Index"
}

function Show-OfficialTargetNames {
    try { $count = @(Get-Po0FirewallTokenItems).Count } catch { return }
    for ($index = 1; $index -le $count; $index++) {
        $channel = (Get-OfficialApiRoute ($index - 1)).Split(':')[0]
        Write-PanelRow "账号 $index" "$(Get-OfficialAccountName $index) · $($script:Po0ApiLabels[$channel])"
    }
}

function Update-ChannelScheduleIfInstalled {
    param([ValidateSet('all','official')][string]$Channel='all')
    Sync-ScheduledReporterTasks -Mode refresh -Channel $Channel | Out-Null
}
function Test-ChannelAutoPaused {
    param([string]$Channel)
    $enabled = $script:OfficialAutoEnabled
    return [bool]($script:SchedulePaused -or -not $enabled)
}

function Sync-OfficialAccountNames {
    param([AllowEmptyString()][string]$PreviousTokens)
    $oldNames = @(([string]$script:Po0FirewallNames) -split '[;；\r\n]')
    $oldItems = @($PreviousTokens -split '[,; \t\r\n]+' | Where-Object { $_ })
    $mapped = [System.Collections.Generic.Dictionary[string,int]]::new([System.StringComparer]::Ordinal)
    for ($i = 0; $i -lt $oldItems.Count; $i++) { $mapped[$oldItems[$i].Split("@")[0]] = $i }
    $newNames = @()
    $routes = @()
    foreach ($item in @(Get-Po0FirewallTokenItems)) {
        $index = if ($mapped.ContainsKey($item.Token)) { $mapped[$item.Token] } else { -1 }
        $newNames += $(if ($index -ge 0 -and $index -lt $oldNames.Count) { $oldNames[$index] } else { '' })
        $routes += Get-OfficialApiRoute $index
    }
    $script:Po0FirewallRoutes = $routes -join ','
    $script:Po0FirewallNames = $newNames -join ';'
}


function Get-ChannelIntervalLabel {
    param([string]$Channel)
    $enabled = $script:OfficialTimerEnabled
    return "$(Get-ChannelIntervalSeconds $Channel) 秒" + $(if ($enabled) { '' } else { '（暂不使用）' })
}

function Get-ChannelPeriodicLabel {
    param([string]$Channel = 'official')
    $interval = Format-Po0Duration (Get-ChannelIntervalSeconds $Channel)
    if ($script:OfficialTimerEnabled) { return "每 $interval" }
    return "已关闭（保留间隔 $interval）"
}

function Set-ChannelPeriodicInteractive {
    param([ValidateSet('official')][string]$Channel)
    $enabled = $script:OfficialTimerEnabled
    $nextEnabled = Read-YesNoDefault '启用定期上报（关闭保留网络变化触发和原间隔）' $enabled
    $maximum = 86400
    $value = Read-Default "上报间隔（秒，60..$maximum，60 的倍数；定期关闭时暂不使用）" ([string](Get-ChannelIntervalSeconds $Channel))
    $seconds = 0
    if (-not [int]::TryParse($value,[ref]$seconds) -or $seconds -lt 60 -or $seconds -gt $maximum -or $seconds % 60) { throw '无效上报间隔。' }
    $script:OfficialTimerEnabled = $nextEnabled; $script:OfficialIntervalSeconds = $seconds
    Save-ClientConfig
    Update-ChannelScheduleIfInstalled $Channel
}

function Show-ChannelConfig {
    param([string]$Channel = 'official')
    Write-PanelSection '官方账号'
    Show-OfficialTargetNames
    Write-PanelRow 'Token / 槽位' $(if ($script:Po0FirewallTokens) { $script:Po0FirewallTokens } else { '未配置' })
    Write-PanelSection '自动上报'
    Write-PanelStatusRow '自动上报' (Get-ChannelAutoLabel official)
    Write-PanelStatusRow '定期上报' (Get-ChannelPeriodicLabel official)
}
