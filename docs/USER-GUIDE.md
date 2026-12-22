# PSPerformanceProfile: user guide

This utility adds one extra power plan that you switch on for local inference or gaming, and switch off afterwards. Nothing runs in the background and nothing switches by itself.

## Describe your computer

On a new laptop or desktop, with your normal everyday settings active, run:

```powershell
Import-Module .\PSPerformanceProfile.psd1   # in the project folder
performance configure -WhatIf   # show what would be recorded
performance configure           # write machine.json
```

This reads the computer model, processor, current power settings and core layout, and changes no power settings. Check the result:

| Field | What to check |
|---|---|
| `modelPattern`, `cpuPattern` | They name this computer. Install refuses any other. They are regular expressions, matched exactly by default |
| `baseline` | These are your everyday settings. Install stops and lists the differences if they have changed since |
| `topology` | Logical processor numbers of the performance, standard efficiency and low-power efficiency cores. They are detected from Windows, so compare them with your processor's specifications |

An existing `machine.json` is never replaced unless you add `-AcceptConflict`, and the old one is kept beside it. The file stays local. `machine.example.json` shows the format if you prefer to write it by hand.

The performance values (parking minimums 100, energy preference 25) are the same for every computer and are not tuned to yours. Expect more heat and power use, and measure before assuming a gain.

## Install

1. Sign in at the laptop itself, plugged in. Windows blocks power-plan changes by standard users over Remote Desktop.
2. Before extracting the ZIP, right-click it > Properties > Unblock if that box is shown. The utility never bypasses your script policy.
3. Open PowerShell 7 (`pwsh`, not "Windows PowerShell") as yourself, not as administrator, in the extracted folder:

```powershell
Import-Module .\PSPerformanceProfile.psd1
performance status
performance install -WhatIf
performance install
```

This copies the module to `Documents\PowerShell\Modules\PSPerformanceProfile`, where PowerShell 7 finds it by itself. Open a new terminal and `performance` just works; you do not need to change your PowerShell profile, and Install never does.

**Updating:** import the new version in its folder as above, then run `performance install` again. **If you used a version before the module,** remove any line in your profile (`notepad $PROFILE`) that loads or defines `performance`, because it would hide the installed command.

If your Documents folder syncs between computers, the module does too, and uninstalling removes it from both. Each computer still needs its own `configure` and `install`.

Installing leaves your everyday settings active. If the computer differs from the baseline in `machine.json`, Install lists every difference and stops; it shows the `-SourceScheme` option to use if you accept them. If Windows needs permission to create the plan, you see one prompt for `cmd.exe` running `powercfg`.

## Daily use

| Command | What it does |
|---|---|
| `performance on` | Saves your current settings, then switches. Needs AC power. |
| `performance off` | Puts the saved settings back. Works on battery. |
| `performance` | Shows what is active. Changes nothing. |
| `performance verify` | Checks that cores stay unparked. Add `-Load` to check while the CPU is busy. It does not measure speed. |
| `performance help` | Lists everything else |

The same three basics are in the Start menu:

Start menu > **PSPerformanceProfile**

| Shortcut | What it does |
|---|---|
| Performance | Saves your current settings, then switches. Needs AC power. |
| Restore everyday | Puts the saved settings back. Works on battery. |
| Status | Shows what is active. Changes nothing. |

The profile survives a restart; Restore still works afterwards. On battery, the plan uses the same battery settings as your everyday plan.

## If other software changes your power settings

Some programs set the Windows power plan and mode themselves, which switches Performance off. `performance status` then shows `drift`. You do not need to fix anything first:

- `performance on` switches it on again. The settings it finds become your everyday settings.
- `performance off` finishes switching off. It undoes only what this utility set and keeps newer choices, such as a power mode you have since picked. Add `-AcceptConflict` to put the settings from before Performance back instead.

In both cases you are told what had changed.

**G-Helper** (ASUS laptops) sets the Windows plan and power mode each time it applies one of its modes: at sign-in, when you change modes, and when you plug in or unplug. Any of these can switch Performance off.

- **If you change G-Helper modes often,** pick the mode first, then run `performance on`. Run it again after G-Helper switches it off.
- **If you rarely change modes,** G-Helper can leave Windows power settings alone: quit it, back up `%APPDATA%\GHelper\config.json`, add `"skip_powermode": 1`, and start it again. Its fan, power limit and GPU settings still apply, but its modes no longer change the Windows power mode. This comes from G-Helper's source code and has not been tested here.
- G-Helper's **Balanced** mode uses the same Neutral power mode as this utility. If you switch to it while Performance is on, `performance off` cannot tell the difference and returns to the earlier power mode. Pick the G-Helper mode again afterwards.

## Options and exit codes

The command accepts `-Json`, `-WhatIf`, `-AcceptConflict`, `-FallbackScheme`, `-SourceScheme`, `-Refresh` and `-Load`. For automation, you can also call the script that the command uses, which takes every option below:

`pwsh -NoProfile -File .\PSPerformanceProfile.ps1 <action> [options]`

Actions: `Configure`, `Install`, `Status`, `Performance`, `Restore`, `Toggle`, `Verify`, `Recover`, `Uninstall`.

| Option | Use |
|---|---|
| `-Json` | One JSON object on stdout |
| `-WhatIf` | Check and describe, change nothing |
| `-SourceScheme <GUID>` | Install: explicitly choose the plan to copy and accept listed differences |
| `-Refresh` | Install: rebuild the managed plan after your everyday plan changed |
| `-AcceptConflict` | Restore: put the saved settings back over newer changes. Elsewhere: agree to replace or delete what the message names |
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

Run `performance status`, then `performance recover`. If neither works, follow `%LOCALAPPDATA%\PSPerformanceProfile\RECOVERY.txt`, which is written from your live settings before every switch. The same folder holds the write log (`events.jsonl`) and past sessions (`history`).

## Uninstall

`performance uninstall` restores everyday settings if needed, then removes the managed plan, shortcuts and module. Add `-WhatIf` to preview it. Logs and the recovery card stay in `%LOCALAPPDATA%\PSPerformanceProfile`; delete that folder yourself if you do not want them.
