function Get-Po0MenuHeight {
    if ($Host.Name -ne 'ConsoleHost' -or $script:Po0FirewallScheduledRun -or $env:TERM -eq 'dumb') { return 0 }
    try {
        if ([Console]::IsInputRedirected -or [Console]::IsOutputRedirected -or [Console]::WindowWidth -lt 34) { return 0 }
        if ([Console]::WindowHeight -ge 20) { return [Console]::WindowHeight }
    } catch {}
    return 0
}

# One alternate buffer per session. Clearing a frame alone leaves the shell
# command in scrollback, and clearing scrollback would destroy user history.
$script:Po0MenuScreenActive = $false

function Start-Po0Menu {
    if (-not (Get-Po0MenuHeight)) { return }
    try {
        if (-not (Test-Po0VirtualTerminal)) { [Console]::Clear(); return }
        if (-not $script:Po0MenuScreenActive) {
            $script:Po0MenuScreenActive = $true
            [Console]::Write(('{0}[?1049h' -f [char]27))
        }
        [Console]::Write(('{0}[H{0}[2J' -f [char]27))
    } catch {}
}

function Exit-Po0MenuScreen {
    if (-not $script:Po0MenuScreenActive) { return }
    try { [Console]::Write(('{0}[0m{0}[?1049l' -f [char]27)) } catch {}
    $script:Po0MenuScreenActive = $false
}

# The key handler is console-independent. A shortcut takes precedence only
# after Enter, so cancelling it leaves the previous selection intact.
function Step-Po0MenuKey {
    param($State, $Key)
    $char = [string]$Key.KeyChar
    if ($Key.Key -eq 'Enter') {
        if ($State.Pending) { return $State.Pending }
        return [string]$State.Focus
    }
    if ($Key.Key -eq 'Escape') {
        if (-not $State.Pending) { return '0' }
        $State.Pending = ''
        return
    }
    if ($Key.Key -eq 'Backspace') {
        if ($State.Pending) { $State.Pending = $State.Pending.Substring(0, $State.Pending.Length - 1) }
        return
    }
    if ($char -eq 'q') { return '0' }
    if ($char -in @('m','?')) { return 'm' }
    if ($Key.Key -eq 'UpArrow' -or $char -eq 'k') { $State.Focus = ($State.Focus + $State.Max) % ($State.Max + 1) }
    elseif ($Key.Key -eq 'DownArrow' -or $char -eq 'j') { $State.Focus = ($State.Focus + 1) % ($State.Max + 1) }
    elseif ($Key.Key -eq 'Home') { $State.Focus = 1 }
    elseif ($Key.Key -eq 'End') { $State.Focus = 0 }
    else {
        if ($char -ne [string][char]0 -and $State.Pending.Length -lt 3) { $State.Pending += $char }
        return
    }
    $State.Pending = ''
}

# Only interactive VT hosts get the block lettering and painted selection.
# Compose each line once. Cursor movement swaps two strings without measuring text.
function Get-BeaconPalette {
    if (-not (Test-Po0UiBold)) { return }
    $e = [string][char]27
    return @{
        Reset="$e[0m"; Accent="$e[38;5;81m"; Title="$e[1;38;5;231m"
        Detail="$e[22;38;5;153m"; Focus="$e[48;2;24;53;78m"
        Key="$e[48;2;34;50;72;38;5;117m"; Dim="$e[2m"
        Rule="$e[38;5;239m"
    }
}

function Write-Po0MenuRow {
    param($Item, [bool]$Selected)
    if ($Item['Active']) {
        $text = if ($Selected) { $Item.Active } else { $Item.Normal }
        Write-Po0UiText $text -NoNewline
    } elseif ($Selected) {
        Write-Po0UiText "  > $($Item.Number)  $($Item.Label)$($Item.Hint)" Cyan -NoNewline
    } else {
        Write-Po0UiText "    $($Item.Number)  " -Dim -NoNewline
        Write-Po0UiText $Item.Label -NoNewline
        if ($Item.Hint) { Write-Po0UiText $Item.Hint -Dim -NoNewline }
    }
}

