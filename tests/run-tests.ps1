param([string]$OutDir = (Join-Path $PSScriptRoot 'results'), [string[]]$Suite)
# Suites are independent processes with their own temp folders and locks, so they run side by side.
[void][IO.Directory]::CreateDirectory($OutDir)
$units = foreach ($f in Get-ChildItem -LiteralPath $PSScriptRoot -Filter '*.Tests.ps1') {
    $name = $f.Name.Split('.')[0]
    if ($Suite -and $name -notin ($Suite -split ',')) { continue }
    if ($name -eq 'Crash') { foreach ($part in 'killBefore', 'kill', 'race') { [pscustomobject]@{ Name = "Crash-$part"; Path = $f.FullName; Shard = ''; Extra = @('-Part', $part) } } }
    elseif ($name -in 'Faults', 'Bench') { $n = if ($name -eq 'Bench') { 4 } else { 3 }; foreach ($k in 1..$n) { [pscustomobject]@{ Name = "$name-$k"; Path = $f.FullName; Shard = "$k/$n"; Extra = @() } } }
    else { [pscustomobject]@{ Name = $name; Path = $f.FullName; Shard = ''; Extra = @() } }
}
$sw = [Diagnostics.Stopwatch]::StartNew()
# Longest first, one core left free.
$out = $units | Sort-Object { $_.Name -ne 'Bench-2' }, { $_.Name -notmatch '^(Crash|Bench)' } | ForEach-Object -ThrottleLimit ([Math]::Max(2, [Environment]::ProcessorCount - 1)) -Parallel {
    $extra = if ($_.Shard) { @("-Shard", $_.Shard) } else { $_.Extra }; $one = [Diagnostics.Stopwatch]::StartNew()
    $text = & (Join-Path $PSHOME 'pwsh.exe') -NoProfile -File $_.Path -OutFile (Join-Path $using:OutDir "$($_.Name).json") @extra 2>&1
    [pscustomobject]@{ Name = $_.Name; Code = $LASTEXITCODE; Text = @($text) + "     $($_.Name): $([int]$one.Elapsed.TotalSeconds) s" }
}
$out | ForEach-Object { $_.Text | ForEach-Object { "$_" } }
$bad = @($out | Where-Object Code -NE 0)
"$(if ($bad) { "FAILED: $($bad.Name -join ', ')" } else { 'ALL SUITES PASSED' }) in $([int]$sw.Elapsed.TotalSeconds) s"
Get-ChildItem -LiteralPath ([IO.Path]::GetTempPath()) -Directory -Filter 'wpp test *' | Where-Object CreationTime -LT (Get-Date).AddMinutes(-30) | Remove-Item -Recurse -Force -ErrorAction Ignore
exit [int]($bad.Count -gt 0)
