param([string]$OutFile)
# The module and its performance command: against a stub that echoes its arguments, then really installed (fake power
# settings) and auto-loaded by a new PowerShell process.
. (Join-Path $PSScriptRoot 'Common.ps1')
$w = New-FakeWorld module; $stub = Join-Path $w.Dir 'stub\PSPerformanceProfile'; [void][IO.Directory]::CreateDirectory($stub)
foreach ($f in 'PSPerformanceProfile.psd1', 'PSPerformanceProfile.psm1') { Copy-Item -LiteralPath (Join-Path $Root $f) -Destination $stub }
Import-Module (Join-Path $stub 'PSPerformanceProfile.psd1').Replace('[', '`[').Replace(']', '`]') -Force
Test 'the manifest is valid and exports only the performance command' {
    $m = Get-Module PSPerformanceProfile; Equal performance (($m.ExportedCommands.Keys) -join ','); True ($m.Version -ge [version]'1.0.0') 'version'
}
Test 'a missing script is a clear error' { $e = $null; try { performance status } catch { $e = $_ }; True ("$e" -match 'Utility not found') "$e" }
[IO.File]::WriteAllText((Join-Path $stub 'PSPerformanceProfile.ps1'), '"$args"; exit [int]$env:WPP_STUB_EXIT')
$env:WPP_STUB_EXIT = '0'
Test 'every action maps to its CLI action, and the default is Status' {
    Equal 'Status' (performance)
    $map = [ordered]@{ status = 'Status'; on = 'Performance'; off = 'Restore'; restore = 'Restore'; recover = 'Recover'; toggle = 'Toggle'; verify = 'Verify'; configure = 'Configure'; install = 'Install'; uninstall = 'Uninstall' }
    foreach ($k in $map.Keys) { Equal $map[$k] (performance $k) $k }
}
Test 'options pass through' {
    Equal "Recover -Json -WhatIf -AcceptConflict -FallbackScheme $Balanced" (performance recover -Json -WhatIf -AcceptConflict -FallbackScheme $Balanced)
    Equal 'Verify -Load' (performance verify -Load)
    Equal "Install -SourceScheme $Balanced -Refresh" (performance install -SourceScheme $Balanced -Refresh)
}
Test 'exit codes survive, and -Json adds nothing to the output' {
    foreach ($c in 4, 6, 7) { $env:WPP_STUB_EXIT = "$c"; [void](performance on 3>&1 6>&1); Equal $c $LASTEXITCODE; Equal 'Performance -Json' ((performance on -Json *>&1) -join '|') }
}
Test 'the conflict hint does not send the user in circles' {
    $env:WPP_STUB_EXIT = '4'; $t = (performance off *>&1) -join '|'; True ($t -match 'unless you add the option') $t; True ($t -notmatch 'performance (restore|recover)') $t
}
Remove-Module PSPerformanceProfile
Test 'an installed module loads by itself in a new terminal, without a profile, and uninstalls completely' {
    $modules = Join-Path $w.Dir 'Modules'; $dir = Join-Path $modules 'PSPerformanceProfile'; $legacy = Join-Path $w.Dir 'legacy'
    [void][IO.Directory]::CreateDirectory((Join-Path $legacy 'lib')); foreach ($f in 'PSPerformanceProfile.ps1', 'lib\Core.psm1') { [IO.File]::WriteAllText((Join-Path $legacy $f), 'old') }
    $o = @{ Provider = New-FakeProvider $w.File; StateDir = $w.State; InstallDir = $dir; LegacyDir = $legacy; ShortcutDir = 'fake'; SourceDir = $Root; MachineFile = Join-Path $w.Dir 'machine.json'; MutexName = $w.Mutex }
    [void](Expect (Invoke-WppAction -Action Install -Ctx (New-WppContext @o)) 0); True (-not (Test-Path -LiteralPath $legacy)) 'old program folder removed'
    $old = $env:PSModulePath
    try {
        # The real script with real Windows, limited to read-only actions.
        $env:PSModulePath = "$modules;$old"
        $out = & (Join-Path $PSHOME 'pwsh.exe') -NoProfile -Command '(performance status -Json) -join "" | ConvertFrom-Json | ForEach-Object action; (Get-Command performance).Module.ModuleBase; $r = (performance recover -Json -WhatIf) -join "" | ConvertFrom-Json; "$($r.action) $($r.whatIf)"'
    } finally { $env:PSModulePath = $old }
    Equal "Status|$dir|Recover True" ($out -join '|')
    [void](Expect (Invoke-WppAction -Action Uninstall -Ctx (New-WppContext @o)) 0); True (-not (Test-Path -LiteralPath $dir)) 'module folder removed'; Assert-Everyday $w 1
}
Complete-Suite 'Module' $OutFile