function Write-Po0MenuControls {
    param($State)
    $width = [Math]::Min($State.Width - 2, 76)
    $back = $State.Back -replace '主菜单$',''
    $palette = $State.Palette
    $text = if ($State.Pending) {
        if ($State.Highlight -lt 0) { "  请输入 0-$($State.Max)   Esc 清除" }
        else { "  > $($State.Pending)   Enter 确认   Esc 清除" }
    } elseif ($palette -and $State.Width -ge 54) {
        "   ↑↓  移动    Enter  确认    M  刷新    Q  $back"
    } elseif ($State.Width -ge 48) {
        "  ↑↓ 移动    Enter 确认    M 刷新    Q $back"
    } else { "  J/K  Enter  M 刷新  Q $back" }
    if ($State.Width -ge 70 -and $State.Back -eq '退出') {
        $version = if (-not $palette -and $State.Width -ge 78) { "Beacon $ScriptVersion" } else { $ScriptVersion }
        $text = (Format-Po0Cell $text ($width - $version.Length)) + $version
    }
    $text = Format-Po0Cell $text $width
    if ($palette -and -not $State.Pending -and $State.Width -ge 54) {
        $text = $text -replace ' (↑↓|Enter|M|Q) ', ($palette.Reset + $palette.Key + ' $1 ' + $palette.Reset + $palette.Dim)
        Write-Po0UiText ($text + $palette.Reset) -NoNewline
    } else {
        Write-Po0UiText $text -Dim:(!$State.Pending) -NoNewline
    }
}

function Read-Po0MenuNavigation {
    param($State, $Items)
    $oldCtrlC = $null
    try {
        $bottom = [Console]::CursorTop
        $top = $bottom - $State.Rows
        if ($top -lt 0) { return 'm' }
        # A processed Ctrl+C can leave ReadKey blocked until the next key
        # on Windows PowerShell 5.1. Handle it here, then restore line input.
        $oldCtrlC = [Console]::TreatControlCAsInput
        [Console]::TreatControlCAsInput = $true
        Write-Po0MenuControls $State
        while ($true) {
            $key = [Console]::ReadKey($true)
            if ($key.KeyChar -eq [char]3) { exit 130 }
            if ((Get-Po0DisplayWidth) -ne $State.Width -or (Get-Po0MenuHeight) -ne $State.Height) { return 'm' }
            $previous = $State.Highlight
            $pending = $State.Pending
            $choice = Step-Po0MenuKey $State $key
            if ($null -ne $choice) { return $choice }
            $State.Highlight = $State.Focus
            if ($State.Pending) {
                $State.Highlight = -1
                if ($State.Pending -match '^[0-9]$' -and [int]$State.Pending -le $State.Max) {
                    $State.Highlight = [int]$State.Pending
                }
            }
            if ($previous -ne $State.Highlight) {
                if ($State.Palette) {
                    # Both rows are already padded. Paint them in one VT write.
                    $frame = ''
                    foreach ($index in @($previous, $State.Highlight)) {
                        if ($index -lt 0) { continue }
                        $item = $Items[$index]
                        $line = if ($index -eq $State.Highlight) { $item.Active } else { $item.Normal }
                        $frame += ("`r{0}[{1}A{2}`r{0}[{1}B" -f [char]27, ($State.Rows - $item.Row), $line)
                    }
                    [Console]::Write($frame)
                } else {
                    foreach ($index in @($previous, $State.Highlight)) {
                        if ($index -lt 0) { continue }
                        [Console]::SetCursorPosition(0, $top + $Items[$index].Row)
                        Write-Po0MenuRow $Items[$index] ($index -eq $State.Highlight)
                    }
                    [Console]::SetCursorPosition(0, $bottom)
                }
            }
            if ($pending -ne $State.Pending) {
                [Console]::SetCursorPosition(0, $bottom)
                Write-Po0MenuControls $State
            }
        }
    } catch [System.ArgumentOutOfRangeException] { return 'm' }
    finally {
        if ($null -ne $oldCtrlC) { [Console]::TreatControlCAsInput = $oldCtrlC }
        Write-Po0UiText ''
    }
}

