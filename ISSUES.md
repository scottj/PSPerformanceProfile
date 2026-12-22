# Known issues

Open items to address later. This one can be fixed in `PSPerformanceProfile.psm1`. Update `docs/USER-GUIDE.md` where it describes the current behavior.

## 1. `$WhatIfPreference` is ignored

`-WhatIf` is this project's own switch, not PowerShell's `SupportsShouldProcess`. Someone who sets `$WhatIfPreference = $true` and expects a preview gets real changes. An explicit `-WhatIf` works.

**Suggested fix:** in the `performance` function, pass `-WhatIf` when `$WhatIfPreference` is true and `-WhatIf` was not given explicitly. The function runs in the user's session and can see the setting; the script it starts is a separate process and cannot. Add a test to `tests/Module.Tests.ps1`. Direct `pwsh -File` calls would still ignore the setting, so document that.
