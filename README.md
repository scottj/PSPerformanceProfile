# PSPerformanceProfile

A reversible, opt-in AC power plan for one laptop or desktop that you describe in `machine.json`. No resident service, login task, automatic switching or registry writes by this code. Its purpose and required behavior are in [SPEC.md](SPEC.md). To use it, start with [docs/USER-GUIDE.md](docs/USER-GUIDE.md). Status of validation: [docs/RESULTS.md](docs/RESULTS.md).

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
