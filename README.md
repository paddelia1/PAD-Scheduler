# PAD Flow Runner

Run and schedule Power Automate for desktop (PAD) flows on Windows from a simple window.

## Features

- Keep your flows in CSV lists
- Run all active flows, or only the ones you pick, one after another
- Schedule single flows or a whole list (once, daily, weekly, hourly, on computer wake up) with Windows Task Scheduler
- Per-flow timeouts, logs with retention, and a CSV run history you can open in Excel
- Two sample flows to try

![PAD Flow Runner main window](Doc/images/main-window.png)

## Requirements

- Windows with Windows PowerShell 5.1
- Power Automate for desktop, **MSI installer version**, signed in

## Quick start

Open PowerShell in the project folder:

```powershell
powershell -ExecutionPolicy Bypass -File .\Test-PADEnvironment.ps1
powershell -ExecutionPolicy Bypass -File .\Run-PADFlows-Interactive.ps1
```

## Documentation

- [Getting started](Doc/Getting-Started.md)
- [User guide](Doc/User-Guide.md)

## Layout

| Item | Purpose |
|---|---|
| `Run-PADFlows-Interactive.ps1` | The window you work in |
| `Test-PADEnvironment.ps1` | Checks your computer |
| `Flows/` | Your flow lists |
| `PAD Flow Samples/` | Two sample flows and their workbooks |
| `Logs/` | Logs and run history (created on first run) |
| `Modules/` | Engine, command-line runner and assets; needed to run, edit only if you work on the code |
| `Doc/` | Documentation |

Copyright 2026 Philippe Addelia

## License

[MIT](LICENSE)
