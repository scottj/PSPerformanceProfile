# Validation status

| Area | Status |
|---|---|
| Functional correctness, fake Windows provider | Passed |
| Read-only calls against real Windows | Passed |
| Core functions on a real laptop, earlier build | Working, as reported by the maintainer |
| The same on the current version | **To be rechecked** |
| Full hardware acceptance (`BENCHMARK.md`, section 1) | **No recorded results** |
| Inference and gaming performance | **No recorded results**; no gain is claimed |

Changes since the earlier build that matter on hardware: machine details moved to `machine.json`, the Configure action was added, the utility became a PowerShell module, and the project, folders, plan and main script were renamed. If an earlier build is installed, uninstall it with that same copy first; the current version does not look in its folders.

## Automated tests

Run `pwsh -NoProfile -File .\tests\run-tests.ps1`. Raw results go to `tests\results`.

| Suite | Kind | Tests | Covers |
|---|---|---|---|
| Unit | Mostly mock | 15 | Child exits 0 and 7, zero GUID vs null, parking verdicts, `machine.json` checks and creation, real shortcuts in a temp folder |
| Lifecycle | Mock | 8 | Double install, ten cycles with double-clicks, battery, stale settings, WhatIf, double uninstall |
| Faults | Mock | 25 | Denied, cancelled prompt, null codes, timeout, wrong GUID, duplicate names, drift, corrupted records, folder permissions |
| Crash | Mock, real process kills | 24 | Kill before and after every write of all four operations; simultaneous switches; held lock |
| Module | Stub, then real module with fake power settings | 6 | The `performance` command, module install, auto-loading in a new terminal, uninstall |
| Bench | Mock engine | 9 | Schedule, stopping rules, retry, restore, statistics, decision rule, gaming analysis |
| LiveReadOnly | Real Windows, reads only | 8 | Plan and index reads, Configure, CPU sets against PDH, clean JSON, refusal of PowerShell 5.1 |

The mock engine's 5% "gain" is a constant, not a measurement.

## Known limits

- The Windows functions that duplicate, write, activate, set the mode and delete, and the real permission prompt, are not exercised by the automated tests. Do section 1 of `BENCHMARK.md` before relying on the profile.
- Windows can return code 1640 for power changes by standard users in a Remote Desktop session. Install and Performance report it and stop; sign in at the computer itself.
- P, E and LP-E detection relies on efficiency class and shared cache. Verify reports insufficient data if the result differs from `machine.json`.
- Memory guards are evaluated after each launch, not during it, so a breach stops the next launch, not the current one.

Keep everyday settings as the default until your own benchmark series meets the rule you agreed on.
