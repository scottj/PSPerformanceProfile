# Provider-independent state machine: preflight, journal, switch, verify, roll back, recover.
Set-StrictMode -Version 3
$ErrorActionPreference = 'Stop'

$script:Exit = [ordered]@{ Success = 0; Error = 1; Unsupported = 2; Denied = 3; Conflict = 4; VerifyFailed = 5; RollbackIncomplete = 6; Precondition = 7; InsufficientData = 8 }
$script:Neutral = '00000000-0000-0000-0000-000000000000'
$script:Sub = '54533251-82be-4824-96c1-47b60b740d00'
$script:Settings = [ordered]@{
    CPMINCORES = '0cc5b647-c1df-4637-891a-dec35c318583'; CPMINCORES1 = '0cc5b647-c1df-4637-891a-dec35c318584'
    PERFEPP = '36687f9e-e3a5-4dbf-b1dc-15eb381c6863'; PERFEPP1 = '36687f9e-e3a5-4dbf-b1dc-15eb381c6864'
}
$script:ModeNames = @{ $script:Neutral = 'Neutral (Balanced)'; 'ded574b5-45a0-4f42-8737-46345c09c238' = 'Best performance'; '961cc777-2547-4f9d-8174-7d86181b8a7a' = 'Best power efficiency' }

function New-WppContext {
    param([Parameter(Mandatory)][hashtable]$Provider, [Parameter(Mandatory)][string]$StateDir, [string]$InstallDir, [string]$LegacyDir, [string]$ShortcutDir,
        [string]$SourceDir, [string]$MachineFile, [hashtable]$Target = @{ CPMINCORES = 100; CPMINCORES1 = 100; PERFEPP = 25; PERFEPP1 = 25 },
        [string]$PlanName = 'Performance (PSPerformanceProfile)', [string]$MutexName = 'Global\PSPerformanceProfile', [int]$LockTimeoutMs = 3000,
        [string]$SourceScheme, [string]$FallbackScheme, [switch]$AcceptConflict, [switch]$Refresh, [switch]$Load, [switch]$NoElevate, [switch]$WhatIf)
    @{ P = $Provider; StateDir = $StateDir; InstallDir = $InstallDir; LegacyDir = $LegacyDir; ShortcutDir = $ShortcutDir; SourceDir = $SourceDir; MachineFile = $MachineFile; Target = $Target
        PlanName = $PlanName; MutexName = $MutexName; LockTimeoutMs = $LockTimeoutMs; SourceScheme = $SourceScheme; FallbackScheme = $FallbackScheme
        Accept = [bool]$AcceptConflict; Refresh = [bool]$Refresh; Load = [bool]$Load; NoElevate = [bool]$NoElevate; WhatIf = [bool]$WhatIf
        Warnings = [Collections.Generic.List[string]]::new() }
}

function Stop-Wpp([string]$Kind, [string]$Message, $Details = $null) {
    $e = [InvalidOperationException]::new($Message)
    $e.Data['WppKind'] = $Kind; $e.Data['WppDetails'] = $Details
    throw $e
}
function Get-WppErrorKind($ErrorRecord) { $k = $ErrorRecord.Exception.Data['WppKind']; if ($k) { $k } else { 'Error' } }

function ConvertTo-WppGuid($Text) {
    $g = [guid]::Empty
    if ($null -eq $Text -or -not [guid]::TryParse("$Text", [ref]$g)) { return $null }
    $g.ToString('D')
}
function Get-WppModeName($Guid) { if ($null -eq $Guid) { 'unknown' } elseif ($script:ModeNames[$Guid]) { $script:ModeNames[$Guid] } else { $Guid } }

function Get-WppMachine($Ctx) {
    # Local description of the one computer this copy is for. Used to refuse other hardware and detect drift, never as a restore source.
    if (-not $Ctx.MachineFile -or -not (Test-Path -LiteralPath $Ctx.MachineFile)) { Stop-Wpp Unsupported 'machine.json is missing. Run configure.ps1 to create it from this computer. Nothing was changed.' }
    try {
        $m = [IO.File]::ReadAllText($Ctx.MachineFile) | ConvertFrom-Json -AsHashtable
        foreach ($k in 'modelPattern', 'cpuPattern') { if ([string]::IsNullOrWhiteSpace($m[$k]) -or '' -match $m[$k]) { throw "$k must be a pattern that identifies this computer" } }
        foreach ($k in 'scheme', 'acMode', 'dcMode') { $m.baseline[$k] = ConvertTo-WppGuid $m.baseline[$k]; if (-not $m.baseline[$k]) { throw "baseline.$k is not a GUID" } }
        foreach ($s in 'ac', 'dc') { foreach ($n in $script:Settings.Keys) { if ("$($m.baseline[$s][$n])" -notmatch '^\d+$') { throw "baseline.$s.$n is not a number" } } }
        foreach ($k in 'P', 'E', 'LPE') { if ($null -eq $m.topology[$k]) { throw "topology.$k is missing" } }
        $m
    } catch { Stop-Wpp Unsupported "machine.json is not usable: $($_.Exception.Message). Nothing was changed." }
}

function Invoke-WppConfigure($Ctx) {
    # Describes this computer as it is now. Reads Windows, writes only machine.json.
    if (-not $Ctx.MachineFile) { Stop-Wpp Error 'No machine.json location was given.' }
    $missing = & $Ctx.P.GetMissingApis
    if ($missing) { Stop-Wpp Unsupported "Windows lacks required functions: $($missing -join ', ')." }
    $h = Get-WppHost $Ctx; $live = Get-WppLive $Ctx; Assert-WppReadable $live
    # A baseline taken while a switch is active or unfinished would record performance settings as everyday ones.
    $journal = Read-WppJournal $Ctx; $manifest = Read-WppManifest $Ctx
    if ($journal -or ($manifest -and $manifest.planGuid -eq $live.activeScheme)) { Stop-Wpp Conflict 'Performance is active or a change is unfinished. Restore everyday settings first, then run Configure.' }
    if ([string]::IsNullOrWhiteSpace($h.Model) -or [string]::IsNullOrWhiteSpace($h.Cpu)) { Stop-Wpp Unsupported 'Windows does not report a computer model or processor name.' }

    $indices = & $Ctx.P.ReadIndices $live.activeScheme; $policy = @{ ac = [ordered]@{}; dc = [ordered]@{} }
    foreach ($s in 'ac', 'dc') {
        $values = Get-WppPolicy $indices $s
        foreach ($n in $script:Settings.Keys) { if ($values[$n] -notmatch '^\d+$') { Stop-Wpp Unsupported "The active plan does not expose $n ($s)." }; $policy[$s][$n] = [int]$values[$n] }
    }
    $class = Get-WppCpuClass @(& $Ctx.P.GetTopology)
    $exact = { param($text) '^' + [regex]::Escape($text).Replace('\ ', ' ') + '$' }
    $machine = [ordered]@{ modelPattern = & $exact $h.Model; cpuPattern = & $exact $h.Cpu
        baseline = [ordered]@{ scheme = $live.activeScheme; acMode = $live.acMode; dcMode = $live.dcMode; ac = $policy.ac; dc = $policy.dc }
        topology = [ordered]@{ P = @($class.P); E = @($class.E); LPE = @($class.LPE) } }

    if ($h.Model -match 'To be filled|Default string|System Product Name|System manufacturer|O\.E\.M') { $Ctx.Warnings.Add("This computer reports a generic model name ('$($h.Model)'), so the hardware check mostly relies on the processor.") }
    if ($policy.ac.CPMINCORES -eq 100 -and $policy.ac.CPMINCORES1 -eq 100) { $Ctx.Warnings.Add('The everyday plan already keeps all cores unparked, so the performance profile may change little.') }
    if (-not $class.E -and -not $class.LPE) { $Ctx.Warnings.Add('All cores are of one type, so they are all listed as performance cores.') }
    if (-not (Test-Path -LiteralPath $Ctx.MachineFile)) { $old = $null } else {
        if (-not $Ctx.Accept) { Stop-Wpp Conflict "$($Ctx.MachineFile) already exists and was not changed. Add -AcceptConflict to replace it; the old file is kept as machine.json.<time>.old." @{ proposed = $machine } }
        $old = "$($Ctx.MachineFile).$([DateTime]::UtcNow.ToString('yyyyMMddTHHmmssfff')).old"
    }
    if ($Ctx.WhatIf) { return @{ message = "Would write $($Ctx.MachineFile)."; machine = $machine } }
    if ($old) { [IO.File]::Copy($Ctx.MachineFile, $old, $false) }
    Write-WppJson $Ctx.MachineFile $machine
    [void](Get-WppMachine $Ctx)
    @{ message = "Wrote $($Ctx.MachineFile). Review it, then run Install -WhatIf."; machine = $machine; previous = $old }
}

