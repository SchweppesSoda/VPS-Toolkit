#requires -Version 5.1

$ErrorActionPreference = "Stop"
Set-StrictMode -Version 2.0

$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..\..")).Path
$sourceRoot = "scripts/po0/relay/beacon/windows/src"
$runningOnWindows = ([Environment]::OSVersion.Platform -eq [PlatformID]::Win32NT)
$partNames = @(
    "000-runtime-parameters.ps1"
    "010-platform-paths-logging-notification.ps1"
    "020-ui-rendering.ps1"
    "030-config-usage-version.ps1"
    "040-config-validation.ps1"
    "050-outbound-ip-detection.ps1"
    "055-wifi-ssid-policy.ps1"
    "057-channel-settings.ps1"
    "058-official-firewall.ps1"
    "060-report-submit.ps1"
    "070-install-upgrade-task.ps1"
    "075-beacon-installation.ps1"
    "076-beacon-task-names.ps1"
    "080-menu-input-formatting.ps1"
    "085-menu-navigation.ps1"
    "090-log-display.ps1"
    "100-schedule-config-uninstall.ps1"
    "110-menu-dispatch.ps1"
)
$tmpRoot = Join-Path (Join-Path $repoRoot ".tmp") ("po0-windows-official.{0}" -f ([guid]::NewGuid().ToString("N")))
New-Item -ItemType Directory -Path $tmpRoot -Force | Out-Null

$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
$utf8Bom = New-Object System.Text.UTF8Encoding($true)
$tokenA = "pgnfw_alpha"
$tokenB = "pgnfw_beta"
$tokenMarker = "$tokenA,$tokenB"
$configPath = Join-Path $tmpRoot "outbound-ip-report.json"
$logPath = Join-Path $tmpRoot "report.log"
$compositePath = Join-Path $tmpRoot "assembled.ps1"
$script:SavedEnvironment = @{}
$script:EnvironmentNames = @(
    "PO0_FIREWALL_TOKENS"
    "PO0_TEST_NOW"
    "PO0_TEST_SCENARIO"
    "LOCALAPPDATA"
    "ProgramData"
    "TEMP"
    "TMP"
    "USERPROFILE"
)
foreach ($name in $script:EnvironmentNames) {
    $entry = Get-Item -LiteralPath ("Env:{0}" -f $name) -ErrorAction SilentlyContinue
    if ($entry) {
        $script:SavedEnvironment[$name] = [string]$entry.Value
    }
}
$env:PO0_FIREWALL_TOKENS = $tokenMarker
$env:PO0_TEST_NOW = "1000"
$env:PO0_TEST_SCENARIO = "hit"
$env:LOCALAPPDATA = $tmpRoot
$env:ProgramData = Join-Path $tmpRoot "program-data"
$env:TEMP = $tmpRoot
$env:TMP = $tmpRoot
$env:USERPROFILE = $tmpRoot

function Fail-Test {
    param([string]$Message)
    throw $Message
}

function Assert-True {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) { Fail-Test $Message }
}

function Assert-False {
    param([bool]$Condition, [string]$Message)
    if ($Condition) { Fail-Test $Message }
}

function Assert-Equal {
    param($Expected, $Actual, [string]$Message)
    if ([string]$Expected -ne [string]$Actual) {
        Fail-Test ("{0}; expected [{1}], actual [{2}]" -f $Message, $Expected, $Actual)
    }
}

function Assert-Throws {
    param([scriptblock]$Script, [string]$Message)
    $thrown = $false
    try {
        & $Script
    } catch {
        $thrown = $true
    }
    if (-not $thrown) { Fail-Test $Message }
}

function Assert-PowerShellParses {
    param([string]$Path, [string]$Message)
    $tokens = $null
    $errors = $null
    [System.Management.Automation.Language.Parser]::ParseFile($Path, [ref]$tokens, [ref]$errors) | Out-Null
    if ($errors -and $errors.Count -gt 0) {
        Fail-Test $Message
    }
}

function Remove-TestState {
    foreach ($path in @(
        (Get-Po0FirewallStatePath)
        $configPath
        $logPath
    )) {
        if ($path -and (Test-Path -LiteralPath $path)) {
            Remove-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue
        }
    }
    $script:MockMethods = New-Object System.Collections.Generic.List[string]
    $script:MockRequestTokens = New-Object System.Collections.Generic.List[string]
    $script:RunOrder = New-Object System.Collections.Generic.List[string]
    $script:MockWorkerFail = $false
    $script:MockSsidMatched = $false
}

function Set-TestClock {
    param([int64]$Now)
    $env:PO0_TEST_NOW = [string]$Now
}

function New-MockEntry {
    param([string]$Ip, [object]$Slot = $null)
    return [pscustomobject]@{
        ip = $Ip
        slot = $Slot
    }
}

function New-MockBody {
    param(
        [string]$CurrentIp = "198.51.100.7/24",
        [object[]]$Entries = @(),
        [object]$Limit = 5,
        [bool]$Enabled = $true
    )
    $payload = [ordered]@{
        enabled = $Enabled
        currentIp = $CurrentIp
        limit = $Limit
        whitelist = @($Entries)
    }
    return ($payload | ConvertTo-Json -Compress -Depth 6)
}

