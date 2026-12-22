# PSPerformanceProfile

A reversible, opt-in Windows 11 power profile that keeps CPU cores ready for demanding work, such as local AI inference and games. Windows normally parks idle cores to save power; this profile keeps performance and standard efficiency cores unparked while plugged in, and gives you a dependable way back to your everyday settings.

**Status:** an earlier build worked on the maintainer's laptop. The current version has passed its automated tests but has not been rechecked on that laptop yet, and no speed gain is claimed. Details are in [docs/RESULTS.md](docs/RESULTS.md). Expect more heat and power use, and measure on your own computer.

## Quick start

You need Windows 11 and 64-bit PowerShell 7. Sign in at the computer itself, plugged in, with your normal power settings active. If you downloaded a ZIP, unblock it in its Properties before extracting. Then, not as administrator:

```powershell
pwsh -NoProfile -File .\configure.ps1                         # describe this computer in machine.json; review the summary
pwsh -NoProfile -File .\install.ps1 -WhatIf                   # preview
pwsh -NoProfile -File .\install.ps1                           # create the plan; everyday settings stay active
pwsh -NoProfile -File .\PSPerformanceProfile.ps1 Performance  # switch on
pwsh -NoProfile -File .\PSPerformanceProfile.ps1 Verify       # check that cores stay unparked
pwsh -NoProfile -File .\PSPerformanceProfile.ps1 Restore      # back to everyday settings
```

Install also adds Start menu shortcuts for Performance, Restore everyday and Status. The [user guide](docs/USER-GUIDE.md) covers daily use, recovery, uninstalling and the optional `performance` command.

## About

Each copy is set up for one laptop or desktop, described in `machine.json`. No resident service, login task, automatic switching or registry writes by this code. Its full purpose and required behavior are in [SPEC.md](SPEC.md).

| Path | Content |
|---|---|
| `PSPerformanceProfile.ps1` | The only entry point: CLI and shortcuts |
| `configure.ps1`, `install.ps1`, `uninstall.ps1` | Wrappers for the three setup actions |
| `lib/Core.psm1` | State machine: preflight, journal, switch, rollback, recovery |
| `lib/WindowsProvider.ps1`, `lib/Native.cs` | The only code that touches Windows |
| `shell/performance.ps1` | Optional `performance` command for your PowerShell profile |
| `tests/` | Fake provider, suites, runner |
| `bench/` | Schedule, runner, telemetry, analysis: [docs/BENCHMARK.md](docs/BENCHMARK.md) |
| `machine.example.json` | Example of `machine.json`, which `configure.ps1` creates; yours stays local and is git-ignored |

## Tests

```powershell
pwsh -NoProfile -File .\tests\run-tests.ps1                      # everything; no real power setting is changed
pwsh -NoProfile -File .\tests\run-tests.ps1 -Suite Faults,Unit   # selected suites
pwsh -NoProfile -File .\build.ps1                                # rebuild dist\PSPerformanceProfile-v1.zip
```

Test results go to `tests\results`. For sample output of every action and of a simulated benchmark, run `pwsh -NoProfile -File .\tests\make-examples.ps1`, which fills `examples\` in about a minute. Nothing needs either folder, and both are git-ignored because they can contain local paths.

`build.ps1 -IncludeLocal` makes a separate personal ZIP that includes your `machine.json`. Do not publish that one.

## Design notes

- **State** is in `%LOCALAPPDATA%\PSPerformanceProfile`, writable only by you, SYSTEM and Administrators. The journal is written before the first system change and removed only after a verified restore.
- **Ownership** is a GUID generated and journaled before the plan exists. Display names are never used.
- **Elevation**, if Windows demands it for creating or deleting the plan, runs only `cmd.exe` and `powercfg.exe` from System32 with validated GUIDs and integers. This utility's own scripts are never elevated.
- **Recovery is by state, not by step.** Each live value must be the saved one or the one this utility wrote. Anything else is another controller's change and needs `-AcceptConflict`.
- **The effective mode** is read with `PowerGetEffectiveOverlayScheme`, which Windows exports but Microsoft does not document. If it disappears, Install refuses.

## Contributing and license

See [CONTRIBUTING.md](CONTRIBUTING.md), and [SECURITY.md](SECURITY.md) for reporting vulnerabilities. Licensed under the [MIT License](LICENSE).