#region Storage
function Get-WppPath($Ctx, [string]$Name) { Join-Path $Ctx.StateDir $Name }

function Test-WppStateDir($Ctx) {
    $item = Get-Item -LiteralPath $Ctx.StateDir -Force
    if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { Stop-Wpp Conflict "State folder is a link, refusing to use it: $($Ctx.StateDir)" }
    $me = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    $trusted = $me, 'S-1-5-18', 'S-1-5-32-544'
    $acl = Get-Acl -LiteralPath $Ctx.StateDir
    $write = [Security.AccessControl.FileSystemRights]'WriteData,AppendData,Delete,DeleteSubdirectoriesAndFiles,ChangePermissions,TakeOwnership'
    $bad = @($acl.GetAccessRules($true, $true, [Security.Principal.SecurityIdentifier]) | Where-Object {
            $_.AccessControlType -eq 'Allow' -and ($_.FileSystemRights -band $write) -and $_.IdentityReference.Value -notin $trusted })
    if ($bad -or $acl.GetOwner([Security.Principal.SecurityIdentifier]).Value -notin $trusted) { Stop-Wpp Conflict "State folder permissions allow other accounts to change it: $($Ctx.StateDir)" }
}

function Initialize-WppStateDir($Ctx) {
    if (-not (Test-Path -LiteralPath $Ctx.StateDir)) {
        $sec = [Security.AccessControl.DirectorySecurity]::new()
        $sec.SetAccessRuleProtection($true, $false)
        foreach ($sid in [Security.Principal.WindowsIdentity]::GetCurrent().User.Value, 'S-1-5-18', 'S-1-5-32-544') {
            $sec.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new([Security.Principal.SecurityIdentifier]::new($sid), 'FullControl', 'ContainerInherit,ObjectInherit', 'None', 'Allow'))
        }
        [void][IO.Directory]::CreateDirectory((Split-Path $Ctx.StateDir))
        [void][IO.FileSystemAclExtensions]::CreateDirectory($sec, $Ctx.StateDir)
    }
    Test-WppStateDir $Ctx
}

function Write-WppAtomic([string]$Path, [string]$Text) {
    $temp = "$Path.$([guid]::NewGuid().ToString('N')).tmp"
    try {
        $bytes = [Text.UTF8Encoding]::new($false).GetBytes($Text)
        $fs = [IO.FileStream]::new($temp, 'CreateNew', 'Write', 'None', 4096, [IO.FileOptions]::WriteThrough)
        try { $fs.Write($bytes, 0, $bytes.Length); $fs.Flush($true) } finally { $fs.Dispose() }
        [IO.File]::Move($temp, $Path, $true)
    } finally { if (Test-Path -LiteralPath $temp) { Remove-Item -LiteralPath $temp } }
}
function Write-WppJson([string]$Path, $Value) { Write-WppAtomic $Path ($Value | ConvertTo-Json -Depth 12) }

function Read-WppJson($Ctx, [string]$Name, [string[]]$Required) {
    $path = Get-WppPath $Ctx $Name
    if (-not (Test-Path -LiteralPath $path)) { return $null }
    try {
        $v = [IO.File]::ReadAllText($path) | ConvertFrom-Json -AsHashtable -DateKind String
        if ($v -isnot [Collections.IDictionary]) { throw 'not an object' }
        foreach ($r in $Required) { if ($null -eq $v[$r]) { throw "missing '$r'" } }
        if ($v.schemaVersion -ne 1) { throw "unsupported version $($v.schemaVersion)" }
        return $v
    } catch { Stop-Wpp Conflict "$Name is corrupted ($($_.Exception.Message)). Nothing was changed. See RECOVERY.txt in $($Ctx.StateDir), or run Recover -FallbackScheme <plan GUID> -AcceptConflict." @{ corrupted = $path } }
}
function Read-WppManifest($Ctx) {
    $m = Read-WppJson $Ctx 'manifest.json' 'planGuid', 'sourceGuid', 'machineId', 'userSid', 'baseline', 'sourceIndices', 'planIndices', 'target'
    if ($m) {
        $m.planGuid = ConvertTo-WppGuid $m.planGuid; $m.sourceGuid = ConvertTo-WppGuid $m.sourceGuid
        if (-not $m.planGuid -or -not $m.sourceGuid -or $m.planGuid -eq $m.sourceGuid) { Stop-Wpp Conflict 'manifest.json holds invalid plan GUIDs. Nothing was changed.' @{ corrupted = (Get-WppPath $Ctx 'manifest.json') } }
        Assert-WppIdentity $Ctx $m
    }
    $m
}
function Read-WppJournal($Ctx) {
    $j = Read-WppJson $Ctx 'journal.json' 'transactionId', 'operation', 'phase', 'machineId', 'userSid', 'original', 'intended', 'owned'
    if ($j) {
        foreach ($g in $j.original.activeScheme, $j.original.acMode, $j.owned.planGuid) { if (-not (ConvertTo-WppGuid $g)) { Stop-Wpp Conflict 'journal.json holds an invalid GUID. Nothing was changed. See RECOVERY.txt.' @{ corrupted = (Get-WppPath $Ctx 'journal.json') } } }
        Assert-WppIdentity $Ctx $j
    }
    $j
}
function Assert-WppIdentity($Ctx, $Record) {
    $h = Get-WppHost $Ctx
    if ($Record.machineId -ne $h.MachineId -or $Record.userSid -ne $h.UserSid) { Stop-Wpp Conflict 'Saved state belongs to another machine or user. Nothing was changed.' }
}
function Get-WppHost($Ctx) { if (-not $Ctx.ContainsKey('HostInfo')) { $Ctx.HostInfo = & $Ctx.P.GetHostInfo }; $Ctx.HostInfo }

function Save-WppJournal($Ctx, $Journal, [string]$Phase) {
    $Journal.phase = $Phase; $Journal.updatedUtc = [DateTime]::UtcNow.ToString('o')
    Write-WppJson (Get-WppPath $Ctx 'journal.json') $Journal
}
function Close-WppJournal($Ctx, $Journal, [string]$Outcome) {
    $Journal.phase = $Outcome; $Journal.updatedUtc = [DateTime]::UtcNow.ToString('o')
    $dir = Get-WppPath $Ctx 'history'; [void][IO.Directory]::CreateDirectory($dir)
    Write-WppJson (Join-Path $dir "$([DateTime]::UtcNow.ToString('yyyyMMddTHHmmssfff'))-$($Journal.operation)-$($Journal.transactionId).json") $Journal
    Remove-Item -LiteralPath (Get-WppPath $Ctx 'journal.json')
}
function Write-WppEvent($Ctx, [hashtable]$Event) {
    $Event.utc = [DateTime]::UtcNow.ToString('o')
    [IO.File]::AppendAllText((Get-WppPath $Ctx 'events.jsonl'), ($Event | ConvertTo-Json -Compress -Depth 6) + "`n")
}
#endregion

