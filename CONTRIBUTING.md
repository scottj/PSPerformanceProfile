# Contributing

Bug reports, results from other computers, and pull requests are welcome. This is a small project maintained in spare time, so replies may take a while.

## Reporting a problem

Open an issue with:

- what you ran, what you expected and what happened, including the exit code
- your Windows version, PowerShell version and processor model
- the output of `pwsh -NoProfile -File .\PSPerformanceProfile.ps1 Status`

**Remove personal details first.** The files in `%LOCALAPPDATA%\PSPerformanceProfile` contain your computer's ID and your Windows user ID, and error output can contain your user name in file paths. Do not attach those files whole.

If you are stuck in the wrong power settings, see "If something goes wrong" in the [user guide](docs/USER-GUIDE.md) before reporting. For security problems, follow [SECURITY.md](SECURITY.md) instead.

## Reporting results from your computer

Results are useful even when nothing improved. Say which processor you have, whether `Verify` passed, whether `configure.ps1` detected your core types correctly, and how you measured any difference. [docs/BENCHMARK.md](docs/BENCHMARK.md) describes a fair comparison.

## Changing the code

1. For anything beyond a small fix, open an issue first so we can agree on the approach.
2. Read [SPEC.md](SPEC.md). It defines the purpose, scope and required behavior. Automatic switching, background services and changes to battery settings are out of scope for version 1.
3. Read [AGENTS.md](AGENTS.md). It is written for coding agents, but its architecture notes, rules and change checklist apply to everyone. Known problems are in [ISSUES.md](ISSUES.md).
4. Add or update tests. You need Windows 11 and 64-bit PowerShell 7; nothing else has to be installed.

   ```powershell
   pwsh -NoProfile -File .\tests\run-tests.ps1
   ```

   The tests use a simulated Windows and never change your real power settings.
5. Update the documentation when behavior changes.

In the pull request, say what you tested and how: simulated tests only, or on a real computer. Never present simulated results as real ones.

Do not commit `machine.json`, benchmark results, logs or other local files. `.gitignore` covers the usual ones.

By contributing, you agree that your contribution is licensed under the [MIT License](LICENSE).
