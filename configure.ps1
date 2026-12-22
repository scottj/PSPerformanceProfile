# Convenience wrapper: same as PSPerformanceProfile.ps1 Configure, with the same options.
& (Join-Path $PSHOME $(if ($PSVersionTable.PSVersion.Major -ge 7) { 'pwsh.exe' } else { 'powershell.exe' })) -NoProfile -File (Join-Path $PSScriptRoot 'PSPerformanceProfile.ps1') Configure @args
exit $LASTEXITCODE
