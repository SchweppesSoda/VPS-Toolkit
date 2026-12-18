function Assert-BeaconFile {
    param([string]$Path)
    $item = Get-Item -LiteralPath $Path -Force -ErrorAction Stop
    if ($item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        throw "拒绝替换目录或链接：$Path"
    }
}

function Assert-BeaconScriptDestination {
    param([string]$Path)
    Assert-BeaconFile $Path
    if (-not (Select-String -LiteralPath $Path -SimpleMatch '$ScriptName = "po0-outbound-ip-report"' -Quiet -Encoding UTF8)) {
        throw "目标已被其它文件占用：$Path"
    }
}

function Get-BeaconWindowsIdentity {
    return [Security.Principal.WindowsIdentity]::GetCurrent()
}
