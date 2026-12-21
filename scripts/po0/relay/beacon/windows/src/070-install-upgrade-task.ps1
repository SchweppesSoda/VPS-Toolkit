function Quote-TaskArg {
    param([string]$Value)
    if ($null -eq $Value) { return '""' }
    return '"' + ($Value -replace '"', '\"') + '"'
}

function ConvertTo-VbsStringLiteral {
    param([string]$Value)
    if ($null -eq $Value) { $Value = "" }
    return '"' + ($Value -replace '"', '""') + '"'
}

function Test-CommandLineSwitchPresent {
    param(
        [string]$CommandLine,
        [string]$SwitchName
    )
    if (-not $CommandLine -or -not $SwitchName) { return $false }
    $pattern = '(?i)(^|\s)-' + [regex]::Escape($SwitchName) + '($|\s)'
    return [regex]::IsMatch($CommandLine, $pattern)
}

function Get-CommandLineFileArgument {
    param([string]$CommandLine)
    if (-not $CommandLine) { return "" }
    if ($CommandLine -match '(?i)(^|\s)-File\s+"([^"]+)"') {
        return $matches[2]
    }
    if ($CommandLine -match '(?i)(^|\s)-File\s+(\S+)') {
        return $matches[2].Trim('"')
    }
    return ""
}

function Ensure-DefaultSelfReportScriptInstalled {
    $dest = Get-DefaultScriptPath
    if (Test-Path -LiteralPath $dest) { Assert-BeaconScriptDestination $dest; return $dest }

    $dir = Split-Path -Parent $dest
    if ($dir -and -not (Test-Path -LiteralPath $dir)) {
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
    }

    if ($PSCommandPath -and (Test-Path -LiteralPath $PSCommandPath)) {
        Copy-Item -LiteralPath $PSCommandPath -Destination $dest -Force
        return $dest
    }

    throw "找不到默认安装脚本：$dest。请先运行 -InstallTask 或 -UpgradeSelf。"
}

function Get-ScheduledReporterTaskArgumentList {
    param([string]$ScriptPath, [string]$Channel="official")
    $taskArgList = @(
        "-NoProfile",
        "-Sta",
        "-WindowStyle", "Hidden",
        "-NonInteractive",
        "-ExecutionPolicy", "Bypass",
        "-File", (Quote-TaskArg $ScriptPath),
        "-ConfigPath", (Quote-TaskArg $script:ConfigPath),
        "-LogPath", (Quote-TaskArg (Get-ChannelLogPath $Channel)),
        "-RunOnce",
        "-ScheduledRun",
        "-TimerTrigger",
        "-OfficialOnly"
    )
    if ($script:TaskNotify) {
        $taskArgList += "-Notify"
    } else {
        $taskArgList += "-NoNotify"
    }
    return $taskArgList
}

function Get-ScheduledReporterTaskCommand {
    param([string]$ScriptPath, [string]$Channel="official")
    return ("powershell.exe " + ((Get-ScheduledReporterTaskArgumentList -ScriptPath $ScriptPath -Channel $Channel) -join " "))
}

function Write-ScheduledReporterTaskLauncher {
    param(
        [string]$LauncherPath = $(Get-DefaultTaskLauncherPath),
        [string]$ScriptPath = $(Get-DefaultScriptPath),
        [string]$Channel = "official"
    )
    $launcherDir = Split-Path -Parent $LauncherPath
    if ($launcherDir -and -not (Test-Path -LiteralPath $launcherDir)) {
        New-Item -ItemType Directory -Path $launcherDir -Force | Out-Null
    }
    $command = Get-ScheduledReporterTaskCommand -ScriptPath $ScriptPath -Channel $Channel
    $launcherContent = @(
        "Option Explicit",
        "Dim shell, command",
        "command = $(ConvertTo-VbsStringLiteral $command)",
        "Set shell = CreateObject(""WScript.Shell"")",
        "WScript.Quit shell.Run(command, 0, True)"
    )
    Set-Content -LiteralPath $LauncherPath -Encoding Unicode -Value $launcherContent
    return $LauncherPath
}

