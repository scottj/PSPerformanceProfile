param([string]$File, [string]$State, [string]$Mutex, [string]$Action)
. (Join-Path $PSScriptRoot 'Common.ps1')
$r = Invoke-Fake ([pscustomobject]@{ Dir = (Split-Path $File); File = $File; State = $State; Mutex = $Mutex }) $Action
$r | ConvertTo-Json -Depth 8
exit $r.exitCode
