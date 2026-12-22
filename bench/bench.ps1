param([Parameter(Mandatory)][ValidateSet('Schedule', 'Run', 'Analyze', 'Recover', 'GamingSchedule', 'GamingAnalyze')][string]$Phase, [Parameter(Mandatory)][string]$ResultDir,
    [string]$Config, [int]$Seed = (Get-Random -Maximum 2147483647), [int]$Session = 1, [ValidateSet('primary', 'isolation')][string]$Comparison = 'primary', [int]$Pairs = 0, [string]$SourceScheme, [string]$Notes = '', [switch]$AcceptConflict)
if ($PSVersionTable.PSVersion.Major -lt 7) { Write-Host 'Needs PowerShell 7.'; exit 2 }
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot; $ResultDir = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($ResultDir)
. (Join-Path $root 'lib\WindowsProvider.ps1'); Import-Module (Join-Path $root 'lib\Core.psm1') -Force; Import-Module (Join-Path $PSScriptRoot 'Bench.psm1') -Force
$newContext = { param($state, $target, $name) New-WppContext -Provider (New-WppWindowsProvider) -MachineFile (Join-Path $root 'machine.json') -StateDir $state -Target $target -PlanName $name -SourceScheme $SourceScheme }
switch ($Phase) {
    'Schedule' { New-BenchSchedule -ResultDir $ResultDir -ConfigPath $Config -Seed $Seed -Comparison $Comparison -Pairs $(if ($Pairs) { $Pairs } else { 16 }) | ConvertTo-Json -Depth 6 }
    'Run' {
        $os = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
        $environment = @{ windows = "$($os.CurrentBuild).$($os.UBR)"; powershell = "$($PSVersionTable.PSVersion)"; gpuDrivers = @(Get-CimInstance Win32_VideoController | ForEach-Object { "$($_.Name) $($_.DriverVersion)" }) -join '; '
            notes = $Notes }
        Invoke-BenchSession -ResultDir $ResultDir -Session $Session -NewContext $newContext -TelemetryScript (Join-Path $PSScriptRoot 'telemetry.ps1') -Environment $environment
    }
    'Analyze' {
        $a = Get-BenchAnalysis $ResultDir; $stamp = [DateTime]::UtcNow.ToString('yyyyMMddTHHmmss')
        $a | ConvertTo-Json -Depth 12 | Set-Content -LiteralPath (Join-Path $ResultDir "analysis-$stamp.json") -NoClobber
        $a.pairs | Export-Csv -LiteralPath (Join-Path $ResultDir "pairs-$stamp.csv") -NoClobber
        $text = Format-BenchReport $a; $text | Set-Content -LiteralPath (Join-Path $ResultDir "report-$stamp.md") -NoClobber; $text
    }
    'Recover' {
        foreach ($d in Get-ChildItem -LiteralPath $ResultDir -Directory -Filter 'power-*') {
            foreach ($action in 'Recover', 'Uninstall') {
                $c = & $newContext $d.FullName @{ CPMINCORES = 100; CPMINCORES1 = 100; PERFEPP = 25; PERFEPP1 = 25 } 'bench'; $c.Accept = [bool]$AcceptConflict
                $r = Invoke-WppAction -Action $action -Ctx $c; "$($d.Name) ${action}: $($r.message)"; if ($r.exitCode) { exit $r.exitCode }
            }
        }
    }
    'GamingSchedule' { New-GamingSchedule $ResultDir $Seed $(if ($Pairs) { $Pairs } else { 10 }); Get-Content -LiteralPath (Join-Path $ResultDir 'schedule.json') }
    'GamingAnalyze' { Get-GamingAnalysis $ResultDir | ConvertTo-Json -Depth 8 }
}
