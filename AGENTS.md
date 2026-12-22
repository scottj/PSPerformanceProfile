# AGENTS.md

Reversible, opt-in Windows AC performance plan for the one computer described in the local `machine.json`. PowerShell 7 only, no third-party dependencies. `SPEC.md` is the source of truth for purpose and required behavior: read it before changing behavior, and update it when a requirement changes. Open items are in `ISSUES.md`.

## Commands

```powershell
pwsh -NoProfile -File .\tests\run-tests.ps1                       # all suites, in parallel, 1-2 min
pwsh -NoProfile -File .\tests\run-tests.ps1 -Suite Faults,Unit    # selected suites
pwsh -NoProfile -File .\PSPerformanceProfile.ps1 Status           # read-only, safe on any PC
pwsh -NoProfile -File .\build.ps1                                 # dist\PSPerformanceProfile-v1.zip (git-ignored)
pwsh -NoProfile -File .\build.ps1 -IncludeLocal                   # personal ZIP with machine.json; never publish
```

Suite names are the `tests/*.Tests.ps1` prefixes. Each run rewrites `tests/results/*.json`, which are git-ignored.

## Safety

- Do not run `Install`, `Performance`, `Restore`, `Toggle`, `Recover` or `Uninstall` for real, or `bench.ps1 -Phase Run`, unless the user asks. They change system power settings. An explicit `-WhatIf` is safe. It is this project's own switch, not `SupportsShouldProcess`: `$WhatIfPreference` is ignored and gives no protection, and there is no `-Confirm`.
- Check which PC this is first. Install refuses with exit code 2 if it does not match `machine.json`. Do not loosen that check, or edit or regenerate `machine.json`, to get past it. `Configure` changes no power settings, but run it only when the user wants a new `machine.json`.
- Never present mock or simulated results as hardware results or as a performance gain. `docs/RESULTS.md` keeps mock, live read-only and pending work separate; keep it that way and update its counts when tests change.

## Architecture

- `PSPerformanceProfile.psd1` and `.psm1`: the module. It exports only `performance`, the standard user interface, which runs the script below in a separate process. Installed under `Documents\PowerShell\Modules`, it auto-loads, so no profile entry is needed; keep it that way and keep `FunctionsToExport` explicit.
- `PSPerformanceProfile.ps1`: the script behind the command, also used by shortcuts and automation. All actions go through it. It must stay parseable by Windows PowerShell 5.1 so that it can refuse it.
- `configure.ps1`, `install.ps1`, `uninstall.ps1`: thin wrappers that pass their options to the matching action. Keep logic in Core.
- `lib/Core.psm1`: the state machine. It reaches power APIs, shortcuts, time and parking only through the provider, a hashtable of script blocks.
- `lib/WindowsProvider.ps1` and `lib/Native.cs`: the real provider. `New-FakeProvider` in `tests/Common.ps1` is the fake. Both must expose the same keys; a test checks this.
- `bench/`: schedule, run, telemetry and analysis. It reuses Core with temporary plans and separate state folders.

## Rules the code depends on

- Write the journal before the first system change; close it only after a verified restore or rollback.
- Recovery goes by state: each live value should be the saved one or the one we wrote. Anything else is a newer choice by the user or other software. Restore undoes only what we wrote and keeps the rest; `-AcceptConflict` puts the saved values back regardless.
- Drift must not block a request: `on`, `off` and toggle complete and report what had changed. Interrupted transactions, damaged records and a missing saved plan still stop.
- Performance changes both the plan and the AC mode. Do not drop the Neutral mode switch as redundant: another mode can override the plan's parking values (`SPEC.md`, section 3).
- Never write DC settings or the DC mode, and never modify a plan we do not own. Ownership is the journaled GUID, never the display name.
- Restore from the captured snapshot. The baseline in `machine.json` is for detecting differences at install only.
- The zero GUID is a valid mode (Neutral). A failed read is `$null`, meaning unknown. A null return code is an error.
- Send system writes through `Invoke-WppWrite`, which logs before, after and code. Raise expected failures with `Stop-Wpp <kind>`; the kinds map to the documented exit codes, which are stable.
- Only System32 binaries run elevated, with validated GUIDs and integers. Never elevate this repo's scripts.
- Keep personal and machine details out of commits: `machine.json`, engine configs, benchmark results, logs, `examples/` and `tests/results/` are local. Tests use an invented computer.
- With `-Json`, stdout holds one JSON object and nothing else.

## When changing things

- A new runtime file must be added to `$script:Files` in Core (what Install copies). `build.ps1` packages listed root files and folders only, so add new ones there if they should ship.
- A new system write needs a fake-provider operation, fault tests, and a higher write count in `tests/Crash.Tests.ps1`, which kills the process around every write.
- Tests in a suite must not depend on each other: Faults and Bench are sharded by test number.
- Changes to actions, options or exit codes also belong in `SPEC.md`, `docs/USER-GUIDE.md` and, where relevant, `PSPerformanceProfile.psm1`.
