# Specification: PSPerformanceProfile

Version 1. This is the source of truth for what the utility is for and how it must behave. How to use it is in `docs/USER-GUIDE.md`, how to measure it in `docs/BENCHMARK.md`, and what has been validated so far in `docs/RESULTS.md`.

"Must" marks a requirement. "Everyday" means the power settings in use before switching. "Managed plan" means the power plan this utility creates and owns.

## 1. Purpose

Windows saves power by parking CPU cores and favoring efficiency. On laptops with hybrid processors (performance, efficiency and low-power cores), this may slow workloads that need many cores ready at once, such as local AI inference and some games.

The utility gives one laptop or desktop a second, opt-in power configuration that keeps performance and standard efficiency cores unparked on AC power, and a dependable way back to the everyday one.

**The speed benefit is a hypothesis, not a promise.** Everyday settings stay the default until measurements on the actual computer meet the rule in section 11.

### Goals

- One action to switch on and one to restore, each with a clear visible result.
- Fully reversible, including after a crash, a reboot, or interference from other software.
- Persistent: the managed plan survives a reboot and can be reused.
- Honest: never report success that was not verified.

### Out of scope for version 1

- Automatic switching, login tasks, resident services, background watchers, or silent reapplication.
- Changes to firmware, fan curves, CPU power limits, boost, GPU modes, process affinity, or application settings.
- Changes to battery settings.
- Support for many computers at once. Each copy is configured for one.
- Any setting of an inference engine or game.

## 2. Platform

- Windows 11 with the power-mode functions in `powrprof.dll`, and 64-bit PowerShell 7. Anything else must be refused before any write.
- Built-in Windows functions and `powercfg` only. No network access, third-party runtime, direct registry writes, or script-policy bypass.
- Child processes and shortcuts must start `pwsh.exe` explicitly with `-NoProfile`.
- Text from localized Windows must never be parsed to make decisions. Use GUIDs, numeric codes and English counter paths.

## 3. Power configuration

| Component | Everyday | Performance |
|---|---|---|
| Plan | Whatever is active, read live | Managed plan: a duplicate of the everyday plan with its own GUID |
| Plugged-in power mode | Read live | Neutral, `00000000-0000-0000-0000-000000000000` |
| AC `CPMINCORES`, `CPMINCORES1` (minimum unparked cores, per efficiency class) | Read live | 100, 100 |
| AC `PERFEPP`, `PERFEPP1` (energy preference; lower favors speed) | Read live | 25, 25 |
| Battery mode and every DC value | Read live | Inherited, never written |
| Every other plan value | Read live | Inherited unchanged |

### Why both the plan and the mode change

The Windows power mode is an overlay applied on top of the active plan, and it can override plan values. Under the Best performance overlay, cores can still park even when both parking minimums in the plan are 100. Under the Neutral overlay, the plan's own values take effect. **Switching only the plan is therefore not enough, and the mode switch must not be removed as redundant.**

It follows that these four values must be tracked separately: active plan, configured AC mode, configured DC mode, and effective overlay.

### Reading values

- The zero GUID is a valid mode. A failed read is unknown, never zero or a default.
- Plan comparisons must cover every AC and DC value, including hidden ones. Unreadable values are compared as errors.

## 4. Computer description

`machine.json` describes the one computer a copy is for: patterns for its model and processor, the validated everyday baseline, and the logical processors of each core type. It is local and git-ignored; `machine.example.json` shows the format.

- Configure creates it from the live computer: exact model and processor names, current everyday settings, and detected core types. It must not change any system setting.
- Configure must refuse while Performance is active or a transaction is unfinished, so performance settings are never recorded as everyday ones.
- Configure must not replace an existing file without explicit agreement, and must then keep the old one.
- Configure must warn when the model name is generic or the values suggest little benefit. A generated file describes a computer; it does not show that the profile helps it.
- Install must refuse a computer that does not match, and a file that is missing, incomplete, or would match any computer.
- If the starting settings differ from the baseline, Install must list every difference and stop until the user names the source plan explicitly.
- The baseline is only for detecting drift. It must never be used as a restore value.

## 5. Actions

