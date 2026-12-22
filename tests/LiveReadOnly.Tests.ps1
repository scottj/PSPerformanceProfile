param([string]$OutFile)
# Real Windows calls, reads only. Safe on any PC; it is not hardware acceptance.
. (Join-Path $PSScriptRoot 'Common.ps1')
. (Join-Path $Root 'lib\WindowsProvider.ps1')
$p = New-WppWindowsProvider
$pwsh = Join-Path $PSHOME 'pwsh.exe'; $cli = Join-Path $Root 'PSPerformanceProfile.ps1'
Test 'provider and powercfg agree on the active plan' { $t = & "$env:SystemRoot\System32\powercfg.exe" /getactivescheme; True ("$t" -match (& $p.GetActiveScheme).Value) "$t" }
Test 'fake and Windows providers expose the same operations' { Equal ((New-FakeProvider 'x').Keys | Sort-Object | Join-String -Separator ',') ($p.Keys | Sort-Object | Join-String -Separator ',') }
Test 'all indices are readable, including the four policy settings' { $i = & $p.ReadIndices (& $p.GetActiveScheme).Value; True ($i.Count -gt 100) "count $($i.Count)"; foreach ($s in '0cc5b647-c1df-4637-891a-dec35c318583', '36687f9e-e3a5-4dbf-b1dc-15eb381c6864') { True ($i["$Sub/$s"] -match '^\d+\|\d+$') $s } }
Test 'an absent plan reads as errors, never as zeros' { $i = & $p.ReadIndices ([guid]::NewGuid().ToString()); True (@($i.Values | Where-Object { $_ -notmatch '^E\d+\|E\d+$' }).Count -eq 0) 'all errors' }
Test 'CPU sets and PDH report the same logical processors' { $s = @(& $p.SampleParking 2 500 $false); Equal 2 $s.Count; Equal (($s[1].CpuSet.Keys | Sort-Object) -join ',') (($s[1].Pdh.Keys | Sort-Object) -join ',') }
Test 'Configure describes this real computer in a form Install accepts' {
    $w = New-FakeWorld live; $f = Join-Path $w.Dir 'real.json'; $o = @{ Provider = $p; StateDir = $w.State; MachineFile = $f }
    $r = Expect (Invoke-WppAction -Action Configure -Ctx (New-WppContext @o)) 0; True ($r.data.machine.topology.P.Count -gt 0) 'has performance cores'
    # Preview only. Denied (3) is Windows' answer in a remote session, and comes after the hardware and baseline checks.
    $i = Invoke-WppAction -Action Install -Ctx (New-WppContext @o -WhatIf); True ($i.exitCode -in 0, 3) $i.message; Equal 0 @($i.warnings).Count
}
Test 'Status -Json is clean JSON with exit 0' { $o = & $pwsh -NoProfile -File $cli Status -Json; Equal 0 $LASTEXITCODE; Equal Status (($o -join "`n") | ConvertFrom-Json).action }
Test 'Windows PowerShell 5.1 is refused with exit 2' { $policy = Get-ExecutionPolicy; $o = & "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy $policy -File $cli Performance -Json; Equal 2 $LASTEXITCODE; Equal Unsupported (($o -join "`n") | ConvertFrom-Json).outcome }
Complete-Suite 'LiveReadOnly' $OutFile 'live read-only'
