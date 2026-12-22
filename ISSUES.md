# Known issues

Open items to address later. All can be fixed in `PSPerformanceProfile.psm1`. Update `docs/USER-GUIDE.md` where it describes the current behavior.

## 1. The conflict hint can go in circles

When `performance off` or `performance restore` exits with code 4 (conflict), the hint suggests `performance restore`, which hits the same conflict again.

**Suggested fix:** after a restore or recover conflict, tell the user to review the differences shown and then run the same action with `-AcceptConflict`. Keep the general hint for other actions, because code 4 has other causes, such as a managed plan that needs `Install -Refresh`.

## 2. `performance benchmark` does not measure speed

It runs `Verify -Load`, which checks core parking under synthetic CPU load. The real benchmark is `bench/bench.ps1`, so the name is misleading.

**Suggested fix:** rename the action, for example to `verify-load`. Also update the function's help text and the action map in `tests/Module.Tests.ps1`.

## 3. `$WhatIfPreference` is ignored

`-WhatIf` is this project's own switch, not PowerShell's `SupportsShouldProcess`. Someone who sets `$WhatIfPreference = $true` and expects a preview gets real changes. An explicit `-WhatIf` works.

**Suggested fix:** in the `performance` function, pass `-WhatIf` when `$WhatIfPreference` is true and `-WhatIf` was not given explicitly. The function runs in the user's session and can see the setting; the script it starts is a separate process and cannot. Add a test to `tests/Module.Tests.ps1`. Direct `pwsh -File` calls would still ignore the setting, so document that.
