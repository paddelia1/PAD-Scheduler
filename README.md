# PAD Scheduler

Run and schedule Power Automate for desktop (PAD) flows on Windows from a simple window.

## Features

- Keep your flows in CSV lists
- Run all active flows, or only the ones you pick, one after another
- Schedule single flows or a whole list (once, daily, weekly, hourly, on computer wake up) with Windows Task Scheduler
- Per-flow timeouts, logs with retention, and a CSV run history you can open in Excel
- Two sample flows to try

![PAD Scheduler main window](Doc/images/main-window.png)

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

## How it's made

PAD Scheduler is my own design, built with AI as an assistant.

- **What I did:** I spent years running my PAD flows on a schedule with scripts and a separate scheduling program, and wanted one tool with a simple window. I own the design, the flow and the business logic.
- **What AI did:** Claude is my main tool: several of its models, Claude Code, and the Claude app set up with my own preferences and skills. Claude and its agents wrote the bulk of the PowerShell code under my direction and helped manage this repository. I also use Copilot in VS Code, switching models to suit the task. Gemini, ChatGPT, Kiro and Perplexity have a smaller role, for research and cross-checks.
- **How it was checked:** I review the code for correctness and have AI change it when I want a different pattern or approach. My own flows now run on this scheduler. The sample web form flow completed the RPA Challenge with [70 out of 70 fields](Doc/images/rpa-challenge-score.png) correct.

I build my own PAD flows without AI. The web form sample is an exception: it was made with Microsoft Copilot and Claude.

Copyright 2026 Philippe Addelia

## License

[MIT](LICENSE)
