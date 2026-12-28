<#
Script: PAD Flow Runner
FileName: Run-PADFlows.ps1
Author: Philippe Addelia
Created: 2025-01-10 01:00 PST
Modified: 2026-12-28 17:41 EST
Preferred Location: Scripts\PAD\Modules
Purpose: Runs multiple PAD flows sequentially from CSV config, skipping disabled and expired flows.
         Tracks each flow's PAD.RobotV2 process, applies per-flow timeouts and detects failed launches.
Version: 1.3.4
Requires: Modules\PADEngine.psm1
CSV optional columns:
         TimeoutMinutes - expected maximum runtime in minutes (blank = -TimeoutMinutes, default 30)
         OnTimeout      - Kill (stop the flow at the timeout) or Wait (never stop at the timeout, warn
                          every 10 minutes, stop only at the ceiling); blank = -DefaultOnTimeout
Exit codes: 0 ok, 1 errors, 2 timeouts, 3 launch failures or batch aborted, 4 busy
.\Run-PADFlows.ps1 -DryRun
#>

param(
    [string]$ConfigPath = "",
    [int]$TimeoutMinutes = 30,
    [int]$FixedWaitSeconds = 0,
    [ValidateSet("Wait", "Kill")]
    [string]$DefaultOnTimeout = "Wait",
    [int]$MaxMinutes = 120,
    [int]$LaunchDetectSeconds = 60,
    [int]$LaunchAttempts = 2,
    [int]$MaxConsecutiveLaunchFailures = 3,
    [switch]$Quiet,
    [switch]$DryRun,
    [string[]]$FlowName = @(),
    [string]$ScheduleName = "",
    [ValidateSet("Manual", "Scheduled", "Gui")]
    [string]$Trigger = "Manual",
    [int]$QueueWaitMinutes = 240,
    [switch]$IncludeInactive
)

# Project root is the parent of the Modules folder (works regardless of where script is called from)
$ScriptDir = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$FlowsDir = Join-Path $ScriptDir "Flows"
$LogsDir = Join-Path $ScriptDir "Logs"

if (-not (Test-Path -Path $FlowsDir)) {
    New-Item -Path $FlowsDir -ItemType Directory -Force | Out-Null
}

if (-not (Test-Path -Path $LogsDir)) {
    New-Item -Path $LogsDir -ItemType Directory -Force | Out-Null
}

Import-Module (Join-Path $ScriptDir "Modules\PADEngine.psm1") -Force -DisableNameChecking

# A schedule supplies the CSV file, the flow list and the timeout action
$ScheduleMissing = $false
if (-not [string]::IsNullOrWhiteSpace($ScheduleName)) {
    $SchedulePath = Join-Path $FlowsDir "Schedules_$($env:COMPUTERNAME).json"
    $Schedule = Get-PADSchedule -Path $SchedulePath | Where-Object { $_.Name -eq $ScheduleName } | Select-Object -First 1
    if ($Schedule) {
        $ConfigPath = $Schedule.ConfigFile
        $FlowName = @($Schedule.Flows | Where-Object { $_ })
        if ($Schedule.OnTimeout) { $DefaultOnTimeout = $Schedule.OnTimeout }
        $Trigger = "Scheduled"
    }
    else {
        $ScheduleMissing = $true
    }
}

# Flow names can also arrive as one "A|B|C" string (powershell.exe -File cannot pass arrays)
$FlowName = @($FlowName | ForEach-Object { $_ -split '\|' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })

# Without -ConfigPath: a list named after this computer, then PADFlows.csv, then the only list there is
if ([string]::IsNullOrWhiteSpace($ConfigPath)) {
    $Candidates = @("PADFlows $($env:COMPUTERNAME).csv", "PADFlows.csv")
    $ConfigPath = $Candidates |
        Where-Object { Test-Path -LiteralPath (Join-Path $FlowsDir $_) } |
        Select-Object -First 1
    if (-not $ConfigPath) {
        $Lists = @(Get-ChildItem -Path $FlowsDir -Filter "*.csv")
        if ($Lists.Count -eq 1) { $ConfigPath = $Lists[0].Name }
        else { throw "Specify -ConfigPath. Lists found in Flows: $($Lists.Name -join ', ')" }
    }
}

# Resolve ConfigPath relative to the Flows folder unless a direct path is provided
if (-not [System.IO.Path]::IsPathRooted($ConfigPath)) {
    if (Test-Path (Join-Path $FlowsDir $ConfigPath)) {
        $ConfigPath = Join-Path $FlowsDir $ConfigPath
    }
    elseif (Test-Path (Join-Path $ScriptDir $ConfigPath)) {
        $ConfigPath = Join-Path $ScriptDir $ConfigPath
    }
    else {
        $ConfigPath = Join-Path $FlowsDir $ConfigPath
    }
}

