param([switch]$IncludeLocal)
# Builds the single deliverable ZIP from an explicit list, with SHA-256 checksums inside.
$ErrorActionPreference = 'Stop'
$dist = Join-Path $PSScriptRoot 'dist'; [void][IO.Directory]::CreateDirectory($dist); $zip = Join-Path $dist $(if ($IncludeLocal) { 'PSPerformanceProfile-v1-local.zip' } else { 'PSPerformanceProfile-v1.zip' })
# Generated or local files (test results, examples, machine.json) stay out unless -IncludeLocal is given for personal use.
$names = 'PSPerformanceProfile.ps1', 'PSPerformanceProfile.psd1', 'PSPerformanceProfile.psm1', 'configure.ps1', 'install.ps1', 'uninstall.ps1', 'build.ps1', 'README.md', 'SPEC.md', 'LICENSE', 'CONTRIBUTING.md', 'SECURITY.md', 'AGENTS.md', 'ISSUES.md', 'machine.example.json'; if ($IncludeLocal) { $names += 'machine.json' }
$files = @($names | ForEach-Object { Get-Item -LiteralPath (Join-Path $PSScriptRoot $_) })
$files += 'lib', 'tests', 'bench', 'docs' | ForEach-Object { Get-ChildItem -LiteralPath (Join-Path $PSScriptRoot $_) -File -Recurse } | Where-Object FullName -NotLike (Join-Path $PSScriptRoot 'tests\results\*')
$files = $files | Sort-Object FullName -Unique
Add-Type -AssemblyName System.IO.Compression
$temp = "$zip.tmp"; $fs = [IO.File]::Create($temp); $archive = [IO.Compression.ZipArchive]::new($fs, 'Create')
try {
    $sums = foreach ($f in $files) {
        $name = 'PSPerformanceProfile/' + [IO.Path]::GetRelativePath($PSScriptRoot, $f.FullName).Replace('\', '/')
        [void][IO.Compression.ZipFileExtensions]::CreateEntryFromFile($archive, $f.FullName, $name)
        "$((Get-FileHash -LiteralPath $f.FullName).Hash.ToLower())  $name"
    }
    $w = [IO.StreamWriter]::new($archive.CreateEntry('PSPerformanceProfile/SHA256SUMS').Open()); $sums | ForEach-Object { $w.Write("$_`n") }; $w.Dispose()
} finally { $archive.Dispose(); $fs.Dispose() }
[IO.File]::Move($temp, $zip, $true)
"$zip  $($files.Count) files  $((Get-FileHash -LiteralPath $zip).Hash)"
