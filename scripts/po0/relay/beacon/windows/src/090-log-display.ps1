
function Get-SelfReportLogDisplayKind {
    param([string]$Level)
    $normalized = ""
    if ($Level) { $normalized = $Level.Trim().ToUpperInvariant() }
    switch ($normalized) {
        "OK" { return "完成" }
        "ERROR" { return "失败" }
        "WARN" { return "警告" }
        "INFO" { return "信息" }
        "SKIP" { return "跳过" }
        "RESPONSE" { return "返回" }
        default {
            if ($normalized) { return $normalized }
            return "日志"
        }
    }
}

function Limit-SelfReportLogDisplayText {
    param(
        [string]$Text,
        [int]$MaxLength = 160
    )
    $value = ""
    if ($null -ne $Text) { $value = $Text.Trim() }
    if ($value.Length -le $MaxLength) { return $value }
    if ($MaxLength -le 3) { return $value.Substring(0, $MaxLength) }
    return ($value.Substring(0, $MaxLength - 3) + "...")
}

function Convert-SelfReportLogLineForDisplay {
    param([string]$Line)
    if (-not $Line) { return $null }
    $raw = $Line.Trim()
    if (-not $raw) { return $null }

    if ($raw -match '^\[(?<stamp>[^\]]+)\]\s+\[(?<level>[^\]]+)\]\s*(?<message>.*)$') {
        $stamp = $matches["stamp"].Trim()
        $level = $matches["level"].Trim()
        $normalizedLevel = $level.ToUpperInvariant()
        if ($normalizedLevel -notin @("OK", "ERROR", "WARN", "SKIP", "RESPONSE")) {
            return $null
        }
        $message = $matches["message"].Trim()
        $stampLabel = $stamp
        if ($stamp -match '^\d{4}-(\d{2}-\d{2})\s+(\d{2}:\d{2})') {
            $stampLabel = "$($matches[1]) $($matches[2])"
        }
        $kind = Get-SelfReportLogDisplayKind -Level $level
        $targetCount = 0
        $responseIp = ""
        $targetNames = @()
        $message = $message -replace '^PO0 防火墙 已完成：', ''
        $message = $message -replace '^PO0 防火墙 已跳过：', ''
        $message = $message -replace '^PO0 防火墙 未完成：', ''
        return [pscustomobject]@{
            Stamp = $stampLabel
            Kind = $kind
            Message = (Limit-SelfReportLogDisplayText -Text $message)
            Level = $normalizedLevel
            TargetCount = $targetCount
            ResponseIp = $responseIp
            TargetNames = $targetNames
        }
    }

    return [pscustomobject]@{
        Stamp = ""
        Kind = "日志"
        Message = (Limit-SelfReportLogDisplayText -Text $raw)
        Level = ""
        TargetCount = 0
        ResponseIp = ""
        TargetNames = @()
    }
}

function Merge-SelfReportResponseSummaries {
    param($Entries)
    return @($Entries | Where-Object { $_.Level -ne "RESPONSE" })
}

function Show-SelfReportLogTail {
    param(
        [string]$Path,
        [int]$Lines = 12
    )
    if (-not $Path) {
        Write-PanelRow "运行日志" "计划任务未配置日志；重新安装 / 更新定时上报后启用"
        return
    }
    Write-PanelRow "运行日志" $Path
    if (-not (Test-Path -LiteralPath $Path)) {
        Write-PanelRow "最近日志" "暂无；等待计划任务运行一次，或先手动立即上报一次"
        return
    }
    Assert-BeaconFile $Path
    if (Test-SamePath $Path $script:ConfigPath) { throw '日志路径与配置文件冲突。' }
    Write-PanelRow "最近结果" "最近 $Lines 行的摘要"
    $entries = @(Get-Content -LiteralPath $Path -Tail $Lines -ErrorAction SilentlyContinue | ForEach-Object {
        Convert-SelfReportLogLineForDisplay -Line $_
    } | Where-Object { $_ })
    if ($entries.Count -eq 0) {
        Write-PanelNote "(日志文件为空)"
        return
    }
    $entries = @(Merge-SelfReportResponseSummaries -Entries $entries)
    $previousStamp = ""
    foreach ($entry in $entries) {
        if ($entry.Stamp) {
            $stamp = $entry.Stamp
            if ($stamp -eq $previousStamp) {
                $stamp = "           "
            } else {
                $previousStamp = $entry.Stamp
            }
            Write-PanelNote ("{0}  {1}  {2}" -f $stamp, $entry.Kind, $entry.Message)
        } else {
            Write-PanelNote ("{0}  {1}" -f $entry.Kind, $entry.Message)
        }
    }
}

function Clear-BeaconReportLog {
    $path = Get-ChannelLogPath official
    if (-not (Test-Path -LiteralPath $path)) { Write-Host '暂无上报日志。'; return }
    Assert-BeaconFile $path
    $file = Get-Item -LiteralPath $path -Force -ErrorAction Stop
    if ((Test-SamePath $path $script:ConfigPath) -or $file.LinkType) { throw '日志路径与配置冲突或指向链接，已取消。' }
    $size = $file.Length
    $modified = $file.LastWriteTimeUtc
    if (-not $size) { Write-Host '上报日志已为空。'; return }
    Write-PanelRow '上报日志' $file.FullName
    if (-not (Read-YesNoDefault '清空这份日志？保留最近检查结果和计划任务' $false)) { Write-Host '已取消。'; return }
    Assert-BeaconFile $path
    $now = Get-Item -LiteralPath $path -Force -ErrorAction Stop
    if ($now.LinkType -or $now.Length -ne $size -or $now.LastWriteTimeUtc -ne $modified) {
        throw '上报日志已变化，请重新查看后再清空。'
    }
    $stream = [IO.File]::Open($now.FullName, [IO.FileMode]::Open, [IO.FileAccess]::Write, [IO.FileShare]::Read)
    try { $stream.SetLength(0) } finally { $stream.Dispose() }
    Write-Host '已清空上报日志。'
}
