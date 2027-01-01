# Getting started

About ten minutes from download to first scheduled flow.

## 1. Install Power Automate for desktop

Use the **MSI installer** from Microsoft. The Microsoft Store version installs elsewhere and is not supported by these scripts. Open Power Automate and sign in.

**Do not skip this step.** The setting is ticked by default, and while it is ticked every run waits for a click, so nothing runs unattended.

In the Power Automate console, open **Settings** (gear icon) and, on the **General** tab, untick **Display confirmation dialog when invoking flows externally**.

![PAD console Settings with the confirmation dialog option unticked](images/pad-confirmation-setting.png)

With the setting off, any link or program can start your flows without asking, so do not click unfamiliar `ms-powerautomate:` links.

## 2. Get the project

Download or clone it to a folder you can write to, for example `Documents\PAD`. If you downloaded a ZIP, unblock the files:

```powershell
Get-ChildItem -Recurse | Unblock-File
```

## 3. Check your computer

```powershell
powershell -ExecutionPolicy Bypass -File .\Test-PADEnvironment.ps1
```

Fix every `FAIL` line. `CHECK` lines are things you confirm yourself.

## 4. Start the window

```powershell
powershell -ExecutionPolicy Bypass -File .\Run-PADFlows-Interactive.ps1
```

## 5. Create your first list

The run URLs in `Flows\Sample Flows.csv` are examples and will not work in your PAD environment. If you use the sample flows, first paste the flow text into a new flow in Power Automate for desktop, save and publish it, then collect its run URL and replace the sample URL in the matching row. See [Collecting a flow's run URL](User-Guide.md#collecting-a-flows-run-url).

1. Click **Create List...**
2. For each flow enter a name, an expiry date (`yyyy-MM-dd`) and its run URL.
3. Click **Save**.

To find a run URL, see [Collecting a flow's run URL](User-Guide.md#collecting-a-flows-run-url).

## 6. Run it

Select the list, choose **Active Flows Only**, click **Run Selected**. Watch the first run to make sure the flow behaves.

## 7. Schedule it

Click **Schedule Entire List...**, enter a name, choose when, click **Save**, then **Run now** to test. Schedules run only while you are signed in and the computer is awake.

Next: the [user guide](User-Guide.md).