#region Live state
function Read-WppValue($Result) { if ($null -eq $Result -or $Result.Code -ne 0) { $null } else { ConvertTo-WppGuid $Result.Value } }
function Get-WppLive($Ctx) {
    [ordered]@{ powerSource = & $Ctx.P.GetPowerSource; activeScheme = Read-WppValue (& $Ctx.P.GetActiveScheme); acMode = Read-WppValue (& $Ctx.P.GetAcMode)
        dcMode = Read-WppValue (& $Ctx.P.GetDcMode); effectiveOverlay = Read-WppValue (& $Ctx.P.GetEffective) }
}
function Assert-WppReadable($Live) {
    $unknown = @('activeScheme', 'acMode', 'dcMode', 'effectiveOverlay' | Where-Object { $null -eq $Live[$_] })
    if ($unknown) { Stop-Wpp Error "Windows did not return: $($unknown -join ', '). Nothing was changed." $Live }
}
function Get-WppPolicy($Indices, [string]$Supply = 'ac') {
    $o = [ordered]@{}
    foreach ($n in $script:Settings.Keys) {
        $v = $Indices["$script:Sub/$($script:Settings[$n])"]
        $o[$n] = if ($null -eq $v) { $null } else { $v.Split('|')[[int]($Supply -eq 'dc')] }
    }
    $o
}
function Compare-WppIndices($Expected, $Actual) {
    foreach ($k in @($Expected.Keys) + @($Actual.Keys) | Sort-Object -Unique) {
        $e = $Expected[$k]; $a = $Actual[$k]
        if ($e -ceq $a) { continue }
        $ep = if ($null -eq $e) { 'missing', 'missing' } else { $e.Split('|') }
        $ap = if ($null -eq $a) { 'missing', 'missing' } else { $a.Split('|') }
        if ($ep[0] -ne $ap[0]) { [pscustomobject]@{ setting = $k; supply = 'AC'; expected = $ep[0]; actual = $ap[0] } }
        if ($ep[1] -ne $ap[1]) { [pscustomobject]@{ setting = $k; supply = 'DC'; expected = $ep[1]; actual = $ap[1] } }
    }
}
function Get-WppExpectedIndices($Source, $Target) {
    $x = @{}; foreach ($k in $Source.Keys) { $x[$k] = $Source[$k] }
    foreach ($n in $script:Settings.Keys) { $k = "$script:Sub/$($script:Settings[$n])"; $x[$k] = "$($Target[$n])|$($Source[$k].Split('|')[1])" }
    $x
}
function Test-WppScheme($Ctx, [string]$Guid) { [bool](@(& $Ctx.P.GetSchemes) | Where-Object Guid -EQ $Guid) }

function Get-WppHealth($Ctx, $Manifest) {
    if (-not $Manifest) { return [ordered]@{ state = 'not-installed'; modified = @(); staleBattery = @(); staleSource = @() } }
    $h = [ordered]@{ state = 'healthy'; modified = @(); staleBattery = @(); staleSource = @() }
    if (-not (Test-WppScheme $Ctx $Manifest.planGuid)) { $h.state = 'missing'; return $h }
    $h.modified = @(Compare-WppIndices $Manifest.planIndices (& $Ctx.P.ReadIndices $Manifest.planGuid))
    if (Test-WppScheme $Ctx $Manifest.sourceGuid) {
        $d = @(Compare-WppIndices $Manifest.sourceIndices (& $Ctx.P.ReadIndices $Manifest.sourceGuid))
        $h.staleBattery = @($d | Where-Object supply -EQ 'DC'); $h.staleSource = @($d | Where-Object supply -EQ 'AC')
    } else { $h.state = 'source-missing' }
    if ($h.modified) { $h.state = 'modified' } elseif ($h.staleBattery) { $h.state = 'stale-battery-settings' } elseif ($h.staleSource) { $h.state = 'stale-source' }
    $h
}
function Test-WppPerformanceLive($Journal, $Live) {
    $Live.activeScheme -eq $Journal.owned.planGuid -and $Live.acMode -eq $script:Neutral -and $Live.dcMode -eq $Journal.original.dcMode -and
    ($Live.powerSource -ne 'AC' -or $Live.effectiveOverlay -eq $script:Neutral)
}
function Get-WppProfileState($Manifest, $Journal, $Live) {
    if ($Journal) {
        if ($Journal.operation -ne 'performance' -or $Journal.phase -ne 'active') { return 'pending-recovery' }
        if (Test-WppPerformanceLive $Journal $Live) { return 'performance' }
        return 'drift'
    }
    if (-not $Manifest) { return 'not-installed' }
    # Without a saved session, any plan that is not ours is the user's own choice, whatever its mode.
    if ($Live.activeScheme -and $Live.activeScheme -ne $Manifest.planGuid) { return 'everyday' }
    'unrecognized'
}
function Get-WppStateDiff($Journal, $Live) {
    $o = $Journal.original; $i = $Journal.intended
    if ($Live.activeScheme -notin $o.activeScheme, $i.activeScheme) { [pscustomobject]@{ item = 'active plan'; saved = $o.activeScheme; profile = $i.activeScheme; live = $Live.activeScheme } }
    if ($Live.acMode -notin $o.acMode, $i.acMode) { [pscustomobject]@{ item = 'plugged-in mode'; saved = Get-WppModeName $o.acMode; profile = Get-WppModeName $i.acMode; live = Get-WppModeName $Live.acMode } }
    if ($Live.dcMode -ne $o.dcMode) { [pscustomobject]@{ item = 'battery mode'; saved = Get-WppModeName $o.dcMode; profile = 'unchanged'; live = Get-WppModeName $Live.dcMode } }
}
#endregion

