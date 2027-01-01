# User guide

## Required Power Automate setting

**Untick this before anything else.** It is ticked by default, and while it is ticked every flow waits for a click, so scheduled runs do nothing.

In the Power Automate console, open **Settings** (gear icon) and, on the **General** tab, untick **Display confirmation dialog when invoking flows externally**.

![PAD console Settings with the confirmation dialog option unticked](images/pad-confirmation-setting.png)

## Main window

![PAD Scheduler main window](images/main-window.png)

| Control | What it does |
|---|---|
| Flows List | The CSV lists found in `Flows\` |
| Edit | Opens the selected list in the grid editor: change, add, remove or reorder flows |
| Refresh | Reloads the lists |
| Delete | Sends the selected list to the Recycle Bin after you confirm |
| Schedule Entire List... | Schedules every active flow in the selected list |
| Manage Schedules... | Lists schedules to edit, delete or run |
| Create List... | Builds a new list in a grid |
| Run Mode | Active flows only, all flows, or specific flows |
| Schedule Flow(s)... | Schedules the highlighted flows |
| Run Selected | Runs now, one flow after another |
| Open Logs | Opens the `Logs` folder |
| Log Retention... | Sets how many days run logs are kept |
| License | Shows the MIT license in Notepad |
| Support | Explains the support options: email for donors, a GitHub issue, or Donate |
| ? | Opens this guide |

## Collecting a flow's run URL

Each row in a flow list needs the run URL of one PAD flow.

1. Open the Power Automate console and sign in.

2. Right-click the flow and choose **Properties**.

![Flow menu with Properties highlighted](images/pad-flow-properties.png)

3. Copy the run URL. It starts with `ms-powerautomate:`.

![Flow properties, Details tab, copy button next to Run URL](images/pad-run-url.png)

4. Paste it in the `RunUrl` column (**Create List...** or **Edit**).

The URLs in `Flows\Sample Flows.csv` are examples and will not work in your PAD environment. For each sample flow you want to run, paste its flow text into a new flow in Power Automate for desktop, save and publish the flow, then collect its run URL using the steps above. Edit the matching row in `Sample Flows.csv` and replace its example `RunUrl` with your own.

## Support

![Support options](images/support-options.png)

## Examples

Two sample flows in the `PAD Flow Samples` folder show what free Power Automate for desktop can do. No premium license, no server and no AI needed to run them.

| Flow text file | Data file | What it shows |
|---|---|---|
| `Power Automate RPA challenge form fill.txt` | `challenge.xlsx` | Reads each Excel row and submits it to the web form at rpachallenge.com |
| `Power Automate Manipulate Excel Data using SQL Sample.txt` | `Financial Sample.xlsx` | Reads, adds and updates Excel rows with SQL statements |

### Before you start

- **Web form sample:** install the Power Automate browser extension for Microsoft Edge.
- **SQL sample:** install the free Microsoft Access Database Engine (the `Microsoft.ACE.OLEDB.12.0` driver) if it is missing.
- **SQL sample:** work on a copy of `Financial Sample.xlsx`. Every run adds a row and changes existing ones.
- Close the data file in Excel before running a flow.

### Create and run a sample flow

1. Open Power Automate for desktop, click **New flow**, name it and create it.
2. Open the flow text file in Notepad, select all and copy.
3. Click in the empty flow designer workspace and paste. The actions are rebuilt.
4. Find the line with the Excel file path and replace it with the full path to the data file on your computer.
5. **Save and publish** the flow.
6. Click **Run** and watch it for your own enlightenment.
7. Collect the flow's run URL as described in **Collecting a flow's run URL** above. To run or schedule it from PAD Scheduler, select the `Sample Flows` list, click **Edit** and replace that sample's `RunUrl` with yours. The bundled sample URL will not work in your environment.

The SQL sample follows Microsoft's example of the same name.

A successful run of the web form sample ends like this:

![RPA Challenge result, 70 out of 70 fields](images/rpa-challenge-score.png)

## Flow list (CSV)

| Column | Required | Meaning |
|---|---|---|
| `Name` | Yes | Name shown in the window and logs |
| `Expires` | Yes | Last day the flow runs. Use `yyyy-MM-dd` |
| `Enabled` | Yes | `0` = skip. `1` = run |
| `RunUrl` | Yes | The flow's `ms-powerautomate:` run URL |
| `TimeoutMinutes` | No | Expected longest runtime. Default 30 |
| `OnTimeout` | No | `Wait` (default) or `Kill` |

**Wait** never stops a flow at its timeout. It warns every 10 minutes and stops it only at the ceiling: 120 minutes, or the timeout if larger. **Kill** stops the flow at the timeout.

Run URLs identify your environment and flows. Do not publish your own lists.

## Schedules

| Recurrence | Runs |
|---|---|
| Once | One time, at the start date and time |
| Daily | Every day at the set time |
| Weekly | On the ticked days at the set time |
| Hourly | Every n hours from the start date and time |
| On computer wake up | One minute after the computer resumes from sleep or hibernation (not after a restart) |

- A wake up schedule runs on **every** wake. The flows need an unlocked desktop if they drive the screen or a browser.

- A schedule with the entire list picks up whatever is active in the CSV **at run time**.
- **Run a missed start as soon as possible** runs it after the computer wakes or you sign in.
- To edit: **Manage Schedules...**, click the row, change it, **Save** with the same name.
- Schedules are stored per computer in `Flows\Schedules_<COMPUTER>.json` and registered in Windows Task Scheduler under `PAD-Scheduler`.
- If you move the project folder, save each schedule again so Windows gets the new path.

| Computer state | At the scheduled time |
|---|---|
| Awake and signed in | Runs |
| Screen locked | Starts, but flows that click or type may fail |
| Asleep, signed out or off | Does not run |

If another run is in progress, the new one waits for up to 4 hours.

![Schedules window](images/schedules.png)

## Logs and run history

- `Logs\PADFlows_<date>_<time>.log` - one log per run
- `Logs\Runs_<COMPUTER>.csv` - one row per flow run: name, start, end, duration, status, trigger, schedule

**Log Retention...** deletes `PADFlows_*.log` files older than the number of days you set, when you save and at the start of each run. `0` (the default) keeps them all. The run history CSV is never deleted.

![Log retention window](images/log-retention.png)

The `Counter` and `Error` columns are present but left empty.

## Command line

```powershell
.\Modules\Run-PADFlows.ps1 -ConfigPath "MyList.csv" -DryRun
.\Modules\Run-PADFlows.ps1 -ConfigPath "MyList.csv"
.\Modules\Run-PADFlows.ps1 -ConfigPath "MyList.csv" -FlowName "Flow A|Flow B"
.\Modules\Run-PADFlows.ps1 -ConfigPath "MyList.csv" -TimeoutMinutes 60 -DefaultOnTimeout Kill
```

Without `-ConfigPath` the script uses `PADFlows <COMPUTER>.csv`, then `PADFlows.csv`, then the only list in `Flows\`.

| Exit code | Meaning |
|---|---|
| 0 | OK |
| 1 | Errors |
| 2 | Timeouts |
| 3 | Launch failures, batch stopped |
| 4 | Busy, skipped |

## Troubleshooting

| Problem | Try |
|---|---|
| Script will not start | Use `-ExecutionPolicy Bypass` as shown, and `Unblock-File` |
| Flow waits for a click | Untick the setting under **Required Power Automate setting** |
| Flow never starts | Run `Test-PADEnvironment.ps1`; check sign-in and the confirmation setting |
| Schedule did not run | Check the computer was awake and signed in; see Last result in Manage Schedules |
| Flow stopped too early | Raise `TimeoutMinutes` or set `OnTimeout` to `Wait` |
