param([Parameter(Mandatory=$true)][string]$Asset, [string]$PreviousAsset)
$ErrorActionPreference = 'Stop'
$repo = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
$root = Join-Path $repo ('.tmp/beacon-install-' + [guid]::NewGuid().ToString('N'))
[IO.Directory]::CreateDirectory($root) | Out-Null
try {
    $env:LOCALAPPDATA = $root
    $env:ProgramData = $root
    $Asset = (Resolve-Path -LiteralPath $Asset).Path
    $raw = [IO.File]::ReadAllText($Asset)
    . ([scriptblock]::Create($raw.Substring(0, $raw.IndexOf('# Unknown switches must never'))))
    if ($PreviousAsset) {
        $prior = [IO.File]::ReadAllText((Resolve-Path -LiteralPath $PreviousAsset).Path)
        $test = [regex]::Match($prior, '(?ms)^function Test-DownloadedScript \{.*?^}')
        if (-not $test.Success) { throw 'Missing earlier validator' }
        & { . ([scriptblock]::Create($test.Value)); Test-DownloadedScript $Asset }
    }
    function Assert-Test($Value, $Message) { if (-not $Value) { throw $Message } }
    if ($env:OS -ne 'Windows_NT') { function Set-Po0ClientConfigAcl { param($Path) } }
    function Test-IsAdmin { $false }
    $script:BeaconAdmin = $false
    $script:ConfigPath = ''
    $script:LogPath = ''
    $script:ConfigPath = Get-DefaultConfigPath
    $data = Join-Path $root 'Beacon'
    Assert-Test ($script:ConfigPath -eq (Join-Path $data 'beacon.json')) 'unexpected config'
    Assert-Test ((Get-DefaultScriptPath) -eq (Join-Path $data 'beacon.ps1')) 'unexpected executable'
    Assert-Test ((Get-DefaultLogPath) -eq (Join-Path $data 'beacon.log')) 'unexpected log'
    Test-DownloadedScript $Asset
    $old = Join-Path $root 'PO0'
    [IO.Directory]::CreateDirectory($old) | Out-Null
    $ignored = Join-Path $old 'outbound-ip-report.json'
    [IO.File]::WriteAllText($ignored, 'invalid JSON')
    Load-SavedConfig
    Assert-Test (-not (Test-Path -LiteralPath $script:ConfigPath)) 'imported old settings'
    [IO.Directory]::CreateDirectory($data) | Out-Null
    [IO.File]::WriteAllText($script:ConfigPath, '{"SchedulePaused":true,"OfficialTimerEnabled":false,"OfficialIntervalSeconds":900}')
    Load-SavedConfig
    Assert-Test ($script:SchedulePaused -and -not $script:OfficialTimerEnabled -and $script:OfficialIntervalSeconds -eq 900) 'current settings lost'
    function Invoke-WebRequest { param($Uri,$OutFile,$TimeoutSec,[switch]$UseBasicParsing) Copy-Item -LiteralPath $Asset -Destination $OutFile }
    function Update-ScheduledReporterLauncherForExistingTask { return 'none' }
    $custom = Join-Path $old 'po0-outbound-ip-report.log'
    $json = @{LogPath=$custom; SchedulePaused=$true; OfficialIntervalSeconds=900} | ConvertTo-Json
    [IO.File]::WriteAllText($script:ConfigPath, $json)
    $script:LogPathExplicit = $false
    Load-SavedConfig
    Upgrade-SelfFromDownload
    Assert-Test ($script:LogPath -ceq $custom -and [IO.File]::ReadAllText($script:ConfigPath) -ceq $json) 'update reinterpreted or rewrote the configured log'
    $script:LogPath = Join-Path $data 'explicit.log'
    $script:LogPathExplicit = $true
    Load-SavedConfig
    Assert-Test ($script:LogPath -eq (Join-Path $data 'explicit.log')) 'explicit log override lost'
    Assert-Test ((Get-FileHash (Get-DefaultScriptPath)).Hash -eq (Get-FileHash $Asset).Hash) 'update failed'
    [IO.File]::WriteAllText((Get-DefaultScriptPath), 'unrelated')
    try { Upgrade-SelfFromDownload; throw 'missed conflict' } catch { if ($_ -notmatch '占用') { throw } }
    Assert-Test ([IO.File]::ReadAllText($ignored) -eq 'invalid JSON') 'touched old settings'
    Write-Host 'PASS: Windows Beacon installation and isolated upgrade'

} finally {
    if ((Split-Path -Parent $root) -eq (Join-Path $repo '.tmp') -and (Split-Path -Leaf $root) -match '^beacon-install-[0-9a-f]{32}$') {
        Remove-Item -LiteralPath $root -Recurse -Force
    }
}
