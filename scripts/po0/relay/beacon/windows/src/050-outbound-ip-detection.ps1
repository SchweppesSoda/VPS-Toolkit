function Get-IpCheckStatePath {
    return (Join-Path (Get-DefaultDataDir) "ip-check-index.txt")
}
