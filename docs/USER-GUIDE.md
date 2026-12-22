# PSPerformanceProfile: user guide

This utility adds one extra power plan that you switch on for local inference or gaming, and switch off afterwards. Nothing runs in the background and nothing switches by itself.

## Describe your computer

Copy `machine.example.json` to `machine.json` in the same folder and fill it in. Install refuses any computer that does not match, and warns if the starting settings differ. The file stays local.

| Field | Where to find it |
|---|---|
| `modelPattern`, `cpuPattern` | Distinctive part (a regular expression) of `(Get-CimInstance Win32_ComputerSystem).Model` and `(Get-CimInstance Win32_Processor).Name` |
| `baseline` | Your everyday plan, modes and AC values: `PSPerformanceProfile.ps1 Status -Json`. DC values: `powercfg /qh SCHEME_CURRENT SUB_PROCESSOR` (convert from hexadecimal) |
| `topology` | Logical processor numbers of the performance, standard efficiency and low-power efficiency cores. Use `[]` if there are none |

Check that the target values (parking minimums 100, energy preference 25) make sense for your hardware before using them.

## Install

1. Sign in at the laptop itself, plugged in. Windows blocks power-plan changes by standard users over Remote Desktop.
2. Before extracting the ZIP, right-click it > Properties > Unblock if that box is shown. The utility never bypasses your script policy.
3. Open PowerShell 7 (`pwsh`, not "Windows PowerShell") as yourself, not as administrator, in the extracted folder:

```powershell
pwsh -NoProfile -File .\PSPerformanceProfile.ps1 Status
pwsh -NoProfile -File .\PSPerformanceProfile.ps1 Install -WhatIf
pwsh -NoProfile -File .\PSPerformanceProfile.ps1 Install
```

Installing leaves your everyday settings active. If the computer differs from the baseline in `machine.json`, Install lists every difference and stops; it prints the `-SourceScheme` option to use if you accept them. If Windows needs permission to create the plan, you see one prompt for `cmd.exe` running `powercfg`.

## Daily use

Start menu > **PSPerformanceProfile**

| Shortcut | What it does |
|---|---|
| Performance | Saves your current settings, then switches. Needs AC power. |
| Restore everyday | Puts the saved settings back. Works on battery. |
| Status | Shows what is active. Changes nothing. |

The profile survives a restart; Restore still works afterwards. On battery, the plan uses the same battery settings as your everyday plan. A vendor control utility may change the power mode when you plug in or change its mode. Status then reports `drift`, and Restore shows the difference and asks before overwriting it.

## The `performance` command (optional)

After installing, add this line to your PowerShell 7 profile (`notepad $PROFILE`), with the folder where you keep the repo or the extracted ZIP. Install and Uninstall never edit your profile.

```powershell
. "C:\path\to\PSPerformanceProfile\shell\performance.ps1"
```

In a new terminal, `performance` shows status, `performance on` and `performance off` switch, and `performance help` lists the rest. It runs the installed copy, so rerun Install after updating. If `off` or `restore` reports a conflict, review the difference and add `-AcceptConflict` to overwrite it. `performance benchmark` checks core parking under load; it does not measure speed.

If you uninstall, remove the line from your profile.

## Command line

`pwsh -NoProfile -File .\PSPerformanceProfile.ps1 <action> [options]`

Actions: `Install`, `Status`, `Performance`, `Restore`, `Toggle`, `Verify`, `Recover`, `Uninstall`.

| Option | Use |
|---|---|
| `-Json` | One JSON object on stdout |
| `-WhatIf` | Check and describe, change nothing |
| `-SourceScheme <GUID>` | Install: explicitly choose the plan to copy and accept listed differences |
| `-Refresh` | Install: rebuild the managed plan after your everyday plan changed |
| `-AcceptConflict` | Agree to overwrite or delete the conflict just shown |
| `-FallbackScheme <GUID>` | Restore/Recover: existing plan to use if the saved one is gone or records are damaged |
| `-Load` | Verify: sample while the utility generates CPU load |
| `-NoElevate` | Never show a Windows permission prompt |

| Exit code | Meaning |
|---|---|
| 0 | Success |
| 1 | Unexpected error |
| 2 | Unsupported computer, Windows or PowerShell |
| 3 | Permission denied, or prompt cancelled |
| 4 | Conflict that needs your decision |
| 5 | Verification failed |
| 6 | Rollback incomplete; run Recover |
| 7 | Precondition not met, such as being on battery or not installed |
| 8 | Not enough data for a verdict |

## If something goes wrong

Run Status, then Recover. If neither works, follow `%LOCALAPPDATA%\PSPerformanceProfile\RECOVERY.txt`, which is written from your live settings before every switch. The same folder holds the write log (`events.jsonl`) and past sessions (`history`).

## Uninstall

`pwsh -NoProfile -File .\PSPerformanceProfile.ps1 Uninstall` restores everyday settings if needed, then removes the managed plan, shortcuts and program files. Logs and the recovery card stay in `%LOCALAPPDATA%\PSPerformanceProfile`; delete that folder yourself if you do not want them.