# PAD Console Host path
$PADExe = "C:\Program Files (x86)\Power Automate Desktop\PAD.Console.Host.exe"

# Robot process name (without .exe)
$RobotProcessName = "PAD.RobotV2"

# Get today's date (local time)
$Today = (Get-Date).Date

# Build log file path in the Logs folder
$LogFile = Join-Path $LogsDir "PADFlows_$(Get-Date -Format 'yyyyMMdd_HHmmss').log"

if (Test-Path -LiteralPath $LogFile) {
    $LogFile = $LogFile -replace '\.log$', "_$($PID).log"
}

Initialize-PADEngine -LogFile $LogFile -Quiet ([bool]$Quiet) -PADExe $PADExe -RobotProcessName $RobotProcessName `
    -TimeoutMinutes $TimeoutMinutes -FixedWaitSeconds $FixedWaitSeconds -MaxMinutes $MaxMinutes `
    -LaunchDetectSeconds $LaunchDetectSeconds -LaunchAttempts $LaunchAttempts

# ============================================
# MAIN SCRIPT
# ============================================

Write-PADLog "========================================"
Write-PADLog "PAD Flow Runner - Started"
Write-PADLog "Script: $ScriptDir"
Write-PADLog "Config: $ConfigPath"
Write-PADLog "Timeout: $TimeoutMinutes minutes per flow (default, override per flow with the TimeoutMinutes CSV column)"
Write-PADLog "On timeout: $DefaultOnTimeout (default, override per flow with the OnTimeout CSV column), ceiling $MaxMinutes minutes"
Write-PADLog "Robot Process: $RobotProcessName"
if ($FixedWaitSeconds -gt 0) {
    Write-PADLog "Fixed Wait: $FixedWaitSeconds seconds (process detection disabled)"
}
if ($DryRun) {
    Write-PADLog "Mode: DRY RUN (no flows will be launched)"
}
Write-PADLog "========================================"

# Apply the log retention set in the GUI (a dry run deletes nothing)
if (-not $DryRun) {
    $RemovedLogs = Remove-PADOldLog -LogsDir $LogsDir -Days (Get-PADLogRetention -LogsDir $LogsDir)
    if ($RemovedLogs -gt 0) { Write-PADLog "Log retention: $($RemovedLogs) old log file(s) deleted" }
}

if ($ScheduleMissing) {
    Write-PADLog "ERROR: Schedule not found: $($ScheduleName)" -Color Red
    exit 1
}

# Verify config file exists
if (-not (Test-Path $ConfigPath)) {
    Write-PADLog "ERROR: Config file not found: $ConfigPath" -Color Red
    exit 1
}

# Verify PAD executable exists (not needed for a dry run)
if (-not $DryRun -and -not (Test-Path $PADExe)) {
    Write-PADLog "ERROR: PAD.Console.Host.exe not found at: $PADExe" -Color Red
    exit 1
}

# Import flows from CSV
$Flows = @(Import-Csv -Path $ConfigPath)

# Restrict to the requested flows (CSV order is kept)
if ($FlowName.Count -gt 0) {
    foreach ($Name in $FlowName) {
        if (@($Flows | Where-Object { $_.Name -eq $Name }).Count -eq 0) {
            Write-PADLog "  Warning: flow not found in CSV: $($Name)" -Color DarkYellow
        }
    }
    $Flows = @($Flows | Where-Object { $FlowName -contains $_.Name })
    if ($Flows.Count -eq 0) {
        Write-PADLog "ERROR: none of the requested flows exist in $($ConfigPath)" -Color Red
        exit 1
    }
}

# One batch at a time: queue behind a running one
if (-not $DryRun -and -not (Lock-PADEngine -WaitMinutes $QueueWaitMinutes)) {
    Write-PADLog "ERROR: BUSY - another batch still running after $($QueueWaitMinutes) min" -Color Red
    exit 4
}
$RunId = "$(Get-Date -Format 'yyyyMMddHHmmss')-$($PID)"

$RunCount = 0
$SkipDisabled = 0
$SkipExpired = 0
$ErrorCount = 0
$TimeoutCount = 0
$LaunchFailCount = 0
$NotRunCount = 0
$ConsecutiveLaunchFail = 0
$Aborted = $false