function Get-ScheduledReporterLauncherPath {
    param($Task)
    if (-not $Task) { return "" }
    foreach ($action in $Task.Actions) {
        $args = [string]$action.Arguments
        if ($args -match '(?i)"([^"]+\.vbs)"') {
            return $matches[1]
        }
        if ($args -match '(?i)(\S+\.vbs)') {
            return $matches[1].Trim('"')
        }
    }
    return ""
}

function Get-ScheduledReporterLauncherCommand {
    param([string]$LauncherPath)
    if (-not $LauncherPath -or -not (Test-Path -LiteralPath $LauncherPath)) { return "" }
    $launcherRaw = Get-Content -LiteralPath $LauncherPath -Raw
    $match = [regex]::Match($launcherRaw, '(?im)^\s*command\s*=\s*"((?:[^"]|"")*)"')
    if ($match.Success) {
        return ($match.Groups[1].Value -replace '""', '"')
    }
    return $launcherRaw
}

function Get-ScheduledReporterNotifyState {
    param($Task)
    $state = [pscustomobject]@{
        Installed = [bool]$Task
        LauncherPath = ""
        LauncherExists = $false
        ScriptPath = ""
        ScriptPathExists = $false
        ActualNotify = $null
        HasNotify = $false
        HasNoNotify = $false
        IsUnknown = $true
    }
    if (-not $Task) {
        return $state
    }

    $commandTexts = New-Object System.Collections.Generic.List[string]
    $launcher = Get-ScheduledReporterLauncherPath -Task $Task
    if ($launcher) {
        $state.LauncherPath = $launcher
        $state.LauncherExists = Test-Path -LiteralPath $launcher
        $launcherCommand = Get-ScheduledReporterLauncherCommand -LauncherPath $launcher
        if ($launcherCommand) {
            $commandTexts.Add($launcherCommand)
            $scriptPath = Get-CommandLineFileArgument -CommandLine $launcherCommand
            if ($scriptPath -and -not $state.ScriptPath) {
                $state.ScriptPath = $scriptPath
            }
        }
    }
    foreach ($action in $Task.Actions) {
        $args = [string]$action.Arguments
        if ($args -match '(?i)(powershell(\.exe)?|pwsh(\.exe)?|-File\s+)') {
            $commandTexts.Add($args)
            $scriptPath = Get-CommandLineFileArgument -CommandLine $args
            if ($scriptPath -and -not $state.ScriptPath) {
                $state.ScriptPath = $scriptPath
            }
        }
    }

    if ($state.ScriptPath) {
        $state.ScriptPathExists = Test-Path -LiteralPath $state.ScriptPath
    }

    if ($commandTexts.Count -gt 0) {
        foreach ($commandText in $commandTexts) {
            if (Test-CommandLineSwitchPresent -CommandLine $commandText -SwitchName "Notify") {
                $state.HasNotify = $true
            }
            if (Test-CommandLineSwitchPresent -CommandLine $commandText -SwitchName "NoNotify") {
                $state.HasNoNotify = $true
            }
        }
        $state.IsUnknown = $false
        $state.ActualNotify = [bool]($state.HasNotify -and -not $state.HasNoNotify)
    }
    return $state
}

function Get-ScheduledReporterTaskRecord {
    param([ValidateSet('all','official')][string]$Channel='all')
    $lane = 'official'
    $name = Get-ChannelTaskName $lane
    $task = Get-ScheduledTask -TaskPath '\' -TaskName $name -ErrorAction SilentlyContinue
    if ($task) { Assert-BeaconTaskAction $task $false }
    return [pscustomobject]@{Task=$task;Name=$name;Channel=$lane}
}


