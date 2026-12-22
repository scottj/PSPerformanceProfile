param([string]$OutFile, [ValidateSet('killBefore', 'kill', 'race')][string]$Part)
. (Join-Path $PSScriptRoot 'Common.ps1')
# Children are really killed, before and after every write, in batches of three to keep the machine responsive.
$cases = @(foreach ($edge in @($Part | Where-Object { $_ -ne 'race' })) {
    foreach ($a in @('Install', 6), @('Performance', 2), @('Restore', 2), @('PerformanceAfterDrift', 3), @('Uninstall', 1)) { foreach ($n in 1..$a[1]) { [pscustomobject]@{ Action = $a[0]; N = $n; Edge = $edge; W = $null; P = $null } } }
})
for ($i = 0; $i -lt $cases.Count; $i += 3) {
    $batch = $cases[$i..([Math]::Min($i + 2, $cases.Count - 1))]
    foreach ($c in $batch) {
        $c.W = New-FakeWorld crash
        if ($c.Action -ne 'Install') { [void](Expect (Invoke-Fake $c.W Install) 0) }
        if ($c.Action -eq 'Restore') { [void](Expect (Invoke-Fake $c.W Performance) 0) }
        if ($c.Action -eq 'PerformanceAfterDrift') { [void](Expect (Invoke-Fake $c.W Performance) 0); Edit-World $c.W { param($s) $s.active = $Balanced } }
        Edit-World $c.W { param($s) $s[$c.Edge] = $s.writes + $c.N }
        $c.P = Start-FakeChild $c.W ($c.Action -replace 'AfterDrift')
    }
    foreach ($c in $batch) {
        [void]$c.P.StandardOutput.ReadToEnd(); $c.P.WaitForExit()
        Test "$($c.Action) $($c.Edge) write $($c.N): exposed, blocks new work, recovers" {
            True ($c.P.ExitCode -ne 0) 'child was killed'
            Edit-World $c.W { param($s) $s.kill = 0; $s.killBefore = 0 }
            Equal pending-recovery (Invoke-Fake $c.W Status).data.state
            [void](Expect (Invoke-Fake $c.W Performance) 4)
            [void](Expect (Invoke-Fake $c.W Recover) 0)
            Assert-Everyday $c.W $(if ($c.Action -in 'Install', 'Uninstall') { 1 } else { 2 })
            [void](Expect (Invoke-Fake $c.W Install) 0); [void](Expect (Invoke-Fake $c.W Uninstall) 0); Assert-Everyday $c.W 1
        }
    }
}
if ($Part -ne 'race') { Complete-Suite "Crash-$Part" $OutFile }
Test 'concurrent double-click: one snapshot, no corruption' {
    $w = New-FakeWorld race; [void](Invoke-Fake $w Install); Edit-World $w { param($s) $s.writeDelayMs = 300 }; $n = (Get-World $w).writes
    $ps = 1..3 | ForEach-Object { Start-FakeChild $w Performance }; foreach ($p in $ps) { [void]$p.StandardOutput.ReadToEnd(); $p.WaitForExit(); True ($p.ExitCode -in 0, 4) "exit $($p.ExitCode)" }
    Equal ($n + 2) (Get-World $w).writes 'exactly one switch'; [void](Expect (Invoke-Fake $w Restore) 0); Assert-Everyday $w 2
}
Test 'a held lock is a conflict, not a wait forever' {
    $w = New-FakeWorld lock; [void](Invoke-Fake $w Install); Edit-World $w { param($s) $s.writeDelayMs = 2500 }; $n = (Get-World $w).writes
    $p = Start-FakeChild $w Performance
    $limit = [DateTime]::UtcNow.AddSeconds(20); while (-not (Test-Path -LiteralPath (Join-Path $w.State 'journal.json')) -and [DateTime]::UtcNow -lt $limit) { Start-Sleep -Milliseconds 50 }
    [void](Expect (Invoke-Fake $w Restore @{ LockTimeoutMs = 100 }) 4); [void]$p.StandardOutput.ReadToEnd(); $p.WaitForExit(); Equal 0 $p.ExitCode
}
Complete-Suite 'Crash-race' $OutFile
