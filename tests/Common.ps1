# Shared by all suites: assertions, a file-backed fake Windows, and helpers. Nothing here touches real power settings.
Set-StrictMode -Version 3
$ErrorActionPreference = 'Stop'
$Root = Split-Path $PSScriptRoot
Import-Module (Join-Path $Root 'lib\Core.psm1') -Force
$Balanced = '381b4222-f694-41f0-9685-ff5bb260df2e'; $Best = 'ded574b5-45a0-4f42-8737-46345c09c238'; $Neutral = '00000000-0000-0000-0000-000000000000'; $Quiet = '961cc777-2547-4f9d-8174-7d86181b8a7a'
$Sub = '54533251-82be-4824-96c1-47b60b740d00'
$global:FakeClock = 0L
$TestNumber = 0
$Results = [Collections.Generic.List[object]]::new()

function Test([string]$Name, [scriptblock]$Body) {
    # Suites are sharded by test number; every shard together runs every test exactly once.
    $script:TestNumber++; if ($env:WPP_SHARD) { $k, $n = $env:WPP_SHARD -split '/'; if ($script:TestNumber % [int]$n -ne [int]$k % [int]$n) { return } }
    $sw = [Diagnostics.Stopwatch]::StartNew(); $err = $null
    try { & $Body } catch { $err = "$($_.Exception.Message) @ line $($_.InvocationInfo.ScriptLineNumber)" }
    $Results.Add([pscustomobject]@{ name = $Name; passed = -not $err; error = $err; ms = $sw.ElapsedMilliseconds })
}
function Equal($Expected, $Actual, [string]$What = 'value') { if ("$Expected" -cne "$Actual") { throw "$What expected '$Expected' but was '$Actual'" } }
function True($Condition, [string]$What) { if (-not $Condition) { throw "not true: $What" } }
function Complete-Suite([string]$Suite, [string]$OutFile, [string]$Kind = 'mock') {
    $failed = @($Results | Where-Object { -not $_.passed })
    $doc = [ordered]@{ suite = $Suite; kind = $Kind; total = $Results.Count; failed = $failed.Count; tests = $Results }
    if ($OutFile) { $doc | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $OutFile -Encoding utf8 }
    foreach ($r in $Results) { "$(if ($r.passed) { 'ok  ' } else { 'FAIL' }) $Suite / $($r.name)$(if ($r.error) { ": $($r.error)" })" }
    exit [int]($failed.Count -gt 0)
}

function New-FakeWorld([string]$Label = 'case') {
    # The space and brackets exercise path handling everywhere.
    $dir = Join-Path ([IO.Path]::GetTempPath()) "wpp test [$Label] $([guid]::NewGuid().ToString('N').Substring(0,8))"
    [void][IO.Directory]::CreateDirectory($dir)
    $w = @{
        model = 'Example Corp Testbook 1'; cpu = 'Example CPU 1000'; machine = 'M1'; power = 'AC'; saver = $false
        active = $Balanced; ac = $Best; dc = $Best; stuckEffective = $null; writes = 0; clock = 0; faults = @{}; at = @{}; kill = 0; killBefore = 0; writeDelayMs = 0; shortcuts = @(); elevated = @()
        schemes = @{ $Balanced = @{ name = 'Ausbalanciert'; idx = @{
                    "$Sub/0cc5b647-c1df-4637-891a-dec35c318583" = '10|5'; "$Sub/0cc5b647-c1df-4637-891a-dec35c318584" = '0|0'
                    "$Sub/36687f9e-e3a5-4dbf-b1dc-15eb381c6863" = '40|60'; "$Sub/36687f9e-e3a5-4dbf-b1dc-15eb381c6864" = '40|60'
                    "$Sub/be337238-0d82-4146-a960-4f3749d470c7" = '2|2'; '7516b95f-f776-4464-8c53-06167f40cc99/hidden' = 'E2|E2'; '238c9fa8-0aad-41ed-83f4-97be242c8f20/sleep' = '1800|600' } } }
    }
    $file = Join-Path $dir 'world.json'; $w | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $file
    @{ modelPattern = 'Testbook 1'; cpuPattern = 'CPU 1000'; topology = @{ P = 0..3; E = 4..7; LPE = 8, 9 }
        baseline = @{ scheme = $Balanced; acMode = $Best; dcMode = $Best; ac = @{ CPMINCORES = 10; CPMINCORES1 = 0; PERFEPP = 40; PERFEPP1 = 40 }; dc = @{ CPMINCORES = 5; CPMINCORES1 = 0; PERFEPP = 60; PERFEPP1 = 60 } } } |
        ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $dir 'machine.json')
    [pscustomobject]@{ Dir = $dir; File = $file; State = Join-Path $dir 'state'; Mutex = "Local\wpp-$([guid]::NewGuid().ToString('N'))" }
}
function Get-World($W) { [IO.File]::ReadAllText($W.File) | ConvertFrom-Json -AsHashtable }
function Edit-World($W, [scriptblock]$Change) { $s = Get-World $W; & $Change $s; [IO.File]::WriteAllText($W.File, ($s | ConvertTo-Json -Depth 8)) }