#region Writes
function Get-WppCodeText([long]$Code) {
    switch ($Code) {
        5 { 'access denied' } 1223 { 'the Windows permission prompt was cancelled' } 1260 { 'blocked by group policy' }
        1640 { 'Windows blocks this for standard users in a Remote Desktop session; sign in at the computer itself' } default { "Windows error $Code" }
    }
}
function Invoke-WppWrite {
    param($Ctx, [string]$Name, [scriptblock]$Read, [scriptblock]$Write, $Value)
    $before = & $Read; $code = & $Write; $after = & $Read
    Write-WppEvent $Ctx @{ write = $Name; value = $Value; before = $before; after = $after; code = $code }
    if ($null -eq $code) { Stop-Wpp Error "$Name returned no result code." }
    if ($code -ne 0) { Stop-Wpp $(if ($code -in 5, 1223, 1260, 1640) { 'Denied' } else { 'Error' }) "$Name failed: $(Get-WppCodeText $code)." }
}
function Set-WppScheme($Ctx, $Guid) {
    Invoke-WppWrite $Ctx 'Set active plan' { Read-WppValue (& $Ctx.P.GetActiveScheme) } { & $Ctx.P.SetActiveScheme $Guid } $Guid
}
function Set-WppAcMode($Ctx, $Guid) {
    Invoke-WppWrite $Ctx 'Set plugged-in power mode' { Read-WppValue (& $Ctx.P.GetAcMode) } { & $Ctx.P.SetAcMode $Guid } $Guid
}
function Remove-WppPlan($Ctx, $Guid) {
    if (-not (Test-WppScheme $Ctx $Guid)) { return }
    if ((Read-WppValue (& $Ctx.P.GetActiveScheme)) -in $null, $Guid) { Stop-Wpp Conflict 'Refusing to delete the active plan.' }
    $read = { Test-WppScheme $Ctx $Guid }
    try { Invoke-WppWrite $Ctx 'Delete owned plan' $read { & $Ctx.P.DeleteScheme $Guid } $Guid }
    catch {
        if ((Get-WppErrorKind $_) -ne 'Denied' -or $Ctx.NoElevate) { throw }
        Invoke-WppWrite $Ctx 'Delete owned plan (elevated)' $read { & $Ctx.P.ElevatedDelete $Guid } $Guid
    }
    if (Test-WppScheme $Ctx $Guid) { Stop-Wpp VerifyFailed 'Windows reported success but the owned plan still exists.' }
}
function Wait-WppState($Ctx, [scriptblock]$Problems, [scriptblock]$Abort = {}) {
    # Poll up to 10 s, settle 2 s, then check again.
    $deadline = (& $Ctx.P.Now) + 10000
    while ($true) {
        & $Abort; $p = @(& $Problems)
        if (-not $p) { & $Ctx.P.Sleep 2000; & $Abort; $p = @(& $Problems); if (-not $p) { return @() } }
        if ((& $Ctx.P.Now) -ge $deadline) { return $p }
        & $Ctx.P.Sleep 250
    }
}
function Get-WppEverydayProblems($Ctx, $Scheme, $AcMode) {
    $l = Get-WppLive $Ctx
    if ($l.activeScheme -ne $Scheme) { "active plan is $($l.activeScheme), expected $Scheme" }
    if ($l.acMode -ne $AcMode) { "plugged-in mode is $(Get-WppModeName $l.acMode), expected $(Get-WppModeName $AcMode)" }
    if ($l.powerSource -notin 'AC', 'DC') { 'power source is unknown, so the effective mode cannot be checked'; return }
    $want = if ($l.powerSource -eq 'AC') { $AcMode } else { $l.dcMode }
    if ($null -eq $l.effectiveOverlay -or $null -eq $want -or $l.effectiveOverlay -ne $want) {
        if ($l.powerSource -eq 'DC' -and $null -ne $l.effectiveOverlay -and (& $Ctx.P.GetBatterySaver)) { return } # Energy saver overrides the overlay.
        "effective mode is $(Get-WppModeName $l.effectiveOverlay), expected $(Get-WppModeName $want)"
    }
}
function New-WppJournal($Ctx, [string]$Operation, $Live, [string]$PlanGuid, $Intended) {
    $h = Get-WppHost $Ctx
    [ordered]@{ schemaVersion = 1; transactionId = [guid]::NewGuid().ToString('D'); operation = $Operation; phase = 'prepared'; createdUtc = [DateTime]::UtcNow.ToString('o'); updatedUtc = ''
        machineId = $h.MachineId; userSid = $h.UserSid; original = $Live; intended = $Intended; owned = [ordered]@{ planGuid = $PlanGuid } }
}
function Write-WppRecoveryCard($Ctx, $Original, [string]$PlanGuid) {
    $name = (@(& $Ctx.P.GetSchemes) | Where-Object Guid -EQ $Original.activeScheme | Select-Object -First 1)
    $name = if ($name) { $name.Name } else { 'unnamed' }
    Write-WppAtomic (Get-WppPath $Ctx 'RECOVERY.txt') @"
PSPerformanceProfile - RECOVERY CARD
Generated $([DateTime]::Now.ToString('yyyy-MM-dd HH:mm:ss')) from the live state of this computer.

Everyday settings saved before switching
  Power plan ........ $name  $($Original.activeScheme)
  Plugged-in mode ... $(Get-WppModeName $Original.acMode)  $($Original.acMode)
  Battery mode ...... $(Get-WppModeName $Original.dcMode)  $($Original.dcMode)  (never changed by this utility)
Performance plan .... $PlanGuid

First choice: Start menu > PSPerformanceProfile > Restore everyday.

By hand, if that fails:
  1. Open a terminal and run:  powercfg /setactive $($Original.activeScheme)
  2. Open Settings > System > Power & battery and set the plugged-in power mode to:
     $(Get-WppModeName $Original.acMode)
     (Neutral is shown as "Balanced".)
  3. Check with:  powercfg /getactivescheme
Do not delete any power plan until step 3 shows the saved plan.
"@
}
#endregion

#region Actions
function Invoke-WppInstall($Ctx) {
    $h = Get-WppHost $Ctx
    $machine = Get-WppMachine $Ctx; $observed = $machine.baseline
    if ($h.Model -notmatch $machine.modelPattern -or $h.Cpu -notmatch $machine.cpuPattern) { Stop-Wpp Unsupported "This computer does not match machine.json. Found: $($h.Model), $($h.Cpu). Nothing was changed." }
    $missing = & $Ctx.P.GetMissingApis
    if ($missing) { Stop-Wpp Unsupported "Windows lacks required functions: $($missing -join ', ')." }
    $journal = Read-WppJournal $Ctx; $manifest = Read-WppManifest $Ctx
    if ($journal -and ($journal.operation -ne 'performance' -or $journal.phase -ne 'active')) { Stop-Wpp Conflict "An unfinished $($journal.operation) must be resolved first. Run Recover." $journal }
    $health = Get-WppHealth $Ctx $manifest
    if ($manifest -and -not $Ctx.Refresh) {
        if ($health.state -eq 'healthy') {
            if ($Ctx.WhatIf) { return @{ message = 'Already installed and healthy. Would repair files and shortcuts only.' } }
            Install-WppFiles $Ctx
            return @{ message = 'Already installed. The plan is healthy; files and shortcuts were checked.'; planGuid = $manifest.planGuid }
        }
        Stop-Wpp Conflict "The installed plan needs attention ($($health.state)). Review the differences, then run Install -Refresh to rebuild it." $health
    }
    if ($journal) { Stop-Wpp Conflict 'Restore everyday settings before refreshing the plan.' }

    $live = Get-WppLive $Ctx; Assert-WppReadable $live
    $source = if ($Ctx.SourceScheme) { ConvertTo-WppGuid $Ctx.SourceScheme } else { $live.activeScheme }
    if (-not $source -or -not (Test-WppScheme $Ctx $source)) { Stop-Wpp Conflict 'The selected source plan does not exist.' @(& $Ctx.P.GetSchemes) }
    if ($manifest -and $manifest.planGuid -in $source, $live.activeScheme) { Stop-Wpp Conflict 'The managed plan is active or selected as its own source. Restore first.' }
    if ($manifest -and $health.modified -and -not $Ctx.Accept) { Stop-Wpp Conflict 'The managed plan was changed by something else. Refreshing deletes it; add -AcceptConflict to agree.' $health }

    $indices = & $Ctx.P.ReadIndices $source; $ac = Get-WppPolicy $indices; $dc = Get-WppPolicy $indices 'dc'
    $unreadable = @($script:Settings.Keys | Where-Object { $ac[$_] -notmatch '^\d+$' -or $dc[$_] -notmatch '^\d+$' })
    if ($unreadable) { Stop-Wpp Unsupported "The plan does not expose: $($unreadable -join ', ')." }
    $drift = @(
        if ($source -ne $observed.scheme) { "source plan is $source, validated on $($observed.scheme)" }
        if ($live.activeScheme -ne $source) { "active plan is $($live.activeScheme), not the source" }
        if ($live.acMode -ne $observed.acMode) { "plugged-in mode is $(Get-WppModeName $live.acMode), validated with $(Get-WppModeName $observed.acMode)" }
        if ($live.dcMode -ne $observed.dcMode) { "battery mode is $(Get-WppModeName $live.dcMode), validated with $(Get-WppModeName $observed.dcMode)" }
        foreach ($n in $script:Settings.Keys) {
            if ($ac[$n] -ne "$($observed.ac[$n])") { "AC $n is $($ac[$n]), validated at $($observed.ac[$n])" }
            if ($dc[$n] -ne "$($observed.dc[$n])") { "DC $n is $($dc[$n]), validated at $($observed.dc[$n])" }
        })
    if ($drift -and -not $Ctx.SourceScheme) { Stop-Wpp Conflict "This computer differs from the baseline in machine.json. If that is intended, run Install -SourceScheme $source" @{ discrepancies = $drift; source = $source } }
    foreach ($d in $drift) { $Ctx.Warnings.Add("Accepted baseline difference: $d") }
    $access = & $Ctx.P.CheckAccess 'Create'
    if ($access -in 1260, 1640) { Stop-Wpp Denied "Cannot create a power plan: $(Get-WppCodeText $access). Nothing was changed." }
    if ($Ctx.WhatIf) { return @{ message = "Would duplicate $source, set four plugged-in processor values and add shortcuts. Everyday settings stay active."; planned = $Ctx.Target } }

    $new = [guid]::NewGuid().ToString('D')
    $journal = New-WppJournal $Ctx 'install' $live $new ([ordered]@{ activeScheme = $live.activeScheme; acMode = $live.acMode; source = $source; target = $Ctx.Target })
    Save-WppJournal $Ctx $journal 'provisioning'
    try {
        $exists = { Test-WppScheme $Ctx $new }
        $elevated = $false
        try { Invoke-WppWrite $Ctx 'Duplicate plan' $exists { & $Ctx.P.DuplicateScheme $source $new } $new }
        catch {
            if ((Get-WppErrorKind $_) -ne 'Denied' -or $Ctx.NoElevate) { throw }
            $writes = foreach ($n in $script:Settings.Keys) { @{ Setting = $script:Settings[$n]; Value = $Ctx.Target[$n] } }
            Invoke-WppWrite $Ctx 'Create plan (elevated)' $exists { & $Ctx.P.ElevatedDuplicate $source $new $writes } $new
            $elevated = $true
        }
        if (-not (Test-WppScheme $Ctx $new)) { Stop-Wpp VerifyFailed 'Windows reported success but the new plan does not exist under the requested GUID.' }
        # The name is cosmetic; ownership is the journaled GUID.
        $code = & $Ctx.P.SetName $new $Ctx.PlanName
        Write-WppEvent $Ctx @{ write = 'Name plan'; value = $Ctx.PlanName; code = $code }
        if ($code -ne 0) { $Ctx.Warnings.Add("The plan could not be named: $(Get-WppCodeText $code).") }
        if (-not $elevated) {
            foreach ($n in $script:Settings.Keys) {
                $setting = $script:Settings[$n]; $value = $Ctx.Target[$n]
                Invoke-WppWrite $Ctx "Set AC $n" { (Get-WppPolicy (& $Ctx.P.ReadIndices $new))[$n] } { & $Ctx.P.WriteAcIndex $new $setting $value } $value
            }
        }
        $clone = & $Ctx.P.ReadIndices $new
        $diff = @(Compare-WppIndices (Get-WppExpectedIndices $indices $Ctx.Target) $clone)
        if ($diff) { Stop-Wpp VerifyFailed 'The new plan does not match its source plus the four intended values.' $diff }
        $now = Get-WppLive $Ctx
        foreach ($k in 'activeScheme', 'acMode', 'dcMode') { if ($now[$k] -ne $live[$k]) { Stop-Wpp Conflict "Something changed $k during installation." $now } }
        Install-WppFiles $Ctx
        $record = [ordered]@{ schemaVersion = 1; planGuid = $new; sourceGuid = $source; machineId = $h.MachineId; userSid = $h.UserSid; createdUtc = [DateTime]::UtcNow.ToString('o')
            target = $Ctx.Target; baseline = $live; sourceIndices = $indices; planIndices = $clone }
        if ($manifest) { $journal.owned.replaces = $manifest.planGuid; Save-WppJournal $Ctx $journal 'replacing' }
        Write-WppJson (Get-WppPath $Ctx 'manifest.json') $record
        if ($manifest) { Remove-WppPlan $Ctx $manifest.planGuid }
        Write-WppRecoveryCard $Ctx $live $new
        Close-WppJournal $Ctx $journal 'installed'
    } catch {
        $cause = $_
        # Once the manifest names the new plan, the install is only waiting to finish: keep it for Recover.
        $current = try { Read-WppManifest $Ctx } catch { $null }
        if ($current -and $current.planGuid -eq $new) { Stop-Wpp RollbackIncomplete "The new plan is installed but cleanup is unfinished: $($cause.Exception.Message) Run Recover." }
        try { Remove-WppPlan $Ctx $new; if (-not $manifest) { Remove-WppFiles $Ctx }; Close-WppJournal $Ctx $journal 'rolled-back' }
        catch { Stop-Wpp RollbackIncomplete "Install failed ($($cause.Exception.Message)) and cleanup is unfinished ($($_.Exception.Message)). Run Recover." }
        throw $cause
    }
    @{ message = 'Installed. Everyday settings are still active. In a new terminal, use: performance on'; planGuid = $new }
}

