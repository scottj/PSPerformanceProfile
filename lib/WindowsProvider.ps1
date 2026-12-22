# Windows backend. The core only calls the script blocks returned here, so tests can substitute a fake.
Set-StrictMode -Version 3
if (-not ('WinPerf.Power' -as [type])) {
    Add-Type -TypeDefinition ([IO.File]::ReadAllText((Join-Path $PSScriptRoot 'Native.cs')))
}

function Invoke-WppChild {
    <# Runs a child and returns its real exit code. The handle is cached before waiting:
       without that, Start-Process -PassThru objects can lose ExitCode. A null code is an error. #>
    param([string]$FilePath, [string]$Arguments, [switch]$Elevate)
    $start = @{ FilePath = $FilePath; ArgumentList = $Arguments; PassThru = $true; WindowStyle = 'Hidden' }
    if ($Elevate) { $start.Verb = 'RunAs' }
    try { $process = Start-Process @start }
    catch {
        for ($e = $_.Exception; $e; $e = $e.InnerException) {
            if ($e -is [ComponentModel.Win32Exception]) { return [long]$e.NativeErrorCode }
        }
        throw
    }
    try {
        $handle = $process.Handle
        $process.WaitForExit()
        $code = $process.ExitCode
        if ($null -eq $code -or $handle -eq [IntPtr]::Zero) { throw "No exit code from $FilePath" }
        return [long]$code
    } finally { $process.Dispose() }
}

function Invoke-WppElevatedPowercfg {
    <# One UAC prompt. Only System32 binaries run elevated, never this utility's own (user-writable) code,
       and every argument is a reformatted GUID, an integer or a fixed word. #>
    param([string[]]$Commands)
    $system = [Environment]::SystemDirectory
    foreach ($c in $Commands) { if ($c -notmatch '^/[a-z]+( [0-9a-f-]+)+$') { throw "Unsafe powercfg arguments: $c" } }
    $chain = ($Commands | ForEach-Object { "`"$system\powercfg.exe`" $_" }) -join ' && '
    Invoke-WppChild -FilePath "$system\cmd.exe" -Arguments "/d /s /c `"$chain`"" -Elevate
}

function Get-WppShortcutSpec([string]$InstallDir) {
    foreach ($s in @('Performance', 'Performance'), @('Restore everyday', 'Restore'), @('Status', 'Status')) {
        [pscustomobject]@{ Name = "$($s[0]).lnk"; Target = (Join-Path $PSHOME 'pwsh.exe')
            Arguments = "-NoProfile -File `"$InstallDir\PSPerformanceProfile.ps1`" $($s[1]) -Pause" }
    }
}

function New-WppWindowsProvider {
    @{
        GetHostInfo      = {
            $system = Get-CimInstance Win32_ComputerSystem
            [pscustomobject]@{
                Model = "$($system.Manufacturer) $($system.Model)"
                Cpu = "$((Get-CimInstance Win32_Processor | Select-Object -First 1).Name)"
                MachineId = "$((Get-CimInstance Win32_ComputerSystemProduct).UUID)"
                UserSid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
            }
        }
        GetMissingApis   = { , @([WinPerf.Power]::MissingApis()) }
        CheckAccess      = { param($what) [long][WinPerf.Power]::AccessCheck($(if ($what -eq 'Create') { 20 } else { 19 })) }
        GetPowerSource   = { [WinPerf.Power]::Source() }
        GetBatterySaver  = { [WinPerf.Power]::BatterySaver() }
        GetActiveScheme  = { [WinPerf.Power]::GetActive() }
        GetAcMode        = { [WinPerf.Power]::GetAcMode() }
        GetDcMode        = { [WinPerf.Power]::GetDcMode() }
        GetEffective     = { [WinPerf.Power]::GetEffective() }
        GetSchemes       = { foreach ($g in [WinPerf.Power]::Schemes()) { [pscustomobject]@{ Guid = $g; Name = [WinPerf.Power]::GetName($g) } } }
        ReadIndices      = { param($guid) $h = @{}; foreach ($kv in [WinPerf.Power]::Indices($guid).GetEnumerator()) { $h[$kv.Key] = $kv.Value }; $h }
        DuplicateScheme  = { param($src, $dst) [long][WinPerf.Power]::Duplicate($src, $dst) }
        SetName          = { param($guid, $name) [long][WinPerf.Power]::SetName($guid, $name) }
        WriteAcIndex     = { param($guid, $setting, $value) [long][WinPerf.Power]::WriteProcessorAc($guid, $setting, $value) }
        SetActiveScheme  = { param($guid) [long][WinPerf.Power]::SetActive($guid) }
        SetAcMode        = { param($guid) [long][WinPerf.Power]::SetAcMode($guid) }
        DeleteScheme     = { param($guid) [long][WinPerf.Power]::Delete($guid) }
        ElevatedDuplicate = {
            param($src, $dst, $writes)
            $src = ([guid]$src).ToString('D'); $dst = ([guid]$dst).ToString('D')
            $commands = @("/duplicatescheme $src $dst")
            foreach ($w in $writes) { $commands += "/setacvalueindex $dst 54533251-82be-4824-96c1-47b60b740d00 $(([guid]$w.Setting).ToString('D')) $([int]$w.Value)" }
            Invoke-WppElevatedPowercfg $commands
        }
        ElevatedDelete   = { param($guid) Invoke-WppElevatedPowercfg @("/delete $(([guid]$guid).ToString('D'))") }
        SetShortcuts     = {
            param($dir, $installDir)
            [void][IO.Directory]::CreateDirectory($dir)
            $shell = New-Object -ComObject WScript.Shell
            foreach ($s in Get-WppShortcutSpec $installDir) {
                $link = $shell.CreateShortcut((Join-Path $dir $s.Name))
                $link.TargetPath = $s.Target; $link.Arguments = $s.Arguments; $link.WorkingDirectory = $installDir
                $link.Description = "PSPerformanceProfile: $($s.Name -replace '\.lnk$')"; $link.Save()
            }
        }
        RemoveShortcuts  = {
            param($dir, $installDir)
            if (-not (Test-Path -LiteralPath $dir)) { return }
            $shell = New-Object -ComObject WScript.Shell
            foreach ($s in Get-WppShortcutSpec $installDir) {
                $path = Join-Path $dir $s.Name
                # Only delete links that still point at this utility.
                if ((Test-Path -LiteralPath $path) -and $shell.CreateShortcut($path).Arguments -eq $s.Arguments) { Remove-Item -LiteralPath $path }
            }
            if (-not (Get-ChildItem -LiteralPath $dir -Force)) { Remove-Item -LiteralPath $dir }
        }
        GetTopology      = { [WinPerf.CpuSets]::Read() }
        SampleParking    = { param($count, $interval, $load) [WinPerf.Parking]::Sample($count, $interval, $load) }
        Sleep            = { param($ms) Start-Sleep -Milliseconds $ms }
        Now              = { [Environment]::TickCount64 }
    }
}
