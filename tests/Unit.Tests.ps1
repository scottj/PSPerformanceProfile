param([string]$OutFile)
. (Join-Path $PSScriptRoot 'Common.ps1')
. (Join-Path $Root 'lib\WindowsProvider.ps1')
Test 'child exit codes 0 and 7 survive' { Equal 0 (Invoke-WppChild "$env:SystemRoot\System32\cmd.exe" '/d /c exit 0'); Equal 7 (Invoke-WppChild "$env:SystemRoot\System32\cmd.exe" '/d /c exit 7') }
Test 'elevated helper rejects anything but GUIDs and numbers' {
    foreach ($bad in '/delete x&calc', '/delete "a"', 'delete 1', "/delete 1`n/x") { $e = $null; try { Invoke-WppElevatedPowercfg @($bad) } catch { $e = $_ }; True ($e.Exception.Message -match 'Unsafe') $bad }
}
Test 'zero GUID is a value; null and junk are unknown' { Equal $Neutral (ConvertTo-WppGuid $Neutral); True ($null -eq (ConvertTo-WppGuid $null)) null; True ($null -eq (ConvertTo-WppGuid '')) empty; True ($null -eq (ConvertTo-WppGuid 'x')) junk }
Test 'index comparison separates AC, DC, missing and unreadable' { $d = @(Compare-WppIndices @{ a = '1|2'; b = '1|1'; c = 'E2|E2' } @{ a = '1|3'; c = '0|E2' }); Equal 4 $d.Count; Equal DC ($d | Where-Object setting -EQ a).supply }
$topology = 0..9 | ForEach-Object { [pscustomobject]@{ Id = $_; Efficiency = [int]($_ -lt 4); Llc = $(if ($_ -ge 8) { 8 } else { 0 }) } }
$class = Get-WppCpuClass $topology
function Window([int]$Count = 15) { foreach ($n in 1..$Count) { $a = @{}; $b = @{}; 0..9 | ForEach-Object { $a["$_"] = $_ -ge 8; $b["$_"] = $_ -ge 8 }; [pscustomobject]@{ Time = $n; CpuSet = $a; Pdh = $b; Changed = @() } } }
Test 'topology classes' { Equal '0,1,2,3' ($class.P -join ','); Equal '4,5,6,7' ($class.E -join ','); Equal '8,9' ($class.LPE -join ',') }
Test 'parking pass needs all P and standard E observations; LP-E may park' { $r = Measure-WppParking $class @(Window) 15; Equal pass $r.verdict; Equal 60 $r.observed.P; Equal 60 $r.observed.E; Equal 30 $r.parked.LPE }
Test 'one parked core fails' { $s = @(Window); $s[3].CpuSet['5'] = $true; $s[3].Pdh['5'] = $true; Equal fail (Measure-WppParking $class $s 15).verdict }
Test 'missing sample, missing CPU, discrepancy and ambiguity invalidate the window' {
    Equal insufficient-data (Measure-WppParking $class @(Window 14) 15).verdict
    $s = @(Window); $s[0].Pdh.Remove('1'); Equal insufficient-data (Measure-WppParking $class $s 15).verdict
    $s = @(Window); $s[0].Pdh['1'] = $true; $r = Measure-WppParking $class $s 15; Equal insufficient-data $r.verdict; Equal 1 $r.discrepancies.Count
    $s = @(Window); $s[0].Changed = @('1'); Equal insufficient-data (Measure-WppParking $class $s 15).verdict
}
Test 'verify separates policy from parking' {
    $w = New-FakeWorld; [void](Invoke-Fake $w Install); [void](Expect (Invoke-Fake $w Verify) 7); [void](Invoke-Fake $w Performance)
    $r = Expect (Invoke-Fake $w Verify) 0; Equal pass $r.data.policy; Equal pass $r.data.parking
}
Test 'atomic write replaces content and leaves no temp files' { $w = New-FakeWorld; $p = Join-Path $w.Dir 'a b.json'; Write-WppAtomic $p 'one'; Write-WppAtomic $p 'two'; Equal two ([IO.File]::ReadAllText($p)); Equal 0 @([IO.Directory]::GetFiles($w.Dir, '*.tmp')).Count }
Test 'real shortcuts are created in a temp folder, use pwsh -NoProfile, and only ours are removed' {
    $w = New-FakeWorld; $p = New-WppWindowsProvider; $d = Join-Path $w.Dir 'menu'; $i = Join-Path $w.Dir 'program files'
    & $p.SetShortcuts $d $i; $l = (New-Object -ComObject WScript.Shell).CreateShortcut((Join-Path $d 'Restore everyday.lnk'))
    True ($l.TargetPath -match 'pwsh\.exe$') $l.TargetPath; Equal "-NoProfile -File `"$i\PSPerformanceProfile.ps1`" Restore -Pause" $l.Arguments
    [IO.File]::WriteAllText((Join-Path $d 'other.txt'), 'x'); & $p.RemoveShortcuts $d $i; Equal 'other.txt' ((Get-ChildItem -LiteralPath $d).Name -join ',')
}
Test 'machine.json: missing, incomplete or match-anything files are refused before writes' {
    $w = New-FakeWorld; $f = Join-Path $w.Dir 'machine.json'; $good = [IO.File]::ReadAllText($f)
    foreach ($bad in $null, '{', '{}', $good.Replace('Testbook 1', ''), $good.Replace('Testbook 1', '.*'), $good.Replace($Balanced, 'REPLACE')) {
        if ($null -eq $bad) { [IO.File]::Delete($f) } else { [IO.File]::WriteAllText($f, $bad) }
        [void](Expect (Invoke-Fake $w Install) 2); Equal 0 (Get-World $w).writes; [void](Expect (Invoke-Fake $w Status) 0)
    }
}
Test 'configure describes the computer, and the result installs without baseline warnings' {
    $w = New-FakeWorld; Edit-World $w { param($s) $s.model = 'Example (Corp) Book+ 1.5' }; $f = Join-Path $w.Dir 'machine.json'; [IO.File]::Delete($f)
    [void](Expect (Invoke-Fake $w Configure @{ WhatIf = $true }) 0); True (-not (Test-Path -LiteralPath $f)) 'WhatIf wrote nothing'
    [void](Expect (Invoke-Fake $w Configure) 0); Equal 0 (Get-World $w).writes 'system writes'; True (-not (Test-Path -LiteralPath $w.State)) 'no state folder'
    $m = [IO.File]::ReadAllText($f) | ConvertFrom-Json; Equal '10,0,40,40' (($m.baseline.ac.CPMINCORES, $m.baseline.ac.CPMINCORES1, $m.baseline.ac.PERFEPP, $m.baseline.ac.PERFEPP1) -join ','); Equal '0,1,2,3|4,5,6,7|8,9' (($m.topology.P -join ','), ($m.topology.E -join ','), ($m.topology.LPE -join ',') -join '|')
    $r = Expect (Invoke-Fake $w Install) 0; Equal 0 @($r.warnings).Count 'warnings'; [void](Expect (Invoke-Fake $w Performance) 0); [void](Expect (Invoke-Fake $w Verify) 0)
    [void](Expect (Invoke-Fake $w Configure @{ AcceptConflict = $true }) 4)  # Never record performance settings as everyday.
    [void](Expect (Invoke-Fake $w Restore) 0); Edit-World $w { param($s) $s.model = 'Example (Corp) Book+ 1.50' }; [void](Expect (Invoke-Fake $w Install) 2)
}
Test 'configure never replaces machine.json without agreement, and then keeps the old one' {
    $w = New-FakeWorld; $f = Join-Path $w.Dir 'machine.json'; $before = [IO.File]::ReadAllText($f)
    [void](Expect (Invoke-Fake $w Configure) 4); Equal $before ([IO.File]::ReadAllText($f))
    [void](Expect (Invoke-Fake $w Configure @{ AcceptConflict = $true; WhatIf = $true }) 0); Equal $before ([IO.File]::ReadAllText($f))
    [void](Expect (Invoke-Fake $w Configure @{ AcceptConflict = $true }) 0); True ($before -ne [IO.File]::ReadAllText($f)) 'replaced'
    Equal $before ([IO.File]::ReadAllText(@([IO.Directory]::GetFiles($w.Dir, 'machine.json.*.old'))[0]))
}
Test 'configure flags generic model names and single-type processors, and refuses unreadable state' {
    $w = New-FakeWorld; Edit-World $w { param($s) $s.model = 'System manufacturer System Product Name' }; $r = Expect (Invoke-Fake $w Configure @{ AcceptConflict = $true }) 0; True ($r.warnings -match 'generic model') 'warned'
    $c = Get-WppCpuClass (0..3 | ForEach-Object { [pscustomobject]@{ Id = $_; Efficiency = 0; Llc = 0 } }); Equal '0,1,2,3||' (($c.P -join ','), ($c.E -join ','), ($c.LPE -join ',') -join '|')
    Edit-World $w { param($s) $s.faults['read-ac'] = 1 }; [void](Expect (Invoke-Fake $w Configure @{ AcceptConflict = $true }) 1)
}
Complete-Suite 'Unit' $OutFile