$script:Files = 'PSPerformanceProfile.ps1', 'PSPerformanceProfile.psd1', 'PSPerformanceProfile.psm1', 'lib\Core.psm1', 'lib\WindowsProvider.ps1', 'lib\Native.cs', 'docs\USER-GUIDE.md', 'LICENSE'
function Install-WppFiles($Ctx) {
    if (-not $Ctx.InstallDir) { return }
    if ((Join-Path $Ctx.SourceDir '.') -ne (Join-Path $Ctx.InstallDir '.')) {
        foreach ($f in $script:Files) {
            $to = Join-Path $Ctx.InstallDir $f; [void][IO.Directory]::CreateDirectory((Split-Path $to))
            Copy-Item -LiteralPath (Join-Path $Ctx.SourceDir $f) -Destination $to -Force
        }
        Copy-Item -LiteralPath $Ctx.MachineFile -Destination (Join-Path $Ctx.InstallDir 'machine.json') -Force
    }
    & $Ctx.P.SetShortcuts $Ctx.ShortcutDir $Ctx.InstallDir
    # Before it was a module, the utility lived elsewhere. The state folder is the same, so only files move.
    if ($Ctx.LegacyDir -and (Join-Path $Ctx.SourceDir '.') -ne (Join-Path $Ctx.LegacyDir '.')) { Remove-WppProgramDir $Ctx.LegacyDir }
}
function Remove-WppFiles($Ctx) {
    if (-not $Ctx.InstallDir) { return }
    & $Ctx.P.RemoveShortcuts $Ctx.ShortcutDir $Ctx.InstallDir
    Remove-WppProgramDir $Ctx.InstallDir
}
function Remove-WppProgramDir([string]$Dir) {
    # Only files this utility installs, and folders only once empty.
    foreach ($f in $script:Files + 'machine.json') { $p = Join-Path $Dir $f; if (Test-Path -LiteralPath $p) { Remove-Item -LiteralPath $p } }
    foreach ($d in 'lib', 'docs', '.') {
        $p = if ($d -eq '.') { $Dir } else { Join-Path $Dir $d }
        if ((Test-Path -LiteralPath $p) -and -not (Get-ChildItem -LiteralPath $p -Force)) { Remove-Item -LiteralPath $p -ErrorAction Ignore }
    }
}

