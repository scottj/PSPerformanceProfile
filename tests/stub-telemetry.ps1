param([string]$Dir)
# Stands in for telemetry.ps1 where the test is about run control, not measurement.
[IO.File]::WriteAllText((Join-Path $Dir 'windows.csv'), "time,counter,instance,value`nt1,parkedP,all,0`n"); [IO.File]::WriteAllText((Join-Path $Dir 'ready'), '')
while (-not (Test-Path -LiteralPath (Join-Path $Dir 'stop'))) { Start-Sleep -Milliseconds 50 }