function Set-TestMode {
    param(
        [string]$Scenario = "hit",
        [string]$Tokens = $tokenA,
        [bool]$Scheduled = $false,
        [bool]$Force = $false,
        [bool]$StatusOnly = $false,
        [bool]$OfficialOnly = $false,
        [string]$Worker = ""
    )
    Remove-TestState
    $script:MockScenario = $Scenario
    $script:Po0FirewallTokens = $Tokens
    $script:Po0FirewallScheduledRun = $Scheduled
    $script:Po0FirewallForce = $Force
    $script:Po0FirewallStatusOnly = $StatusOnly
    $script:Po0FirewallOfficialOnly = $OfficialOnly
    $script:WorkerUrl = $Worker
    $script:Minutes = 60
    $script:IntervalSeconds = 0
    $script:SkipWifiSsids = @()
    $script:LogPath = $logPath
    $script:AllowHttp = $false
    $script:MockSsidMatched = $false
    $env:PO0_TEST_SCENARIO = $Scenario
    Set-TestClock 1000
}

function Mock-OfficialRequest {
    param(
        [string]$Method,
        [string]$Token,
        [string]$Slot = ""
    )
    [void]$script:MockMethods.Add($Method)
    [void]$script:MockRequestTokens.Add($Token)
    [void]$script:RunOrder.Add("official")
    if ($script:MockScenario -eq "slot-limits") {
        $entries = @()
        if ($Method -eq "POST" -or $script:SlotTestHit) {
            $entries = @((New-MockEntry -Ip "198.51.100.7/24" -Slot $script:SlotTestSlot))
        }
        return [pscustomobject]@{ StatusCode = 200; Body = (New-MockBody -Limit $script:SlotTestLimit -Entries $entries) }
    }
    if ($script:MockScenario -eq "get-failure") {
        throw "mock get failure"
    }
    if ($script:MockScenario -eq "partial-official" -and $Token -eq $tokenB) {
        throw "mock partial failure"
    }
    if ($Method -eq "GET") {
        if ($script:MockScenario -eq "hit") {
            return [pscustomobject]@{ StatusCode = 200; Body = (New-MockBody -Entries @((New-MockEntry -Ip "198.51.100.7/24"))) }
        }
        if ($script:MockScenario -eq "fixed-hit") {
            return [pscustomobject]@{ StatusCode = 200; Body = (New-MockBody -Entries @((New-MockEntry -Ip "198.51.100.7/24" -Slot 0))) }
        }
        if ($script:MockScenario -eq "wrong-slot") {
            return [pscustomobject]@{ StatusCode = 200; Body = (New-MockBody -Entries @((New-MockEntry -Ip "198.51.100.7/24" -Slot 1))) }
        }
        if ($script:MockScenario -eq "ordered") {
            if ($Token -eq $tokenA) {
                return [pscustomobject]@{ StatusCode = 200; Body = (New-MockBody -Entries @((New-MockEntry -Ip "203.0.113.2/24"))) }
            }
            return [pscustomobject]@{ StatusCode = 200; Body = (New-MockBody -Entries @((New-MockEntry -Ip "198.51.100.7/24"))) }
        }
        if ($script:MockScenario -eq "empty-slot") {
            return [pscustomobject]@{ StatusCode = 200; Body = (New-MockBody -Entries @((New-MockEntry -Ip "198.51.100.7/24" -Slot ""))) }
        }
        if ($script:MockScenario -eq "null-slot") {
            return [pscustomobject]@{ StatusCode = 200; Body = (New-MockBody -Entries @((New-MockEntry -Ip "198.51.100.7/24" -Slot $null))) }
        }
        if ($script:MockScenario -eq "bad-enabled") {
            return [pscustomobject]@{ StatusCode = 200; Body = (New-MockBody -Enabled $false -Entries @()) }
        }
        if ($script:MockScenario -eq "bad-limit") {
            return [pscustomobject]@{ StatusCode = 200; Body = (New-MockBody -Limit "5" -Entries @()) }
        }
        if ($script:MockScenario -eq "bad-whitelist") {
            return [pscustomobject]@{ StatusCode = 200; Body = (New-MockBody -CurrentIp "198.51.100.7" -Entries @()) }
        }
        if ($script:MockScenario -eq "duplicate-slots") {
            return [pscustomobject]@{ StatusCode = 200; Body = (New-MockBody -Entries @(
                (New-MockEntry -Ip "198.51.100.7/24" -Slot 0)
                (New-MockEntry -Ip "203.0.113.2/24" -Slot 0)
            )) }
        }
        if ($script:MockScenario -eq "status-missing" -or $script:MockScenario -eq "missing" -or $script:MockScenario -eq "bad-post") {
            return [pscustomobject]@{ StatusCode = 200; Body = (New-MockBody -Entries @((New-MockEntry -Ip "203.0.113.2/24"))) }
        }
        return [pscustomobject]@{ StatusCode = 200; Body = (New-MockBody -Entries @((New-MockEntry -Ip "198.51.100.7/24"))) }
    }

    if ($script:MockScenario -eq "bad-post") {
        return [pscustomobject]@{ StatusCode = 200; Body = (New-MockBody -Entries @((New-MockEntry -Ip "203.0.113.2/24"))) }
    }
    $postSlot = $null
    if ($Slot) { $postSlot = [int]$Slot }
    return [pscustomobject]@{ StatusCode = 200; Body = (New-MockBody -Entries @((New-MockEntry -Ip "198.51.100.7/24" -Slot $postSlot))) }
}

function Mock-WorkerRequest {
    [void]$script:RunOrder.Add("worker")
    if ($script:MockWorkerFail) { throw "mock worker failure" }
    return [pscustomobject]@{
        Succeeded = $true
        Ip = "198.51.100.7"
        Message = "worker mock ok"
    }
}

function Get-MockWifiState {
    if ($script:MockSsidMatched) {
        return [pscustomobject]@{
            Enabled = $true
            ReadSucceeded = $true
            Matched = $true
            MatchedSsid = "Office"
            Error = ""
        }
    }
    return [pscustomobject]@{
        Enabled = $true
        ReadSucceeded = $true
        Matched = $false
        MatchedSsid = ""
        Error = ""
    }
}