function Invoke-WppPerformance($Ctx) {
    $journal = Read-WppJournal $Ctx; $manifest = Read-WppManifest $Ctx
    $live = Get-WppLive $Ctx
    if ($journal) {
        $state = Get-WppProfileState $manifest $journal $live
        if ($state -eq 'performance') { return @{ message = 'Performance is already active. The saved everyday settings were kept.'; live = $live } }
        if ($state -ne 'drift') { Stop-Wpp Conflict "An earlier change was interrupted ($($journal.operation), $($journal.phase)). Use Restore or Recover first; nothing was changed." @{ saved = $journal.original; live = $live; differences = @(Get-WppStateDiff $journal $live) } }
    }
    if (-not $manifest) { Stop-Wpp Precondition 'The profile is not installed. Run Install first.' }
    if ($live.powerSource -ne 'AC') { Stop-Wpp Precondition $(if ($live.powerSource -eq 'DC') { 'The computer is on battery. Plug in and try again; nothing was changed.' } else { 'Windows cannot tell whether the computer is plugged in; nothing was changed.' }) }
    Assert-WppReadable $live
    if (-not $journal -and $live.activeScheme -eq $manifest.planGuid) { Stop-Wpp Conflict 'The managed plan is active but no everyday settings were saved. Run Recover -FallbackScheme <plan GUID> -AcceptConflict to choose a plan.' @(& $Ctx.P.GetSchemes) }
    $health = Get-WppHealth $Ctx $manifest
    if ($health.state -in 'missing', 'modified', 'stale-battery-settings', 'source-missing') { Stop-Wpp Conflict "The managed plan cannot be used ($($health.state)). Run Install -Refresh to rebuild it from the current plan; nothing was changed." $health }
    if ($health.staleSource) { $Ctx.Warnings.Add('Plugged-in settings of the everyday plan changed since installation. Install -Refresh copies them.') }
    $access = & $Ctx.P.CheckAccess 'Active'
    if ($access -in 1260, 1640) { Stop-Wpp Denied "Cannot switch power plans: $(Get-WppCodeText $access). Nothing was changed." }
    if ($Ctx.WhatIf) { return @{ message = "Would activate $($manifest.planGuid) and set the plugged-in mode to Neutral."; live = $live } }

    if ($journal) {
        # Drift: something else changed the settings after the last switch. Finish that session first, which keeps
        # newer choices, then switch on from the result so those choices become the saved everyday settings.
        $Ctx.Warnings.Add('Something else had changed the power settings since Performance was switched on. It was switched on again.')
        [void](Invoke-WppRestore $Ctx)
        $live = Get-WppLive $Ctx; Assert-WppReadable $live
        if ($live.powerSource -ne 'AC') { Stop-Wpp Precondition 'The computer was unplugged before Performance could be switched on again. Everyday settings are active.' }
    }
    $journal = New-WppJournal $Ctx 'performance' $live $manifest.planGuid ([ordered]@{ activeScheme = $manifest.planGuid; acMode = $script:Neutral })
    $journal.originalIndices = & $Ctx.P.ReadIndices $live.activeScheme
    Write-WppRecoveryCard $Ctx $live $manifest.planGuid
    Save-WppJournal $Ctx $journal 'entering'
    $done = $false; $cause = $null
    try {
        $onAc = { if ((& $Ctx.P.GetPowerSource) -ne 'AC') { Stop-Wpp Precondition 'The computer was unplugged during the switch.' } }
        & $onAc; Set-WppScheme $Ctx $manifest.planGuid
        & $onAc; Set-WppAcMode $Ctx $script:Neutral
        $problems = Wait-WppState $Ctx {
            $l = Get-WppLive $Ctx
            if ($l.activeScheme -ne $manifest.planGuid) { "active plan is $($l.activeScheme)" }
            if ($l.acMode -ne $script:Neutral) { "plugged-in mode is $(Get-WppModeName $l.acMode)" }
            if ($l.effectiveOverlay -ne $script:Neutral) { "effective mode is $(Get-WppModeName $l.effectiveOverlay)" }
            if ($l.dcMode -ne $live.dcMode) { "battery mode changed to $(Get-WppModeName $l.dcMode)" }
        } $onAc
        if ($problems) { Stop-Wpp VerifyFailed "Performance could not be verified: $($problems -join '; ')." }
        $changed = @(Compare-WppIndices $manifest.planIndices (& $Ctx.P.ReadIndices $manifest.planGuid))
        if ($changed) { Stop-Wpp VerifyFailed 'The managed plan changed during the switch.' $changed }
        Save-WppJournal $Ctx $journal 'active'
        $done = $true
    } catch { $cause = $_ }
    finally {
        if (-not $done) {
            $left = @(Undo-WppSwitch $Ctx $journal)
            $why = if ($cause) { $cause.Exception.Message } else { 'interrupted.' }
            if ($left) {
                try { Save-WppJournal $Ctx $journal 'rollback-incomplete' } catch { $left += $_.Exception.Message }
                Stop-Wpp RollbackIncomplete "$why Rollback is incomplete: $($left -join '; '). Run Recover, or follow RECOVERY.txt in $($Ctx.StateDir)." @{ saved = $live; live = Get-WppLive $Ctx }
            }
            Close-WppJournal $Ctx $journal 'rolled-back'
            Stop-Wpp $(if ($cause) { Get-WppErrorKind $cause } else { 'Error' }) "$why Everyday settings were put back and verified."
        }
    }
    @{ message = 'Performance is on. To switch it off: performance off'; live = Get-WppLive $Ctx; saved = $live }
}

function Undo-WppSwitch($Ctx, $Journal) {
    # Undo only values this transaction wrote. Anything else belongs to another controller and is reported.
    $o = $Journal.original; $i = $Journal.intended
    try {
        $l = Get-WppLive $Ctx
        if ($l.activeScheme -eq $i.activeScheme) { Set-WppScheme $Ctx $o.activeScheme }
    } catch { $_.Exception.Message }
    try {
        $l = Get-WppLive $Ctx
        if ($l.acMode -eq $i.acMode -and $l.acMode -ne $o.acMode) { Set-WppAcMode $Ctx $o.acMode }
    } catch { $_.Exception.Message }
    try { Wait-WppState $Ctx { Get-WppEverydayProblems $Ctx $o.activeScheme $o.acMode } } catch { $_.Exception.Message }
}

function Invoke-WppRestore($Ctx) {
    $journal = Read-WppJournal $Ctx
    if (-not $journal) {
        $manifest = Read-WppManifest $Ctx; $live = Get-WppLive $Ctx
        if ($manifest -and $live.activeScheme -eq $manifest.planGuid) { Stop-Wpp Conflict 'The managed plan is active but no everyday settings were saved. Choose an existing plan: Recover -FallbackScheme <plan GUID> -AcceptConflict.' @(& $Ctx.P.GetSchemes) }
        return @{ message = 'Nothing to restore. Performance is not active.'; live = $live }
    }
    if ($journal.operation -ne 'performance') { Stop-Wpp Conflict "An unfinished $($journal.operation) must be resolved with Recover." }
    $live = Get-WppLive $Ctx; $o = $journal.original
    foreach ($k in 'activeScheme', 'acMode', 'dcMode') { if ($null -eq $live[$k]) { Stop-Wpp Error "Windows did not return $k. Nothing was changed." $live } }
    # Undo only what this utility set. A different value is a newer choice by the user or other software, and is
    # kept, unless -AcceptConflict asks for the saved settings regardless.
    $target = if ($Ctx.Accept -or $live.activeScheme -eq $journal.owned.planGuid) { $o.activeScheme } else { $live.activeScheme }
    $mode = if ($Ctx.Accept -or $live.acMode -eq $journal.intended.acMode) { $o.acMode } else { $live.acMode }
    $kept = @(
        if ($target -ne $o.activeScheme) { "active plan $target (before Performance: $($o.activeScheme))" }
        if ($mode -ne $o.acMode) { "plugged-in mode $(Get-WppModeName $mode) (before Performance: $(Get-WppModeName $o.acMode))" })
    if (-not (Test-WppScheme $Ctx $target)) {
        $target = ConvertTo-WppGuid $Ctx.FallbackScheme
        if (-not $target -or $target -eq $journal.owned.planGuid -or -not (Test-WppScheme $Ctx $target)) {
            Stop-Wpp Conflict "The saved everyday plan $($o.activeScheme) no longer exists. Choose one of the existing plans with -FallbackScheme <plan GUID>." @(@(& $Ctx.P.GetSchemes) | Where-Object Guid -NE $journal.owned.planGuid)
        }
        $Ctx.Warnings.Add("The saved plan is gone; your chosen fallback $target is used.")
    }
    if ($kept) { $Ctx.Warnings.Add("Changed by something else and kept: $($kept -join '; ').") }
    if ($Ctx.WhatIf) { return @{ message = "Would leave $target active with plugged-in mode $(Get-WppModeName $mode)."; saved = $o; live = $live; kept = $kept } }

    Save-WppJournal $Ctx $journal 'restoring'
    $failed = @()
    if ($live.activeScheme -ne $target) { try { Set-WppScheme $Ctx $target } catch { $failed += $_ } }
    try { if ((Read-WppValue (& $Ctx.P.GetAcMode)) -ne $mode) { Set-WppAcMode $Ctx $mode } } catch { $failed += $_ }
    $problems = @(Wait-WppState $Ctx { Get-WppEverydayProblems $Ctx $target $mode })
    if ($failed -or $problems) {
        $kind = if ($failed | Where-Object { (Get-WppErrorKind $_) -eq 'Denied' }) { 'Denied' } else { 'VerifyFailed' }
        Stop-Wpp $kind "Restore is not verified: $((@($failed | ForEach-Object { $_.Exception.Message }) + $problems) -join '; '). The saved settings were kept; try again or follow RECOVERY.txt in $($Ctx.StateDir)." @{ saved = $o; live = Get-WppLive $Ctx }
    }
    $now = Get-WppLive $Ctx
    if ($now.dcMode -ne $live.dcMode) { Stop-Wpp VerifyFailed 'The battery mode changed during restore. The saved settings were kept.' @{ saved = $o; live = $now } }
    if ($now.dcMode -ne $o.dcMode) { $Ctx.Warnings.Add("Battery mode is $(Get-WppModeName $now.dcMode); it was $(Get-WppModeName $o.dcMode) before. This utility never writes it.") }
    if ($target -eq $o.activeScheme -and $journal.originalIndices) {
        $changed = @(Compare-WppIndices $journal.originalIndices (& $Ctx.P.ReadIndices $target))
        if ($changed) { $Ctx.Warnings.Add("$($changed.Count) value(s) of the everyday plan were changed by something else while Performance was active: $(($changed | ForEach-Object { "$($_.setting) $($_.supply) $($_.expected)->$($_.actual)" }) -join ', ')") }
    }
    Close-WppJournal $Ctx $journal 'restored'
    @{ message = $(if ($kept) { 'Performance is off and verified. Newer settings chosen elsewhere were kept.' } else { 'Everyday settings are restored and verified.' }); live = $now; saved = $o; kept = $kept }
}

