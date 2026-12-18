function Test-IsAdmin {
    try {
        return ([Security.Principal.WindowsPrincipal] [Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    } catch {
        return $false
    }
}

$script:BeaconAdmin = $null

function Get-DefaultDataDir {
    if ($null -eq $script:BeaconAdmin) { $script:BeaconAdmin = Test-IsAdmin }
    if ($script:BeaconAdmin) {
        if ($env:ProgramData) { return (Join-Path $env:ProgramData "Beacon") }
    }
    if ($env:LOCALAPPDATA) { return (Join-Path $env:LOCALAPPDATA "Beacon") }
    if ($env:TEMP) { return (Join-Path $env:TEMP "Beacon") }
    return (Join-Path (Get-Location) "Beacon")
}

function Get-DefaultConfigPath {
    if ($script:ConfigPath) { return $script:ConfigPath }
    # Release signature: outbound-ip-report.json
    return (Join-Path (Get-DefaultDataDir) "beacon.json")
}

function Get-DefaultLogPath {
    if ($script:LogPath) { return $script:LogPath }
    # Release signature: po0-outbound-ip-report.log
    return (Join-Path (Get-DefaultDataDir) "beacon.log")
}

function Get-DefaultScriptPath {
    # Release signature: po0-outbound-ip-report.ps1
    return (Join-Path (Get-DefaultDataDir) "beacon.ps1")
}

function Get-DefaultTaskLauncherPath {
    # Release signature: po0-outbound-ip-report-task.vbs
    return (Join-Path (Get-DefaultDataDir) "beacon-task.vbs")
}

$script:ConfigPath = $ConfigPath
$script:ConfigPathExplicit = [bool]$ConfigPath
$script:ConfigPath = Get-DefaultConfigPath
$script:IpCheckUrl = $IpCheckUrl
$script:IpCheckUrls = @()
if ($env:PO0_OUTBOUND_IP_REPORT_IP_CHECK_URLS -and -not $PSBoundParameters.ContainsKey("IpCheckUrls")) {
    $script:IpCheckUrls = $env:PO0_OUTBOUND_IP_REPORT_IP_CHECK_URLS -split "\s*,\s*" | Where-Object { $_ }
} elseif ($env:IP_CHECK_URLS -and -not $PSBoundParameters.ContainsKey("IpCheckUrls")) {
    $script:IpCheckUrls = $env:IP_CHECK_URLS -split "\s*,\s*" | Where-Object { $_ }
} elseif ($IpCheckUrls) {
    $script:IpCheckUrls = @($IpCheckUrls)
}
$script:LogPath = $LogPath
$script:LogPathExplicit = [bool]$LogPath
$script:SchedulePaused = $false
$script:Notify = [bool]$Notify
$script:TaskNotify = [bool]$Notify

function Write-SelfReportLogLine {
    param(
        [string]$Level,
        [string]$Message
    )
    if (-not $script:LogPath) { return }
    try {
        $dir = Split-Path -Parent $script:LogPath
        if ($dir -and -not (Test-Path -LiteralPath $dir)) {
            New-Item -ItemType Directory -Path $dir -Force | Out-Null
        }
        $stamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss zzz"
        foreach ($line in (($Message -replace "`r", "") -split "`n")) {
            if ($line) {
                Add-Content -LiteralPath $script:LogPath -Encoding UTF8 -Value "[$stamp] [$Level] $line"
            }
        }
    } catch {}
}


function Write-SelfReportCompleted {
    param([string]$Message)
    if (-not $script:Po0UiRendered) { Write-Po0UiText "PO0 防火墙 已完成：$Message" -Color Green }
    Write-SelfReportLogLine "OK" "PO0 防火墙 已完成：$Message"
}

function Write-SelfReportIncomplete {
    param([string]$Message)
    [Console]::Error.WriteLine("PO0 防火墙 未完成：$Message")
    Write-SelfReportLogLine "ERROR" "PO0 防火墙 未完成：$Message"
}

function Show-WindowsSelfReportNotification {
    param(
        [string]$Title,
        [string]$Message,
        [ValidateSet("Info", "Error")]
        [string]$Kind = "Info"
    )
    if (-not $script:Notify) { return }
    try {
        Add-Type -AssemblyName System.Windows.Forms -ErrorAction Stop
        Add-Type -AssemblyName System.Drawing -ErrorAction Stop
        $notify = New-Object System.Windows.Forms.NotifyIcon
        if ($Kind -eq "Error") {
            $notify.Icon = [System.Drawing.SystemIcons]::Error
            $notify.BalloonTipIcon = [System.Windows.Forms.ToolTipIcon]::Error
        } else {
            $notify.Icon = [System.Drawing.SystemIcons]::Information
            $notify.BalloonTipIcon = [System.Windows.Forms.ToolTipIcon]::Info
        }
        if ($Message.Length -gt 240) {
            $Message = $Message.Substring(0, 237) + "..."
        }
        $notify.Text = "PO0 防火墙"
        $notify.BalloonTipTitle = $Title
        $notify.BalloonTipText = $Message
        $notify.Visible = $true
        $notify.ShowBalloonTip(8000)
        Start-Sleep -Seconds 6
    } catch {
        Write-SelfReportLogLine "WARN" "Windows 通知显示失败：$($_.Exception.Message)"
    } finally {
        if ($notify) {
            $notify.Dispose()
        }
    }
}
