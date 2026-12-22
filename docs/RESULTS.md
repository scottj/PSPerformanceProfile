# Validation status

| Area | Status |
|---|---|
| Functional correctness, fake Windows provider | Passed |
| Read-only calls against real Windows | Passed |
| Install, switch on, status and restore on a real hybrid-core laptop | Passed, 22 December 2026 |
| Core parking on that laptop, idle and under synthetic load | Passed: every performance and standard efficiency core unparked in all 15 samples of each window |
| Staying on through a restart, sleep and unplugging | Passed |
| On battery: restore works, switching on is refused | Passed |
| Ten rounds of on, on, off | Passed: every restore verified, saved settings never replaced |
| Changes by other software | Detected and reported as drift, saved settings kept |
| Completing `on` and `off` after such changes | Passed: switched on again with cores unparked, and switched off keeping the newer power mode |
| Uninstall while active, then again | Passed: everyday settings restored first, no managed plan left |
| Inference and gaming performance | **No recorded results**; no gain is claimed |

The hardware results were reported by the maintainer on 22 December 2026, from one laptop, on commit `8c558f7`. A vendor control utility that sets the Windows power plan and mode was closed for the restart, sleep, final battery, repeated-switching and uninstall tests. With it running, it switched the profile off at sign-in and on a power change. After restoring, the everyday plan, plugged-in mode and the four processor values were back to their original values, and the battery mode was unchanged. Each restore also compared every value of the everyday plan, hidden ones included, with its saved copy and reported no difference.

The way `on` and `off` handle changes by other software was reworked after these tests. On commit `4d93bae`, with the vendor utility running, the maintainer rechecked drift detection, switching on and off after a change, core parking, and an ordinary on and off. All passed. The restart, sleep, battery, repeated-switching and uninstall tests were not repeated on that commit.

Not covered on hardware: unplugging in the middle of a switch, the Windows permission prompt, and any other computer.

If a build from before the rename is installed, uninstall it with that same copy first; the current version does not look in its folders.

## Automated tests

Run `pwsh -NoProfile -File .\tests\run-tests.ps1`. Raw results go to `tests\results`.

| Suite | Kind | Tests | Covers |
|---|---|---|---|
| Unit | Mostly mock | 15 | Child exits 0 and 7, zero GUID vs null, parking verdicts, `machine.json` checks and creation, real shortcuts in a temp folder |
| Lifecycle | Mock | 8 | Double install, ten cycles with double-clicks, battery, stale settings, WhatIf, double uninstall |
| Faults | Mock | 34 | Denied, cancelled prompt, null codes, timeout, wrong GUID, duplicate names, drift, corrupted records, folder permissions |
| Crash | Mock, real process kills | 30 | Kill before and after every write of all operations, including switching on after drift; simultaneous switches; held lock |
| Module | Stub, then real module with fake power settings | 7 | The `performance` command, module install, auto-loading in a new terminal, uninstall |
| Bench | Mock engine | 9 | Schedule, stopping rules, retry, restore, statistics, decision rule, gaming analysis |
| LiveReadOnly | Real Windows, reads only | 8 | Plan and index reads, Configure, CPU sets against PDH, clean JSON, refusal of PowerShell 5.1 |

The mock engine's 5% "gain" is a constant, not a measurement.

## Known limits

- The Windows functions that duplicate, write, activate, set the mode and delete, and the real permission prompt, are not exercised by the automated tests, only by the hardware runs above. The permission prompt has no recorded run. Do section 1 of `BENCHMARK.md` before relying on the profile.
- Windows can return code 1640 for power changes by standard users in a Remote Desktop session. Install and Performance report it and stop; sign in at the computer itself.
- P, E and LP-E detection relies on efficiency class and shared cache. Verify reports insufficient data if the result differs from `machine.json`.
- Memory guards are evaluated after each launch, not during it, so a breach stops the next launch, not the current one.

Keep everyday settings as the default until your own benchmark series meets the rule you agreed on.