| Action | Required behavior |
|---|---|
| Configure | Describe this computer in `machine.json`, as in section 4. |
| Install | Check the computer, functions and permissions. Duplicate the plan, set the four values, verify, add shortcuts. Leave everyday settings active. Safe to repeat. With `-Refresh`, rebuild the plan from its source. |
| Status | Read-only. Show power source, active and owned plans, both configured modes, effective mode, the four values, plan health and whether Restore is available. Must work without elevation. |
| Performance | AC power only. Save the current state, activate the managed plan and Neutral mode, verify. Repeating it while active must not replace the saved state. After drift, finish the old session as Restore does, then switch on again from the result. |
| Restore | Undo the plan and AC mode this utility set, returning to the saved ones, and verify. Keep newer choices made elsewhere, as in section 7. Must work on battery. Safe to repeat. |
| Toggle | Switch off if the managed plan is active, otherwise switch on. |
| Verify | Measure core parking. Report policy and parking results separately. |
| Recover | Show an unfinished transaction and the live state, then finish or undo it. |
| Uninstall | Restore first if active. Remove only the owned, inactive, unmodified plan, plus shortcuts and program files. Keep logs and recovery information. |

- All actions go through `PSPerformanceProfile.ps1`. The Start menu has Performance, Restore everyday and Status; each must keep its result visible until dismissed.
- `-Json` prints one JSON object and nothing else to stdout. `-WhatIf` checks and describes without writing anything.
- The utility is a PowerShell module, and its `performance` command is the standard interface. Install must place it where PowerShell finds it automatically, so it works in a new terminal with no profile entry. Install and Uninstall must not edit the user's PowerShell profile. Uninstall must remove the module.

### Exit codes

These are stable; automation may depend on them.

| Code | Meaning |
|---|---|
| 0 | Success |
| 1 | Unexpected error |
| 2 | Unsupported computer, Windows or PowerShell |
| 3 | Permission denied, or prompt cancelled |
| 4 | Conflict that needs a decision |
| 5 | Verification failed |
| 6 | Rollback incomplete |
| 7 | Precondition not met |
| 8 | Not enough data for a verdict |

## 6. Transactions

1. Changes must hold a cross-process lock. If it is not available within a few seconds, report a conflict instead of waiting.
2. The managed plan's GUID must be generated and recorded before the plan is created. **Ownership is that GUID**, never a display name.
3. Before the first system change, write a journal with the transaction, phase, computer and user identity, original state, intended state and owned plan. Writes must be atomic and flushed to disk.
4. Before switching, write a recovery card with manual steps generated from the live state.
5. After switching, poll for up to 10 seconds, let the state settle, and check again.
6. Log each system write with its value before, value after, and return code. A missing return code is an error.
7. On failure or loss of AC power during entry, undo the changes made by this transaction and verify.
8. Keep the saved state, across reboots, until a restore is verified. If rollback is incomplete, keep the journal and report code 6.

## 7. Recovery and conflicts

- Recovery must depend on state, not on which step was reached. Each live value should be either the saved one or the one this utility wrote.
- Any other value is a newer choice by the user or other software, such as a vendor control utility. This is drift. **Drift must not block a requested action:** Performance, Restore, Toggle, Status and Uninstall must complete and report what had changed.
- Restore must undo only values this utility wrote and keep newer choices. With `-AcceptConflict` it puts the saved values back regardless. A leftover Neutral mode counts as this utility's own, because the two cannot be told apart.
- Only a requested action may respond to drift. Never fight another controller in a loop. If settings change during a switch itself, roll back and report it.
- When Performance is switched on again after drift, the newer choices become the saved everyday settings.
- An interrupted transaction must be reported and must block new changes until resolved.
- If the saved plan no longer exists, offer existing plans. Use one only when the user chooses it with `-FallbackScheme`.
- Damaged records must block changes. After an explicit fallback they are set aside, not deleted.
- Records from another computer or user must be refused.
- Never delete a plan that is active, unrecognized, or modified by something else without explicit agreement.
- If the source plan's battery values changed after installation, activation must be refused until `Install -Refresh`.
- Changes on battery, reconnect and resume are not watched. Status must detect any drift when next run.

## 8. Security

- State and logs are in a folder writable only by the user, SYSTEM and Administrators. Refuse a folder that is a link, has an untrusted owner, or is writable by others.
- Run without elevation where Windows allows it. If creating or deleting the plan needs permission, elevate only `cmd.exe` and `powercfg.exe` from System32, with validated GUIDs and integers. Never elevate the utility's own scripts, because the user can write to them.
- Power modes are set in the user's own context, never through elevation.
- A cancelled permission prompt is a clean "denied" result with nothing left behind.

