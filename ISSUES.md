# Known issues

Open items to address later. Both are in `shell/performance.ps1`; `docs/USER-GUIDE.md` describes the current behavior, so update it with the fix.

## 1. The conflict hint can go in circles

When `performance off` or `performance restore` exits with code 4 (conflict), the hint suggests `performance restore`, which hits the same conflict again.

**Suggested fix:** after a restore or recover conflict, tell the user to review the differences shown and then run the same action with `-AcceptConflict`. Keep the general hint for other actions, because code 4 has other causes, such as a managed plan that needs `Install -Refresh`.

## 2. `performance benchmark` does not measure speed

It runs `Verify -Load`, which checks core parking under synthetic CPU load. The real benchmark is `bench/bench.ps1`, so the name is misleading.

**Suggested fix:** rename the action, for example to `verify-load`. Also update the function's help text and the action map in `tests/Shell.Tests.ps1`.
