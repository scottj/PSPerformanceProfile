# Benchmark scheduling, running, guarding and analysis. Uses the same switch code as the utility, with temporary plans.
Set-StrictMode -Version 3
$ErrorActionPreference = 'Stop'
$Inv = [Globalization.CultureInfo]::InvariantCulture
$Thresholds = [ordered]@{ pairs = 16; minMeanPercent = 3.0; minWins = 12; lowerBoundAbove = 0.0; everySessionPositive = $true; draws = 10000 }
$Arms = @{
    primary   = [ordered]@{ everyday = $null; performance = @{ CPMINCORES = 100; CPMINCORES1 = 100; PERFEPP = 25; PERFEPP1 = 25 } }
    isolation = [ordered]@{ parked = $null; unparked = @{ CPMINCORES = 100; CPMINCORES1 = 100; PERFEPP = 25; PERFEPP1 = 25 } }
}

function Write-New([string]$Path, $Value) {
    # CreateNew: benchmark history is never overwritten.
    $fs = [IO.FileStream]::new($Path, 'CreateNew'); try { $b = [Text.UTF8Encoding]::new($false).GetBytes(($Value | ConvertTo-Json -Depth 12)); $fs.Write($b, 0, $b.Length) } finally { $fs.Dispose() }
}
function Add-Line([string]$Path, $Value) { [IO.File]::AppendAllText($Path, ($Value | ConvertTo-Json -Compress -Depth 12) + "`n") }
function Read-Lines([string]$Path) { if (Test-Path -LiteralPath $Path) { [IO.File]::ReadAllLines($Path) | Where-Object { $_.Trim() } | ForEach-Object { $_ | ConvertFrom-Json -DateKind String } } }
function Get-Shuffled($Items, [Random]$Random) { $a = @($Items); for ($i = $a.Count - 1; $i -gt 0; $i--) { $j = $Random.Next($i + 1); $a[$i], $a[$j] = $a[$j], $a[$i] }; , $a }

function New-BenchSchedule {
    param([string]$ResultDir, [string]$ConfigPath, [int]$Seed, [string]$Comparison = 'primary', [int]$Pairs = 16, [int]$Sessions = 2)
    if ($Pairs % (2 * $Sessions)) { throw "Pairs must divide into $Sessions sessions with equal AB and BA counts." }
    $config = [IO.File]::ReadAllText($ConfigPath) | ConvertFrom-Json -AsHashtable
    $random = [Random]::new($Seed); $names = @($Arms[$Comparison].Keys); $per = $Pairs / $Sessions; $n = 0
    $plan = foreach ($s in 1..$Sessions) {
        $orders = Get-Shuffled (@('AB') * ($per / 2) + @('BA') * ($per / 2)) $random
        [ordered]@{ session = $s; warmup = Get-Shuffled $names $random
            pairs = @(foreach ($o in $orders) { $n++; [ordered]@{ pair = $n; order = $o; arms = $(if ($o -eq 'AB') { $names } else { @($names[1], $names[0]) }) } }) }
    }
    [void][IO.Directory]::CreateDirectory($ResultDir)
    Write-New (Join-Path $ResultDir 'schedule.json') ([ordered]@{ schemaVersion = 1; createdUtc = [DateTime]::UtcNow.ToString('o'); seed = $Seed; comparison = $Comparison; baselineArm = $names[0]; testArm = $names[1]
            pairs = $Pairs; thresholds = $Thresholds; simulated = [bool]$config['simulated']; configSha256 = (Get-FileHash -LiteralPath $ConfigPath).Hash; sessions = @($plan) })
    [IO.File]::Copy($ConfigPath, (Join-Path $ResultDir 'config.json'), $false)
    $plan
}

