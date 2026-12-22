param([Parameter(Mandatory)][string]$Dir)
# Runs beside one engine launch: nvidia-smi every 100 ms, Windows counters and parking every second.
$ErrorActionPreference = 'Stop'
. (Join-Path (Split-Path $PSScriptRoot) 'lib\WindowsProvider.ps1')
Import-Module (Join-Path (Split-Path $PSScriptRoot) 'lib\Core.psm1')
$counters = [ordered]@{
    cpuPerformancePercent = '\Processor Information(_Total)\% Processor Performance'; cpuUtilityPercent = '\Processor Information(_Total)\% Processor Utility'; cpuFrequencyMHz = '\Processor Information(_Total)\Actual Frequency'
    energyMilliwatts = '\Energy Meter(*)\Power'; thermalKelvin = '\Thermal Zone Information(*)\Temperature'; memoryAvailableBytes = '\Memory\Available Bytes'; memoryCommittedBytes = '\Memory\Committed Bytes'
    pagesInputPerSec = '\Memory\Pages Input/sec'; diskReadBytesPerSec = '\PhysicalDisk(_Total)\Disk Read Bytes/sec'; gpuDedicatedBytes = '\GPU Process Memory(*)\Dedicated Usage'; gpuSharedBytes = '\GPU Process Memory(*)\Shared Usage'
}
$smi = $null; $smiOut = $null
$exe = Get-Command nvidia-smi.exe -CommandType Application -ErrorAction Ignore | Select-Object -First 1
if ($exe) {
    $smi = Start-Process -FilePath $exe.Source -PassThru -WindowStyle Hidden -RedirectStandardOutput (Join-Path $Dir 'nvidia.csv') -ArgumentList '--query-gpu=timestamp,memory.free,memory.used,power.draw,clocks.current.graphics,clocks.current.memory,temperature.gpu,utilization.gpu --format=csv,nounits -lms 100'
    [void]$smi.Handle
}
$q = [WinPerf.PdhQuery]::new([string[]]$counters.Values)
$class = Get-WppCpuClass @([WinPerf.CpuSets]::Read())
$out = [IO.StreamWriter]::new((Join-Path $Dir 'windows.csv')); $inv = [Globalization.CultureInfo]::InvariantCulture
try {
    $out.WriteLine('time,counter,instance,value'); [void]$q.Collect()
    if ($q.Missing.Count) { [IO.File]::WriteAllLines((Join-Path $Dir 'missing-counters.txt'), $q.Missing) }
    [IO.File]::WriteAllText((Join-Path $Dir 'ready'), '')
    do {
        $stop = Test-Path -LiteralPath (Join-Path $Dir 'stop')
        if (-not $stop) { Start-Sleep -Milliseconds 1000 }
        $now = [DateTime]::UtcNow.ToString('o'); $rc = $q.Collect(); $cpu = [WinPerf.CpuSets]::Read()
        if ($rc -eq 0) { foreach ($name in $counters.Keys) { foreach ($kv in $q.Get($counters[$name]).GetEnumerator()) { $out.WriteLine("$now,$name,`"$($kv.Key -replace '["\r\n]')`",$($kv.Value.ToString('R', $inv))") } } }
        foreach ($k in 'P', 'E', 'LPE') { $ids = $class[$k]; if ($ids) { $out.WriteLine("$now,parked$k,all,$(@($cpu | Where-Object { $_.Id -in $ids -and $_.Parked }).Count / $ids.Count)") } }
        $out.Flush()
    } until ($stop)
} finally { $out.Dispose(); $q.Dispose(); if ($smi -and -not $smi.HasExited) { $smi.Kill() } }
