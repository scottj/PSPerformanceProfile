param([string]$OutFile)
. (Join-Path $PSScriptRoot 'Common.ps1')
Test 'install twice leaves everyday active and creates one plan with only four AC changes' {
    $w = New-FakeWorld; $before = Get-World $w
    $a = Expect (Invoke-Fake $w Install) 0; $b = Expect (Invoke-Fake $w Install) 0
    Equal $a.data.planGuid $b.data.planGuid; Assert-Everyday $w 2
    $s = Get-World $w; $d = @(Compare-WppIndices $before.schemes[$Balanced].idx $s.schemes[$a.data.planGuid].idx)
    Equal 4 $d.Count 'changed indices'; Equal 0 @($d | Where-Object supply -EQ 'DC').Count 'DC changes'; Equal 3 $s.shortcuts.Count
    True (Test-Path -LiteralPath (Join-Path $w.State 'RECOVERY.txt')) 'recovery card exists'
}
Test 'ten cycles with double-clicks keep one snapshot; uninstall twice leaves no orphan' {
    $w = New-FakeWorld; $before = Get-World $w; [void](Expect (Invoke-Fake $w Install) 0)
    foreach ($i in 1..10) {
        [void](Expect (Invoke-Fake $w Performance) 0); $j1 = [IO.File]::ReadAllText((Join-Path $w.State 'journal.json'))
        [void](Expect (Invoke-Fake $w Performance) 0); Equal $j1 ([IO.File]::ReadAllText((Join-Path $w.State 'journal.json'))) 'snapshot'
        Equal $Neutral (Get-World $w).ac
        [void](Expect (Invoke-Fake $w Restore) 0); [void](Expect (Invoke-Fake $w Restore) 0); Assert-Everyday $w 2
    }
    [void](Expect (Invoke-Fake $w Uninstall) 0); [void](Expect (Invoke-Fake $w Uninstall) 0); Assert-Everyday $w 1
    $after = Get-World $w; Equal 0 @(Compare-WppIndices $before.schemes[$Balanced].idx $after.schemes[$Balanced].idx).Count; Equal 0 $after.shortcuts.Count
    True (-not (Test-Path -LiteralPath (Join-Path $w.Dir 'program files'))) 'program files removed'
}
Test 'uninstall while active restores first' {
    $w = New-FakeWorld; [void](Invoke-Fake $w Install); [void](Expect (Invoke-Fake $w Performance) 0); [void](Expect (Invoke-Fake $w Uninstall) 0); Assert-Everyday $w 1
}
Test 'toggle enters and leaves, whatever the everyday mode is' {
    $w = New-FakeWorld; [void](Expect (Invoke-Fake $w Toggle) 7); [void](Invoke-Fake $w Install)
    [void](Expect (Invoke-Fake $w Toggle) 0); Equal $Neutral (Get-World $w).ac; [void](Expect (Invoke-Fake $w Toggle) 0); Assert-Everyday $w
    Edit-World $w { param($s) $s.ac = $Quiet }; Equal everyday (Invoke-Fake $w Status).data.state; [void](Expect (Invoke-Fake $w Toggle) 0); [void](Expect (Invoke-Fake $w Toggle) 0); Equal $Quiet (Get-World $w).ac
}
Test 'zero GUID everyday mode is a value, and restores to zero' {
    $w = New-FakeWorld; Edit-World $w { param($s) $s.ac = $Neutral }
    [void](Expect (Invoke-Fake $w Install) 4); $r = Expect (Invoke-Fake $w Install @{ SourceScheme = $Balanced }) 0; True ($r.warnings.Count -ge 1) 'drift warned'
    [void](Expect (Invoke-Fake $w Performance) 0); [void](Expect (Invoke-Fake $w Restore) 0); Equal $Neutral (Get-World $w).ac; Equal $Balanced (Get-World $w).active
}
Test 'battery: entry refused, restore works, reconnect is recognized' {
    $w = New-FakeWorld; [void](Invoke-Fake $w Install)
    Edit-World $w { param($s) $s.power = 'DC' }; $n = (Get-World $w).writes; [void](Expect (Invoke-Fake $w Performance) 7); Equal $n (Get-World $w).writes 'writes'
    Edit-World $w { param($s) $s.power = 'Unknown' }; [void](Expect (Invoke-Fake $w Performance) 7)
    Edit-World $w { param($s) $s.power = 'AC' }; [void](Expect (Invoke-Fake $w Performance) 0)
    Edit-World $w { param($s) $s.power = 'DC' }; Equal performance (Invoke-Fake $w Status).data.state
    Edit-World $w { param($s) $s.power = 'AC' }; Equal performance (Invoke-Fake $w Status).data.state
    Edit-World $w { param($s) $s.power = 'DC'; $s.saver = $true; $s.stuckEffective = '961cc777-2547-4f9d-8174-7d86181b8a7a' }; [void](Expect (Invoke-Fake $w Restore) 0); Assert-Everyday $w
}
Test 'WhatIf and Status write nothing' {
    $w = New-FakeWorld; $x = [IO.File]::ReadAllText($w.File)
    [void](Expect (Invoke-Fake $w Install @{ WhatIf = $true }) 0); [void](Expect (Invoke-Fake $w Status) 0)
    Equal $x ([IO.File]::ReadAllText($w.File)); True (-not (Test-Path -LiteralPath $w.State)) 'no state folder'
    [void](Invoke-Fake $w Install); [void](Expect (Invoke-Fake $w Performance @{ WhatIf = $true }) 0); Assert-Everyday $w 2
    [void](Invoke-Fake $w Performance); [void](Expect (Invoke-Fake $w Restore @{ WhatIf = $true }) 0); Equal $Neutral (Get-World $w).ac
    [void](Expect (Invoke-Fake $w Uninstall @{ WhatIf = $true }) 0); Equal $Neutral (Get-World $w).ac
}
Test 'stale battery settings block activation until explicit refresh' {
    $w = New-FakeWorld; $a = Invoke-Fake $w Install
    Edit-World $w { param($s) $s.schemes[$Balanced].idx['238c9fa8-0aad-41ed-83f4-97be242c8f20/sleep'] = '1800|300' }
    [void](Expect (Invoke-Fake $w Performance) 4); [void](Expect (Invoke-Fake $w Install) 4)
    $b = Expect (Invoke-Fake $w Install @{ Refresh = $true }) 0; True ($a.data.planGuid -ne $b.data.planGuid) 'new plan'; Assert-Everyday $w 2
    Equal '1800|300' (Get-World $w).schemes[$b.data.planGuid].idx['238c9fa8-0aad-41ed-83f4-97be242c8f20/sleep']; [void](Expect (Invoke-Fake $w Performance) 0)
}
Complete-Suite 'Lifecycle' $OutFile
