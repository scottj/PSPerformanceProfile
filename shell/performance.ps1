function global:performance {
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
            'uninstall',
            'help'
        )]
        [string]$Action = 'status',

        [switch]$Json,
        [switch]$WhatIf,
        [switch]$AcceptConflict,
        [guid]$FallbackScheme
    )

    $utility = Join-Path $env:LOCALAPPDATA `
        'Programs\PSPerformanceProfile\PSPerformanceProfile.ps1'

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
        Write-Host '  performance uninstall  Restore everyday settings and remove the utility'
        Write-Host '  performance help       Show this help'
        Write-Host ''
        Write-Host 'Options' -ForegroundColor Cyan
        Write-Host ''
        Write-Host '  -Json                 Machine-readable output'
        Write-Host '  -WhatIf               Preview changes'
        Write-Host '  -AcceptConflict       Accept restoration conflicts'
        Write-Host '  -FallbackScheme GUID  Specify a recovery power plan'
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
        throw "Utility not found: $utility"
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

    & (Join-Path $PSHOME 'pwsh.exe') @parameters

    $code = $LASTEXITCODE

    if ($Action -eq 'uninstall' -and $code -eq 0 -and -not $Json -and -not $WhatIf) {
        Write-Host 'If your PowerShell profile loads this command, remove that line.'
    }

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