function Invoke-WppToggle($Ctx) {
    $journal = Read-WppJournal $Ctx; $manifest = Read-WppManifest $Ctx; $live = Get-WppLive $Ctx
    switch (Get-WppProfileState $manifest $journal $live) {
        'performance' { return Invoke-WppRestore $Ctx }
        'everyday' { return Invoke-WppPerformance $Ctx }
        'drift' { if ($live.activeScheme -eq $journal.owned.planGuid) { return Invoke-WppRestore $Ctx }; return Invoke-WppPerformance $Ctx }
        'not-installed' { Stop-Wpp Precondition 'The profile is not installed. Run Install first.' }
        default { Stop-Wpp Conflict "Toggle needs a recognized state, found '$_'. Use Status, then Restore or Performance explicitly." $live }
    }
}

function Invoke-WppRecover($Ctx) {
    try { $journal = Read-WppJournal $Ctx; $manifest = Read-WppManifest $Ctx }
    catch {
        $bad = $_.Exception.Data['WppDetails']
        if (-not ($bad -is [hashtable] -and $bad.corrupted) -or -not $Ctx.FallbackScheme) { throw }
        return Invoke-WppFallback $Ctx $bad.corrupted
    }
    $live = Get-WppLive $Ctx
    if (-not $journal) {
        if ($manifest -and $live.activeScheme -eq $manifest.planGuid) {
            if ($Ctx.FallbackScheme) { return Invoke-WppFallback $Ctx $null }
            Stop-Wpp Conflict 'The managed plan is active but no everyday settings were saved. Choose an existing plan with -FallbackScheme <plan GUID> -AcceptConflict.' @(& $Ctx.P.GetSchemes)
        }
        return @{ message = 'Nothing to recover.'; live = $live }
    }
    if ($journal.operation -eq 'performance') { return Invoke-WppRestore $Ctx }
    if ($Ctx.WhatIf) { return @{ message = "Would finish or undo the interrupted $($journal.operation)."; saved = $journal.original; live = $live } }
    if ($journal.operation -eq 'uninstall') { return Complete-WppUninstall $Ctx $journal }
    # Install: finish it if the manifest already names the new plan, otherwise remove the partial plan.
    if ($manifest -and $manifest.planGuid -eq $journal.owned.planGuid) {
        if ($journal.owned['replaces']) { Remove-WppPlan $Ctx $journal.owned.replaces }
        Write-WppRecoveryCard $Ctx $journal.original $manifest.planGuid
        Close-WppJournal $Ctx $journal 'installed'
        return @{ message = 'The interrupted installation was completed. Everyday settings were not changed.'; saved = $journal.original; live = $live }
    }
    Remove-WppPlan $Ctx $journal.owned.planGuid
    if (-not $manifest) { Remove-WppFiles $Ctx }
    Close-WppJournal $Ctx $journal 'rolled-back'
    @{ message = 'The interrupted installation was undone. Everyday settings were not changed.'; saved = $journal.original; live = $live }
}

function Invoke-WppFallback($Ctx, $Corrupted) {
    $target = ConvertTo-WppGuid $Ctx.FallbackScheme
    $schemes = @(& $Ctx.P.GetSchemes)
    if (-not $target -or $target -notin $schemes.Guid) { Stop-Wpp Conflict 'The chosen fallback plan does not exist.' $schemes }
    if (-not $Ctx.Accept) { Stop-Wpp Conflict "Saved settings are unavailable. This activates $target and leaves both power modes alone. Add -AcceptConflict to agree." $schemes }
    if ($Ctx.WhatIf) { return @{ message = "Would activate $target." } }
    if ((Read-WppValue (& $Ctx.P.GetActiveScheme)) -ne $target) { Set-WppScheme $Ctx $target }
    if ((Read-WppValue (& $Ctx.P.GetActiveScheme)) -ne $target) { Stop-Wpp VerifyFailed 'The fallback plan did not become active.' }
    if ($Corrupted) { [IO.File]::Move($Corrupted, "$Corrupted.corrupt-$([DateTime]::UtcNow.ToString('yyyyMMddTHHmmssfff'))") }
    $Ctx.Warnings.Add('The original plugged-in mode is unknown. Set it in Settings > System > Power & battery.')
    @{ message = 'The chosen plan is active. Damaged records were set aside, not deleted.'; live = Get-WppLive $Ctx }
}

function Invoke-WppUninstall($Ctx) {
    $journal = Read-WppJournal $Ctx
    if ($journal -and $journal.operation -eq 'install') { Stop-Wpp Conflict 'An unfinished installation must be resolved with Recover first.' }
    $manifest = Read-WppManifest $Ctx
    if ($Ctx.WhatIf) { return @{ message = 'Would restore everyday settings if needed, then remove the owned plan, shortcuts and program files. Reports stay.' } }
    if ($journal -and $journal.operation -eq 'uninstall') { return Complete-WppUninstall $Ctx $journal }
    if ($journal) { [void](Invoke-WppRestore $Ctx) }
    if (-not $manifest) { Remove-WppFiles $Ctx; return @{ message = 'Already uninstalled.' } }
    $live = Get-WppLive $Ctx
    if ($null -eq $live.activeScheme -or $live.activeScheme -eq $manifest.planGuid) { Stop-Wpp Conflict 'The managed plan is active or the active plan is unknown. Run Recover first.' }
    $health = Get-WppHealth $Ctx $manifest
    if ($health.modified -and -not $Ctx.Accept) { Stop-Wpp Conflict 'The managed plan was changed by something else, so it was not deleted. Add -AcceptConflict to delete it.' $health }
    $journal = New-WppJournal $Ctx 'uninstall' $live $manifest.planGuid ([ordered]@{ activeScheme = $live.activeScheme; acMode = $live.acMode })
    Save-WppJournal $Ctx $journal 'removing'
    Complete-WppUninstall $Ctx $journal
}
function Complete-WppUninstall($Ctx, $Journal) {
    Remove-WppPlan $Ctx $Journal.owned.planGuid
    $m = Get-WppPath $Ctx 'manifest.json'
    if (Test-Path -LiteralPath $m) {
        $history = Get-WppPath $Ctx 'history'; [void][IO.Directory]::CreateDirectory($history)
        [IO.File]::Move($m, (Join-Path $history "manifest-$($Journal.transactionId).json"), $true)
    }
    Remove-WppFiles $Ctx
    Close-WppJournal $Ctx $Journal 'uninstalled'
    @{ message = "Uninstalled. Reports and recovery information remain in $($Ctx.StateDir)." }
}