try {
foreach ($Flow in $Flows) {

    # Skip disabled flows
    if (-not $IncludeInactive -and $Flow.Enabled -eq "0") {
        Write-PADLog "DISABLED: $($Flow.Name)" -Color DarkGray
        $SkipDisabled++
        continue
    }

    # Skip expired flows
    $ExpirationDate = [DateTime]::Parse($Flow.Expires)
    if (-not $IncludeInactive -and $Today -gt $ExpirationDate) {
        Write-PADLog "EXPIRED: $($Flow.Name) - Expired $($Flow.Expires)" -Color Yellow
        $SkipExpired++
        continue
    }

    # Circuit breaker: after repeated launch failures the remaining flows are not run
    if ($Aborted) {
        Write-PADLog "NOT RUN (batch aborted): $($Flow.Name)" -Color Red
        $NotRunCount++
        continue
    }

    # Per-flow timeout settings (optional CSV columns, blank = script defaults)
    $FlowTimeout = $TimeoutMinutes
    if (-not [string]::IsNullOrWhiteSpace($Flow.TimeoutMinutes)) {
        $ParsedTimeout = 0
        if ([int]::TryParse($Flow.TimeoutMinutes.Trim(), [ref]$ParsedTimeout) -and $ParsedTimeout -gt 0) {
            $FlowTimeout = $ParsedTimeout
        }
        else {
            Write-PADLog "  Warning: invalid TimeoutMinutes '$($Flow.TimeoutMinutes)' for $($Flow.Name) - using $($TimeoutMinutes)" -Color DarkYellow
        }
    }

    $FlowOnTimeout = $DefaultOnTimeout
    if (-not [string]::IsNullOrWhiteSpace($Flow.OnTimeout)) {
        $OnTimeoutValue = $Flow.OnTimeout.Trim()
        if ($OnTimeoutValue -ieq "Kill") {
            $FlowOnTimeout = "Kill"
        }
        elseif ($OnTimeoutValue -ieq "Wait") {
            $FlowOnTimeout = "Wait"
        }
        else {
            Write-PADLog "  Warning: invalid OnTimeout '$($OnTimeoutValue)' for $($Flow.Name) - using $($DefaultOnTimeout)" -Color DarkYellow
        }
    }

    if ($DryRun) {
        Write-PADLog "DRYRUN: $($Flow.Name) (timeout $($FlowTimeout) min, on timeout: $($FlowOnTimeout))" -Color Cyan
        continue
    }

    Write-PADLog "RUNNING: $($Flow.Name) (expires $($Flow.Expires), timeout $($FlowTimeout) min, on timeout: $($FlowOnTimeout))..." -Color Green

    $FlowStart = Get-Date
    $RunStatus = "ERROR"

    try {
        # Launch the flow, track its robot process and wait for it to finish
        $Outcome = @(Invoke-PADFlow -Flow $Flow -FlowTimeoutMinutes $FlowTimeout -OnTimeout $FlowOnTimeout) | Select-Object -Last 1
        $Duration = Format-Elapsed -Span $Outcome.Elapsed
        $RunStatus = $Outcome.Status

        if ($Outcome.Status -eq "COMPLETED") {
            Write-PADLog "  Completed in $($Duration)" -Color Gray
            $RunCount++
            $ConsecutiveLaunchFail = 0
        }
        elseif ($Outcome.Status -eq "TIMEOUT_KILLED") {
            Write-PADLog "  TIMEOUT: flow stopped after $($Duration)" -Color Yellow
            $RunCount++
            $TimeoutCount++
            $ConsecutiveLaunchFail = 0
        }
        else {
            Write-PADLog "  $($Outcome.Status): flow was not started ($($Flow.Name))" -Color Red
            $LaunchFailCount++
            $ConsecutiveLaunchFail++
        }
    }
    catch {
        Write-PADLog "  ERROR: $($_.Exception.Message)" -Color Red
        $ErrorCount++
        $ConsecutiveLaunchFail++
    }

    Add-PADRunRecord -HistoryDir $LogsDir -FlowName $Flow.Name -StartTime $FlowStart -Status $RunStatus `
        -RunId $RunId -Trigger $Trigger -ScheduleName $ScheduleName

    if ($ConsecutiveLaunchFail -ge $MaxConsecutiveLaunchFailures) {
        Write-PADLog "ABORTING: $($ConsecutiveLaunchFail) consecutive launch failures - remaining flows will not be run" -Color Red
        $Aborted = $true
    }
}
}
finally {
    Unlock-PADEngine
}

# Summary
Write-PADLog "========================================"
Write-PADLog "Finished"
Write-PADLog "  Ran: $RunCount"
Write-PADLog "  Timeouts: $TimeoutCount"
Write-PADLog "  Launch failures: $LaunchFailCount"
Write-PADLog "  Not run (batch aborted): $NotRunCount"
Write-PADLog "  Disabled: $SkipDisabled"
Write-PADLog "  Expired: $SkipExpired"
Write-PADLog "  Errors: $ErrorCount"
Write-PADLog "Log: $LogFile"
Write-PADLog "========================================"

# Exit code: 0 ok, 1 errors, 2 timeouts, 3 launch failures or batch aborted
if ($Aborted -or $LaunchFailCount -gt 0) { exit 3 }
if ($ErrorCount -gt 0) { exit 1 }
if ($TimeoutCount -gt 0) { exit 2 }
exit 0