try {
    $sourceTexts = New-Object System.Collections.Generic.List[string]
    $sourcePaths = New-Object System.Collections.Generic.List[string]
    foreach ($partName in $partNames) {
        $sourcePath = Join-Path (Join-Path $repoRoot $sourceRoot) $partName
        Assert-True (Test-Path -LiteralPath $sourcePath) ("Missing Windows source: {0}" -f $partName)
        $parseCopy = Join-Path $tmpRoot ("parse-{0}" -f $partName)
        $sourceText = [System.IO.File]::ReadAllText($sourcePath, $utf8NoBom)
        [System.IO.File]::WriteAllText($parseCopy, $sourceText, $utf8Bom)
        Assert-PowerShellParses -Path $parseCopy -Message ("PowerShell syntax failed: {0}" -f $partName)
        Remove-Item -LiteralPath $parseCopy -Force
        [void]$sourceTexts.Add($sourceText.TrimEnd())
        [void]$sourcePaths.Add($sourcePath)
    }
    $compositeText = [string]::Join(([string][char]10 + [string][char]10), $sourceTexts.ToArray())
    [System.IO.File]::WriteAllText($compositePath, $compositeText + [string][char]10, $utf8Bom)
    Assert-PowerShellParses -Path $compositePath -Message "Assembled Windows asset failed PowerShell parsing."

    $officialSource = [System.IO.File]::ReadAllText((Join-Path (Join-Path $repoRoot $sourceRoot) "058-official-firewall.ps1"), $utf8NoBom)
    $allSource = [string]::Join(([string][char]10), $sourceTexts.ToArray())
    Assert-True ($officialSource.Contains("https://124.221.69.228/api/firewall")) "Official API endpoint changed."
    Assert-True ($officialSource.Contains('UseProxy = $false')) "Official HTTP client must disable proxy."
    Assert-True ($officialSource.Contains("ResponseHeadersRead")) "Official HTTP response must be bounded/streamed."
    Assert-True ($officialSource.Contains("ContentLength")) "Official HTTP content length must be bounded."
    Assert-True ($officialSource.Contains("Tls12")) "Official HTTP must require TLS 1.2."
    Assert-True ($officialSource.Contains("Enter-Po0SelfReportMutex")) "Whole-run mutex entry is missing."
    Assert-True ($officialSource.Contains("SetAccessRuleProtection") -or $allSource.Contains("SetAccessRuleProtection")) "Config ACL protection is missing."
    $runtimeSource = [System.IO.File]::ReadAllText((Join-Path (Join-Path $repoRoot $sourceRoot) "000-runtime-parameters.ps1"), $utf8NoBom)
    Assert-False ($runtimeSource -match '(?im)^\s*\[(?!switch\])[^\r\n]*\]\s*\$[A-Za-z0-9_]*Tokens?\b') "Token-value CLI parameter must not exist."
    $usageSource = [System.IO.File]::ReadAllText((Join-Path (Join-Path $repoRoot $sourceRoot) "030-config-usage-version.ps1"), $utf8NoBom)
    Assert-False ($usageSource -match "(?i)(--po0-firewall-tokens|--firewall-tokens|-Po0FirewallTokens)\s+\S") "Help must not expose token-value CLI."
    $taskSource = [System.IO.File]::ReadAllText((Join-Path (Join-Path $repoRoot $sourceRoot) "070-install-upgrade-task.ps1"), $utf8NoBom)
    Assert-True ($taskSource.Contains("-ScheduledRun")) "Scheduled task must mark scheduled runs."
    Assert-False ($taskSource -match "(?i)(Po0FirewallTokens|PO0_FIREWALL_TOKENS).*(taskArgList|ArgumentList)") "Scheduled task argv must not contain tokens."
    $manifest = [System.IO.File]::ReadAllText((Join-Path $repoRoot "tools/po0/manifests/beacon-windows.txt"), $utf8NoBom)
    Assert-True ($manifest.Contains("058-official-firewall.ps1")) "Windows manifest must include the official channel."

    . $compositePath -ConfigPath $configPath -LogPath $logPath -RunOnce
    if (-not $runningOnWindows) {
        $script:MockClientConfigAclCallCount = 0
        function Set-Po0ClientConfigAcl {
            param([string]$Path)
            Assert-True (Test-Path -LiteralPath $Path) "Config ACL mock must receive an existing temporary file."
            $script:MockClientConfigAclCallCount++
        }
    }
    function Test-IsAdmin { return $false }
    function Write-SelfReportLogLine { param($Level, $Message) }
    function Write-SelfReportInfo { param([string]$Message) }
    function Write-SelfReportCompleted { param([string]$Message) }
    function Write-SelfReportIncomplete { param([string]$Message) }
    function Show-WindowsSelfReportNotification { param($Title, $Message, $Kind) }
    function Write-SelfReportSkippedForWifiSsid { param($State) }
    function Get-OutboundIPv4 { return "198.51.100.7" }
    function Get-WifiSsidPolicyState { return (Get-MockWifiState) }
    # Exercise production dispatch and persistence, replacing only the network boundary.
    & {
        function Get-Po0FirewallStatePath { return (Join-Path $tmpRoot 'transport.json') }
        $sent = New-Object System.Collections.Generic.List[string]
        $codes = New-Object System.Collections.Generic.Queue[int]
        function Send-Po0OfficialRequest {
            param($Method, $Url)
            $sent.Add("$Method $Url")
            return [pscustomobject]@{ StatusCode = $codes.Dequeue(); Body = '{}'; WaitSeconds = 900 }
        }
        $codes.Enqueue(503)
        $codes.Enqueue(200)
        $script:Po0FirewallTokens = $tokenA
        $script:Po0FirewallRoutes = 'auto:123'
        $route = Invoke-Po0OfficialHttpRequest -Method GET -Token $tokenA
        Assert-True ($route.Route -eq "old") "Read did not switch to old API."
        Assert-True ($sent[0] -eq "GET https://43.142.1.200/api/firewall/$tokenA") "Wrong primary."
        $codes.Enqueue(200)
        $codes.Enqueue(200)
        $null = Invoke-Po0OfficialHttpRequest -Method POST -Token $tokenA -Slot '0' -Route $route.Route
        Assert-True ($sent[2] -eq "POST https://124.221.69.228/api/firewall/$tokenA/add?slot=0") "Fixed slot was lost."
        $cf = "GET https://console.po0.io/modules/servers/penguin/api/firewall.php?action=status&serviceId=123&token=$tokenA"
        $script:Po0FirewallRoutes = 'cf:123'
        $route = Invoke-Po0OfficialHttpRequest GET $tokenA
        Assert-True ($route.Route -eq 'cf' -and $sent[3] -eq $cf) "Wrong console read."
        $codes.Enqueue(200)
        $codes.Enqueue(200)
        $null = Invoke-Po0OfficialHttpRequest -Method POST -Token $tokenA -Slot '0' -Route $route.Route
        Assert-True ($sent[4] -eq ($cf.Replace('action=status','action=add') + '&slot=0')) "Wrong console action."
        Assert-True ($sent[5] -eq $cf) "Missing confirmation read."
        $codes.Enqueue(502)
        $codes.Enqueue(504)
        $codes.Enqueue(200)
        $script:Po0FirewallRoutes = 'auto:123'
        $route = Invoke-Po0OfficialHttpRequest GET $tokenA
        Assert-True ($route.Route -eq 'cf' -and $sent[8] -eq $cf) "Missing automatic console read."
        try { Invoke-Po0OfficialHttpRequest POST $tokenA -Slot '0' -Route $route.Route; throw 'unsafe' } catch { if ($_.Exception.Message -ne 'cf-slot') { throw } }
        $codes.Enqueue(503)
        $script:Po0FirewallRoutes = 'new'
        try { Invoke-Po0OfficialHttpRequest GET $tokenA; throw 'accepted failure' } catch { if ($_.Exception.Message -ne 'status') { throw } }
        foreach ($i in 1..8) { Update-Po0RequestWindow POST }
        try { Update-Po0RequestWindow POST; throw 'accepted write 11' } catch { if ($_.Exception.Message -ne 'limited') { throw } }
        $codes.Enqueue(429)
        try { Invoke-Po0OfficialHttpRequest GET $tokenA; throw 'accepted 429' } catch { if ($_.Exception.Message -ne 'limited') { throw } }
        try { Invoke-Po0OfficialHttpRequest GET $tokenA; throw 'missed cooldown' } catch { if ($_.Exception.Message -ne 'limited') { throw } }
        Assert-Equal 11 $sent.Count "Unexpected retries."
        Assert-False ((Get-Content -Raw -LiteralPath ((Get-Po0FirewallStatePath) + '.budget')).Contains($tokenA)) "Budget leaked credentials."
    }
    $script:Po0FirewallRoutes = ""
    function Invoke-Po0OfficialHttpRequest { param($Method, $Token, $Slot = ""); return (Mock-OfficialRequest -Method $Method -Token $Token -Slot $Slot) }
    function Invoke-WorkerSelfReportCore { return (Mock-WorkerRequest) }
    function Enter-Po0SelfReportMutex { $script:MutexEnterCount++; return [pscustomobject]@{ Held = $true } }
    function Exit-Po0SelfReportMutex { param($Mutex); $script:MutexExitCount++ }
    $script:MutexEnterCount = 0
    $script:MutexExitCount = 0

    Assert-True ($null -ne (Get-Command Invoke-SelfReport -CommandType Function)) "Assembled asset did not expose Invoke-SelfReport."
    Set-TestMode -Scenario "hit" -Tokens $tokenA -Worker "" -Scheduled $false
    $script:Secret = "worker-visible-fixture"
    $script:Po0FirewallTokens = "pgnfw_visible_fixture@3"
    $script:VisibleRows = New-Object System.Collections.Generic.List[string]
    function Write-PanelRow { param($Label, $Value); $script:VisibleRows.Add("$Label=$Value") }
    function Format-CurrentWifiSsidStatus { return "Fixture Wi-Fi" }
    Show-ClientConfig
    Assert-False (($script:VisibleRows -join "`n").Contains("worker-visible-fixture")) "Retired secret must not occupy the configuration UI."
    Assert-True (($script:VisibleRows -join "`n").Contains("pgnfw_visible_fixture@3")) "Local configuration must show the full official token and slot."
    $script:InputLines = New-Object System.Collections.Generic.Queue[string]
    foreach ($line in @("pgnfw_input_a@0 pgnfw_input_b@1", "pgnfw_input_c@4", "")) { $script:InputLines.Enqueue($line) }
    function Read-Host { param($Prompt); return $script:InputLines.Dequeue() }
    Read-Po0FirewallTokensInteractive
    Assert-Equal "pgnfw_input_a@0,pgnfw_input_b@1,pgnfw_input_c@4" $script:Po0FirewallTokens "Visible multiline input must preserve every account and slot."
    foreach ($sep in @('，','；','　')) {
        $previous = $script:Po0FirewallTokens
        $script:InputLines.Enqueue($tokenA + $sep + $tokenB)
        $script:InputLines.Enqueue("")
        Assert-Throws { Read-Po0FirewallTokensInteractive } "Non-ASCII delimiters must fail."
        Assert-Equal $previous $script:Po0FirewallTokens "A rejected delimiter must preserve the saved accounts."
    }
    $script:InputLines.Enqueue("bad-token")
    $script:InputLines.Enqueue("")
    Assert-Throws { Read-Po0FirewallTokensInteractive } "Invalid input must fail."
    Assert-Equal "pgnfw_input_a@0,pgnfw_input_b@1,pgnfw_input_c@4" $script:Po0FirewallTokens "Invalid input must retain saved tokens."
    $script:InputLines.Enqueue("-")
    Read-Po0FirewallTokensInteractive
    Assert-Equal "" $script:Po0FirewallTokens "A single dash must clear tokens."
    $mixedItems = @(Get-Po0FirewallTokenItems -Value " ,pgnfw_a@0 pgnfw_b@1`npgnfw_c@2; pgnfw_d@3,pgnfw_e@4;pgnfw_f, ")
    Assert-Equal 6 $mixedItems.Count "All token separators must be accepted."
    Assert-Equal "pgnfw_a@0,pgnfw_b@1,pgnfw_c@2,pgnfw_d@3,pgnfw_e@4,pgnfw_f" (ConvertTo-Po0FirewallNormalizedTokens -Items $mixedItems) "Normalized values and slots must survive."
    Set-TestMode -Scenario "hit" -Tokens $tokenA -Worker "" -Scheduled $false
    Invoke-SelfReport
    Assert-True ($script:MutexEnterCount -gt 0) "RunOnce flow did not reach the top-level report wrapper."
    Assert-Equal $script:MutexEnterCount $script:MutexExitCount "Report mutex cleanup must run in finally."

    Set-TestMode -Scenario "hit" -Tokens $tokenA -Worker ""
    $result = Invoke-Po0FirewallReport -Mode "report"
    Assert-True $result.Succeeded "GET hit should succeed."
    Assert-Equal 1 @($script:MockMethods).Count "GET hit should issue one request."
    Assert-False (@($script:MockMethods) -contains "POST") "GET hit must not POST."

    Set-TestMode -Scenario "missing" -Tokens $tokenA -Worker ""
    $result = Invoke-Po0FirewallReport -Mode "report"
    Assert-True $result.Succeeded "Missing current /24 should be added."
    Assert-Equal 2 @($script:MockMethods).Count "Missing current /24 should GET then POST."
    Assert-Equal "GET" $script:MockMethods[0] "Missing flow must GET first."
    Assert-Equal "POST" $script:MockMethods[1] "Missing flow must POST second."

    Set-TestMode -Scenario "fixed-hit" -Tokens "$tokenA@0"
    $result = Invoke-Po0FirewallReport -Mode "report"
    Assert-True $result.Succeeded "Fixed-slot hit should succeed."
    Assert-False (@($script:MockMethods) -contains "POST") "Fixed-slot hit must not POST."

    Set-TestMode -Scenario "wrong-slot" -Tokens "$tokenA@0"
    $result = Invoke-Po0FirewallReport -Mode "report"
    Assert-True $result.Succeeded "Wrong fixed slot should be repaired."
    Assert-Equal 2 @($script:MockMethods).Count "Wrong fixed slot should GET then POST."

    foreach ($scenario in @("bad-enabled", "bad-limit", "bad-whitelist", "duplicate-slots")) {
        Set-TestMode -Scenario $scenario -Tokens $tokenA
        $result = Invoke-Po0FirewallReport -Mode "report"
        Assert-False $result.Succeeded ("Invalid {0} response must fail." -f $scenario)
        Assert-Equal 1 @($script:MockMethods).Count ("Invalid {0} response should only GET." -f $scenario)
        Assert-False (@($script:MockMethods) -contains "POST") ("Invalid {0} response must not POST." -f $scenario)
    }

    Set-TestMode -Scenario "empty-slot" -Tokens $tokenA
    $result = Invoke-Po0FirewallReport -Mode "report"
    Assert-True $result.Succeeded "Empty response slot should be accepted."
    Set-TestMode -Scenario "null-slot" -Tokens $tokenA
    $result = Invoke-Po0FirewallReport -Mode "report"
    Assert-True $result.Succeeded "Null response slot should be accepted."

    Set-TestMode -Scenario "bad-post" -Tokens $tokenA
    $result = Invoke-Po0FirewallReport -Mode "report"
    Assert-False $result.Succeeded "Unconfirmed POST must fail."
    Assert-Equal 2 @($script:MockMethods).Count "Bad POST should still be GET then POST."

    Set-TestMode -Scenario "ordered" -Tokens "$tokenA,$tokenB"
    $result = Invoke-Po0FirewallReport -Mode "report"
    Assert-True $result.Succeeded "Ordered accounts should complete."
    Assert-Equal 3 @($script:MockMethods).Count "Ordered account requests count."
    Assert-Equal $tokenA $script:MockRequestTokens[0] "First account must execute first."
    Assert-Equal $tokenA $script:MockRequestTokens[1] "First account POST must stay with first token."
    Assert-Equal $tokenB $script:MockRequestTokens[2] "Second account must execute after first."

    foreach ($badTokenValue in @(
        "$tokenA,$tokenA"
        "$tokenA@0,$tokenA@0"
        "$tokenA@0,$tokenA@1"
        "$tokenA,$tokenA@0"
        "$tokenA@10"
        "$tokenA@0@1"
    )) {
        Assert-Throws { Get-Po0FirewallTokenItems -Value $badTokenValue } ("Malformed token list accepted: {0}" -f $badTokenValue)
    }
    $goodItems = @(Get-Po0FirewallTokenItems -Value "$tokenA@0,$tokenB@4")
    Assert-Equal 2 $goodItems.Count "Valid token slots should parse."

    Set-TestMode -Scenario "partial-official" -Tokens "$tokenA,$tokenB"
    $result = Invoke-Po0FirewallReport -Mode "report"
    Assert-False $result.Succeeded "Partial official result must be nonzero."
    Assert-Equal "partial" $result.Status "Partial official status."
    Assert-Equal 1 $result.SuccessCount "Partial official success count."
    Assert-Equal 1 $result.FailureCount "Partial official failure count."

    Set-TestMode -Scenario "hit" -Tokens $tokenA -Worker "https://worker.invalid/report" -Scheduled $true
    Set-TestClock 1000
    Mark-Po0FirewallAttempt
    Set-TestClock 1100
    Assert-False (Test-Po0FirewallDue) "Official due must be independent and fixed at 600 seconds."
    Set-TestClock 1600
    Assert-True (Test-Po0FirewallDue) "Official must be due at 600 seconds."
    Set-TestClock 900
    Assert-True (Test-Po0FirewallDue) "Clock rollback must be treated as due."
    Set-TestClock 1000
    $script:Po0FirewallTokens = $tokenA
    $script:Minutes = 10
    $isoTask = [pscustomobject]@{
        Triggers = @(
            [pscustomobject]@{
                Repetition = [pscustomobject]@{ Interval = "PT10M" }
            }
        )
    }
    Assert-True (Test-ScheduledReporterTaskWakeInterval -Task $isoTask) "CIM ISO8601 PT10M interval should be accepted."
    $taskArgs = @(Get-ScheduledReporterTaskArgumentList -ScriptPath (Join-Path $tmpRoot "po0.ps1"))
    Assert-True ($taskArgs -contains "-RunOnce") "Scheduled task must pass RunOnce."
    Assert-True ($taskArgs -contains "-ScheduledRun") "Scheduled task must pass ScheduledRun."
    Assert-False (($taskArgs -join " ") -match [regex]::Escape($tokenMarker)) "Scheduled task arguments must not contain tokens."

    Set-TestMode -Scenario "hit" -Tokens $tokenA -Worker "https://worker.invalid/report"
    $script:SkipWifiSsids = @("Office")
    $script:MockSsidMatched = $true
    Invoke-SelfReport
    Assert-Equal 0 @($script:MockMethods).Count "SSID skip must skip official GET."
    Assert-False (@($script:RunOrder) -contains "worker") "SSID skip must skip Worker too."

    Set-TestMode -Scenario "hit" -Tokens $tokenA -Worker "https://worker.invalid/report" -Force $true
    $script:SkipWifiSsids = @("Office")
    $script:MockSsidMatched = $true
    Invoke-SelfReport
    Assert-Equal 1 @($script:MockMethods).Count "Forced run must execute official lane."
    Assert-Equal "official" $script:RunOrder[0] "Official lane must run first."
    Assert-False (@($script:RunOrder) -contains "worker") "Retired Worker must not run."

    Set-TestMode -Scenario "hit" -Tokens $tokenA -Worker "http://bad.invalid" -OfficialOnly $true
    Invoke-SelfReport
    Assert-False (@($script:RunOrder) -contains "worker") "OfficialOnly must not execute Worker."

    Set-TestMode -Scenario "hit" -Tokens $tokenA -Worker "https://worker.invalid/report" -Force $true
    $script:MockWorkerFail = $true
    Invoke-SelfReport # retired Worker cannot affect official success
    Assert-Equal "official" $script:RunOrder[0] "Partial run must execute official first."
    Assert-False (@($script:RunOrder) -contains "worker") "Retired Worker must not run."

    Set-TestMode -Scenario "hit" -Tokens $tokenA -Scheduled $true
    Set-TestClock 500
    Mark-Po0FirewallAttempt
    Set-TestMode -Scenario "status-missing" -Tokens $tokenA -StatusOnly $true
    Set-TestClock 600
    Write-Po0FirewallState -Accounts @([pscustomobject]@{
        Index = 1
        FixedSlot = ""
        CurrentIp = "198.51.100.7/24"
        Limit = 5
        Used = 1
        Whitelist = @()
        Status = "ok"
    }) -LastOfficialAttempt 500
    Invoke-SelfReport
    Assert-Equal 1 @($script:MockMethods).Count "Status must issue one GET."
    Assert-False (@($script:MockMethods) -contains "POST") "Status must never POST."
    $statusState = Get-Po0FirewallState
    Assert-Equal 500 $statusState.LastOfficialAttempt "Status must preserve official due timestamp."
    Assert-Equal 600 $statusState.LastCheckedAt "Status must save its separate check time."
    Assert-Equal (Get-Po0DisplayConfigurationId) $statusState.ConfigurationId "Status must bind display to current account order."
    Assert-Equal 'missing' (Get-Po0DisplayOutcome $statusState.Accounts[0]) 'Successful query must not imply allowed.'
    Assert-True (@($statusState.Accounts).Count -gt 0) "Status must save sanitized Accounts."
    $statusText = Get-Content -LiteralPath (Get-Po0FirewallStatePath) -Raw -Encoding UTF8
    Assert-False ($statusText.Contains($tokenMarker)) "Token must not enter state."
    $stateText = $statusText

    # A malformed Worker URL must not prevent either an official-only menu run or the official part of a combined run.
    Set-TestMode -Scenario "hit" -Tokens $tokenA -Worker "invalid://worker" -Scheduled $false -Force $true
    Assert-True (Test-ClientConfigComplete) 'Official configuration must be usable without valid Worker settings.'
    Invoke-ChannelInteractive official
    Assert-True (@($script:RunOrder) -contains 'official') 'Official-only menu must ignore invalid Worker configuration.'
    Set-TestMode -Scenario "hit" -Tokens $tokenA -Worker "invalid://worker" -Scheduled $false -Force $true
    try { Invoke-SelfReport } catch { }
    Assert-True (@($script:RunOrder) -contains 'official') 'Combined run must execute official before Worker validation.'

    # Each automatic lane can stop independently without affecting manual runs.
    foreach ($enabled in @(@($false, $true), @($true, $false), @($false, $false))) {
        Set-TestMode -Scenario "hit" -Tokens $tokenA -Worker "https://worker.invalid/report" -Scheduled $true -Force $true
        $script:WorkerAutoEnabled = $enabled[0]
        $script:OfficialAutoEnabled = $enabled[1]
        Invoke-SelfReport
        Assert-Equal $false ([bool](@($script:RunOrder) -contains 'worker')) 'Worker automatic switch was ignored.'
        Assert-Equal ([bool]$enabled[1]) ([bool](@($script:RunOrder) -contains 'official')) 'Official automatic switch was ignored.'
        Assert-Equal $tokenA $script:Po0FirewallTokens 'Pausing must retain the Token.'
    }
    Set-TestMode -Scenario "hit" -Tokens $tokenA -Worker "https://worker.invalid/report" -Scheduled $false -Force $true
    $script:WorkerAutoEnabled = $false
    $script:OfficialAutoEnabled = $false
    $script:Po0FirewallTokens = 'pgnfw_beta@3,pgnfw_alpha@0'
    $script:Po0FirewallNames = '家庭;Office Wi-Fi'
    $script:Po0FirewallRoutes = 'new,old'
    Sync-OfficialAccountNames 'pgnfw_alpha,pgnfw_beta@0'
    Assert-Equal 'old,new' $script:Po0FirewallRoutes 'Route must follow its account.'
    function Get-Po0MenuHeight { return 0 }
    foreach ($line in @('1','4','bad','1','4','321','2','3')) { $script:InputLines.Enqueue($line) }
    Assert-Throws { Select-OfficialApi } 'Invalid service ID should not save.'
    Assert-Equal 'old,new' $script:Po0FirewallRoutes 'Invalid ID changed routes.'
    Select-OfficialApi
    $routeMenu = (Select-OfficialApi 6>&1) -join ''
    Assert-True ($routeMenu -match '(?s)\[1\]\s+自动.*\[2\]\s+43\.142\.1\.200.*\[3\]\s+124\.221\.69\.228.*\[4\]\s+Cloudflare') 'Route menu must show the addresses in fallback order.'
    Assert-True ($routeMenu.Contains('家庭 · 124.221.69.228')) 'Confirmation must show the selected address.'
    Assert-False ($routeMenu -match 'pgnfw_|[新旧]\s*IP') 'Route menu must not expose credentials or use relative labels.'
    Assert-Equal 'cf:321,old' $script:Po0FirewallRoutes 'Menu did not save independent routes.'
    Assert-Equal 'pgnfw_beta@3,pgnfw_alpha@0' $script:Po0FirewallTokens 'Channel edit changed token or slot.'
    Assert-Throws { Get-Po0FirewallTokenItems -Value 'pgnfw_alpha:old' } 'Account input must not accept route suffixes.'
    Assert-Equal 'Office Wi-Fi;家庭' $script:Po0FirewallNames 'Names must follow accounts across reorder and slot changes.'
    $script:WorkerName = '测试接收端'
    Save-ClientConfig
    $script:WorkerAutoEnabled = $true
    $script:OfficialAutoEnabled = $true
    $script:WorkerName = ''
    Load-SavedConfig
    Assert-False ((Get-Content $script:ConfigPath -Raw).Contains('WorkerAutoEnabled')) 'Retired flags must not be saved.'
    Assert-False $script:OfficialAutoEnabled 'Official pause must survive reload.'
    Assert-Equal 'Office Wi-Fi;家庭' $script:Po0FirewallNames 'Official names must survive reload.'
    Assert-Equal 'cf:321,old' $script:Po0FirewallRoutes 'Route choices must survive reload.'
    $script:WorkerAutoEnabled = $true
    $script:OfficialAutoEnabled = $true

    Set-TestMode -Scenario "hit" -Tokens $tokenA
    $script:ConfigPath = $configPath
    if (-not $runningOnWindows) { $script:MockClientConfigAclCallCount = 0 }
    Save-ClientConfig
    Assert-True (Test-Path -LiteralPath $configPath) "Config must be written."
    Assert-False (Test-Path -LiteralPath "$configPath.pre-retirement-v1") 'Saving must not duplicate credentials in a retired backup.'
    $configText = Get-Content -LiteralPath $configPath -Raw -Encoding UTF8
    Assert-True ($configText.Contains($tokenA)) "Configured token must be persisted in config."
    if ($runningOnWindows) {
        $configAcl = Get-Acl -LiteralPath $configPath
        Assert-True ([bool]$configAcl.AreAccessRulesProtected) "Token-bearing config ACL must disable inheritance."
        $configRules = @($configAcl.Access | ForEach-Object { [string]$_.IdentityReference.Value })
        Assert-True (@($configRules | Where-Object { $_ -match "S-1-5-18" -or $_ -match "SYSTEM" }).Count -gt 0) "Config ACL must retain SYSTEM."
        Assert-True (@($configRules | Where-Object { $_ -match "S-1-5-32-544" -or $_ -match "Administrators" }).Count -gt 0) "Config ACL must retain Administrators."
    }
    if (-not $runningOnWindows) {
        Assert-Equal 1 $script:MockClientConfigAclCallCount "Config ACL mock should be called once."
    }

    Assert-False ((Test-Path -LiteralPath $logPath) -and (Get-Content -LiteralPath $logPath -Raw -ErrorAction SilentlyContinue).Contains($tokenA)) "Token must not enter log."

    foreach ($brand in @('PO0 防火墙')) {
        $row = Convert-SelfReportLogLineForDisplay "[2026-10-04 12:34:56] [OK] $brand 已完成：检查完成"
        Assert-Equal '检查完成' $row.Message 'Report summary.'
        $row = Convert-SelfReportLogLineForDisplay "[2026-10-04 12:34:56] [ERROR] $brand 未完成：网络失败"
        Assert-Equal '网络失败' $row.Message 'Failure summary.'
    }
    Assert-Equal 'Beacon' (Get-ChannelTaskName official) 'Official task name'
    Assert-Equal 'Beacon - Network' (Get-NetworkReporterTaskName official) 'Network task name'

    foreach ($limit in @(1,5,6,7,8,9,10)) {
        $script:SlotTestLimit = $limit
        $script:SlotTestSlot = $limit - 1
        $script:SlotTestHit = $true
        $savedToken = "$tokenA@$($script:SlotTestSlot)"
        Assert-Equal $savedToken (ConvertTo-Po0FirewallNormalizedTokens -Items @(Get-Po0FirewallTokenItems -Value $savedToken)) 'Expanded fixed slot must survive normalization.'
        Set-TestMode -Scenario 'slot-limits' -Tokens $savedToken
        $result = Invoke-Po0FirewallReport -Mode 'report'
        Assert-True $result.Succeeded 'Expanded slot GET hit failed.'
        Assert-Equal 'GET' ($script:MockMethods -join ' ') 'Expanded hit must not POST.'
        Assert-Equal $limit $result.Accounts[0].Limit 'Account quota must be preserved.'
        $script:SlotTestHit = $false
        Set-TestMode -Scenario 'slot-limits' -Tokens $savedToken
        $result = Invoke-Po0FirewallReport -Mode 'status'
        Assert-True $result.Succeeded 'Expanded read-only missing failed.'
        Assert-Equal 'GET' ($script:MockMethods -join ' ') 'Read-only must not POST.'
        Set-TestMode -Scenario 'slot-limits' -Tokens $savedToken
        $result = Invoke-Po0FirewallReport -Mode 'report'
        Assert-True $result.Succeeded 'Expanded fixed slot POST confirmation failed.'
        Assert-Equal 'GET POST' ($script:MockMethods -join ' ') 'Expanded report must remain GET first.'
    }
    foreach ($pair in @(@(5,5),@(6,9))) {
        $script:SlotTestLimit = $pair[0]
        $script:SlotTestSlot = $pair[1]
        $script:SlotTestHit = $false
        Set-TestMode -Scenario 'slot-limits' -Tokens "$tokenA@$($pair[1])"
        $result = Invoke-Po0FirewallItem -Item @(Get-Po0FirewallTokenItems -Value $script:Po0FirewallTokens)[0] -Index 1 -Mode 'report'
        Assert-False $result.Succeeded 'Fixed slot beyond account quota was accepted.'
        Assert-Equal 'GET' ($script:MockMethods -join ' ') 'Out-of-quota slot must not POST.'
        Assert-True $result.Message.Contains('指定槽位超出账号额度') 'Quota error must be explicit.'
        Assert-Equal 'failed' $result.State.Status 'Out-of-quota configuration cannot cache a successful state.'
    }
    foreach ($limit in @(6,10)) {
        $entries = @(for ($slot = 0; $slot -lt $limit; $slot++) { New-MockEntry -Ip "192.0.2.$slot/24" -Slot $slot })
        $parsed = ConvertFrom-Po0FirewallResponse -Body (New-MockBody -Limit $limit -Entries $entries)
        Assert-Equal $limit @($parsed.Entries).Count 'Complete expanded whitelist was rejected.'
    }
    foreach ($invalidLimit in @(0,11,5.5,'6',$null)) {
        Assert-Throws { ConvertFrom-Po0FirewallResponse -Body (New-MockBody -Limit $invalidLimit) } 'Invalid quota was accepted.'
    }
    foreach ($invalidSlot in @(6,10,-1,0.5,'5',$true)) {
        Assert-Throws { ConvertFrom-Po0FirewallResponse -Body (New-MockBody -Limit 6 -Entries @((New-MockEntry -Ip '198.51.100.7/24' -Slot $invalidSlot))) } 'Invalid response slot was accepted.'
    }
    Assert-Throws { ConvertFrom-Po0FirewallResponse -Body (New-MockBody -Limit 1 -Entries @((New-MockEntry -Ip '198.51.100.7/24'),(New-MockEntry -Ip '203.0.113.0/24'))) } 'Whitelist over account quota was accepted.'
    Write-Host "Windows official firewall mock tests passed."
} catch {
    Write-Host $_.ScriptStackTrace
    Write-Error $_.Exception.Message
    exit 1
} finally {
    foreach ($name in $script:EnvironmentNames) {
        if ($script:SavedEnvironment.ContainsKey($name)) {
            Set-Item -LiteralPath ("Env:{0}" -f $name) -Value $script:SavedEnvironment[$name]
        } else {
            Remove-Item -LiteralPath ("Env:{0}" -f $name) -ErrorAction SilentlyContinue
        }
    }
    if (Test-Path -LiteralPath $tmpRoot) {
        Remove-Item -LiteralPath $tmpRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
}
