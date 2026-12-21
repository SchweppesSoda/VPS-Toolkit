$ErrorActionPreference = 'Stop'
# Includes unchanged-entry refresh, independent intervals and removal.
& (Join-Path $PSScriptRoot 'test-client-channel-schedules.ps1')
