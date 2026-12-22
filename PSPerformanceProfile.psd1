@{
    RootModule           = 'PSPerformanceProfile.psm1'
    ModuleVersion        = '1.0.0'
    GUID                 = 'd4b07363-b101-4c0e-962e-58f92c85dd69'
    Author               = 'Scott Johnson'
    Copyright            = '(c) 2026 Scott Johnson. MIT License.'
    Description          = 'Reversible, opt-in Windows 11 power profile that keeps CPU cores unparked on AC power for local AI inference and games.'
    PowerShellVersion    = '7.0'
    CompatiblePSEditions = @('Core')
    # Explicit, so PowerShell can load the module the first time the command is used.
    FunctionsToExport    = @('performance')
    CmdletsToExport      = @()
    VariablesToExport    = @()
    AliasesToExport      = @()
    PrivateData          = @{ PSData = @{ Tags = @('Windows', 'Power', 'Performance', 'CoreParking', 'powercfg') } }
}