function Test-ScheduledReporterTaskWakeInterval {
    param($Task, [string]$Channel="official")
    if (-not $Task) { return $false }
    $triggersProperty = $Task.PSObject.Properties["Triggers"]
    if (-not $triggersProperty) { return $true }
    $triggers = @($triggersProperty.Value)
    if ($triggers.Count -eq 0) { return $false }
    $expectedSeconds = Get-ChannelIntervalSeconds $Channel
    foreach ($trigger in $triggers) {
        $interval = $null
        $repetitionProperty = $trigger.PSObject.Properties["Repetition"]
        if ($repetitionProperty -and $repetitionProperty.Value) {
            $intervalProperty = $repetitionProperty.Value.PSObject.Properties["Interval"]
            if ($intervalProperty) { $interval = $intervalProperty.Value }
        }
        if ($null -eq $interval) {
            $directProperty = $trigger.PSObject.Properties["RepetitionInterval"]
            if ($directProperty) { $interval = $directProperty.Value }
        }
        if ($null -eq $interval) { continue }
        try {
            try {
                if ($interval -is [TimeSpan]) {
                    $parsedInterval = $interval
                } else {
                    $parsedInterval = [TimeSpan]::Parse([string]$interval)
                }
            } catch {
                $parsedInterval = [System.Xml.XmlConvert]::ToTimeSpan([string]$interval)
            }
            $seconds = [int]$parsedInterval.TotalSeconds
            if ($seconds -eq $expectedSeconds) { return $true }
        } catch {}
    }
    return $false
}

function Test-ScheduledReporterTaskCurrent {
    param(
        $Task,
        [string]$ScriptPath = $(Get-DefaultScriptPath),
        [string]$Channel = "official"
    )
    if (-not $Task) { return $false }
    if (($Task.State -eq "Disabled") -ne (Test-ChannelPaused $Channel)) { return $false }
    $launcher = Get-ScheduledReporterLauncherPath -Task $Task
    if (-not (Test-SamePath $launcher (Get-ChannelTaskLauncherPath $Channel))) { return $false }
    if (-not (Test-Path -LiteralPath $launcher)) { return $false }
    $launcherCommand = Get-ScheduledReporterLauncherCommand -LauncherPath $launcher
    if (-not $launcherCommand) { return $false }
    $expectedCommand = Get-ScheduledReporterTaskCommand -ScriptPath $ScriptPath -Channel $Channel
    if (-not [System.String]::Equals($launcherCommand, $expectedCommand, [System.StringComparison]::OrdinalIgnoreCase)) {
        return $false
    }
    $notifyState = Get-ScheduledReporterNotifyState -Task $Task
    if (-not (Test-SamePath $notifyState.ScriptPath $ScriptPath)) { return $false }
    if ($notifyState.IsUnknown) { return $false }
    if ([bool]$notifyState.ActualNotify -ne [bool]$script:TaskNotify) { return $false }
    if (-not (Test-ScheduledReporterTaskWakeInterval -Task $Task -Channel $Channel)) { return $false }
    return $true
}

function Update-ScheduledReporterLauncherForExistingTask {
    return Sync-ScheduledReporterTasks -Mode refresh
}

function Write-ScheduledReporterRefreshResult {
    param(
        [string]$Result,
        [string]$ScriptPath
    )
    switch ($Result) {
        "current" { Write-Host "计划任务已指向标准脚本路径，未刷新：$ScriptPath" }
        "refreshed" { Write-Host "已刷新计划任务启动文件和脚本路径：$ScriptPath" }
        default {}
    }
}

function Test-SamePath {
    param(
        [string]$Left,
        [string]$Right
    )
    if (-not $Left -or -not $Right) { return $false }
    try {
        $leftFull = [System.IO.Path]::GetFullPath($Left)
        $rightFull = [System.IO.Path]::GetFullPath($Right)
        return [System.String]::Equals($leftFull, $rightFull, [System.StringComparison]::OrdinalIgnoreCase)
    } catch {
        return [System.String]::Equals($Left, $Right, [System.StringComparison]::OrdinalIgnoreCase)
    }
}

