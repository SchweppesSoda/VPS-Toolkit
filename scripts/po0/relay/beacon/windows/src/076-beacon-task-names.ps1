# The task name alone does not identify our installation, especially on shared PCs.
function Assert-BeaconTaskAction {
    param($Task, [bool]$Network, [switch]$CheckCommand)
    $launcher = if ($Network) { Join-Path (Get-DefaultDataDir) 'beacon-official-network.vbs' } else { Get-ChannelTaskLauncherPath official }
    $action = @($Task.Actions)[0]
    if ($Task.TaskPath -ne '\' -or @($Task.Actions).Count -ne 1 -or $action.Execute -ne 'wscript.exe' -or
        $action.Arguments -ne ('//B //Nologo ' + (Quote-TaskArg $launcher))) {
        throw "计划任务「$($Task.TaskName)」不属于当前 Beacon 安装，已保留。"
    }
    if (-not $CheckCommand) { return }
    Assert-BeaconFile $launcher
    $command = Get-ScheduledReporterLauncherCommand $launcher
    if (-not (Test-SamePath (Get-CommandLineFileArgument $command) (Get-DefaultScriptPath)) -or
        -not (Test-CommandLineSwitchPresent $command 'OfficialOnly') -or
        -not (Test-CommandLineSwitchPresent $command 'ScheduledRun') -or
        (Test-CommandLineSwitchPresent $command 'WatchNetwork') -ne $Network) {
        throw "启动器与当前 Beacon 安装不一致，已保留原任务：$launcher"
    }
}

function Assert-BeaconTaskOwnership {
    $snapshot = Get-BeaconTaskSnapshot
    if ($snapshot.Failed) { throw '无法核对 Beacon 计划任务。' }
    if ($snapshot.Official) { Assert-BeaconTaskAction $snapshot.Official $false }
    $network = $snapshot.ByName[(Get-NetworkReporterTaskName official)]
    if ($network) { Assert-BeaconTaskAction $network $true }
}
