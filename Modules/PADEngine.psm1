<#
Script            : PAD Flow Engine
FileName          : PADEngine.psm1
Author            : Philippe Addelia
Created           : 2026-12-26 18:10 EST
Modified          : 2026-12-28 13:54 EST
Preferred Location: Scripts\PAD\Modules
Version           : 1.3.4
Purpose           : Core engine - flow launch and tracking, logging, run lock, run history,
                    schedule storage and Windows Task Scheduler registration.
#>

[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingWriteHost', '', Justification = 'Console output with colour is intended')]
param()

$script:TaskFolder = "\PAD-Scheduler\"
$script:RunLock = $null

function Initialize-PADEngine {
    param(
        [string]$LogFile,
        [bool]$Quiet,
        [string]$PADExe,
        [string]$RobotProcessName,
        [int]$TimeoutMinutes,
        [int]$FixedWaitSeconds,
        [int]$MaxMinutes,
        [int]$LaunchDetectSeconds,
        [int]$LaunchAttempts
    )

    $script:LogFile = $LogFile
    $script:Quiet = $Quiet
    $script:PADExe = $PADExe
    $script:RobotProcessName = $RobotProcessName
    $script:TimeoutMinutes = $TimeoutMinutes
    $script:FixedWaitSeconds = $FixedWaitSeconds
    $script:MaxMinutes = $MaxMinutes
    $script:LaunchDetectSeconds = $LaunchDetectSeconds
    $script:LaunchAttempts = $LaunchAttempts
}

function Write-PADLog {
    <#
    .SYNOPSIS
    Writes a time-stamped line to the log file and, unless -Quiet, to the console
    #>
    param([string]$Message, [string]$Color = "White")
    $Timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    $LogMessage = "[$Timestamp] $Message"

    # Log file first, so a blocked console window can never delay or lose the record
    try {
        Add-Content -Path $LogFile -Value $LogMessage -ErrorAction Stop
    }
    catch {
        if (-not $Quiet) {
            Write-Host "LOG WRITE FAILED: $($_.Exception.Message)" -ForegroundColor Red
        }
    }

    # -Quiet removes all console output (avoids console QuickEdit stalls in scheduled runs)
    if (-not $Quiet) {
        Write-Host $LogMessage -ForegroundColor $Color
    }
}

function Format-Elapsed {
    <#
    .SYNOPSIS
    Formats a TimeSpan as hh:mm:ss (hours are never dropped)
    #>
    param([TimeSpan]$Span)
    return ('{0:00}:{1:00}:{2:00}' -f [int][Math]::Floor($Span.TotalHours), $Span.Minutes, $Span.Seconds)
}

function Get-PADRobotId {
    <#
    .SYNOPSIS
    Returns the PIDs of all running PAD robot processes (nothing when none are running)
    #>
    return @(Get-Process -Name $RobotProcessName -ErrorAction SilentlyContinue | ForEach-Object { $_.Id })
}

function Stop-PADRobotProcess {
    <#
    .SYNOPSIS
    Stops the given robot processes by PID
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Internal helper, no confirmation wanted')]
    param([int[]]$ProcessIds)

    foreach ($ProcId in $ProcessIds) {
        try {
            Stop-Process -Id $ProcId -Force -ErrorAction Stop
            Write-PADLog "  Stopped $($RobotProcessName) (PID: $($ProcId))" -Color Yellow
        }
        catch {
            Write-PADLog "  Could not stop PID $($ProcId): $($_.Exception.Message)" -Color Red
        }
    }
}

function Invoke-PADFlow {
    <#
    .SYNOPSIS
    Launches one flow, tracks its PAD.RobotV2 process by PID and waits for it to finish.
    Returns an object with Status (COMPLETED, TIMEOUT_KILLED, LAUNCH_FAILED or BUSY) and Elapsed.
    OnTimeout Kill: stop the flow when FlowTimeoutMinutes is reached.
    OnTimeout Wait: never stop at FlowTimeoutMinutes; warn every 10 minutes and stop only at the
                    ceiling (the larger of -MaxMinutes and FlowTimeoutMinutes).
    #>
    param(
        [Parameter(Mandatory)]
        $Flow,
        [int]$FlowTimeoutMinutes,
        [string]$OnTimeout
    )

    $StartTime = Get-Date
    $Status = ""

    # Fixed wait mode (legacy): launch, sleep, no process tracking
    if ($FixedWaitSeconds -gt 0) {
        Start-Process -FilePath $PADExe -ArgumentList $Flow.RunUrl
        Write-PADLog "  Waiting fixed $($FixedWaitSeconds) seconds..." -Color Gray
        Start-Sleep -Seconds $FixedWaitSeconds
        return [PSCustomObject]@{ Status = "COMPLETED"; Elapsed = ((Get-Date) - $StartTime) }
    }

    # Pre-flight: a robot already running means another flow is active (manual run or leftover process)
    $Busy = @(Get-PADRobotId)
    if ($Busy.Count -gt 0) {
        Write-PADLog "  Warning: $($RobotProcessName) already running (PID: $($Busy -join ', ')) - waiting up to $($TimeoutMinutes) min for it to exit..." -Color DarkYellow
        $BusyDeadline = (Get-Date).AddMinutes($TimeoutMinutes)
        while (((Get-Date) -lt $BusyDeadline) -and (@(Get-PADRobotId).Count -gt 0)) {
            Start-Sleep -Seconds 5
        }
        if (@(Get-PADRobotId).Count -gt 0) {
            Write-PADLog "  ERROR: $($RobotProcessName) still running - flow not started" -Color Red
            return [PSCustomObject]@{ Status = "BUSY"; Elapsed = ((Get-Date) - $StartTime) }
        }
    }

    # Launch and confirm the robot process appears (retry once; never launch twice if it started late)
    $FlowIds = @()
    for ($Attempt = 1; $Attempt -le $LaunchAttempts; $Attempt++) {
        $Late = @(Get-PADRobotId)
        if ($Late.Count -gt 0) {
            $FlowIds = $Late
            Write-PADLog "  $($RobotProcessName) started late - not launching again" -Color DarkYellow
            break
        }

        Start-Process -FilePath $PADExe -ArgumentList $Flow.RunUrl
        Write-PADLog "  Waiting for $($RobotProcessName) to start..." -Color Gray

        $DetectDeadline = (Get-Date).AddSeconds($LaunchDetectSeconds)
        while ((Get-Date) -lt $DetectDeadline) {
            $FlowIds = @(Get-PADRobotId)
            if ($FlowIds.Count -gt 0) { break }
            Start-Sleep -Seconds 1
        }
        if ($FlowIds.Count -gt 0) { break }

        Write-PADLog "  Warning: $($RobotProcessName) not detected after $($LaunchDetectSeconds)s (attempt $($Attempt) of $($LaunchAttempts))" -Color DarkYellow
        if ($Attempt -lt $LaunchAttempts) { Start-Sleep -Seconds 10 }
    }

    if ($FlowIds.Count -eq 0) {
        Write-PADLog "  ERROR: LAUNCH_FAILED - $($RobotProcessName) never started" -Color Red
        return [PSCustomObject]@{ Status = "LAUNCH_FAILED"; Elapsed = ((Get-Date) - $StartTime) }
    }

    Write-PADLog "  Flow running (PID: $($FlowIds -join ', '))..." -Color Gray
    Write-PADLog "  Waiting for flow to complete..." -Color Gray

    $RunStart = Get-Date
    $Ceiling = [Math]::Max($MaxMinutes, $FlowTimeoutMinutes)
    $NextWarnMinutes = $FlowTimeoutMinutes

    while ($true) {
        $Alive = @(Get-PADRobotId)

        if ($Alive.Count -eq 0) {
            Write-PADLog "  Flow completed" -Color Gray
            Start-Sleep -Seconds 2
            $Status = "COMPLETED"
            break
        }

        $ElapsedMinutes = ((Get-Date) - $RunStart).TotalMinutes
        if ($ElapsedMinutes -ge $FlowTimeoutMinutes) {
            if ($OnTimeout -eq "Kill") {
                Write-PADLog "  Warning: Timeout reached ($($FlowTimeoutMinutes) min) - stopping flow" -Color DarkYellow
                Stop-PADRobotProcess -ProcessIds $Alive
                Start-Sleep -Seconds 3
                $Status = "TIMEOUT_KILLED"
                break
            }

            if ($ElapsedMinutes -ge $Ceiling) {
                Write-PADLog "  Warning: Ceiling reached ($($Ceiling) min) - stopping flow" -Color DarkYellow
                Stop-PADRobotProcess -ProcessIds $Alive
                Start-Sleep -Seconds 3
                $Status = "TIMEOUT_KILLED"
                break
            }

            if ($ElapsedMinutes -ge $NextWarnMinutes) {
                Write-PADLog "  Warning: still running after $([int][Math]::Floor($ElapsedMinutes)) min (expected $($FlowTimeoutMinutes) min, on timeout: Wait, ceiling $($Ceiling) min)" -Color DarkYellow
                $NextWarnMinutes = $NextWarnMinutes + 10
            }
        }

        Start-Sleep -Seconds 3
    }

    return [PSCustomObject]@{ Status = $Status; Elapsed = ((Get-Date) - $StartTime) }
}

# ---------------------------------------------------------------- run lock

function Lock-PADEngine {
    <#
    .SYNOPSIS
    Only one batch can drive the desktop. Returns $true when the lock is obtained.
    #>
    param([int]$WaitMinutes)

    $Mutex = New-Object System.Threading.Mutex($false, "Global\PADEngine")
    try {
        $Owned = $Mutex.WaitOne(0)
        if (-not $Owned) {
            Write-PADLog "Another PAD batch is running - queued for up to $($WaitMinutes) min" -Color DarkYellow
            $Owned = $Mutex.WaitOne([TimeSpan]::FromMinutes($WaitMinutes))
        }
    }
    catch [System.Threading.AbandonedMutexException] {
        # The previous owner was killed; the lock is now ours
        $Owned = $true
    }

    if ($Owned) { $script:RunLock = $Mutex } else { $Mutex.Dispose() }
    return $Owned
}

function Unlock-PADEngine {
    if ($script:RunLock) {
        $script:RunLock.ReleaseMutex()
        $script:RunLock.Dispose()
        $script:RunLock = $null
    }
}

# ---------------------------------------------------------------- run history

function Add-PADRunRecord {
    <#
    .SYNOPSIS
    Appends one row per flow run to Runs_<COMPUTER>.csv. Never stops a batch if the file is locked.
    #>
    param(
        [string]$HistoryDir,
        [string]$FlowName,
        [datetime]$StartTime,
        [string]$Status,
        [string]$RunId,
        [string]$Trigger,
        [string]$ScheduleName
    )

    $Invariant = [System.Globalization.CultureInfo]::InvariantCulture
    $EndTime = Get-Date
    $Span = $EndTime - $StartTime
    $Record = [PSCustomObject][ordered]@{
        Sweep           = $FlowName
        StartDateTime   = $StartTime.ToString("yyyy-MM-dd HH:mm:ss", $Invariant)
        DateTime        = $EndTime.ToString("yyyy-MM-dd HH:mm:ss", $Invariant)
        Date            = $StartTime.ToString("yyyy-MM-dd", $Invariant)
        Counter         = ""
        Duration        = "{0}:{1}:{2}" -f [int][Math]::Floor($Span.TotalHours), $Span.Minutes, $Span.Seconds
        Error           = ""
        ComputerName    = $env:COMPUTERNAME
        Status          = $Status
        DurationSeconds = [int]$Span.TotalSeconds
        RunId           = $RunId
        Trigger         = $Trigger
        ScheduleName    = $ScheduleName
    }

    $Path = Join-Path $HistoryDir "Runs_$($env:COMPUTERNAME).csv"
    $PendingPath = "$($Path).pending"

    for ($Attempt = 1; $Attempt -le 3; $Attempt++) {
        try {
            $Rows = @()
            if (Test-Path -LiteralPath $PendingPath) { $Rows += @(Import-Csv -LiteralPath $PendingPath) }
            $Rows += $Record
            $Rows | Export-Csv -LiteralPath $Path -Append -NoTypeInformation -Encoding UTF8 -ErrorAction Stop
            if (Test-Path -LiteralPath $PendingPath) { Remove-Item -LiteralPath $PendingPath -ErrorAction SilentlyContinue }
            return
        }
        catch {
            Start-Sleep -Seconds 2
        }
    }

    try {
        $Record | Export-Csv -LiteralPath $PendingPath -Append -NoTypeInformation -Encoding UTF8 -ErrorAction Stop
        Write-PADLog "  Warning: history file locked - row saved to $($PendingPath)" -Color DarkYellow
    }
    catch {
        Write-PADLog "  Warning: run history not saved: $($_.Exception.Message)" -Color DarkYellow
    }
}

# ---------------------------------------------------------------- schedules

function Get-PADSchedule {
    param([string]$Path)

    if (-not (Test-Path -LiteralPath $Path)) { return }
    $Data = Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json
    $Data.Schedules | Where-Object { $_ }
}

function Write-PADScheduleFile {
    param([string]$Path, [array]$Schedules)

    [PSCustomObject]@{ Schedules = @($Schedules) } |
        ConvertTo-Json -Depth 5 |
        Set-Content -LiteralPath $Path -Encoding UTF8
}

function Get-PADTaskTrigger {
    param($Schedule)

    # Windows has no built-in wake trigger, so listen for the resume events in the System log
    if ($Schedule.Recurrence -eq "On computer wake up") {
        $Query = "<QueryList><Query Id='0' Path='System'>" +
            "<Select Path='System'>*[System[Provider[@Name='Microsoft-Windows-Power-Troubleshooter'] and EventID=1]]</Select>" +
            "<Select Path='System'>*[System[Provider[@Name='Microsoft-Windows-Kernel-Power'] and EventID=507]]</Select>" +
            "</Query></QueryList>"
        $Class = Get-CimClass -ClassName MSFT_TaskEventTrigger -Namespace "Root/Microsoft/Windows/TaskScheduler"
        $Trigger = New-CimInstance -CimClass $Class -ClientOnly
        $Trigger.Enabled = $true
        $Trigger.Subscription = $Query
        $Trigger.Delay = "PT1M"    # give network and desktop a minute to settle
        return $Trigger
    }

    $At = [datetime]::ParseExact("$($Schedule.StartDate) $($Schedule.StartTime)", "yyyy-MM-dd HH:mm", [System.Globalization.CultureInfo]::InvariantCulture)

    switch ($Schedule.Recurrence) {
        "Once" {
            if ($At -le (Get-Date)) { throw "A one-time schedule must be in the future." }
            return New-ScheduledTaskTrigger -Once -At $At
        }
        "Daily" { return New-ScheduledTaskTrigger -Daily -At $At }
        "Weekly" {
            $Days = @($Schedule.DaysOfWeek | Where-Object { $_ })
            if ($Days.Count -eq 0) { throw "Select at least one day for a weekly schedule." }
            return New-ScheduledTaskTrigger -Weekly -DaysOfWeek $Days -At $At
        }
        "Hourly" {
            return New-ScheduledTaskTrigger -Once -At $At -RepetitionInterval (New-TimeSpan -Hours ([int]$Schedule.IntervalHours))
        }
        default { throw "Unknown recurrence: $($Schedule.Recurrence)" }
    }
}

function Save-PADSchedule {
    <#
    .SYNOPSIS
    Registers (or updates) the Windows scheduled task, then stores the schedule in JSON.
    #>
    param(
        [string]$Path,
        [string]$RunnerPath,
        $Schedule
    )

    if ($Schedule.Name -notmatch '^[A-Za-z0-9 _.-]+$') {
        throw "Schedule name: use letters, digits, spaces, dot, underscore or hyphen only."
    }

    $Arguments = '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "{0}" -ScheduleName "{1}" -Quiet' -f $RunnerPath, $Schedule.Name
    $Action = New-ScheduledTaskAction -Execute "powershell.exe" -Argument $Arguments -WorkingDirectory (Split-Path -Parent $RunnerPath)
    $Trigger = Get-PADTaskTrigger -Schedule $Schedule

    # Interactive logon: the flows need the logged-on desktop
    $Principal = New-ScheduledTaskPrincipal -UserId "$($env:USERDOMAIN)\$($env:USERNAME)" -LogonType Interactive -RunLevel Limited
    $Settings = New-ScheduledTaskSettingsSet -StartWhenAvailable:([bool]$Schedule.RunMissed) -MultipleInstances IgnoreNew -ExecutionTimeLimit ([TimeSpan]::Zero) -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries

    Register-ScheduledTask -TaskPath $script:TaskFolder -TaskName $Schedule.Name -Action $Action -Trigger $Trigger -Principal $Principal -Settings $Settings -Force -ErrorAction Stop | Out-Null

    if (-not $Schedule.Enabled) {
        Disable-ScheduledTask -TaskPath $script:TaskFolder -TaskName $Schedule.Name -ErrorAction Stop | Out-Null
    }

    $Others = @(Get-PADSchedule -Path $Path | Where-Object { $_.Name -ne $Schedule.Name })
    Write-PADScheduleFile -Path $Path -Schedules (@($Others) + $Schedule)
}

function Remove-PADSchedule {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Internal helper, no confirmation wanted')]
    param([string]$Path, [string]$Name)

    $Task = Get-ScheduledTask -TaskPath $script:TaskFolder -TaskName $Name -ErrorAction SilentlyContinue
    if ($Task) {
        Unregister-ScheduledTask -TaskPath $script:TaskFolder -TaskName $Name -Confirm:$false -ErrorAction Stop
    }

    $Others = @(Get-PADSchedule -Path $Path | Where-Object { $_.Name -ne $Name })
    Write-PADScheduleFile -Path $Path -Schedules $Others
}

function Start-PADScheduleTask {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Internal helper, no confirmation wanted')]
    param([string]$Name)
    Start-ScheduledTask -TaskPath $script:TaskFolder -TaskName $Name -ErrorAction Stop
}

function Get-PADScheduleStatus {
    <#
    .SYNOPSIS
    Returns state, next run time and last result of the scheduled task behind a schedule.
    #>
    param([string]$Name)

    $Task = Get-ScheduledTask -TaskPath $script:TaskFolder -TaskName $Name -ErrorAction SilentlyContinue
    if (-not $Task) {
        return [PSCustomObject]@{ State = "NOT REGISTERED"; NextRun = ""; LastResult = "" }
    }

    $Info = $Task | Get-ScheduledTaskInfo
    $Result = switch ($Info.LastTaskResult) {
        0 { "OK" }
        1 { "Errors" }
        2 { "Timeouts" }
        3 { "Launch failures" }
        4 { "Busy - skipped" }
        267009 { "Running" }
        267011 { "Never run" }
        default { "Code $($Info.LastTaskResult)" }
    }
    $Next = if ($Info.NextRunTime) { $Info.NextRunTime.ToString("yyyy-MM-dd HH:mm") } else { "" }

    return [PSCustomObject]@{ State = "$($Task.State)"; NextRun = $Next; LastResult = $Result }
}

function Get-PADLogRetention {
    <#
    .SYNOPSIS
    Days that run logs are kept. 0 (the default) keeps everything.
    #>
    param([string]$LogsDir)

    $Path = Join-Path $LogsDir "LogSettings.json"
    if (-not (Test-Path -LiteralPath $Path)) { return 0 }
    try {
        return [Math]::Max(0, [int](Get-Content -LiteralPath $Path -Raw | ConvertFrom-Json).RetentionDays)
    }
    catch {
        return 0    # unreadable settings must never cause a deletion
    }
}

function Set-PADLogRetention {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Internal helper, no confirmation wanted')]
    param([string]$LogsDir, [int]$Days)

    if (-not (Test-Path -LiteralPath $LogsDir)) { New-Item -Path $LogsDir -ItemType Directory -Force | Out-Null }
    [PSCustomObject]@{ RetentionDays = $Days } | ConvertTo-Json |
        Set-Content -LiteralPath (Join-Path $LogsDir "LogSettings.json") -Encoding UTF8 -ErrorAction Stop
}

function Get-PADOldLog {
    <#
    .SYNOPSIS
    Run log files older than the given number of days. The run history CSV is never included.
    #>
    param([string]$LogsDir, [int]$Days)

    if ($Days -le 0 -or -not (Test-Path -LiteralPath $LogsDir)) { return }
    $Cutoff = (Get-Date).Date.AddDays(-$Days)
    Get-ChildItem -LiteralPath $LogsDir -Filter "PADFlows_*.log" -File | Where-Object { $_.LastWriteTime -lt $Cutoff }
}

function Remove-PADOldLog {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Retention set by the user')]
    param([string]$LogsDir, [int]$Days)

    $Removed = 0
    foreach ($File in @(Get-PADOldLog -LogsDir $LogsDir -Days $Days)) {
        try {
            Remove-Item -LiteralPath $File.FullName -Force -ErrorAction Stop
            $Removed++
        }
        catch {
            Write-Verbose "Could not delete $($File.Name): $($_.Exception.Message)"
        }
    }
    return $Removed
}

Export-ModuleMember -Function *-PAD*, Format-Elapsed
