param([string]$OutFile, [string]$Shard)
$env:WPP_SHARD = $Shard
. (Join-Path $PSScriptRoot 'Common.ps1')
function Ready { $w = New-FakeWorld; [void](Expect (Invoke-Fake $w Install) 0); $w }
Test 'unsupported host and missing API refuse before writes' {
    $w = New-FakeWorld; Edit-World $w { param($s) $s.model = 'Other' }; [void](Expect (Invoke-Fake $w Install) 2); Equal 0 (Get-World $w).writes
    $w = New-FakeWorld; Edit-World $w { param($s) $s.faults.missingApi = 'PowerX' }; [void](Expect (Invoke-Fake $w Install) 2); Equal 0 (Get-World $w).writes
}
Test 'remote-session denial (1640) is reported as denied, without writes' {
    $w = New-FakeWorld; Edit-World $w { param($s) $s.faults['access-Create'] = 1640 }; $r = Expect (Invoke-Fake $w Install) 3; True ($r.message -match 'Remote Desktop') 'explained'; Equal 0 (Get-World $w).writes
}
Test 'install: denied duplicate elevates once; cancelled prompt is denied with no leftovers' {
    $w = New-FakeWorld; Edit-World $w { param($s) $s.faults.Duplicate = 5 }; [void](Expect (Invoke-Fake $w Install) 0); Equal 1 (Get-World $w).elevated.Count; Assert-Everyday $w 2
    $w = New-FakeWorld; Edit-World $w { param($s) $s.faults.Duplicate = 5; $s.faults.ElevatedDuplicate = 1223 }; [void](Expect (Invoke-Fake $w Install) 3); Assert-Everyday $w 1
    True (-not (Test-Path -LiteralPath (Join-Path $w.State 'journal.json'))) 'journal closed'
}
foreach ($f in @('WriteAcIndex', 5, 3), @('WriteAcIndex', 87, 1), @('WriteAcIndex', 'null', 1), @('ignoreIndexWrite', 1, 5), @('wrongGuid', 1, 5)) {
    Test "install fault $($f[0])=$($f[1]) rolls back" {
        $w = New-FakeWorld; Edit-World $w { param($s) $s.faults[$f[0]] = $f[1] }; [void](Expect (Invoke-Fake $w Install) $f[2])
        # A plan under a GUID we did not choose is not provably ours, so it must be left alone.
        Assert-Everyday $w $(if ($f[0] -eq 'wrongGuid') { 2 } else { 1 })
    }
}
foreach ($f in @('SetActive', 5, 3), @('SetActive', 87, 1), @('SetActive', 'null', 1)) {
    Test "performance fault $($f[0])=$($f[1]) leaves everyday" { $w = Ready; Edit-World $w { param($s) $s.faults[$f[0]] = $f[1] }; [void](Expect (Invoke-Fake $w Performance) $f[2]); Assert-Everyday $w 2 }
}
Test 'mode write denied after plan switch rolls the plan back' { $w = Ready; Edit-World $w { param($s) $s.faults.SetAcMode = 5 }; [void](Expect (Invoke-Fake $w Performance) 3); Assert-Everyday $w 2 }
Test 'effective mode never settles: timeout, configured values undone, journal kept because effective state is unverified' {
    $w = Ready; $clock = $global:FakeClock; Edit-World $w { param($s) $s.stuckEffective = '961cc777-2547-4f9d-8174-7d86181b8a7a' }; [void](Expect (Invoke-Fake $w Performance) 6); Assert-Everyday $w 2
    True ($global:FakeClock - $clock -ge 10000) 'waited'; Equal pending-recovery (Invoke-Fake $w Status).data.state; [void](Expect (Invoke-Fake $w Performance) 4)
    Edit-World $w { param($s) $s.stuckEffective = $null }; [void](Expect (Invoke-Fake $w Recover) 0); Equal everyday (Invoke-Fake $w Status).data.state
}
Test 'unplug during switch rolls back' {
    foreach ($n in 1, 2) { $w = Ready; Edit-World $w { param($s) $s.at["$($s.writes + $n)"] = @{ power = 'DC' } }; [void](Expect (Invoke-Fake $w Performance) 7); Assert-Everyday $w 2 }
}
Test 'another controller during the switch is not fought' {
    $w = Ready; Edit-World $w { param($s) $s.at["$($s.writes + 2)"] = @{ ac = '961cc777-2547-4f9d-8174-7d86181b8a7a' } }
    [void](Expect (Invoke-Fake $w Performance) 6); $s = Get-World $w; Equal '961cc777-2547-4f9d-8174-7d86181b8a7a' $s.ac 'external value kept'; Equal $Balanced $s.active
    [void](Expect (Invoke-Fake $w Performance) 4); [void](Expect (Invoke-Fake $w Recover) 0); Equal $Quiet (Get-World $w).ac 'still kept'; Equal everyday (Invoke-Fake $w Status).data.state
}
# What a vendor control utility or the user may leave behind after Performance was switched on.
$drifts = @(
    @{ Name = 'switched back to everyday'; Change = { param($s) $s.active = $Balanced; $s.ac = $Best }; Ac = $Best }
    @{ Name = 'plan switched back, neutral mode left over'; Change = { param($s) $s.active = $Balanced }; Ac = $Best }
    @{ Name = 'another mode chosen, plan switched back'; Change = { param($s) $s.active = $Balanced; $s.ac = $Quiet }; Ac = $Quiet }
    @{ Name = 'only the mode changed'; Change = { param($s) $s.ac = $Quiet }; Ac = $Quiet })
