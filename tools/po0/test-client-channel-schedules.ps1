$ErrorActionPreference='Stop'
$repo = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
$testRoot = Join-Path $repo ('.tmp/po0-windows-channel-schedules-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $testRoot | Out-Null
try {
    $sourceDir=Join-Path $repo 'scripts/po0/relay/beacon/windows/src'
    $parts=Get-ChildItem -LiteralPath $sourceDir -Filter '*.ps1' | Where-Object Name -NotLike '990-*' | Sort-Object Name
    $composite=Join-Path $testRoot 'functions.ps1'
    $body=($parts | ForEach-Object { [IO.File]::ReadAllText($_.FullName) }) -join "`n"
    [IO.File]::WriteAllText($composite,$body,[Text.UTF8Encoding]::new($true))
    . $composite
    $script:Tasks=@{}; $script:Calls=[Collections.Generic.List[string]]::new()
    $script:TestDir=$testRoot
    function Get-DefaultDataDir { return $script:TestDir }
    function Get-DefaultScriptPath { return Join-Path $script:TestDir 'beacon.ps1' }
    function Get-DefaultLogPath { return Join-Path $script:TestDir 'report.log' }
    $script:CompletedMessages=[Collections.Generic.List[string]]::new()
    function Write-SelfReportCompleted { param([string]$Message) $script:CompletedMessages.Add($Message) }
    function Assert-Minutes {}
    function Test-WindowsNetworkWatchSupported { return $true }
    function Get-ScheduledTask {
        param($TaskName,$TaskPath,$ErrorAction)
        if (-not $TaskName) { return $script:Tasks.Values }
        foreach ($name in $TaskName) { if ($script:Tasks[$name]) { $script:Tasks[$name] } }
    }
    function Get-ScheduledTaskInfo { param($TaskName,$ErrorAction) return $null }
    function New-ScheduledTaskAction { param($Execute,$Argument) return [pscustomobject]@{Execute=$Execute;Arguments=$Argument} }
    function New-ScheduledTaskTrigger {
        param([switch]$Once,$At,$RepetitionInterval,$RepetitionDuration,[switch]$AtLogOn,$User)
        if ($AtLogOn -and $User -ne [Security.Principal.WindowsIdentity]::GetCurrent().User.Value) { throw 'FAIL: logon trigger must target the current SID' }
        return [pscustomobject]@{RepetitionInterval=$RepetitionInterval;AtLogOn=[bool]$AtLogOn;User=$User}
    }
    function New-ScheduledTaskSettingsSet { param($ExecutionTimeLimit,$MultipleInstances,[switch]$AllowStartIfOnBatteries,[switch]$DontStopIfGoingOnBatteries) return [pscustomobject]@{} }
    function Register-ScheduledTask {
        param($TaskName,$TaskPath,$Action,$Trigger,$Description,$Settings,$Principal,[switch]$Force)
        if ($script:RejectRegistration) { throw 'FAIL: automatic toggle must not register a task' }
        if ($script:FailTaskName -and $TaskName -eq $script:FailTaskName) { throw 'fixture registration failure' }
        $script:Calls.Add('register '+$TaskName)
        $script:Tasks[$TaskName]=[pscustomobject]@{TaskName=$TaskName;TaskPath=$TaskPath;Actions=@($Action);Triggers=@($Trigger);State='Ready';Settings=$Settings;Principal=$Principal}
    }
    function Disable-ScheduledTask { param($TaskName,$ErrorAction) $script:Tasks[$TaskName].State='Disabled'; $script:Calls.Add('disable '+$TaskName) }
    function Enable-ScheduledTask {
        param($TaskName,$ErrorAction)
        if ($TaskName -eq $script:FailEnableTaskName) { throw [UnauthorizedAccessException]::new('拒绝访问。') }
        $script:Tasks[$TaskName].State='Ready'; $script:Calls.Add('enable '+$TaskName)
    }
    function Start-ScheduledTask { param($TaskName,$ErrorAction) $script:Tasks[$TaskName].State='Running'; $script:Calls.Add('start '+$TaskName) }
    function Stop-ScheduledTask { param($TaskName,$ErrorAction) if ($script:Tasks[$TaskName] -and $script:Tasks[$TaskName].State -ne 'Disabled') { $script:Tasks[$TaskName].State='Ready' }; $script:Calls.Add('stop '+$TaskName) }
    function Unregister-ScheduledTask { param($TaskName,$Confirm,$ErrorAction) $script:Tasks.Remove($TaskName); $script:Calls.Add('remove '+$TaskName) }
    function Assert-Test { param($Value,$Message) if (-not $Value) { throw "FAIL: $Message" } }
    $script:ConfigPath=Join-Path $testRoot 'settings.json'; $script:LogPath=Get-DefaultLogPath
    $script:WorkerUrl='https://worker.example.test/report'; $script:Secret='dummy-secret'; $script:Po0FirewallTokens='pgnfw_schedule_fixture@1'
    $script:Minutes=60; $script:OfficialIntervalSeconds=900; $script:SchedulePaused=$false; $script:TaskNotify=$false
    $script:WorkerAutoEnabled=$true; $script:OfficialAutoEnabled=$true; $script:WorkerTimerEnabled=$true; $script:OfficialTimerEnabled=$true
    $script:WorkerNetworkEnabled=$true; $script:OfficialNetworkEnabled=$true
    Set-Content -LiteralPath (Get-DefaultScriptPath) -Value '$ScriptName = "po0-outbound-ip-report"'
    Sync-ScheduledReporterTasks -Mode install | Out-Null
    Assert-Test ($script:Tasks.Count -eq 2) 'one official timer and one official network watcher'
    $official=Get-ChannelTaskName official
    Assert-Test ($script:Tasks[$official].Triggers[0].RepetitionInterval.TotalSeconds -eq 900) 'custom official timer'
    $command=Get-ScheduledReporterLauncherCommand (Get-ChannelTaskLauncherPath official)
    Assert-Test ($command -match '-OfficialOnly' -and $command -notmatch '-WorkerOnly') 'official command scope'
    Assert-Test ($command -notmatch 'dummy-secret|pgnfw_') 'credentials excluded from task'
    $script:RejectRegistration=$true
    Set-ScheduledReporterPaused -Paused $true -Channel official | Out-Null
    Assert-Test ($script:Tasks[$official].State -eq 'Disabled') 'official pause'
    Assert-Test ($script:Tasks[(Get-NetworkReporterTaskName official)].State -eq 'Disabled') 'official watcher pause'
    $savedBefore=[IO.File]::ReadAllText($script:ConfigPath)
    $script:CompletedMessages.Clear()
    $script:FailEnableTaskName=Get-NetworkReporterTaskName official
    $failed=$false; $failureMessage=''
    try { Set-ScheduledReporterPaused -Paused $false -Channel official | Out-Null } catch { $failed=$true; $failureMessage=$_.Exception.Message }
    Assert-Test ($failed -and $failureMessage.Contains($script:FailEnableTaskName) -and $failureMessage.Contains('权限不足')) 'access denial identifies the failing task'
    Assert-Test (-not $script:OfficialAutoEnabled -and [IO.File]::ReadAllText($script:ConfigPath) -eq $savedBefore) 'failed resume restores memory and exact saved config'
    Assert-Test ($script:Tasks[$official].State -eq 'Disabled' -and $script:Tasks[$script:FailEnableTaskName].State -eq 'Disabled') 'failed watcher resume rolls back the timer'
    Assert-Test ($script:CompletedMessages.Count -eq 0) 'failed toggle cannot announce config or operation success'
    $script:FailEnableTaskName=''
    Set-ScheduledReporterPaused -Paused $false -Channel official | Out-Null
    Assert-Test ($script:Tasks[(Get-NetworkReporterTaskName official)].State -eq 'Running') 'resume starts the existing watcher'
    Assert-Test ($script:Tasks[$official].Triggers[0].RepetitionInterval.TotalSeconds -eq 900) 'resume preserves interval'
    $script:RejectRegistration=$false
    $script:Calls.Clear()
    Sync-ScheduledReporterTasks -Mode refresh | Out-Null
    Assert-Test ($script:Calls.Count -eq 0) 'current tasks must not refresh'
    $script:OfficialTimerEnabled=$false
    Sync-ScheduledReporterTasks -Mode refresh -Channel official | Out-Null
    Assert-Test ($script:Tasks[$official].State -eq 'Disabled' -and $script:Tasks[(Get-NetworkReporterTaskName official)].State -ne 'Disabled') 'timer disabled independently of network event'
    $script:OfficialTimerEnabled=$true
    $script:TaskNotify=$true
    Assert-Test (-not (Test-ScheduledReporterTaskCurrent -Task $script:Tasks[$official] -ScriptPath (Get-DefaultScriptPath) -Channel official)) 'notify drift detected'
    Sync-ScheduledReporterTasks -Mode refresh | Out-Null
    Assert-Test ((Get-ScheduledReporterLauncherCommand (Get-ChannelTaskLauncherPath official)) -match '-Notify') 'notify refreshed in scoped launcher'
    $oldName='Outbound IP Report - Official'
    $script:Tasks[$oldName]=[pscustomobject]@{TaskName=$oldName; State='Disabled'}
    Remove-ScheduledReporter -Channel all
    Sync-ScheduledReporterTasks -Mode refresh | Out-Null
    Assert-Test ($script:Tasks.Count -eq 1 -and $script:Tasks[$oldName].State -eq 'Disabled') 'leave unrelated tasks untouched'
    # A name collision must not let refresh, pause, or uninstall change another app.
    $script:Tasks.Clear()
    $script:Calls.Clear()
    $script:Tasks['Beacon']=[pscustomobject]@{ TaskName='Beacon'; TaskPath='\'; State='Ready'; Actions=@((New-ScheduledTaskAction 'other.exe' '')) }
    foreach ($command in @({Update-ScheduledReporterLauncherForExistingTask},{Set-ScheduledReporterPaused $true},{Remove-ScheduledReporter -Channel all},{Sync-ScheduledReporterTasks -Mode install})) {
        try { & $command; throw 'missed name collision' } catch { if ($_ -notmatch '不属于') { throw } }
    }
    Assert-Test ($script:Tasks['Beacon'].State -eq 'Ready' -and $script:Calls.Count -eq 0) 'clobbered unrelated task'
    $script:Tasks.Clear()
    # The periodic editor preserves a disabled channel's interval without installing tasks.
    $script:Tasks.Clear(); $script:Calls.Clear()
    function Read-YesNoDefault { param($Prompt,$Default) return $false }
    $readDefault = ${function:Read-Default}
    function Read-Default { param($Prompt,$Default) return $Default }
    $script:Minutes=90; $script:OfficialIntervalSeconds=900
    $script:WorkerTimerEnabled=$true; $script:OfficialTimerEnabled=$true
    Set-ChannelPeriodicInteractive official
    Assert-Test (-not $script:OfficialTimerEnabled -and $script:OfficialIntervalSeconds -eq 900 -and $script:Minutes -eq 90 -and $script:WorkerTimerEnabled) 'periodic editor preserves other channel and stored interval'
    Assert-Test ((Get-ChannelIntervalLabel official) -match '暂不使用') 'disabled periodic interval label'
    Assert-Test ($script:Tasks.Count -eq 0 -and $script:Calls.Count -eq 0) 'saving periodic settings must not install tasks'
    # Manual results go to the selected channel, then restore the shared path.
    $manualBase=$script:LogPath
    function Invoke-SelfReport { param([switch]$PromptForForceOnSkip) Write-SelfReportLogLine 'OK' 'manual-official-fixture' }
    Invoke-ChannelInteractive official
    Assert-Test ($script:LogPath -eq $manualBase) 'manual report restores common log path'
    Assert-Test ((Get-Content -LiteralPath (Get-ChannelLogPath official) -Raw) -match 'manual-official-fixture') 'manual result visible in official recent log'
    $script:Tasks.Clear(); $script:RejectRegistration=$true
    Set-ScheduledReporterPaused -Paused $false -Channel official | Out-Null
    Assert-Test ($script:Tasks.Count -eq 0) 'toggle cannot recreate a missing timer or watcher'
    $script:RejectRegistration=$false
    $script:Po0FirewallScheduledRun=$true; $TimerTrigger=$false; $NetworkChanged=$false
    function Get-Po0FirewallLastAttempt { return 1000 }
    function Get-Po0FirewallNow { return 1600 }
    $script:OfficialIntervalSeconds=900
    Assert-Test (-not (Test-Po0FirewallDue)) 'legacy due respects custom interval'
    $NetworkChanged=$true
    Assert-Test (Test-Po0FirewallDue) 'network event immediately checks'
    $NetworkChanged=$false; $TimerTrigger=$true
    Assert-Test (Test-Po0FirewallDue) 'independent system timer is not suppressed by a recent network report'
    $script:MenuInputs=[Collections.Generic.Queue[string]]::new()
    $script:MenuInputs.Enqueue('2'); $script:MenuInputs.Enqueue('0')
    $script:MenuItems=[Collections.Generic.List[object]]::new()
    $script:MenuPrompts=[Collections.Generic.List[string]]::new()
    function Read-Host { param([string]$Prompt) $script:MenuPrompts.Add($Prompt); if (-not $script:MenuInputs.Count) { throw 'Unexpected menu input' }; return $script:MenuInputs.Dequeue() }
    function Get-Po0MenuHeight { return 0 }
    function Pause-Menu {}
    function Write-Title {}
    function Write-PanelRow {}
    function Write-PanelStatusRow {}
    function Write-MenuSection {}
    function Write-MenuDivider {}
    function Write-MenuItem { param([string]$Number,[string]$Label) $script:MenuItems.Add([pscustomobject]@{Number=$Number;Label=$Label}) }
    function Update-ChannelScheduleIfInstalled { throw 'FAIL: toggle menu must not refresh task registration' }
    Invoke-AutomaticReportingMenu
    Assert-Test ($script:MenuPrompts.Count -eq 2 -and $script:MenuPrompts[0] -eq '请选择 [0-5]') 'automatic-report menu input range'
    Assert-Test ($script:MenuItems[5].Number -eq '0' -and $script:MenuItems[5].Label -eq '返回主菜单') 'automatic-report menu return is displayed as zero'
    Assert-Test ($script:MenuItems[3].Label -eq '查看任务状态') 'task status is separate from logs'
    $script:MenuItems.Clear(); $script:MenuPrompts.Clear()
    $script:SettingsActions=[Collections.Generic.List[string]]::new()
    function Set-OfficialConfigInteractive { $script:SettingsActions.Add('edit') }
    function Set-ChannelNamesInteractive { param($Channel) $script:SettingsActions.Add('names') }
    function Select-OfficialApi { $script:SettingsActions.Add('route') }
    function Clear-OfficialConfigInteractive { $script:SettingsActions.Add('clear') }
    function Update-ChannelScheduleIfInstalled { param($Channel) $script:SettingsActions.Add('refresh') }
    foreach ($inputValue in @('1','2','3','4','0')) { $script:MenuInputs.Enqueue($inputValue) }
    Invoke-OfficialAccountMenu
    Assert-Test (($script:SettingsActions -join ',') -eq 'edit,refresh,names,route,clear,refresh') 'account menu actions route correctly'
    Assert-Test ($script:MenuPrompts[0] -eq '请选择 [0-4]') 'account menu input range'
    Assert-Test (@($script:MenuItems | Where-Object { $_.Label -match '立即上报|强制上报|白名单|查看' }).Count -eq 0) 'account settings contain no report, query or view actions'
    $script:MenuItems.Clear(); $script:SettingsActions.Clear()
    function Invoke-ChannelInteractive { param($Channel) $script:SettingsActions.Add('report') }
    function Show-OfficialStatusInteractive { $script:SettingsActions.Add('query') }
    & {
        $script:SkipWifiSsids = @('Old')
        $script:IpCheckUrl = 'https://first.invalid'
        $script:IpCheckUrls = @('keep')
        ${function:Read-Default} = $readDefault
        $script:NetworkSaves = 0
        function Save-ClientConfig { $script:NetworkSaves++ }
        foreach ($value in @('1','Home; Cafe','0')) { $script:MenuInputs.Enqueue($value) }
        Set-CommonConfigInteractive
        Assert-Test ($script:NetworkSaves -eq 1 -and ($script:SkipWifiSsids -join ';') -eq 'Home;Cafe' -and $script:IpCheckUrl -eq 'https://first.invalid') 'Wi-Fi editor changes only SSIDs'
        foreach ($value in @('2','https://new.invalid','n','0')) { $script:MenuInputs.Enqueue($value) }
        Set-CommonConfigInteractive
        Assert-Test ($script:NetworkSaves -eq 2 -and ($script:SkipWifiSsids -join ';') -eq 'Home;Cafe' -and $script:IpCheckUrl -eq 'https://new.invalid' -and $script:IpCheckUrls[0] -eq 'keep') 'probe editor leaves SSIDs alone'
        foreach ($value in @('1','-','0')) { $script:MenuInputs.Enqueue($value) }
        Set-CommonConfigInteractive
        Assert-Test ($script:NetworkSaves -eq 3 -and $script:SkipWifiSsids.Count -eq 0) 'clear Wi-Fi list'
    }
    function Set-CommonConfigInteractive { $script:SettingsActions.Add('network') }
    function Show-ClientConfig { $script:SettingsActions.Add('config') }
    foreach ($inputValue in @('1','2','6','7','0')) { $script:MenuInputs.Enqueue($inputValue) }
    Invoke-InteractiveMenu
    Assert-Test (($script:SettingsActions -join ',') -eq 'report,query,network,config') 'main menu actions route correctly'
    Assert-Test (@($script:MenuItems | Where-Object { $_.Label -match '强制' }).Count -eq 0) 'main menu has no separate force entry'
    $script:RecentViews=0; $script:RecentLogs=0; $script:RecentPauses=0
    function Show-Po0FirewallCached { param([switch]$Summary) if (-not $Summary) { $script:RecentViews++ } }
    function Show-SelfReportLogTail { param($Path) Assert-Test ($Path -eq (Get-ChannelLogPath official)) 'recent log selects official channel'; $script:RecentLogs++ }
    function Pause-Menu { $script:RecentPauses++ }
    function Invoke-Po0OfficialHttpRequest { throw 'recent results must not request HTTP' }
    foreach ($value in @('3','0','0')) { $script:MenuInputs.Enqueue($value) }
    Invoke-InteractiveMenu
    Assert-Test ($script:RecentViews -eq 1 -and $script:RecentLogs -eq 1 -and $script:RecentPauses -eq 0) 'recent results show cache and logs once, then return directly'
    Assert-Test (@($script:MenuItems | Where-Object { $_.Number -eq '1' -and $_.Label -eq '清空上报日志' }).Count -eq 1) 'clear action below recent results'
    $script:Clears=0
    function Clear-BeaconReportLog { $script:Clears++ }
    foreach ($value in @('3','1','0')) { $script:MenuInputs.Enqueue($value) }
    Invoke-InteractiveMenu
    Assert-Test ($script:Clears -eq 1 -and $script:RecentPauses -eq 1) 'recent results clear action'
    Assert-Test ($script:MenuPrompts[-1] -eq '请选择 [0-8]') 'main menu input range'
    Assert-Test (@($script:MenuItems | Where-Object { $_.Number -eq '3' -and $_.Label -eq '最近上报结果' }).Count -gt 0) 'recent-results entry is visible next to report'
    $script:SettingsActions.Clear(); $script:MenuPrompts.Clear()
    function Upgrade-SelfFromDownload { param([switch]$ReopenMenu) $script:SettingsActions.Add('upgrade') }
    function Write-PanelSection { param($Title) if ($Title -eq '文件位置') { $script:SettingsActions.Add('paths') } }
    function Read-YesNoDefault { param($Prompt, $Default) $script:SettingsActions.Add('confirm-uninstall'); return $false }
    foreach ($inputValue in @('1','2','3','0')) { $script:MenuInputs.Enqueue($inputValue) }
    Invoke-ClientMaintenanceMenu
    Assert-Test (($script:SettingsActions -join ',') -eq 'upgrade,paths,confirm-uninstall' -and -not $script:ClientMenuUninstalled) 'maintenance menu routes update, file locations and uninstall confirmation'
    Assert-Test ($script:MenuPrompts[0] -eq '请选择 [0-3]') 'maintenance menu input range'

    Assert-Test ($script:MenuInputs.Count -eq 0) 'main menu exits on zero'
    Write-Host 'PASS: Windows independent timers, network watchers, pause/remove, rollback and menus'
} finally {
    $resolved=[IO.Path]::GetFullPath($testRoot)
    if (-not $resolved.StartsWith([IO.Path]::GetFullPath((Join-Path $repo '.tmp/po0-windows-channel-schedules-')),[StringComparison]::OrdinalIgnoreCase)) { throw 'Unsafe test cleanup path' }
    Remove-Item -LiteralPath $resolved -Recurse -Force
}
