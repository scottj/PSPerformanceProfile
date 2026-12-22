# Example outputs. Everything from the fake provider is labelled as mock.
. (Join-Path $PSScriptRoot 'Common.ps1')
$out = Join-Path $Root 'examples'; [void][IO.Directory]::CreateDirectory($out)
$w = New-FakeWorld examples
$steps = foreach ($a in 'Status', 'Install', 'Performance', 'Status', 'Verify', 'Restore', 'Uninstall') { Invoke-Fake $w $a }
[ordered]@{ source = 'MOCK: fake Windows provider, not a hardware run'; results = $steps } | ConvertTo-Json -Depth 12 | Set-Content -LiteralPath (Join-Path $out 'lifecycle.mock.json')
@('MOCK EXAMPLE. The real card is generated on your computer from its live state.', '') + [IO.File]::ReadAllLines((Join-Path $w.State 'RECOVERY.txt')) | Set-Content -LiteralPath (Join-Path $out 'RECOVERY.mock.txt')
$env:WPP_EXAMPLE_DIR = Join-Path $out 'bench-simulated'
if (-not (Test-Path -LiteralPath $env:WPP_EXAMPLE_DIR)) { & (Join-Path $PSHOME 'pwsh.exe') -NoProfile -File (Join-Path $PSScriptRoot 'Bench.Tests.ps1') -Shard 2/4 }