function Import-TelemetryCsv([string]$Path) {
    # Counter logs may start with blank rows; drop them before the header is resolved.
    if (-not (Test-Path -LiteralPath $Path)) { return }
    $fs = [IO.FileStream]::new($Path, 'Open', 'Read', 'ReadWrite'); $r = [IO.StreamReader]::new($fs)
    try { $lines = @($r.ReadToEnd() -split '\r?\n' | Where-Object { $_.Trim(" ,`"`t") }) } finally { $r.Dispose() }
    if ($lines.Count -lt 2) { return }
    $header = @(($lines[0] -split ',') | ForEach-Object { $_.Trim(' "') })
    $lines | Select-Object -Skip 1 | ConvertFrom-Csv -Header $header
}
function ConvertTo-Number($Text) { $d = 0.0; if ([double]::TryParse("$Text".Trim(), [Globalization.NumberStyles]::Float, $Inv, [ref]$d) -and [double]::IsFinite($d)) { $d } else { $null } }

function Get-TelemetrySummary([string]$Dir, [int]$ProcessId) {
    $o = [ordered]@{ missing = @() }
    $gpu = @(Import-TelemetryCsv (Join-Path $Dir 'nvidia.csv'))
    $free = @($gpu | ForEach-Object { ConvertTo-Number $_.'memory.free [MiB]' } | Where-Object { $null -ne $_ })
    if ($free) { $o.nvidiaFreeMinMiB = ($free | Measure-Object -Minimum).Minimum; $o.nvidiaSamples = $free.Count } else { $o.missing += 'nvidia' }
    foreach ($c in 'power.draw [W]', 'temperature.gpu', 'clocks.current.graphics [MHz]') {
        $v = @($gpu | ForEach-Object { if ($_.PSObject.Properties[$c]) { ConvertTo-Number $_.$c } } | Where-Object { $null -ne $_ }); if ($v) { $o["gpu $c mean"] = ($v | Measure-Object -Average).Average; $o["gpu $c max"] = ($v | Measure-Object -Maximum).Maximum } }
    $rows = @(Import-TelemetryCsv (Join-Path $Dir 'windows.csv'))
    if (-not $rows) { $o.missing += 'windows' }
    foreach ($g in $rows | Group-Object counter) {
        $use = if ($g.Name -match '^gpu') { @($g.Group | Where-Object instance -Match "^pid_$($ProcessId)_") } else { $g.Group }
        # Add instances within a sample (GPU adapters, power rails stay separate), then summarize over time.
        $split = if ($g.Name -match '^(energy|thermal|parked)') { 'instance' } else { $null }
        foreach ($set in $(if ($split) { $use | Group-Object instance } else { [pscustomobject]@{ Name = ''; Group = $use } })) {
            $v = @($set.Group | Group-Object time | ForEach-Object { ($_.Group | ForEach-Object { ConvertTo-Number $_.value } | Measure-Object -Sum).Sum })
            if ($v) { $m = $v | Measure-Object -Average -Maximum -Minimum; $o["$($g.Name)$(if ($set.Name) { " $($set.Name)" })"] = [ordered]@{ mean = $m.Average; min = $m.Minimum; max = $m.Maximum; n = $m.Count } }
        }
    }
    if ($o.Contains('gpuSharedBytes')) { $o.processSharedMaxMiB = $o.gpuSharedBytes.max / 1MB } else { $o.missing += 'gpu shared memory' }
    if ($o.Contains('parkedP all')) { } elseif ($rows) { $o.missing += 'parking' }
    $o
}

function Invoke-EngineRun($Config, [string]$Dir, [string]$TelemetryScript) {
    # One independent launch with telemetry around it. Never throws for engine problems; it records them.
    [void][IO.Directory]::CreateDirectory($Dir)
    $r = [ordered]@{ valid = $false; problems = @(); metrics = [ordered]@{}; tokensSha256 = $null; exitCode = $null; elapsedSeconds = $null; telemetry = $null; stop = $null }
    $stop = Join-Path $Dir 'stop'; $ready = Join-Path $Dir 'ready'; $tele = $null; $engine = $null
    $start = { param($file, $arguments, $cwd, $capture)
        $psi = [Diagnostics.ProcessStartInfo]::new($file); $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true; $psi.RedirectStandardOutput = $capture; $psi.RedirectStandardError = $capture
        if ($cwd) { $psi.WorkingDirectory = $cwd }; foreach ($a in $arguments) { $psi.ArgumentList.Add([string]$a) }; [Diagnostics.Process]::Start($psi) }
    try {
        $tele = & $start (Join-Path $PSHOME 'pwsh.exe') @('-NoProfile', '-File', $TelemetryScript, '-Dir', $Dir) $null $false
        $limit = [DateTime]::UtcNow.AddSeconds(30); while (-not (Test-Path -LiteralPath $ready)) { if ($tele.HasExited -or [DateTime]::UtcNow -gt $limit) { $r.problems += 'telemetry did not start'; break }; Start-Sleep -Milliseconds 100 }
        $sw = [Diagnostics.Stopwatch]::StartNew()
        $engine = & $start $Config.engine.path $Config.engine.args $Config.engine['workingDir'] $true
        $out = $engine.StandardOutput.ReadToEndAsync(); $err = $engine.StandardError.ReadToEndAsync()
        if (-not $engine.WaitForExit([int]$Config.engine.timeoutSeconds * 1000)) { $engine.Kill($true); $engine.WaitForExit(); $r.problems += 'engine timed out' }
        $r.elapsedSeconds = $sw.Elapsed.TotalSeconds; $r.exitCode = $engine.ExitCode
        $text = $out.GetAwaiter().GetResult(); [IO.File]::WriteAllText((Join-Path $Dir 'engine.out.txt'), $text); $errText = $err.GetAwaiter().GetResult(); [IO.File]::WriteAllText((Join-Path $Dir 'engine.err.txt'), $errText)
        $text += "`n$errText"
        if ($r.exitCode -ne 0) { $r.problems += "engine exit code $($r.exitCode)" }
        foreach ($m in $Config.metrics.Keys) {
            $hit = [regex]::Match($text, $Config.metrics[$m]); $v = if ($hit.Success) { ConvertTo-Number $hit.Groups[1].Value } else { $null }
            $r.metrics[$m] = $v; if ($null -eq $v) { $r.problems += "missing metric $m" }
        }
        $hit = [regex]::Match($text, $Config.tokens.regex, 'Singleline')
        if ($hit.Success) { $r.tokensSha256 = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes(($hit.Groups[1].Value.Trim() -replace '\s+', ' ')))) }
        if ($r.tokensSha256 -ne $Config.tokens.expectedSha256) { $r.problems += 'token mismatch'; $r.stop = 'token mismatch' }
        foreach ($m in @(if ($Config['expect']) { $Config.expect.Keys })) { $v = $r.metrics[$m]; $x = $Config.expect[$m]; if ($null -eq $v -or [Math]::Abs($v - $x.value) -gt $x.tolerance) { $r.problems += "$m is $v, expected about $($x.value)" } }
    } catch { $r.problems += "launch failed: $($_.Exception.Message)"; $r.stop = 'launch failed' }
    finally {
        [IO.File]::WriteAllText($stop, '')
        if ($tele) { if (-not $tele.WaitForExit(15000)) { $tele.Kill($true); $r.problems += 'telemetry did not stop' }; $tele.Dispose() }
    }
    $r.telemetry = Get-TelemetrySummary $Dir $(if ($engine) { $engine.Id } else { 0 })
    if ($engine) { $engine.Dispose() }
    $g = $Config.guards; $free = $r.telemetry['nvidiaFreeMinMiB']; $shared = $r.telemetry['processSharedMaxMiB']
    if ($null -ne $free -and $free -lt $g.nvidiaFreeMinMiB) { $r.stop = "NVIDIA free memory $free MiB" }
    if ($null -ne $shared -and $shared -gt $g.processSharedMaxMiB) { $r.stop = "process shared GPU memory $([int]$shared) MiB" }
    if ($g.required -and ($null -eq $free -or $null -eq $shared)) { $r.problems += 'memory guard data missing'; if (-not $r.stop) { $r.stop = 'memory guard data missing' } }
    if ($r.stop) { $r.problems += "stopped: $($r.stop)" }
    $r.problems = @($r.problems | Select-Object -Unique); $r.valid = $r.problems.Count -eq 0
    $r
}

function Get-PowerFingerprint($Provider) {
    $active = (& $Provider.GetActiveScheme).Value
    [ordered]@{ activeScheme = $active; acMode = (& $Provider.GetAcMode).Value; dcMode = (& $Provider.GetDcMode).Value; plans = @((& $Provider.GetSchemes).Guid | Sort-Object); indices = & $Provider.ReadIndices $active }
}
function Compare-PowerFingerprint($A, $B) {
    foreach ($k in 'activeScheme', 'acMode', 'dcMode') { if ($A[$k] -ne $B[$k]) { "$k was $($A[$k]), now $($B[$k])" } }
    if (($A.plans -join ',') -ne ($B.plans -join ',')) { 'the list of power plans changed' }
    foreach ($d in Compare-WppIndices $A.indices $B.indices) { "$($d.setting) $($d.supply) was $($d.expected), now $($d.actual)" }
}

function Invoke-BenchSession {
    <# $NewContext: { param($StateDir, $Target, $PlanName) } returns a core context bound to the real or fake provider. #>
    param([string]$ResultDir, [int]$Session, [scriptblock]$NewContext, [string]$TelemetryScript, [hashtable]$Environment = @{})
    $schedule = [IO.File]::ReadAllText((Join-Path $ResultDir 'schedule.json')) | ConvertFrom-Json -AsHashtable -DateKind String
    $configPath = Join-Path $ResultDir 'config.json'
    if ((Get-FileHash -LiteralPath $configPath).Hash -ne $schedule.configSha256) { throw 'config.json changed after the schedule was saved. Start a new series.' }
    $config = [IO.File]::ReadAllText($configPath) | ConvertFrom-Json -AsHashtable
    $plan = $schedule.sessions | Where-Object session -EQ $Session; if (-not $plan) { throw "No session $Session in the schedule." }
    $runs = Join-Path $ResultDir 'runs.jsonl'; $history = @(Read-Lines $runs)
    $hashes = [ordered]@{}; foreach ($f in @($config.engine.path) + @($config.engine['hashFiles'] | Where-Object { $_ })) { $hashes[$f] = (Get-FileHash -LiteralPath $f).Hash }
    $envFile = Join-Path $ResultDir 'environments.jsonl'; $first = @(Read-Lines $envFile) | Select-Object -First 1
    if ($first -and ($first.hashes | ConvertTo-Json -Compress) -ne ($hashes | ConvertTo-Json -Compress)) { throw 'Engine or model files changed since the first session. Benchmark them as a separate series.' }
    if ($first) { foreach ($k in $Environment.Keys) { if ("$($first.environment.$k)" -ne "$($Environment[$k])") { Write-Warning "Environment differs from the first session: $k" } } }
    Add-Line $envFile ([ordered]@{ session = $Session; utc = [DateTime]::UtcNow.ToString('o'); hashes = $hashes; environment = $Environment })

    $arms = [ordered]@{}; foreach ($k in $script:Arms[$schedule.comparison].Keys) { $arms[$k] = $script:Arms[$schedule.comparison][$k] }; $ctx = @{}
    if ($schedule.comparison -eq 'isolation') { $arms.parked = $config['isolationParked']; if (-not $arms.parked) { throw 'config.json needs isolationParked for this comparison.' } }
    foreach ($a in $arms.Keys) { if ($arms[$a]) { $ctx[$a] = & $NewContext (Join-Path $ResultDir "power-$a") $arms[$a] "PSPerformanceProfile bench $a (temporary)" } }
    $provider = @($ctx.Values)[0].P; $before = Get-PowerFingerprint $provider
    $call = { param($action, $arm) $c = $ctx[$arm]; $c.Warnings.Clear(); [void]$c.Remove('HostInfo'); $x = Invoke-WppAction -Action $action -Ctx $c; if ($x.exitCode) { throw "$action ($arm): $($x.message)" }; $x }
    $state = @{ arm = $null; stop = $null }
    $enter = { param($arm)
        if ($state.arm -and $state.arm -ne $arm -and $ctx[$state.arm]) { [void](& $call Restore $state.arm) }
        $state.arm = $arm; if ($ctx[$arm]) { [void](& $call Performance $arm) }
        & $provider.Sleep ([int]$config.settleSeconds * 1000) }
    $check = { param($arm) if ((& $provider.GetPowerSource) -ne 'AC') { return 'not on AC power' }
        if ($ctx[$arm]) { $s = (& $call Status $arm).data.state; if ($s -ne 'performance') { "policy state after load: $s" } } else { Compare-PowerFingerprint ($before + @{}) (Get-PowerFingerprint $provider) | Where-Object { $_ -notmatch 'list of power plans' } } }
    $one = { param($kind, $pair, $attempt, $arm, $position)
        & $enter $arm
        $dir = Join-Path $ResultDir ('raw\s{0}-{1}-p{2:d2}-a{3}-{4}-{5}' -f $Session, $kind, $pair, $attempt, $position, $arm)
        $r = Invoke-EngineRun $config $dir $TelemetryScript
        $bad = @(& $check $arm); if ($bad) { $r.valid = $false; $r.problems += $bad; $r.stop = "power state: $($bad[0])" }
        $rec = [ordered]@{ kind = $kind; session = $Session; pair = $pair; attempt = $attempt; arm = $arm; position = $position; utc = [DateTime]::UtcNow.ToString('o'); raw = [IO.Path]::GetRelativePath($ResultDir, $dir) }
        foreach ($k in $r.Keys) { $rec[$k] = $r[$k] }
        Add-Line $runs $rec; if ($r.stop) { $state.stop = $r.stop }
        $r }
    $failure = $null
    try {
        foreach ($a in @($ctx.Keys)) { [void](& $call Install $a) }
        $nth = 1 + @($history | Where-Object { $_.kind -eq 'warmup' -and $_.session -eq $Session } | ForEach-Object attempt | Sort-Object -Unique).Count
        foreach ($a in $plan.warmup) { if (-not $state.stop) { [void](& $one 'warmup' 0 $nth $a 1) } }
        foreach ($p in $plan.pairs) {
            if ($state.stop) { break }
            $old = @($history | Where-Object { $_.kind -eq 'pair' -and $_.pair -eq $p.pair })
            if (@($old | Where-Object valid | Group-Object attempt | Where-Object Count -EQ 2)) { continue }
            $attempt = 1 + $(if ($old) { [int]($old | Measure-Object attempt -Maximum).Maximum } else { 0 })
            $pos = 0; foreach ($a in $p.arms) { if ($state.stop) { break }; $pos++; [void](& $one 'pair' $p.pair $attempt $a $pos) }
        }
    } catch { $failure = $_ }
    finally {
        $left = @()
        foreach ($a in @($ctx.Keys)) { try { [void](& $call Uninstall $a) } catch { $left += $_.Exception.Message } }
        $left += @(Compare-PowerFingerprint $before (Get-PowerFingerprint $provider))
        Add-Line (Join-Path $ResultDir 'restore-checks.jsonl') ([ordered]@{ session = $Session; utc = [DateTime]::UtcNow.ToString('o'); restored = $left.Count -eq 0; problems = $left })
    }
    if ($left) { throw "Original power settings are NOT fully restored: $($left -join '; '). Run bench.ps1 -Phase Recover -ResultDir `"$ResultDir`"." }
    if ($failure) { throw $failure }
    [pscustomobject]@{ session = $Session; stopped = $state.stop; restored = $true }
}

function Get-PairedBootstrap([double[][]]$BySession, [int]$Seed, [int]$Draws = 10000) {
    $random = [Random]::new($Seed); $total = ($BySession | ForEach-Object Count | Measure-Object -Sum).Sum; $means = [double[]]::new($Draws)
    for ($d = 0; $d -lt $Draws; $d++) { $sum = 0.0; foreach ($s in $BySession) { for ($i = 0; $i -lt $s.Length; $i++) { $sum += $s[$random.Next($s.Length)] } }; $means[$d] = $sum / $total }
    [Array]::Sort($means)
    $q = { param($p) $x = $p * ($Draws - 1); $lo = [int][Math]::Floor($x); $hi = [Math]::Min($lo + 1, $Draws - 1); $means[$lo] + ($x - $lo) * ($means[$hi] - $means[$lo]) }
    [ordered]@{ lower = & $q 0.025; upper = & $q 0.975; draws = $Draws; seed = $Seed }
}
function Get-Median([double[]]$V) { $s = @($V | Sort-Object); $n = $s.Count; if ($n % 2) { $s[($n - 1) / 2] } else { ($s[$n / 2 - 1] + $s[$n / 2]) / 2 } }
function Get-PairStatistics($Pairs, [int]$Seed, [int]$Draws) {
    if (-not @($Pairs)) { return $null }
    $g = @($Pairs | Group-Object session | Sort-Object { [int]$_.Name }); $v = [double[]]@($Pairs.changePercent)
    [ordered]@{ n = $v.Count; mean = ($v | Measure-Object -Average).Average; median = Get-Median $v; wins = @($v | Where-Object { $_ -gt 0 }).Count
        interval95 = Get-PairedBootstrap (@($g | ForEach-Object { , [double[]]@($_.Group.changePercent) })) $Seed $Draws
        sessions = @($g | ForEach-Object { [ordered]@{ session = [int]$_.Name; n = $_.Count; mean = ($_.Group.changePercent | Measure-Object -Average).Average } }) }
}

function Get-BenchAnalysis([string]$ResultDir, [string]$Metric = 'decode') {
    $s = [IO.File]::ReadAllText((Join-Path $ResultDir 'schedule.json')) | ConvertFrom-Json -DateKind String; $t = $s.thresholds
    $all = @(Read-Lines (Join-Path $ResultDir 'runs.jsonl')); $checks = @(Read-Lines (Join-Path $ResultDir 'restore-checks.jsonl'))
    $pairs = @(); $invalid = @()
    foreach ($g in $all | Where-Object kind -EQ 'pair' | Group-Object pair, attempt | Sort-Object { $_.Group[0].pair }, { $_.Group[0].attempt }) {
        $b = $g.Group | Where-Object arm -EQ $s.baselineArm; $p = $g.Group | Where-Object arm -EQ $s.testArm
        if (-not $b -or -not $p -or -not $b.valid -or -not $p.valid) { $invalid += [ordered]@{ pair = $g.Group[0].pair; attempt = $g.Group[0].attempt; problems = @($g.Group.problems | Where-Object { $_ }) + $(if (-not $b -or -not $p) { 'pair incomplete' }) }; continue }
        if ($pairs | Where-Object pair -EQ $b.pair) { continue }
        $pairs += [pscustomobject]@{ pair = $b.pair; session = $b.session; order = $(if ($b.position -eq 1) { 'AB' } else { 'BA' }); attempt = $b.attempt; baseline = $b.metrics.$Metric; test = $p.metrics.$Metric; changePercent = 100 * ($p.metrics.$Metric / $b.metrics.$Metric - 1) }
    }
    $stats = Get-PairStatistics $pairs $s.seed $t.draws
    $tokensOk = -not @($all | Where-Object { $_.problems -contains 'token mismatch' }); $restoreOk = $checks.Count -gt 0 -and -not @($checks | Where-Object { -not $_.restored }); $unstable = @($all | Where-Object stop).Count
    $rules = [ordered]@{
        'all scheduled pairs valid' = $pairs.Count -eq $t.pairs -and $s.pairs -eq $t.pairs
        "mean gain at least $($t.minMeanPercent)%" = [bool]($stats -and $stats.mean -ge $t.minMeanPercent)
        'lower confidence bound above zero' = [bool]($stats -and $stats.interval95.lower -gt $t.lowerBoundAbove)
        "at least $($t.minWins) wins" = [bool]($stats -and $stats.wins -ge $t.minWins)
        'positive mean in every session' = [bool]($stats -and $stats.sessions.Count -eq @($s.sessions).Count -and -not @($stats.sessions | Where-Object { $_.mean -le 0 }))
        'exact tokens throughout' = $tokensOk; 'no stopped run' = $unstable -eq 0; 'power settings restored every session' = $restoreOk
    }
    $decision = if ($s.simulated) { 'not applicable: simulated data' } elseif ($s.comparison -ne 'primary') { 'not applicable: diagnostic comparison' } elseif ($rules.Values -notcontains $false) { 'recommend for inference' } elseif ($stats -and $stats.interval95.upper -lt 0) { 'regression' } else { 'inconclusive' }
    $firsts = @($pairs | Group-Object session | ForEach-Object { ($_.Group | Sort-Object pair | Select-Object -First 1).pair })
    [ordered]@{ simulated = $s.simulated; comparison = $s.comparison; metric = $Metric; decision = $decision; rules = $rules; statistics = $stats; pairs = $pairs; invalidPairs = $invalid
        startupSensitivity = [ordered]@{ excluding = 'first pair of each session'; statistics = Get-PairStatistics @($pairs | Where-Object pair -NotIn $firsts) $s.seed $t.draws; warmups = @($all | Where-Object kind -EQ 'warmup' | ForEach-Object { [ordered]@{ session = $_.session; arm = $_.arm; value = $_.metrics.$Metric } }) }
        slowestRuns = @($all | Where-Object { $_.kind -eq 'pair' -and $_.valid } | Sort-Object { $_.metrics.$Metric } | Select-Object -First 5 | ForEach-Object { [ordered]@{ pair = $_.pair; arm = $_.arm; position = $_.position; value = $_.metrics.$Metric } })
        missingData = @($all | ForEach-Object { $_.telemetry.missing } | Where-Object { $_ } | Group-Object | ForEach-Object { "$($_.Name): $($_.Count) of $($all.Count) runs" }) }
}
function Format-BenchReport($A) {
    $f = { param($x) ([double]$x).ToString('0.000', $Inv) }
    if ($A.simulated) { '# SIMULATED RUN: harness check only, not evidence of any gain'; '' } else { '# Inference benchmark'; '' }
    "Comparison: $($A.comparison). Metric: $($A.metric). Decision: **$($A.decision)**"; ''
    if ($A.statistics) { $s = $A.statistics; "Mean $(& $f $s.mean)%, 95% interval $(& $f $s.interval95.lower)% to $(& $f $s.interval95.upper)%, median $(& $f $s.median)%, wins $($s.wins)/$($s.n)"; foreach ($x in $s.sessions) { "- Session $($x.session): mean $(& $f $x.mean)% over $($x.n) pairs" } }
    ''; '| Rule | Met |'; '|---|---|'; foreach ($r in $A.rules.Keys) { "| $r | $(if ($A.rules[$r]) { 'yes' } else { 'no' }) |" }
    ''; '| Pair | Session | Order | Attempt | Baseline | Test | Change % |'; '|---|---|---|---|---|---|---|'
    foreach ($p in $A.pairs) { "| $($p.pair) | $($p.session) | $($p.order) | $($p.attempt) | $(& $f $p.baseline) | $(& $f $p.test) | $(& $f $p.changePercent) |" }
    ''; "Invalid pairs: $(@($A.invalidPairs).Count)"; foreach ($i in $A.invalidPairs) { "- Pair $($i.pair), attempt $($i.attempt): $($i.problems -join '; ')" }
    ''; if ($A.startupSensitivity.statistics) { "Without the first pair of each session: mean $(& $f $A.startupSensitivity.statistics.mean)%" }
    "Slowest runs: $(($A.slowestRuns | ForEach-Object { "pair $($_.pair) $($_.arm) $(& $f $_.value)" }) -join ', ')"
    "Missing telemetry: $(if ($A.missingData) { $A.missingData -join '; ' } else { 'none' })"
}

function Get-FrameStatistics([string]$Path) {
    $rows = @(Import-TelemetryCsv $Path); if (-not $rows) { throw "No frames in $Path" }
    $col = @($rows[0].PSObject.Properties.Name | Where-Object { $_ -match '^(MsBetweenPresents|FrameTime|frametime.*)$' }) | Select-Object -First 1; if (-not $col) { throw "No frame time column in $Path" }
    $v = [double[]]@($rows | ForEach-Object { ConvertTo-Number $_.$col } | Where-Object { $_ -gt 0 } | Sort-Object); $n = $v.Count; if ($n -lt 100) { throw "Fewer than 100 frames in $Path" }
    $med = $v[[int][Math]::Floor($n / 2)]; $worst = [Math]::Max(1, [int][Math]::Floor($n / 100))
    [ordered]@{ frames = $n; averageFps = 1000 * $n / ($v | Measure-Object -Sum).Sum; low1Fps = 1000 / ($v[($n - $worst)..($n - 1)] | Measure-Object -Average).Average; p99Ms = $v[[int][Math]::Ceiling(0.99 * $n) - 1]; stutters = @($v | Where-Object { $_ -gt 2.5 * $med }).Count }
}
function New-GamingSchedule([string]$TitleDir, [int]$Seed, [int]$Pairs = 10) {
    if ($Pairs -lt 10 -or $Pairs % 2) { throw 'Use an even number of at least ten pairs.' }
    [void][IO.Directory]::CreateDirectory($TitleDir); $n = 0
    Write-New (Join-Path $TitleDir 'schedule.json') ([ordered]@{ seed = $Seed; createdUtc = [DateTime]::UtcNow.ToString('o'); maxP99RegressionPercent = 2.0; pairs = @(foreach ($o in Get-Shuffled (@('everyday,performance') * ($Pairs / 2) + @('performance,everyday') * ($Pairs / 2)) ([Random]::new($Seed))) { $n++; [ordered]@{ pair = $n; order = $o; files = @(foreach ($a in $o -split ',') { 'pair{0:d2}-{1}.csv' -f $n, $a }) } }) })
}
function Get-GamingAnalysis([string]$TitleDir) {
    $s = [IO.File]::ReadAllText((Join-Path $TitleDir 'schedule.json')) | ConvertFrom-Json; $rows = @(); $missing = @()
    foreach ($p in $s.pairs) {
        $e = Join-Path $TitleDir ('pair{0:d2}-everyday.csv' -f $p.pair); $x = Join-Path $TitleDir ('pair{0:d2}-performance.csv' -f $p.pair)
        if (-not (Test-Path -LiteralPath $e) -or -not (Test-Path -LiteralPath $x)) { $missing += $p.pair; continue }
        $rows += [pscustomobject]@{ pair = $p.pair; session = 1; everyday = Get-FrameStatistics $e; performance = Get-FrameStatistics $x }
    }
    $o = [ordered]@{ missingPairs = $missing; pairs = $rows; decision = 'unverified' }
    if ($missing -or -not $rows) { return $o }
    foreach ($m in 'averageFps', 'low1Fps', 'p99Ms') { $o[$m] = Get-PairStatistics @($rows | ForEach-Object { [pscustomobject]@{ session = 1; changePercent = 100 * ($_.performance.$m / $_.everyday.$m - 1) } }) $s.seed 10000 }
    $o.decision = if ($o.averageFps.interval95.lower -gt 0 -and $o.p99Ms.mean -le $s.maxP99RegressionPercent -and $o.low1Fps.interval95.upper -ge 0) { 'recommend for this title' } elseif ($o.averageFps.interval95.upper -lt 0) { 'regression' } else { 'inconclusive' }
    $o
}
Export-ModuleMember -Function New-BenchSchedule, Invoke-BenchSession, Get-BenchAnalysis, Format-BenchReport, Get-PairedBootstrap, Import-TelemetryCsv, Get-TelemetrySummary, New-GamingSchedule, Get-GamingAnalysis, Get-FrameStatistics
