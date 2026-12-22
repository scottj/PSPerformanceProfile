# The user-facing command. It runs the script beside it in a separate process, so exit codes, shortcuts
# and direct script use all behave the same, and nothing stays loaded in the user's session.
function performance {
    [CmdletBinding()]
    param(
        [Parameter(Position = 0)]
        [ValidateSet(
            'status',
            'on',
            'off',
            'restore',
            'recover',
            'toggle',
            'verify',
            'benchmark',
            'configure',
            'install',
            'uninstall',
            'help'
        )]
        [string]$Action = 'status',

        [switch]$Json,
        [switch]$WhatIf,
        [switch]$AcceptConflict,
        [guid]$FallbackScheme,
        [guid]$SourceScheme,
        [switch]$Refresh
    )

    $utility = Join-Path $PSScriptRoot 'PSPerformanceProfile.ps1'

    if ($Action -eq 'help') {
        Write-Host ''
        Write-Host 'PSPerformanceProfile' -ForegroundColor Cyan
        Write-Host ''
        Write-Host '  performance            Show current status'
        Write-Host '  performance status     Show current status'
        Write-Host '  performance on         Activate performance mode'
        Write-Host '  performance off        Restore everyday settings'
        Write-Host '  performance restore    Restore everyday settings'
        Write-Host '  performance recover    Recover interrupted session'
        Write-Host '  performance toggle     Switch profiles'
        Write-Host '  performance verify     Verify CPU parking'
        Write-Host '  performance benchmark  Verify CPU parking under load'
        Write-Host '  performance configure  Describe this computer in machine.json'
        Write-Host '  performance install    Install or update the module, plan and shortcuts'
        Write-Host '  performance uninstall  Restore everyday settings and remove the utility'
        Write-Host '  performance help       Show this help'
        Write-Host ''
        Write-Host 'Options' -ForegroundColor Cyan
        Write-Host ''
        Write-Host '  -Json                 Machine-readable output'
        Write-Host '  -WhatIf               Preview changes'
        Write-Host '  -AcceptConflict       Accept restoration conflicts'
        Write-Host '  -FallbackScheme GUID  Specify a recovery power plan'
        Write-Host '  -SourceScheme GUID    Install: choose the plan to copy'
        Write-Host '  -Refresh              Install: rebuild the managed plan'
        Write-Host ''
        Write-Host 'Recovery examples' -ForegroundColor Cyan
        Write-Host ''
        Write-Host '  performance restore'
        Write-Host '  performance recover -WhatIf'
        Write-Host '  performance recover'
        Write-Host '  performance restore -AcceptConflict'
        Write-Host ''
        return
    }

    if (-not (Test-Path -LiteralPath $utility)) {
        throw "Utility not found: $utility. If you just uninstalled it, close this terminal."
    }

    $commands = @{
        status    = 'Status'
        on        = 'Performance'
        off       = 'Restore'
        restore   = 'Restore'
        recover   = 'Recover'
        toggle    = 'Toggle'
        verify    = 'Verify'
        benchmark = 'Verify'
        configure = 'Configure'
        install   = 'Install'
        uninstall = 'Uninstall'
    }

    $parameters = @(
        '-NoProfile'
        '-File'
        $utility
        $commands[$Action]
    )

    if ($Action -eq 'benchmark') {
        $parameters += '-Load'
    }

    if ($Json) {
        $parameters += '-Json'
    }

    if ($WhatIf) {
        $parameters += '-WhatIf'
    }

    if ($AcceptConflict) {
        $parameters += '-AcceptConflict'
    }

    if ($PSBoundParameters.ContainsKey('FallbackScheme')) {
        $parameters += '-FallbackScheme'
        $parameters += $FallbackScheme.ToString('D')
    }

    if ($PSBoundParameters.ContainsKey('SourceScheme')) {
        $parameters += '-SourceScheme'
        $parameters += $SourceScheme.ToString('D')
    }

    if ($Refresh) {
        $parameters += '-Refresh'
    }

    & (Join-Path $PSHOME 'pwsh.exe') @parameters

    $code = $LASTEXITCODE

    if (-not $Json -and $code -ne 0) {
        switch ($code) {
            4 {
                Write-Host ''
                Write-Host 'Power profile conflict detected.' `
                    -ForegroundColor Yellow
                Write-Host 'Inspect the current state with:'
                Write-Host '  performance status' -ForegroundColor Cyan
                Write-Host 'Preview recovery with:'
                Write-Host '  performance recover -WhatIf' `
                    -ForegroundColor Cyan
                Write-Host 'Restore or recover with:'
                Write-Host '  performance restore' -ForegroundColor Cyan
                Write-Host '  performance recover' -ForegroundColor Cyan
            }
            6 {
                Write-Host ''
                Write-Host 'Restoration incomplete.' -ForegroundColor Red
                Write-Host 'Run: performance recover' `
                    -ForegroundColor Yellow
                Write-Host "Recovery card: $env:LOCALAPPDATA\PSPerformanceProfile\RECOVERY.txt"
            }
            default {
                Write-Warning "Performance utility returned exit code $code."
            }
        }
    }
}

Export-ModuleMember -Function performance