## 9. Parking verification

1. Read the processor layout from Windows CPU sets. Performance cores have the highest efficiency class. Other cores sharing their last-level cache are standard efficiency cores; the rest are low-power.
2. Settle for 5 seconds, then take 15 samples, one per second. Do this at idle and again under load.
3. Compare CPU sets with the `Parking Status` performance counter for each logical processor at matched times.
4. **Pass:** every performance and standard efficiency core is unparked in every sample. Low-power cores are reported and may park.
5. Missing samples, disagreement between the two sources, or a value that changed during the reading invalidate the window. Retry the full window up to twice, then report insufficient data, never a pass.
6. A layout that differs from `machine.json` cannot pass.

## 10. Testing

- Tests must run against a substitute for Windows and must not change real power settings. Live tests may only read.
- Tests must use invented computers and data.
- Required coverage: zero GUID and unknown values, paths with spaces, mismatched GUIDs, duplicate names, damaged records, simultaneous switches, denied and cancelled permission, timeouts, child exit codes 0 and 7, loss of AC power, outside changes, and forced termination before and after every write.
- Hardware acceptance, on the target computer: install twice; ten switch and restore cycles with repeated activation; reboot, sleep and unplug while active; refuse entry on battery; restore on battery; uninstall twice. Afterwards all original values and modes must match, with no leftover plans.
- Reports must separate mock tests, live read-only tests, hardware runs and pending work.

## 11. Performance evaluation

Run functional acceptance first. Use temporary plans during measurement, restore after every session, and verify the restoration.

### Inference

- Compare everyday settings, with their original power mode, against the performance profile.
- Use 16 pairs over two sessions, with equal, randomized AB and BA orders in each session. Save the seed, schedule and thresholds before the first run.
- Each run is an independent launch with fixed input and an exact expected output. One warm-up per arm per session is reported separately.
- Keep the engine, model, Windows, drivers, charger, cooling and background work the same. A new engine version is a separate series.
- Stop launching on an output mismatch, a breached memory guard, missing guard data, or an unexpected power state.
- Never overwrite results or drop valid slow runs. Log invalid pairs and their replacements.
- Each pair's change is `100 × (performance / everyday − 1)`. Report every pair, the mean, median, wins, each session, the slowest runs, and a 95% paired bootstrap interval that resamples whole pairs within sessions, with 10,000 draws and a saved seed.
- An optional isolation comparison changes only parking, with Neutral mode in both arms. Report it separately; it does not decide the recommendation.

**Recommend for inference only if all of these hold:** all 16 pairs valid, mean gain of at least 3%, lower bound above zero, at least 12 wins, a positive mean in both sessions, exact output throughout, no stopped runs, and every restoration verified. Otherwise report inconclusive or regression and keep everyday settings.

### Gaming

- Judge each title separately, using a repeatable benchmark or replay, identical settings, warm shader caches, and at least ten randomized pairs.
- Report average FPS, 1% lows, p99 frame time and stutters, and record temperatures and power.
- Recommend a title only if the average FPS interval is above zero, 1% lows do not clearly fall, and mean p99 frame time rises by no more than 2%. Otherwise it is inconclusive, a regression, or unverified.

Simulated results must be labeled as simulated and can never produce a recommendation.

## 12. Privacy

The repository and the public package must not contain personal or machine details, apart from the author name in the license and commits: names, account names, local paths, hardware identity, baseline values from a real computer, engine details, or real measurements. These stay in git-ignored local files. `build.ps1 -IncludeLocal` makes a personal package that must not be published.

## 13. Microsoft references

- [Powercfg command-line options](https://learn.microsoft.com/en-us/windows-hardware/design/device-experiences/powercfg-command-line-options)
- [PowerSetUserConfiguredACPowerMode](https://learn.microsoft.com/en-us/windows/win32/api/powrprof/nf-powrprof-powersetuserconfiguredacpowermode)
- [PowerGetUserConfiguredACPowerMode](https://learn.microsoft.com/en-us/windows/win32/api/powrprof/nf-powrprof-powergetuserconfiguredacpowermode)

`PowerGetEffectiveOverlayScheme`, used to read the effective overlay, is exported by Windows but not documented by Microsoft. Install must refuse if it is missing.
