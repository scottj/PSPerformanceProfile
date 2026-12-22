param([string]$OutFile)
# The performance function, against a stub that echoes its arguments, then against the real CLI (read-only actions).
. (Join-Path $PSScriptRoot 'Common.ps1')
. (Join-Path $Root 'shell\performance.ps1')
$w = New-FakeWorld shell; $env:LOCALAPPDATA = $w.Dir; $home1 = Join-Path $w.Dir 'Programs\PSPerformanceProfile'
Test 'a missing installation is a clear error' { $e = $null; try { performance status } catch { $e = $_ }; True ("$e" -match 'Utility not found') "$e" }
[void][IO.Directory]::CreateDirectory($home1)
[IO.File]::WriteAllText((Join-Path $home1 'PSPerformanceProfile.ps1'), '"$args"; exit [int]$env:WPP_STUB_EXIT')
$env:WPP_STUB_EXIT = '0'
Test 'every action maps to its CLI action, and the default is Status' {
    Equal 'Status' (performance)
    $map = [ordered]@{ status = 'Status'; on = 'Performance'; off = 'Restore'; restore = 'Restore'; recover = 'Recover'; toggle = 'Toggle'; verify = 'Verify'; benchmark = 'Verify -Load'; uninstall = 'Uninstall' }
    foreach ($k in $map.Keys) { Equal $map[$k] (performance $k) $k }
}
Test 'options pass through' { Equal "Recover -Json -WhatIf -AcceptConflict -FallbackScheme $Balanced" (performance recover -Json -WhatIf -AcceptConflict -FallbackScheme $Balanced) }
Test 'uninstall previews with -WhatIf, and mentions the profile only after a real removal' {
    Equal 'Uninstall -WhatIf' ((performance uninstall -WhatIf *>&1) -join '|'); Equal 'Uninstall -Json' ((performance uninstall -Json *>&1) -join '|')
    True (((performance uninstall *>&1) -join '|') -match 'remove that line') 'reminder'
}
Test 'exit codes survive, and -Json adds nothing to the output' {
    foreach ($c in 4, 6, 7) { $env:WPP_STUB_EXIT = "$c"; [void](performance on 3>&1 6>&1); Equal $c $LASTEXITCODE; Equal 'Performance -Json' ((performance on -Json *>&1) -join '|') }
}
Test 'the real CLI accepts what the function sends' {
    foreach ($f in 'PSPerformanceProfile.ps1', 'lib\Core.psm1', 'lib\WindowsProvider.ps1', 'lib\Native.cs') { $to = Join-Path $home1 $f; [void][IO.Directory]::CreateDirectory((Split-Path $to)); Copy-Item -LiteralPath (Join-Path $Root $f) -Destination $to -Force }
    $r = (performance status -Json) -join "`n" | ConvertFrom-Json; Equal 0 $LASTEXITCODE; Equal Status $r.action
    $r = (performance recover -Json -WhatIf -FallbackScheme $Balanced) -join "`n" | ConvertFrom-Json; Equal Recover $r.action; Equal True $r.whatIf
}
Complete-Suite 'Shell' $OutFile