function Invoke-WppStatus($Ctx) {
    $problem = $null; $journal = $null; $manifest = $null
    try { $journal = Read-WppJournal $Ctx } catch { $problem = $_.Exception.Message }
    try { $manifest = Read-WppManifest $Ctx } catch { $problem = $_.Exception.Message }
    $live = Get-WppLive $Ctx
    $health = Get-WppHealth $Ctx $manifest
    $state = if ($problem) { 'damaged-records' } else { Get-WppProfileState $manifest $journal $live }
    $diff = @(if ($journal) { Get-WppStateDiff $journal $live })
    $restore = [bool]($journal -and $journal.operation -eq 'performance' -and (Test-WppScheme $Ctx $journal.original.activeScheme))
    if ($problem) { $Ctx.Warnings.Add($problem) }
    if ($state -eq 'pending-recovery') { $Ctx.Warnings.Add('An earlier change was interrupted. Use performance off, or performance recover for details.') }
    if ($state -eq 'drift') { $Ctx.Warnings.Add('Use performance on to switch it on again, or performance off to finish switching off. Both work from here.') }
    $explain = if ($state -ne 'drift') { '' } elseif ($live.activeScheme -eq $journal.owned.planGuid) { ' (Performance is on, but something else changed part of it)' } else { ' (something else switched Performance off)' }
    @{ message = "Profile state: $state$explain"; state = $state; live = $live; ownedPlan = $(if ($manifest) { $manifest.planGuid } else { $null })
        modes = [ordered]@{ pluggedIn = Get-WppModeName $live.acMode; battery = Get-WppModeName $live.dcMode; effective = Get-WppModeName $live.effectiveOverlay }
        activePolicyAc = $(if ($live.activeScheme) { Get-WppPolicy (& $Ctx.P.ReadIndices $live.activeScheme) } else { $null })
        ownedPolicyAc = $(if ($manifest -and $health.state -ne 'missing') { Get-WppPolicy (& $Ctx.P.ReadIndices $manifest.planGuid) } else { $null })
        planHealth = $health; restoreAvailable = $restore; saved = $(if ($journal) { $journal.original } else { $null }); differences = $diff }
}

function Get-WppCpuClass($Topology) {
    # P = highest efficiency class. Others sharing the P cores' last-level cache are standard E; the rest are LP-E.
    $top = ($Topology | Measure-Object Efficiency -Maximum).Maximum
    $llc = @($Topology | Where-Object Efficiency -EQ $top | ForEach-Object Llc | Sort-Object -Unique)
    $c = [ordered]@{ P = @(); E = @(); LPE = @() }
    foreach ($t in $Topology | Sort-Object Id) { $k = if ($t.Efficiency -eq $top) { 'P' } elseif ($t.Llc -in $llc) { 'E' } else { 'LPE' }; $c[$k] += [int]$t.Id }
    $c
}
function Measure-WppParking($Class, $Samples, [int]$Count) {
    # Pure evaluation of one window. Missing samples or unmatched sources make it insufficient, never a pass.
    $r = [ordered]@{ verdict = 'insufficient-data'; samples = @($Samples).Count; required = [ordered]@{ P = $Class.P.Count * $Count; E = $Class.E.Count * $Count }
        observed = [ordered]@{ P = 0; E = 0; LPE = 0 }; parked = [ordered]@{ P = 0; E = 0; LPE = 0 }; missing = 0; ambiguous = 0; discrepancies = @() }
    foreach ($s in $Samples) {
        foreach ($k in 'P', 'E', 'LPE') {
            foreach ($id in $Class[$k]) {
                $key = "$id"
                if (-not $s.CpuSet.ContainsKey($key) -or -not $s.Pdh.ContainsKey($key)) { if ($k -ne 'LPE') { $r.missing++ }; continue }
                $r.observed[$k]++
                if ($s.CpuSet[$key]) { $r.parked[$k]++ }
                if ($key -in $s.Changed) { if ($k -ne 'LPE') { $r.ambiguous++ } }
                elseif ($s.CpuSet[$key] -ne $s.Pdh[$key]) { $r.discrepancies += [pscustomobject]@{ time = $s.Time; cpu = $id; class = $k; cpuSet = $s.CpuSet[$key]; pdh = $s.Pdh[$key] } }
            }
        }
    }
    $complete = $r.samples -eq $Count -and -not $r.missing -and $r.observed.P -eq $r.required.P -and $r.observed.E -eq $r.required.E
    if ($complete -and -not $r.ambiguous -and -not @($r.discrepancies | Where-Object class -NE 'LPE')) { $r.verdict = if ($r.parked.P + $r.parked.E) { 'fail' } else { 'pass' } }
    $r
}
function Invoke-WppVerify($Ctx) {
    $topology = (Get-WppMachine $Ctx).topology
    $manifest = Read-WppManifest $Ctx; $journal = Read-WppJournal $Ctx; $state = Get-WppProfileState $manifest $journal (Get-WppLive $Ctx)
    $class = Get-WppCpuClass @(& $Ctx.P.GetTopology)
    $expected = -not @('P', 'E', 'LPE' | Where-Object { ($class[$_] -join ',') -ne ($topology[$_] -join ',') })
    if (-not $expected) { $Ctx.Warnings.Add('The processor layout differs from machine.json.') }
    & $Ctx.P.Sleep 5000
    $windows = @()
    do { $w = Measure-WppParking $class @(& $Ctx.P.SampleParking 15 1000 $Ctx.Load) 15; $windows += $w } while ($w.verdict -eq 'insufficient-data' -and $windows.Count -lt 3)
    $after = Get-WppProfileState $manifest $journal (Get-WppLive $Ctx)
    $policy = if ($state -eq 'performance' -and $after -eq 'performance' -and -not (Get-WppHealth $Ctx $manifest).modified) { 'pass' } else { 'fail' }
    $data = @{ policy = $policy; policyState = $after; parking = $w.verdict; window = $(if ($Ctx.Load) { 'synthetic load' } else { 'idle' }); topology = $class; topologyExpected = $expected; attempts = $windows }
    if ($state -ne 'performance') { Stop-Wpp Precondition "Performance is not active ($state). Parking was measured for information only." $data }
    if (-not $expected -or $w.verdict -eq 'insufficient-data') { Stop-Wpp InsufficientData "Policy: $policy. Parking: insufficient data." $data }
    if ($policy -ne 'pass' -or $w.verdict -ne 'pass') { Stop-Wpp VerifyFailed "Policy: $policy. Parking: $($w.verdict)." $data }
    $data.message = 'Policy: pass. Parking: pass; every P and standard E core stayed unparked.'
    $data
}
#endregion

function Invoke-WppAction {
    param([Parameter(Mandatory)][ValidateSet('Configure', 'Install', 'Status', 'Performance', 'Restore', 'Toggle', 'Verify', 'Recover', 'Uninstall')][string]$Action, [Parameter(Mandatory)][hashtable]$Ctx)
    $result = [ordered]@{ schemaVersion = 1; action = $Action; outcome = 'Success'; exitCode = 0; whatIf = $Ctx.WhatIf; message = ''; warnings = @(); data = $null }
    $mutex = $null; $held = $false
    try {
        if (Test-Path -LiteralPath $Ctx.StateDir) { Test-WppStateDir $Ctx }
        if ($Action -notin 'Status', 'Verify', 'Configure' -and -not $Ctx.WhatIf) {
            try {
                $mutex = [Threading.Mutex]::new($false, $Ctx.MutexName)
                try { $held = $mutex.WaitOne($Ctx.LockTimeoutMs) } catch [Threading.AbandonedMutexException] { $held = $true }
            } catch [UnauthorizedAccessException] { $held = $false }
            if (-not $held) { Stop-Wpp Conflict 'Another switch is in progress. Nothing was changed.' }
            Initialize-WppStateDir $Ctx
        }
        $data = & "Invoke-Wpp$Action" $Ctx
        $result.message = $data.message; $data.Remove('message'); $result.data = $data
    } catch {
        $kind = Get-WppErrorKind $_
        $result.outcome = $kind; $result.exitCode = $script:Exit[$kind]; $result.message = $_.Exception.Message
        $result.data = $_.Exception.Data['WppDetails']
        if ($kind -eq 'Error') { $result.at = "$($_.InvocationInfo.ScriptName | Split-Path -Leaf -ErrorAction Ignore):$($_.InvocationInfo.ScriptLineNumber)" }
    } finally { if ($held) { $mutex.ReleaseMutex() }; if ($mutex) { $mutex.Dispose() } }
    $result.warnings = @($Ctx.Warnings)
    [pscustomobject]$result
}

Export-ModuleMember -Function New-WppContext, Invoke-WppAction, Get-WppCpuClass, Measure-WppParking, Compare-WppIndices, ConvertTo-WppGuid, Write-WppAtomic
