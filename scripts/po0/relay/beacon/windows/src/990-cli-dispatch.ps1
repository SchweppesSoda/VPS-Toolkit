# Unknown switches must never fall through to the default report action.
if ($args.Count -gt 0) { throw '存在无法识别的参数，请用 -Help 查看可用选项。' }
if ($env:INSTALL_TASK -match "^(1|true|yes)$") {
    $InstallTask = $true
}

if ($env:PO0_OUTBOUND_IP_REPORT_MENU -match "^(1|true|yes)$") {
    $Menu = $true
}

# Log commands are local only. Do not refresh tasks or run a report.
if (($ShowLog -or $ClearLog) -and -not ($Help -or $Version -or $Changelog)) {
    try {
        if ($ShowLog -and $ClearLog) { throw '-ShowLog 与 -ClearLog 不能同时使用。' }
        Load-SavedConfig
        if ($ShowLog) { Show-SelfReportLogTail -Path (Get-ChannelLogPath official) }
        else { Clear-BeaconReportLog }
        exit 0
    } catch { Write-Warning $_.Exception.Message; exit 1 }
}

if ($Version) {
    Show-ScriptVersion
    exit 0
}

if ($Changelog) {
    Show-ScriptChangelog
    exit 0
}

if ($Help) {
    Show-Usage
    exit 0
}

if ($UpgradeSelf) {
    try {
        if ($Notify -and $NoNotify) {
            throw "-Notify 与 -NoNotify 不能同时使用。"
        }
        Load-SavedConfig

        if ($Notify) {
            $script:TaskNotify = $true
            $script:Notify = $true
        } elseif ($NoNotify) {
            $script:TaskNotify = $false
            $script:Notify = $false
        }
        Upgrade-SelfFromDownload
        exit 0
    } catch {
        Write-SelfReportIncomplete $_.Exception.Message
        Show-WindowsSelfReportNotification -Title "PO0 防火墙 未完成" -Message $_.Exception.Message -Kind "Error"
        exit 1
    }
}

try {
    if ($Notify -and $NoNotify) {
        throw "-Notify 与 -NoNotify 不能同时使用。"
    }

    Load-SavedConfig
    if ($ClearPo0FirewallTokens) {
        $script:Po0FirewallTokens = ""
        $script:Po0FirewallRoutes = ""
    }
    if ($OfficialStatus -and $OfficialOnly) {
        throw "-OfficialStatus 不能与 -OfficialOnly 同时使用。"
    }
    if ($Notify) {
        $script:TaskNotify = $true
        $script:Notify = $true
    } elseif ($NoNotify) {
        $script:TaskNotify = $false
        $script:Notify = $false
    }

    if ($SaveConfig) {
        Save-ClientConfig
    } elseif ($WatchNetwork) {
        Watch-ReporterNetwork
    } elseif ($RefreshSchedules) {
        Update-ScheduledReporterLauncherForExistingTask | Out-Null
    } elseif ($RemoveTask) {
        Remove-ScheduledReporter
    } elseif ($PauseSchedule) {
        Set-ScheduledReporterPaused -Paused $true
    } elseif ($ResumeSchedule) {
        Set-ScheduledReporterPaused -Paused $false
    } elseif ($ScheduleStatus) {
        Show-ScheduledReporter
    } elseif ($OfficialStatus -or $OfficialOnly -or $RunOnce) {
        Invoke-SelfReport
    } elseif ($Menu -or (-not $InstallTask -and [Environment]::UserInteractive)) {
        Invoke-InteractiveMenu -Snapshot (Get-BeaconTaskSnapshot)
    } elseif ($InstallTask) {
        Install-ScheduledReporter
    } else {
        Invoke-SelfReport
    }
} catch {
    Write-SelfReportIncomplete $_.Exception.Message
    Show-WindowsSelfReportNotification -Title "PO0 防火墙 未完成" -Message $_.Exception.Message -Kind "Error"
    exit 1
}