function Invoke-CanonicalSelfReportMenu {
    param([string]$ScriptPath)
    $args = @("-NoProfile", "-ExecutionPolicy", "Bypass", "-File", $ScriptPath)
    if ($script:ConfigPathExplicit) {
        $args += @("-ConfigPath", $script:ConfigPath)
    }
    if ($script:LogPathExplicit) { $args += @("-LogPath", $script:LogPath) }
    $args += "-Menu"
    & powershell @args
}

function Test-DownloadedScript {
    param([string]$Path)
    $raw = Get-Content -LiteralPath $Path -Raw -Encoding UTF8
    if ($raw -notmatch 'po0-outbound-ip-report\.ps1' -or $raw -notmatch 'PO0 自上报客户端（Windows PowerShell）') {
        throw "更新文件校验失败：下载到的脚本不是 Beacon Windows PowerShell 客户端。"
    }
    $scriptName = [regex]::Match($raw, '(?m)^\s*\$ScriptName\s*=\s*"([^"]+)"')
    if (-not $scriptName.Success -or $scriptName.Groups[1].Value -ne "po0-outbound-ip-report") {
        throw "更新文件校验失败：下载脚本未声明标准脚本名称 po0-outbound-ip-report。"
    }
    $defaultScript = [regex]::Match($raw, '(?ms)^function Get-DefaultScriptPath \{.*?^}')
    $defaultLauncher = [regex]::Match($raw, '(?ms)^function Get-DefaultTaskLauncherPath \{.*?^}')
    $defaultConfig = [regex]::Match($raw, '(?ms)^function Get-DefaultConfigPath \{.*?^}')
    $defaultLog = [regex]::Match($raw, '(?ms)^function Get-DefaultLogPath \{.*?^}')
    if ($defaultScript.Value -notmatch '"beacon\.ps1"' -or $defaultLauncher.Value -notmatch '"beacon-task\.vbs"' -or
        $defaultConfig.Value -notmatch '"beacon\.json"' -or $defaultLog.Value -notmatch '"beacon\.log"') {
        throw "更新文件校验失败：缺少 Beacon 标准安装路径。"
    }
    $tokens = $null
    $errors = $null
    [System.Management.Automation.Language.Parser]::ParseFile($Path, [ref]$tokens, [ref]$errors) | Out-Null
    if ($errors -and $errors.Count -gt 0) {
        throw "更新文件校验失败：下载到的脚本未通过 PowerShell 语法检查：$($errors[0].Message)"
    }
}

function Upgrade-SelfFromDownload {
    param([switch]$ReopenMenu)
    $dest = Get-DefaultScriptPath
    $dir = Split-Path -Parent $dest
    if ($dir -and -not (Test-Path -LiteralPath $dir)) {
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
    }
    if (Test-Path -LiteralPath $dest) { Assert-BeaconScriptDestination $dest }
    $tmp = Join-Path $dir (".beacon.{0}.tmp" -f $PID)
    try {
        Invoke-WebRequest -UseBasicParsing -Uri $DownloadUrl -OutFile $tmp -TimeoutSec 120
        Test-DownloadedScript -Path $tmp
        $newVersion = Get-ScriptFileVersion -Path $tmp
        $newChangelog = Get-ScriptFileChangelog -Path $tmp
        Move-Item -LiteralPath $tmp -Destination $dest -Force
        Write-Host "已更新 PO0 防火墙客户端脚本：$dest"
        Write-Host "下载 URL：$DownloadUrl"
        if ($newVersion) {
            if ($newVersion -eq $ScriptVersion) {
                Write-Host "版本：$newVersion（与当前执行脚本相同）"
            } else {
                Write-Host "版本：$ScriptVersion -> $newVersion"
            }
        } else {
            Write-Host "版本：无法读取新脚本版本。"
        }
        if ($newChangelog.Count -gt 0) {
            Write-Host "更新内容："
            $newChangelog | ForEach-Object { Write-Host $_ }
        } else {
            Write-Host "更新内容：新脚本未提供更新说明。"
        }
        try {
            $refreshResult = Update-ScheduledReporterLauncherForExistingTask
            Write-ScheduledReporterRefreshResult -Result $refreshResult -ScriptPath $dest
        } catch {
            Write-Po0UiText "刷新计划任务启动文件失败：$($_.Exception.Message)" -Color Yellow
        }
        if ($ReopenMenu) {
            Read-Host "更新完成。按回车打开新版菜单" | Out-Null
            Write-Host "正在重新打开新版菜单：$dest -Menu"
            Exit-Po0MenuScreen
            Invoke-CanonicalSelfReportMenu -ScriptPath $dest
            exit $LASTEXITCODE
        }
    } finally {
        if (Test-Path -LiteralPath $tmp) {
            Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
        }
    }
}

