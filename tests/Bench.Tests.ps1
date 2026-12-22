param([string]$OutFile, [string]$Shard)
$env:WPP_SHARD = $Shard
. (Join-Path $PSScriptRoot 'Common.ps1')
Import-Module (Join-Path $Root 'bench\Bench.psm1') -Force
$good = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes('1 2 3')))
$telemetry = Join-Path $Root 'bench\telemetry.ps1'; $stub = Join-Path $PSScriptRoot 'stub-telemetry.ps1'
function New-Bench([string]$Mode = 'ok', [int]$Pairs = 4, [bool]$Required = $false, [string]$Comparison = 'primary') {
    $w = New-FakeWorld bench; $c = Join-Path $w.Dir 'config.json'
    @{ simulated = $true; engine = @{ path = (Join-Path $PSHOME 'pwsh.exe'); args = @('-NoProfile', '-File', (Join-Path $PSScriptRoot 'mock-engine.ps1'), '-World', $w.File, '-Mode', $Mode); timeoutSeconds = 30 }
        metrics = @{ decode = 'decode: ([0-9.]+)'; units = 'units: ([0-9]+)' }; tokens = @{ regex = 'tokens: \[(.*?)\]'; expectedSha256 = $good }; expect = @{ units = @{ value = 100; tolerance = 5 } }; isolationParked = @{ CPMINCORES = 10; CPMINCORES1 = 0; PERFEPP = 25; PERFEPP1 = 25 }
        settleSeconds = 1; guards = @{ nvidiaFreeMinMiB = 500; processSharedMaxMiB = 1024; required = $Required } } | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $c
    $r = Join-Path $w.Dir 'series'; [void](New-BenchSchedule -ResultDir $r -ConfigPath $c -Seed 42 -Pairs $Pairs -Comparison $Comparison)
    [pscustomobject]@{ W = $w; R = $r; C = $c; New = { param($state, $target, $name) New-WppContext -Provider (New-FakeProvider $w.File) -MachineFile (Join-Path $w.Dir 'machine.json') -StateDir $state -Target $target -PlanName $name -MutexName $w.Mutex }.GetNewClosure() }
}
function Read-Runs($B) { [IO.File]::ReadAllLines((Join-Path $B.R 'runs.jsonl')) | ConvertFrom-Json }
Test 'schedule is balanced per session, reproducible and never overwritten' {
    $b = New-Bench -Pairs 16; $s = [IO.File]::ReadAllText((Join-Path $b.R 'schedule.json')) | ConvertFrom-Json
    foreach ($x in $s.sessions) { Equal 4 @($x.pairs | Where-Object order -EQ AB).Count; Equal 4 @($x.pairs | Where-Object order -EQ BA).Count }
    $again = New-Bench -Pairs 16; Equal ($s.sessions | ConvertTo-Json -Depth 6) (([IO.File]::ReadAllText((Join-Path $again.R 'schedule.json')) | ConvertFrom-Json).sessions | ConvertTo-Json -Depth 6)
    $e = $null; try { [void](New-BenchSchedule -ResultDir $b.R -ConfigPath $b.C -Seed 1) } catch { $e = $_ }; True $e 'overwrite refused'
}
Test 'both sessions run, restore everything, and simulated data never yields a recommendation' {
    $b = New-Bench; foreach ($n in 1, 2) { Equal $true (Invoke-BenchSession -ResultDir $b.R -Session $n -NewContext $b.New -TelemetryScript $(if ($n -eq 1) { $telemetry } else { $stub }) -WarningAction Ignore).restored }
    Assert-Everyday $b.W 1; $a = Get-BenchAnalysis $b.R; Equal 4 $a.statistics.n (($a.invalidPairs | ConvertTo-Json -Depth 5 -Compress)); Equal 5 ([Math]::Round($a.statistics.mean, 6)); True ($a.decision -match 'simulated') $a.decision; True ((Format-BenchReport $a)[0] -match 'SIMULATED') 'label'
    if ($env:WPP_EXAMPLE_DIR) { Copy-Item -LiteralPath $b.R -Destination $env:WPP_EXAMPLE_DIR -Recurse; Format-BenchReport $a | Set-Content -LiteralPath (Join-Path $env:WPP_EXAMPLE_DIR 'report.md') }
}
Test 'token mismatch and missing guard data stop launches, and power is restored' {
    foreach ($b in (New-Bench mismatch), (New-Bench ok 4 $true)) { $r = Invoke-BenchSession -ResultDir $b.R -Session 1 -NewContext $b.New -TelemetryScript $telemetry; True $r.stopped 'stopped'; Equal 1 @(Read-Runs $b).Count; Assert-Everyday $b.W 1 }
}
Test 'failed engine runs are invalid, logged, and retried as a new attempt' {
    $b = New-Bench fail; [void](Invoke-BenchSession -ResultDir $b.R -Session 1 -NewContext $b.New -TelemetryScript $stub); $n = @(Read-Runs $b); Equal 0 @($n | Where-Object valid).Count
    $a = Get-BenchAnalysis $b.R; Equal 2 @($a.invalidPairs).Count; True ($null -eq $a.statistics) 'no statistics'; Assert-Everyday $b.W 1
    [void](Invoke-BenchSession -ResultDir $b.R -Session 1 -NewContext $b.New -TelemetryScript $stub); Equal '1,2' ((Read-Runs $b | Where-Object kind -EQ pair | ForEach-Object attempt | Sort-Object -Unique) -join ','); Assert-Everyday $b.W 1
}
Test 'isolation comparison uses two temporary plans and removes both' { $b = New-Bench ok 4 $false isolation; Edit-World $b.W { param($s) $s.writes = 0 }; [void](Invoke-BenchSession -ResultDir $b.R -Session 1 -NewContext $b.New -TelemetryScript $stub); Assert-Everyday $b.W 1; Equal 0 @(Read-Runs $b | Where-Object { -not $_.valid }).Count }
Test 'decision rule: recommend, inconclusive, regression' {
    $make = { param([double[]]$gain)
        $b = New-Bench -Pairs 16; $p = Join-Path $b.R 'schedule.json'; $s = [IO.File]::ReadAllText($p) | ConvertFrom-Json; $s.simulated = $false; [IO.File]::WriteAllText($p, ($s | ConvertTo-Json -Depth 8))
        $lines = foreach ($i in 0..15) { foreach ($arm in 'everyday', 'performance') { @{ kind = 'pair'; session = 1 + [int][Math]::Floor($i / 8); pair = $i + 1; attempt = 1; arm = $arm; position = $(if ($arm -eq 'everyday') { 1 } else { 2 }); valid = $true; problems = @(); stop = $null; metrics = @{ decode = $(if ($arm -eq 'everyday') { 100 } else { 100 + $gain[$i] }) }; telemetry = @{ missing = @() } } | ConvertTo-Json -Compress -Depth 5 } }
        [IO.File]::WriteAllLines((Join-Path $b.R 'runs.jsonl'), $lines); [IO.File]::WriteAllText((Join-Path $b.R 'restore-checks.jsonl'), '{"restored":true}'); Get-BenchAnalysis $b.R }
    Equal 'recommend for inference' (& $make (1..16 | ForEach-Object { 4 + $_ % 3 })).decision; Equal inconclusive (& $make (1..16 | ForEach-Object { 1 + $_ % 2 })).decision; Equal inconclusive (& $make (@(9) * 8 + @(-1) * 8)).decision; Equal regression (& $make (@(-3) * 16)).decision
}
Test 'bootstrap is seeded and stratified' { $x = @([double[]](1, 1, 1), [double[]](5, 5, 5)); $r = Get-PairedBootstrap $x 7 500; Equal 3 $r.lower; Equal 3 $r.upper; $y = @(, [double[]](1..9)); Equal (Get-PairedBootstrap $y 7 500).lower (Get-PairedBootstrap $y 7 500).lower }
Test 'telemetry: blank leading rows, guard breaches and absent data' {
    $d = (New-FakeWorld tele).Dir; [IO.File]::WriteAllText((Join-Path $d 'nvidia.csv'), "`r`n,,`r`ntimestamp, memory.free [MiB]`r`n1, 900`r`n2, 450`r`n3, [N/A]`r`n")
    [IO.File]::WriteAllText((Join-Path $d 'windows.csv'), "time,counter,instance,value`nt1,gpuSharedBytes,pid_5_a,1048576`nt1,gpuSharedBytes,pid_5_b,1048576`nt1,gpuSharedBytes,pid_55_a,99999999`n")
    $s = Get-TelemetrySummary $d 5; Equal 450 $s.nvidiaFreeMinMiB; Equal 2 $s.processSharedMaxMiB; True ('parking' -in $s.missing) 'parking flagged'
}
Test 'gaming: incomplete is unverified; complete is analyzed' {
    $d = (New-FakeWorld game).Dir; $t = Join-Path $d 'title'; New-GamingSchedule $t 3; Equal unverified (Get-GamingAnalysis $t).decision
    foreach ($i in 1..10) { foreach ($a in 'everyday', 'performance') { [IO.File]::WriteAllLines((Join-Path $t ('pair{0:d2}-{1}.csv' -f $i, $a)), @('MsBetweenPresents') + (1..200 | ForEach-Object { if ($a -eq 'everyday') { '10.0' } else { '9.0' } })) } }
    Equal 'recommend for this title' (Get-GamingAnalysis $t).decision
}
Complete-Suite 'Bench' $OutFile
