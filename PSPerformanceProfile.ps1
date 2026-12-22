# PSPerformanceProfile: single entry point for the CLI and all shortcuts.
param(
    [Parameter(Position = 0)][ValidateSet('Configure', 'Install', 'Status', 'Performance', 'Restore', 'Toggle', 'Verify', 'Recover', 'Uninstall')][string]$Action = 'Status',
    [switch]$Json, [switch]$WhatIf, [switch]$Pause, [string]$SourceScheme, [string]$FallbackScheme,
    [switch]$AcceptConflict, [switch]$Refresh, [switch]$Load, [switch]$NoElevate
)
# Must stay parseable by Windows PowerShell 5.1 so this refusal can run.
if ($PSVersionTable.PSVersion.Major -lt 7 -or -not [Environment]::Is64BitProcess) {
    $text = 'This utility needs 64-bit PowerShell 7 (pwsh.exe). Nothing was changed.'
    if ($Json) { '{"schemaVersion":1,"action":"' + $Action + '","outcome":"Unsupported","exitCode":2,"message":"' + $text + '"}' } else { Write-Host $text }
    exit 2
}
$ErrorActionPreference = 'Stop'
function Show-Result($r) {
    $color = if ($r.exitCode -eq 0) { 'Green' } elseif ($r.exitCode -in 4, 7, 8) { 'Yellow' } else { 'Red' }
    Write-Host ''
    Write-Host "$($r.action): $($r.message)" -ForegroundColor $color
    $d = $r.data
    if ($r.action -eq 'Status' -and $d) {
        $policy = { param($p) if ($p) { ($p.GetEnumerator() | ForEach-Object { "$($_.Key)=$($_.Value)" }) -join '  ' } else { 'n/a' } }
        Write-Host "  Power source      $($d.live.powerSource)"
        Write-Host "  Active plan       $($d.live.activeScheme)"
        Write-Host "  Owned plan        $(if ($d.ownedPlan) { $d.ownedPlan } else { 'not installed' })  health: $($d.planHealth.state)"
        Write-Host "  Plugged-in mode   $($d.modes.pluggedIn)"
        Write-Host "  Battery mode      $($d.modes.battery)"
        Write-Host "  Effective mode    $($d.modes.effective)"
        Write-Host "  Active plan AC    $(& $policy $d.activePolicyAc)"
        Write-Host "  Owned plan AC     $(& $policy $d.ownedPolicyAc)"
        Write-Host "  Restore available $(if ($d.restoreAvailable) { 'yes' } else { 'no' })"
        foreach ($x in $d.differences) { Write-Host "  Changed           $($x.item): saved $($x.saved), now $($x.live)" }
    } elseif ($r.action -eq 'Configure' -and $r.exitCode -eq 0) {
        $m = $d.machine
        Write-Host "  Computer          $($m.modelPattern)"
        Write-Host "  Processor         $($m.cpuPattern)"
        Write-Host "  Everyday plan     $($m.baseline.scheme)"
        Write-Host "  Everyday modes    plugged in $($m.baseline.acMode), battery $($m.baseline.dcMode)"
        foreach ($s in 'ac', 'dc') { Write-Host "  Plan values $s    $(($m.baseline[$s].GetEnumerator() | ForEach-Object { "$($_.Key)=$($_.Value)" }) -join '  ')" }
        Write-Host "  Cores             performance: $($m.topology.P -join ',')  efficiency: $($m.topology.E -join ',')  low-power: $($m.topology.LPE -join ',')"
    } elseif ($r.exitCode -ne 0 -and $d) { Write-Host ($d | ConvertTo-Json -Depth 8) }
    foreach ($w in $r.warnings) { Write-Host "  Note: $w" -ForegroundColor Yellow }
    if ($r.exitCode -ne 0) { Write-Host "  Exit code $($r.exitCode) ($($r.outcome))" }
}
try {
    . (Join-Path $PSScriptRoot 'lib\WindowsProvider.ps1')
    Import-Module (Join-Path $PSScriptRoot 'lib\Core.psm1') -Force
    $local = [Environment]::GetFolderPath('LocalApplicationData')
    $modules = Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'PowerShell\Modules'
    $options = @{
        Provider = New-WppWindowsProvider; StateDir = Join-Path $local 'PSPerformanceProfile'; InstallDir = Join-Path $modules 'PSPerformanceProfile'; LegacyDir = Join-Path $local 'Programs\PSPerformanceProfile'
        ShortcutDir = Join-Path ([Environment]::GetFolderPath('Programs')) 'PSPerformanceProfile'; SourceDir = $PSScriptRoot; MachineFile = Join-Path $PSScriptRoot 'machine.json'
        SourceScheme = $SourceScheme; FallbackScheme = $FallbackScheme; AcceptConflict = $AcceptConflict; Refresh = $Refresh; Load = $Load; NoElevate = $NoElevate; WhatIf = $WhatIf
    }
    $result = Invoke-WppAction -Action $Action -Ctx (New-WppContext @options)
    if ($Pause -and -not $Json -and $Action -eq 'Restore' -and $result.exitCode -eq 4 -and $result.data -is [hashtable] -and $result.data['canAccept']) {
        Show-Result $result
        if ((Read-Host "`nType RESTORE to put the saved everyday settings back anyway") -ceq 'RESTORE') {
            $options.AcceptConflict = $true
            $result = Invoke-WppAction -Action $Action -Ctx (New-WppContext @options)
        }
    }
    if ($Action -eq 'Install' -and $result.exitCode -eq 0 -and $modules -notin @($env:PSModulePath -split ';' | ForEach-Object { $_.TrimEnd('\') })) {
        $result.warnings += "PowerShell does not search $modules for modules, so the performance command will not load by itself."
    }
} catch {
    $result = [pscustomobject]@{ schemaVersion = 1; action = $Action; outcome = 'Error'; exitCode = 1; message = $_.Exception.Message; warnings = @(); data = $null }
}
if ($Json) { $result | ConvertTo-Json -Depth 12 } else { Show-Result $result }
if ($Pause -and -not $Json) { [void](Read-Host "`nPress Enter to close") }
exit $result.exitCode