function New-FakeProvider([string]$File) {
    $load = { [IO.File]::ReadAllText($File) | ConvertFrom-Json -AsHashtable }.GetNewClosure()
    $save = { param($s) [IO.File]::WriteAllText($File, ($s | ConvertTo-Json -Depth 8)) }.GetNewClosure()
    $write = {
        param([string]$Op, [scriptblock]$Do)
        $s = & $load; $s.writes++; $n = "$($s.writes)"
        if ($s.killBefore -eq $s.writes) { & $save $s; [Diagnostics.Process]::GetCurrentProcess().Kill(); Start-Sleep 30 }
        if ($s.writeDelayMs) { Start-Sleep -Milliseconds $s.writeDelayMs }
        $code = 0
        if ($s.faults.ContainsKey($Op)) { $code = $s.faults[$Op] }
        if ($code -eq 0) { $r = & $Do $s; if ($null -ne $r) { $code = $r } }
        # "at" simulates another actor changing Windows immediately after write N.
        if ($s.at.ContainsKey($n)) { foreach ($k in @($s.at[$n].Keys)) { $s[$k] = $s.at[$n][$k] } }
        & $save $s
        if ($s.kill -eq $s.writes) { [Diagnostics.Process]::GetCurrentProcess().Kill(); Start-Sleep 30 }
        if ($code -eq 'null') { return $null }
        $code
    }.GetNewClosure()
    $value = { param($key) $s = & $load; if ($s.faults.ContainsKey("read-$key")) { return [pscustomobject]@{ Code = 5; Value = $null } }; [pscustomobject]@{ Code = 0; Value = $s[$key] } }.GetNewClosure()
    $p = @{
        GetHostInfo = { $s = & $load; [pscustomobject]@{ Model = $s.model; Cpu = $s.cpu; MachineId = $s.machine; UserSid = 'S-1-5-21-1' } }
        GetMissingApis = { $s = & $load; , @($s.faults['missingApi'] | Where-Object { $_ }) }
        CheckAccess = { param($w) $s = & $load; if ($s.faults.ContainsKey("access-$w")) { $s.faults["access-$w"] } else { 0 } }
        GetPowerSource = { (& $load).power }
        GetBatterySaver = { (& $load).saver }
        GetActiveScheme = { & $value 'active' }
        GetAcMode = { & $value 'ac' }
        GetDcMode = { & $value 'dc' }
        GetEffective = { $s = & $load; [pscustomobject]@{ Code = 0; Value = $(if ($s.stuckEffective) { $s.stuckEffective } elseif ($s.power -eq 'DC') { $s.dc } else { $s.ac }) } }
        GetSchemes = { $s = & $load; foreach ($k in $s.schemes.Keys) { [pscustomobject]@{ Guid = $k; Name = $s.schemes[$k].name } } }
        ReadIndices = { param($g) $s = & $load; $h = @{}; foreach ($k in $s.schemes[$g].idx.Keys) { $h[$k] = $s.schemes[$g].idx[$k] }; $h }
        DuplicateScheme = { param($a, $b) & $write 'Duplicate' { param($s)
                $to = if ($s.faults.ContainsKey('wrongGuid')) { [guid]::NewGuid().ToString() } else { $b }
                $s.schemes[$to] = @{ name = $s.schemes[$a].name; idx = @{} + $s.schemes[$a].idx } }.GetNewClosure() }
        SetName = { param($g, $n) & $write 'SetName' { param($s) $s.schemes[$g].name = $n }.GetNewClosure() }
        WriteAcIndex = { param($g, $set, $v) & $write 'WriteAcIndex' { param($s) if ($s.faults.ContainsKey('ignoreIndexWrite')) { return }; $k = "54533251-82be-4824-96c1-47b60b740d00/$set"; $s.schemes[$g].idx[$k] = "$v|$($s.schemes[$g].idx[$k].Split('|')[1])" }.GetNewClosure() }
        SetActiveScheme = { param($g) & $write 'SetActive' { param($s) if (-not $s.schemes.ContainsKey($g)) { return 2 }; $s.active = $g }.GetNewClosure() }
        SetAcMode = { param($g) & $write 'SetAcMode' { param($s) $s.ac = $g }.GetNewClosure() }
        DeleteScheme = { param($g) & $write 'Delete' { param($s) $s.schemes.Remove($g) }.GetNewClosure() }
        ElevatedDuplicate = { param($a, $b, $writes) & $write 'ElevatedDuplicate' { param($s)
                $s.elevated += 'duplicate'; $s.schemes[$b] = @{ name = 'x'; idx = @{} + $s.schemes[$a].idx }
                foreach ($w in $writes) { $k = "54533251-82be-4824-96c1-47b60b740d00/$($w.Setting)"; $s.schemes[$b].idx[$k] = "$($w.Value)|$($s.schemes[$b].idx[$k].Split('|')[1])" } }.GetNewClosure() }
        ElevatedDelete = { param($g) & $write 'ElevatedDelete' { param($s) $s.elevated += 'delete'; $s.schemes.Remove($g) }.GetNewClosure() }
        SetShortcuts = { $s = & $load; $s.shortcuts = @('Performance', 'Restore everyday', 'Status'); & $save $s }
        RemoveShortcuts = { $s = & $load; $s.shortcuts = @(); & $save $s }
        GetTopology = {
            foreach ($i in 0..9) { [pscustomobject]@{ Id = $i; Efficiency = $(if ($i -lt 4) { 1 } else { 0 }); Llc = $(if ($i -ge 8) { 8 } else { 0 }); Core = $i } }
        }
        SampleParking = { param($count, $ms, $loadCpu) $s = & $load
            foreach ($n in 1..$count) { $c = @{}; $q = @{}; foreach ($i in 0..9) { $parked = $i -ge 8 -or ($s.ac -ne '00000000-0000-0000-0000-000000000000' -and $i -ge 2); $c["$i"] = $parked; $q["$i"] = $parked }
                [pscustomobject]@{ Time = "t$n"; CpuSet = $c; Pdh = $q; Changed = @() } } }
        # Simulated time lives in memory: saving the world file on every tick dominated the run time.
        Sleep = { param($ms) $global:FakeClock += $ms }
        Now = { $global:FakeClock }
    }
    foreach ($k in @($p.Keys)) { $p[$k] = $p[$k].GetNewClosure() }
    $p
}
function Invoke-Fake($W, [string]$Action, [hashtable]$Options = @{}) {
    $ctx = New-WppContext -Provider (New-FakeProvider $W.File) -StateDir $W.State -InstallDir (Join-Path $W.Dir 'program files') -ShortcutDir 'fake' -SourceDir $Root -MachineFile (Join-Path $W.Dir 'machine.json') -MutexName $W.Mutex @Options
    Invoke-WppAction -Action $Action -Ctx $ctx
}
function Start-FakeChild($W, [string]$Action) {
    $psi = [Diagnostics.ProcessStartInfo]::new((Join-Path $PSHOME 'pwsh.exe')); $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true; $psi.UseShellExecute = $false
    foreach ($a in '-NoProfile', '-File', (Join-Path $PSScriptRoot 'fake-cli.ps1'), $W.File, $W.State, $W.Mutex, $Action) { $psi.ArgumentList.Add($a) }
    [Diagnostics.Process]::Start($psi)
}
function Assert-Everyday($W, [int]$Plans) {
    $s = Get-World $W
    Equal $Balanced $s.active 'active plan'; Equal $Best $s.ac 'AC mode'; Equal $Best $s.dc 'DC mode'
    Equal '10|5' $s.schemes[$Balanced].idx["$Sub/0cc5b647-c1df-4637-891a-dec35c318583"] 'everyday parking'
    if ($PSBoundParameters.ContainsKey('Plans')) { Equal $Plans $s.schemes.Count 'plan count' }
}
function Expect($Result, [int]$Code) { if ($Result.exitCode -ne $Code) { throw "exit expected $Code but was $($Result.exitCode): $($Result.message)" }; $Result }
