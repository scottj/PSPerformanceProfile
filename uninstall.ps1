# Convenience wrapper: same as winperf.ps1 Uninstall, with the same options.
& (Join-Path $PSHOME $(if ($PSVersionTable.PSVersion.Major -ge 7) { 'pwsh.exe' } else { 'powershell.exe' })) -NoProfile -File (Join-Path $PSScriptRoot 'winperf.ps1') Uninstall @args
exit $LASTEXITCODE