# Each entry supplies section|action|hint. Derive shortcuts and bounds from
# display order, with zero reserved for the final back/exit action.
function Read-Po0Menu {
    param([ref]$Focus, [string]$Back, [string[]]$Entries)
    $max = $Entries.Count
    $state = @{
        Focus=$Focus.Value; Highlight=$Focus.Value; Pending=''; Max=$max; Back=$Back
        Width=Get-Po0DisplayWidth; Height=Get-Po0MenuHeight; Rows=0
    }
    $palette = if ($state.Height) { Get-BeaconPalette }
    $state.Palette = $palette
    $right = [Math]::Min($state.Width - 2, 76)
    $main = $Back -eq '退出'
    $column = if ($main) { 20 } else { 26 }
    $hintWidth = if ($main) { 54 } else { 64 }
    $items = @{}
    $rule = if ($palette) { '  ' + $palette.Rule + ('─' * ($right - 2)) + $palette.Reset }
    # Flush the prepared menu in a single host write before reading CursorTop.
    if ($palette) { $frame = [Text.StringBuilder]::new() }
    if ($palette -and $main -and $state.Height -ge 22) {
        if ($state.Height -ge 24) { [void]$frame.AppendLine(); $state.Rows++ }
        [void]$frame.AppendLine($rule)
        $state.Rows++
    }
    for ($i = 1; $i -le $max + 1; $i++) {
        $number = $i % ($max + 1)
        if ($number) { $section, $label, $hint = $Entries[$i - 1] -split '\|', 3 }
        else { $section, $label, $hint = '', $Back, '' }
        if ($section -or -not $number) {
            if ($palette) { [void]$frame.AppendLine() } else { Write-Po0UiText '' }
            $state.Rows++
            if ($section -and -not $state.Height) {
                Write-Po0UiText "  $section" -Bold
                $state.Rows++
            }
        }
        if ($state.Height) {
            if ($hint -and $state.Width -ge $hintWidth) {
                $hint = (' ' * [Math]::Max(2, $column - (Get-Po0CellWidth $label))) + $hint
            } elseif ($label -eq '查看本机配置') { $hint = '  含 Token' }
            elseif ($label -eq '查询白名单') { $hint = '  只读' }
            else { $hint = '' }
            $items[$number] = @{Number=$number; Label=$label; Hint=$hint; Row=$state.Rows}
            if ($palette) {
                $pad = ' ' * [Math]::Max(0, $right - 7 - (Get-Po0CellWidth ($label + $hint)))
                $items[$number].Active = "  $($palette.Focus)$($palette.Accent)▌ $number  $($palette.Title)$label$($palette.Detail)$hint$pad$($palette.Reset)"
                $items[$number].Normal = "    $($palette.Dim)$number  $($palette.Reset)$label$($palette.Dim)$hint$pad$($palette.Reset)"
                if ($number -eq $state.Focus) { [void]$frame.AppendLine($items[$number].Active) }
                else { [void]$frame.AppendLine($items[$number].Normal) }
            } else {
                Write-Po0MenuRow $items[$number] ($number -eq $state.Focus)
                Write-Po0UiText ''
            }
        } else {
            if ($label -eq '查看本机配置') { $label += '（含完整 Token）' }
            if ($label -eq '查询白名单') { $label += '（只读）' }
            Write-MenuItem $number $label
        }
        $state.Rows++
    }
    if ($state.Height) {
        if ($palette) {
            if ($main -and $state.Height -ge 23) { [void]$frame.AppendLine(); $state.Rows++ }
            Write-Po0UiText ($frame.Append($rule).ToString())
        }
        else { Write-Po0UiText '' }
        $state.Rows++
        $choice = Read-Po0MenuNavigation $state $items
        $Focus.Value = $state.Focus
    } else {
        $choice = Read-Host "请选择 [0-$max]"
        if ($null -eq $choice) { return '0' }
        $choice = $choice.Trim()
    }
    if ($choice -eq 'q') { return '0' }
    if ($choice -eq '?') { return 'm' }
    if ($choice -match '^[1-9]$' -and [int]$choice -le $max) { $Focus.Value = [int]$choice }
    return $choice
}
