param([string]$World, [string]$Mode = 'ok')
# Simulated engine. Its numbers are invented to exercise the harness.
$w = [IO.File]::ReadAllText($World) | ConvertFrom-Json -AsHashtable
$fast = $w.active -ne '381b4222-f694-41f0-9685-ff5bb260df2e'
"decode: $(if ($fast) { '21.0' } else { '20.0' }) tok/s"; "units: 100"
"tokens: [$(if ($Mode -eq 'mismatch') { '9 9 9' } else { '1 2 3' })]"
if ($Mode -eq 'fail') { exit 3 }