function Install-ScheduledReporter {
    param([ValidateSet("all","official")][string]$Channel=$ScheduleChannel)
    Assert-BeaconTaskOwnership
    $dir = Get-DefaultDataDir
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
    $dest = Get-DefaultScriptPath
    if (-not $script:LogPath) {
        $script:LogPath = Get-DefaultLogPath
    }
    if (Test-Path -LiteralPath $dest) { Assert-BeaconScriptDestination $dest }
    Save-ClientConfig
    if ($PSCommandPath -and (Test-Path -LiteralPath $PSCommandPath)) {
        $sourcePath = [System.IO.Path]::GetFullPath($PSCommandPath)
        $destPath = [System.IO.Path]::GetFullPath($dest)
        if ($sourcePath -ne $destPath) {
            Copy-Item -LiteralPath $PSCommandPath -Destination $dest -Force
        }
    } else {
        Invoke-WebRequest -UseBasicParsing -Uri $DownloadUrl -OutFile $dest -TimeoutSec 120
    }
    $result = Sync-ScheduledReporterTasks -Mode install -Channel $Channel
    Write-ScheduledReporterRefreshResult -Result $result -ScriptPath $dest
    Show-ScheduledReporter -Channel $Channel
}

function Get-ChannelTaskName {
    param([ValidateSet('official')][string]$Channel)
    return 'Beacon'
}
function Get-ChannelTaskLauncherPath {
    param([string]$Channel)
    return Join-Path (Get-DefaultDataDir) "beacon-$Channel-task.vbs"
}
function Get-ChannelLogPath {
    param([string]$Channel)
    $path = if ($script:LogPath) { $script:LogPath } else { Get-DefaultLogPath }
    if ($path.EndsWith(".$Channel.log", [StringComparison]::OrdinalIgnoreCase)) { return $path }
    return [IO.Path]::ChangeExtension($path, "$Channel.log")
}
function Get-ChannelIntervalSeconds {
    param([string]$Channel)
    return [int]$script:OfficialIntervalSeconds
}
function Test-ChannelConfigured {
    param([string]$Channel)
    return Test-Po0FirewallConfigured
}
function Test-ChannelPaused {
    param([string]$Channel)
    return [bool]($script:SchedulePaused -or -not $script:OfficialAutoEnabled -or -not $script:OfficialTimerEnabled)
}
function Get-BeaconTaskSnapshot {
    $official = Get-ChannelTaskName official
    $byName = @{}
    $names = @($official, (Get-NetworkReporterTaskName official))
    $result = @{ ByName=$byName; Official=$null; Failed=$false; ReadAt=[DateTime]::UtcNow }
    try {
        foreach ($task in (Get-ScheduledTask -TaskPath '\' -TaskName $names -ErrorAction SilentlyContinue)) {
            $byName[$task.TaskName] = $task
        }
        $result.Official = $byName[$official]
    } catch { $result.Failed = $true }
    return $result
}

function Sync-ScheduledReporterTasks {
    param([ValidateSet('install','refresh','remove')][string]$Mode, [ValidateSet('all','official')][string]$Channel='all')
    $lane = 'official'
    Assert-BeaconTaskOwnership
    $record = Get-ScheduledReporterTaskRecord -Channel $lane
    $task = $record.Task
    if ($Mode -eq 'refresh' -and -not $task) { return 'none' }
    $launcher = Get-ChannelTaskLauncherPath $lane
    if ($Mode -eq 'remove' -or -not (Test-ChannelConfigured $lane)) {
        if ($Mode -eq 'install') { throw '请先在「官方账号与槽位」中保存 Token。' }
        Sync-NetworkReporterTask -Channel $lane -Remove
        if ($task) {
            Stop-ScheduledTask -TaskPath '\' -TaskName $record.Name -ErrorAction SilentlyContinue
            Unregister-ScheduledTask -TaskPath '\' -TaskName $record.Name -Confirm:$false -ErrorAction Stop
        }
        if (Test-Path -LiteralPath $launcher) { Assert-BeaconFile $launcher; Remove-Item -LiteralPath $launcher -Force }
        return 'refreshed'
    }

    Get-Po0FirewallTokenItems | Out-Null
    $seconds = Get-ChannelIntervalSeconds $lane
    if ($seconds -lt 60 -or $seconds -gt 86400 -or $seconds % 60) { throw '官方周期须为 60..86400 秒且为 60 的倍数。' }
    $dest = Ensure-DefaultSelfReportScriptInstalled
    $result = 'current'
    if (-not $task -or -not (Test-ScheduledReporterTaskCurrent -Task $task -ScriptPath $dest -Channel $lane)) {
        Write-ScheduledReporterTaskLauncher -LauncherPath $launcher -ScriptPath $dest -Channel $lane | Out-Null
        $params = @{
            TaskName = $record.Name
            Action = (New-ScheduledTaskAction -Execute 'wscript.exe' -Argument ('//B //Nologo ' + (Quote-TaskArg $launcher)))
            Trigger = (New-ScheduledTaskTrigger -Once -At (Get-Date).AddMinutes(1) -RepetitionInterval (New-TimeSpan -Seconds $seconds) -RepetitionDuration (New-TimeSpan -Days 3650))
            Description = 'Check official firewall and report outbound IPv4 when needed.'
            TaskPath = '\'
            Force = [bool]$task
        }
        if ($task -and $task.Settings) { $params.Settings = $task.Settings }
        if ($task -and $task.Principal) { $params.Principal = $task.Principal }
        Register-ScheduledTask @params | Out-Null
        if (Test-ChannelPaused $lane) { Disable-ScheduledTask -TaskPath '\' -TaskName $params.TaskName | Out-Null }
        else { Enable-ScheduledTask -TaskPath '\' -TaskName $params.TaskName | Out-Null }
        $result = 'refreshed'
    }
    Sync-NetworkReporterTask -Channel $lane
    return $result
}

function Test-WindowsNetworkWatchSupported {
    try { return [bool]([System.Net.NetworkInformation.NetworkChange].GetEvent('NetworkAddressChanged')) }
    catch { return $false }
}
function Get-NetworkReporterTaskName {
    param([string]$Channel)
    return "$(Get-ChannelTaskName $Channel) - Network"
}
function Sync-NetworkReporterTask {
    param([string]$Channel, [switch]$Remove)
    $name = Get-NetworkReporterTaskName $Channel
    $existing = Get-ScheduledTask -TaskPath '\' -TaskName $name -ErrorAction SilentlyContinue
    if ($existing -and $Channel -eq 'official') { Assert-BeaconTaskAction $existing $true }
    $enabled = $script:OfficialNetworkEnabled
    $launcher = Join-Path (Get-DefaultDataDir) "beacon-$Channel-network.vbs"
    if ($Remove -or -not $enabled -or -not (Test-ChannelConfigured $Channel)) {
        if ($existing) { Stop-ScheduledTask -TaskPath '\' -TaskName $name -ErrorAction SilentlyContinue; Unregister-ScheduledTask -TaskPath '\' -TaskName $name -Confirm:$false -ErrorAction Stop }
        if (Test-Path -LiteralPath $launcher) { Remove-Item -LiteralPath $launcher -Force }
        return
    }
    if (-not (Test-WindowsNetworkWatchSupported)) { return }
    $command = ((Get-ScheduledReporterTaskCommand -ScriptPath (Get-DefaultScriptPath) -Channel $Channel) -replace ' -TimerTrigger','') + ' -WatchNetwork'
    $paused = Test-ChannelAutoPaused $Channel
    if ($existing -and (Get-ScheduledReporterLauncherCommand $launcher) -eq $command -and (($existing.State -eq 'Disabled') -eq $paused)) { return }
    if ($existing) { Stop-ScheduledTask -TaskPath '\' -TaskName $name -ErrorAction SilentlyContinue }
    @('Option Explicit','Dim shell, command',"command = $(ConvertTo-VbsStringLiteral $command)",'Set shell = CreateObject("WScript.Shell")','WScript.Quit shell.Run(command, 0, True)') | Set-Content -LiteralPath $launcher -Encoding Unicode
    $params = @{
        TaskName=$name
        Action=(New-ScheduledTaskAction -Execute 'wscript.exe' -Argument ('//B //Nologo ' + (Quote-TaskArg $launcher)))
        Trigger=(New-ScheduledTaskTrigger -AtLogOn -User (Get-BeaconWindowsIdentity).User.Value)
        Settings=(New-ScheduledTaskSettingsSet -ExecutionTimeLimit ([TimeSpan]::Zero) -MultipleInstances IgnoreNew -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries)
        Description='Watch local network changes and report only this channel. Independent from the optional periodic task.'
        TaskPath='\'
        Force=[bool]$existing
    }
    if ($existing -and $existing.Principal) { $params.Principal=$existing.Principal }
    Register-ScheduledTask @params | Out-Null
    if ($paused) { Disable-ScheduledTask -TaskPath '\' -TaskName $name | Out-Null }
    else { Enable-ScheduledTask -TaskPath '\' -TaskName $name | Out-Null; Start-ScheduledTask -TaskPath '\' -TaskName $name }
}
function Watch-ReporterNetwork {
    if (-not (Test-WindowsNetworkWatchSupported)) { throw '当前环境不支持网络变化监听。' }
    if ($script:Po0FirewallOfficialOnly) { $lane='official'; $switch='-OfficialOnly' }
    else { throw '网络监听必须选择一个上报通道。' }
    Add-Type -TypeDefinition @"
using System;
using System.Threading;
using System.Net.NetworkInformation;
public static class OutboundIpNetworkSignal {
    public static readonly AutoResetEvent Changed = new AutoResetEvent(false);
    private static void AddressChanged(object sender, EventArgs e) { Changed.Set(); }
    public static void Start() { NetworkChange.NetworkAddressChanged += AddressChanged; }
    public static void Stop() { NetworkChange.NetworkAddressChanged -= AddressChanged; }
}
"@
    [OutboundIpNetworkSignal]::Start()
    try {
        while ($true) {
            if (-not [OutboundIpNetworkSignal]::Changed.WaitOne(60000)) { continue }
            Start-Sleep -Seconds 2
            [OutboundIpNetworkSignal]::Changed.Reset() | Out-Null
            if (-not [System.Net.NetworkInformation.NetworkInterface]::GetIsNetworkAvailable()) { continue }
            # Reload saved settings in a fresh invocation; never pass credentials.
            & powershell.exe -NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File (Get-DefaultScriptPath) -ConfigPath $script:ConfigPath -LogPath (Get-ChannelLogPath $lane) -ScheduledRun -NetworkChanged -RunOnce $switch
        }
    } finally { [OutboundIpNetworkSignal]::Stop() }
}
