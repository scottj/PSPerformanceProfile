# Security

## Reporting a vulnerability

Please do not open a public issue. Use **Report a vulnerability** on the repository's **Security** tab, which sends a private report. If that button is missing, open an issue that only asks for a private contact, with no details.

Include what an attacker could do, the steps to reproduce it, and the version or commit. This is a spare-time project, so there is no guaranteed response time, but security reports come first.

Only the latest version on the `main` branch gets fixes.

## What the utility can do to your computer

- It runs as you, not as administrator. It has no service, scheduled task or network access.
- If Windows requires permission to create or delete the power plan, you see a Windows prompt for `cmd.exe`, which runs only `powercfg.exe`. Both come from the Windows system folder, and their arguments are checked GUIDs and numbers. The utility's own scripts are never elevated.
- State and logs are in `%LOCALAPPDATA%\PSPerformanceProfile`, which only you, SYSTEM and Administrators can change. They contain your computer's ID and Windows user ID, so do not share them publicly.
- It does not bypass your PowerShell script policy.

## Reports that are especially useful

- A way to run something else through the permission prompt
- A way for another standard user to change the state files or the installed scripts
- A way to make it change or delete a power plan it does not own
- Personal details ending up in files meant for publishing

Someone who already controls your Windows account can change scripts and settings you own, including this utility. That is outside what it can protect against.