foreach ($d in $drifts) {
    Test "drift, $($d.Name): off completes and keeps newer choices" {
        $w = Ready; [void](Invoke-Fake $w Performance); Edit-World $w $d.Change; Equal drift (Invoke-Fake $w Status).data.state
        $r = Expect (Invoke-Fake $w Restore) 0; $s = Get-World $w; Equal $Balanced $s.active; Equal $d.Ac $s.ac; Equal $Best $s.dc
        Equal ($d.Ac -ne $Best) ([bool]($r.warnings -match 'kept')) 'reported'; Equal everyday (Invoke-Fake $w Status).data.state
    }
    Test "drift, $($d.Name): on completes, and off then returns to the newer choice" {
        $w = Ready; [void](Invoke-Fake $w Performance); Edit-World $w $d.Change
        $r = Expect (Invoke-Fake $w Performance) 0; True ($r.warnings -match 'switched on again') 'reported'; Equal performance (Invoke-Fake $w Status).data.state
        [void](Expect (Invoke-Fake $w Restore) 0); $s = Get-World $w; Equal $Balanced $s.active; Equal $d.Ac $s.ac
    }
}
Test 'drift: battery refuses on without writes, WhatIf writes nothing, toggle and uninstall complete' {
    $w = Ready; [void](Invoke-Fake $w Performance); Edit-World $w { param($s) $s.active = $Balanced; $s.ac = $Quiet; $s.power = 'DC' }; $n = (Get-World $w).writes
    [void](Expect (Invoke-Fake $w Performance) 7); Edit-World $w { param($s) $s.power = 'AC' }; foreach ($a in 'Performance', 'Restore', 'Toggle') { [void](Expect (Invoke-Fake $w $a @{ WhatIf = $true }) 0) }
    Equal $n (Get-World $w).writes 'writes'; Equal drift (Invoke-Fake $w Status).data.state
    [void](Expect (Invoke-Fake $w Toggle) 0); Equal performance (Invoke-Fake $w Status).data.state
    Edit-World $w { param($s) $s.ac = $Best }; [void](Expect (Invoke-Fake $w Toggle) 0); Equal everyday (Invoke-Fake $w Status).data.state
    [void](Expect (Invoke-Fake $w Performance) 0); Edit-World $w { param($s) $s.active = $Balanced; $s.ac = $Quiet }; [void](Expect (Invoke-Fake $w Uninstall) 0); $s = Get-World $w; Equal 1 $s.schemes.Count; Equal $Quiet $s.ac
}
Test 'drift: another plan is kept, or replaced by the saved one with -AcceptConflict' {
    $other = '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c'
    foreach ($accept in $false, $true) {
        $w = Ready; [void](Invoke-Fake $w Performance); Edit-World $w { param($s) $s.schemes[$other] = @{ name = 'High'; idx = $s.schemes[$Balanced].idx }; $s.active = $other; $s.ac = $Quiet }
        [void](Expect (Invoke-Fake $w Restore @{ AcceptConflict = $accept }) 0); $s = Get-World $w; Equal $(if ($accept) { $Balanced } else { $other }) $s.active; Equal $(if ($accept) { $Best } else { $Quiet }) $s.ac
    }
}
Test 'battery mode is never written, even when it changed' {
    $w = Ready; [void](Invoke-Fake $w Performance); Edit-World $w { param($s) $s.dc = $Neutral }
    $r = Expect (Invoke-Fake $w Restore) 0; Equal $Neutral (Get-World $w).dc; True ($r.warnings -match 'Battery mode') 'warned'
}
Test 'restore denied keeps the snapshot and does not claim success' {
    $w = Ready; [void](Invoke-Fake $w Performance); Edit-World $w { param($s) $s.faults.SetActive = 5 }; [void](Expect (Invoke-Fake $w Restore) 3)
    Edit-World $w { param($s) $s.faults = @{} }; [void](Expect (Invoke-Fake $w Restore) 0); Assert-Everyday $w
}
Test 'missing saved plan needs an existing fallback chosen explicitly' {
    $w = Ready; [void](Invoke-Fake $w Performance); $other = '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c'
    Edit-World $w { param($s) $s.schemes[$other] = @{ name = 'High'; idx = $s.schemes[$Balanced].idx }; $s.schemes.Remove($Balanced) }
    [void](Expect (Invoke-Fake $w Restore) 4); [void](Expect (Invoke-Fake $w Restore @{ FallbackScheme = [guid]::NewGuid().ToString() }) 4)
    [void](Expect (Invoke-Fake $w Restore @{ FallbackScheme = $other }) 0); Equal $other (Get-World $w).active
}
Test 'externally modified plan is neither used nor deleted without agreement' {
    $w = Ready; $g = (Invoke-Fake $w Status).data.ownedPlan; Edit-World $w { param($s) $s.schemes[$g].idx["$Sub/be337238-0d82-4146-a960-4f3749d470c7"] = '0|2' }
    [void](Expect (Invoke-Fake $w Performance) 4); [void](Expect (Invoke-Fake $w Uninstall) 4); Assert-Everyday $w 2; [void](Expect (Invoke-Fake $w Uninstall @{ AcceptConflict = $true }) 0); Assert-Everyday $w 1
}
Test 'duplicate display names are never mistaken for ours' {
    $w = New-FakeWorld; $d = [guid]::NewGuid().ToString(); Edit-World $w { param($s) $s.schemes[$d] = @{ name = 'Performance (PSPerformanceProfile)'; idx = $s.schemes[$Balanced].idx } }
    [void](Invoke-Fake $w Install); [void](Expect (Invoke-Fake $w Uninstall) 0); True (Get-World $w).schemes.ContainsKey($d) 'foreign plan kept'
}
Test 'unknown reads stop activation' { foreach ($k in 'active', 'ac', 'dc') { $w = Ready; Edit-World $w { param($s) $s.faults["read-$k"] = 1 }; [void](Expect (Invoke-Fake $w Performance) 1); $n = Get-World $w; Equal $Best $n.ac } }
Test 'corrupted journal blocks everything until explicit fallback; evidence is kept' {
    foreach ($text in '{"schemaVersion":1', '[]', '{"schemaVersion":1}', '') {
        $w = Ready; [void](Invoke-Fake $w Performance); $n = (Get-World $w).writes; [IO.File]::WriteAllText((Join-Path $w.State 'journal.json'), $text)
        foreach ($a in 'Performance', 'Restore', 'Toggle', 'Uninstall', 'Install', 'Recover') { [void](Expect (Invoke-Fake $w $a) 4) }
        Equal $n (Get-World $w).writes 'writes'; Equal damaged-records (Invoke-Fake $w Status).data.state
        [void](Expect (Invoke-Fake $w Recover @{ FallbackScheme = $Balanced }) 4); [void](Expect (Invoke-Fake $w Recover @{ FallbackScheme = $Balanced; AcceptConflict = $true }) 0)
        Equal $Balanced (Get-World $w).active; Equal 1 @([IO.Directory]::GetFiles($w.State, 'journal.json.corrupt*')).Count
    }
}
Test 'records from another machine are refused' { $w = Ready; [void](Invoke-Fake $w Performance); Edit-World $w { param($s) $s.machine = 'M2' }; [void](Expect (Invoke-Fake $w Restore) 4) }
Test 'state folder writable by others is refused' {
    $w = Ready; $acl = Get-Acl -LiteralPath $w.State; $acl.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new([Security.Principal.SecurityIdentifier]::new('S-1-5-32-545'), 'Modify', 'Allow')); [IO.FileSystemAclExtensions]::SetAccessControl([IO.DirectoryInfo]::new($w.State), $acl)
    [void](Expect (Invoke-Fake $w Performance) 4); Assert-Everyday $w
}
Complete-Suite 'Faults' $OutFile
