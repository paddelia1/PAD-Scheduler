<#
    Script: PAD Flow Runner
    FileName: Run-PADFlows-Interactive.ps1
    Author: Philippe Addelia
    Created: 2025-01-10 01:00 PST
    Modified: 2026-12-28 13:54 EST
    Preferred Location: Scripts\PAD
    Purpose: Runs multiple PAD flows sequentially from CSV config, skipping disabled and expired flows.
             Supports interactive single-flow selection via -SelectFlow switch.
    Version: 1.3.10
    Requires: Modules\PADEngine.psm1 and Modules\Run-PADFlows.ps1
#>

[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingWriteHost', '', Justification = 'Console output with colour is intended')]
param(
    [string]$ConfigPath = "",
    [int]$TimeoutMinutes = 30,
    [int]$FixedWaitSeconds = 0,
    [switch]$SelectFlow,
    [switch]$UseGui
)

# Get script directory (works regardless of where script is called from)
$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$FlowsDir = Join-Path $ScriptDir "Flows"
$LogsDir = Join-Path $ScriptDir "Logs"

# PayPal donate link used by the Donate button in the GUI footer (change here if the button is replaced)
$DonateUrl = "https://www.paypal.com/donate/?hosted_button_id=6FWF9PACMBSTE"

# Address used by the Support button in the GUI (same address as TicketTracker)
$SupportEmail = "contact@moderncloud.cloud"

# Issue page offered by the Support dialog (must be a public repository)
$IssuesUrl = "https://github.com/paddelia1/PAD-Scheduler/issues/new"

if (-not (Test-Path -Path $FlowsDir)) {
    New-Item -Path $FlowsDir -ItemType Directory -Force | Out-Null
}

if (-not (Test-Path -Path $LogsDir)) {
    New-Item -Path $LogsDir -ItemType Directory -Force | Out-Null
}

if ([string]::IsNullOrWhiteSpace($ConfigPath)) {
    $DefaultCsvNames = @("PADFlows.csv")
    foreach ($CsvName in $DefaultCsvNames) {
        if (Test-Path (Join-Path $FlowsDir $CsvName)) {
            $ConfigPath = $CsvName
            break
        }
    }

    if ([string]::IsNullOrWhiteSpace($ConfigPath)) {
        $ConfigPath = "PADFlows.csv"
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

# Blue PAD icon used by the GUI windows (Modules\PAD.ico)
$IconPath = Join-Path $ScriptDir "Modules\PAD.ico"

function Set-PADWindowIcon {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Internal helper, no confirmation wanted')]
    param($Window)

    if (Test-Path -Path $IconPath) {
        $Window.Icon = New-Object System.Drawing.Icon($IconPath)
    }
}

function Write-PADLog {
    param([string]$Message, [string]$Color = "White")
    $Timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    $LogMessage = "[$Timestamp] ${Message}"
    Write-Host $LogMessage -ForegroundColor $Color
    Add-Content -Path $LogFile -Value $LogMessage
}

$RunnerPath = Join-Path $ScriptDir "Modules\Run-PADFlows.ps1"
$SchedulePath = Join-Path $FlowsDir "Schedules_$($env:COMPUTERNAME).json"
Import-Module (Join-Path $ScriptDir "Modules\PADEngine.psm1") -Force -DisableNameChecking

function Get-AvailableFlowCsvFile {
    $FlowsFolder = Join-Path $ScriptDir "Flows"
    if (-not (Test-Path $FlowsFolder)) {
        return @()
    }

    return @(Get-ChildItem -Path $FlowsFolder -Filter *.csv | Sort-Object Name | Select-Object -ExpandProperty FullName)
}

function Get-SelectedFlowRow {
    param(
        [Parameter(Mandatory)]
        [string]$CsvPath
    )

    if (-not (Test-Path $CsvPath)) {
        return @()
    }

    return @(Import-Csv -Path $CsvPath)
}

function Get-FlowStatusLabel {
    param(
        [Parameter(Mandatory)]
        $Flow
    )

    if ($Flow.Enabled -eq '0') {
        return 'DISABLED'
    }

    $ExpirationDate = [DateTime]::Parse($Flow.Expires)
    if ($Today -gt $ExpirationDate) {
        return 'EXPIRED'
    }

    return 'ACTIVE'
}

function Show-ScheduleDialog {
    <#
    .SYNOPSIS
    Create, edit, delete and test schedules. Flows come from the main window selection.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSReviewUnusedParameter', 'SelectedFlows', Justification = 'Used inside event handlers')]
    param(
        [string]$CsvFileName,
        [string[]]$SelectedFlows = @(),
        [string]$SelectionLabel
    )

    $dlg = New-Object System.Windows.Forms.Form
    Set-PADWindowIcon -Window $dlg
    $dlg.Text = "PAD Schedules v1.3.10"
    $dlg.ClientSize = New-Object System.Drawing.Size(720, 560)
    $dlg.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterParent
    $dlg.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::FixedSingle
    $dlg.MaximizeBox = $false
    $dlg.MinimizeBox = $false

    function New-Control {
        [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Internal helper, no confirmation wanted')]
        param([string]$Type, [int]$X, [int]$Y, [int]$W, [int]$H, [string]$Text = "")
        $Control = New-Object "System.Windows.Forms.$Type"
        $Control.Location = New-Object System.Drawing.Point($X, $Y)
        $Control.Size = New-Object System.Drawing.Size($W, $H)
        if ($Text) { $Control.Text = $Text }
        $dlg.Controls.Add($Control)
        return $Control
    }

    $grid = New-Control -Type ListView -X 15 -Y 15 -W 690 -H 180
    $grid.View = [System.Windows.Forms.View]::Details
    $grid.FullRowSelect = $true
    $grid.MultiSelect = $false
    $grid.HideSelection = $false
    foreach ($Column in @(@("Name", 130), @("Recurrence", 125), @("Time", 45), @("State", 65), @("Next run", 115), @("Last result", 95), @("Runs", 160))) {
        [void]$grid.Columns.Add($Column[0], $Column[1])
    }

    $null = New-Control -Type Label -X 15 -Y 213 -W 100 -H 20 -Text "Name:"
    $txtName = New-Control -Type TextBox -X 120 -Y 210 -W 260 -H 24
    $chkEnabled = New-Control -Type CheckBox -X 400 -Y 210 -W 100 -H 24 -Text "Enabled"
    $chkEnabled.Checked = $true

    $null = New-Control -Type Label -X 15 -Y 248 -W 100 -H 20 -Text "Recurrence:"
    $cmbRecur = New-Control -Type ComboBox -X 120 -Y 245 -W 135 -H 24
    $cmbRecur.DropDownStyle = [System.Windows.Forms.ComboBoxStyle]::DropDownList
    [void]$cmbRecur.Items.AddRange(@("Once", "Daily", "Weekly", "Hourly", "On computer wake up"))
    $cmbRecur.SelectedItem = "Daily"

    $lblEvery = New-Control -Type Label -X 260 -Y 248 -W 60 -H 20 -Text "Every:"
    $numHours = New-Control -Type NumericUpDown -X 320 -Y 245 -W 60 -H 24
    $numHours.Minimum = 1
    $numHours.Maximum = 23
    $numHours.Value = 4
    $lblHours = New-Control -Type Label -X 385 -Y 248 -W 60 -H 20 -Text "hour(s)"

    $null = New-Control -Type Label -X 15 -Y 283 -W 100 -H 20 -Text "Start date:"
    $dtDate = New-Control -Type DateTimePicker -X 120 -Y 280 -W 120 -H 24
    $dtDate.Format = [System.Windows.Forms.DateTimePickerFormat]::Custom
    $dtDate.CustomFormat = "yyyy-MM-dd"

    $null = New-Control -Type Label -X 260 -Y 283 -W 60 -H 20 -Text "Time:"
    $dtTime = New-Control -Type DateTimePicker -X 320 -Y 280 -W 80 -H 24
    $dtTime.Format = [System.Windows.Forms.DateTimePickerFormat]::Custom
    $dtTime.CustomFormat = "HH:mm"
    $dtTime.ShowUpDown = $true

    $lblDays = New-Control -Type Label -X 15 -Y 318 -W 100 -H 20 -Text "Days (weekly):"
    $dayNames = @("Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday")
    $dayBoxes = @()
    for ($i = 0; $i -lt $dayNames.Count; $i++) {
        $box = New-Control -Type CheckBox -X (120 + ($i * 75)) -Y 316 -W 70 -H 22 -Text $dayNames[$i].Substring(0, 3)
        $box.Tag = $dayNames[$i]
        $dayBoxes += $box
    }

    # Only enable the fields that the selected recurrence actually uses
    $setRecurrenceFields = {
        $isHourly = ($cmbRecur.SelectedItem -eq "Hourly")
        $isWeekly = ($cmbRecur.SelectedItem -eq "Weekly")
        foreach ($control in @($lblEvery, $numHours, $lblHours)) { $control.Enabled = $isHourly }
        $lblDays.Enabled = $isWeekly
        foreach ($box in $dayBoxes) { $box.Enabled = $isWeekly }
        # A wake up schedule has no date or time of its own
        $isTimed = ($cmbRecur.SelectedItem -ne "On computer wake up")
        foreach ($control in @($dtDate, $dtTime, $chkMissed)) { $control.Enabled = $isTimed }
    }
    $cmbRecur.Add_SelectedIndexChanged($setRecurrenceFields)

    $null = New-Control -Type Label -X 15 -Y 353 -W 100 -H 20 -Text "On timeout:"
    $cmbTimeout = New-Control -Type ComboBox -X 120 -Y 350 -W 120 -H 24
    $cmbTimeout.DropDownStyle = [System.Windows.Forms.ComboBoxStyle]::DropDownList
    [void]$cmbTimeout.Items.AddRange(@("Wait", "Kill"))
    $cmbTimeout.SelectedItem = "Wait"
    $chkMissed = New-Control -Type CheckBox -X 260 -Y 350 -W 300 -H 24 -Text "Run a missed start as soon as possible"
    $chkMissed.Checked = $true
    & $setRecurrenceFields

    $chkReplace = New-Control -Type CheckBox -X 120 -Y 390 -W 585 -H 24 -Text "Use the main window selection: $SelectionLabel"
    $chkReplace.Checked = $true
    $lblFlows = New-Control -Type Label -X 120 -Y 418 -W 585 -H 60

    $btnNew = New-Control -Type Button -X 15 -Y 505 -W 90 -H 32 -Text "New"
    $btnSave = New-Control -Type Button -X 115 -Y 505 -W 90 -H 32 -Text "Save"
    $btnDelete = New-Control -Type Button -X 215 -Y 505 -W 90 -H 32 -Text "Delete"
    $btnRun = New-Control -Type Button -X 315 -Y 505 -W 90 -H 32 -Text "Run now"
    $btnRefresh = New-Control -Type Button -X 415 -Y 505 -W 90 -H 32 -Text "Refresh"
    $btnClose = New-Control -Type Button -X 615 -Y 505 -W 90 -H 32 -Text "Close"

    # Opened from Manage Schedules there is no flow selection: edit, delete and run only
    if (-not $CsvFileName) {
        $chkReplace.Checked = $false
        $chkReplace.Visible = $false
        $btnNew.Enabled = $false
        $lblFlows.Text = "Select a schedule to edit, delete or run it. To add one, use a Schedule button in the main window."
    }

    $refresh = {
        $grid.Items.Clear()
        foreach ($s in @(Get-PADSchedule -Path $SchedulePath)) {
            $status = Get-PADScheduleStatus -Name $s.Name
            $item = New-Object System.Windows.Forms.ListViewItem($s.Name)
            $count = @($s.Flows | Where-Object { $_ }).Count
            $runs = if ($count -eq 0) { "Entire list: $($s.ConfigFile)" } else { "$count flow(s): $($s.ConfigFile)" }
            foreach ($value in @($s.Recurrence, $(if ($s.Recurrence -eq "On computer wake up") { "" } else { $s.StartTime }), $status.State, $status.NextRun, $status.LastResult, $runs)) {
                [void]$item.SubItems.Add([string]$value)
            }
            $item.Tag = $s
            [void]$grid.Items.Add($item)
        }
    }

    $grid.Add_SelectedIndexChanged({
        if ($grid.SelectedItems.Count -eq 0) { return }
        $s = $grid.SelectedItems[0].Tag
        $txtName.Text = $s.Name
        $chkEnabled.Checked = [bool]$s.Enabled
        $cmbRecur.SelectedItem = $s.Recurrence
        $numHours.Value = [int]$s.IntervalHours
        $invariant = [System.Globalization.CultureInfo]::InvariantCulture
        $dtDate.Value = [datetime]::ParseExact($s.StartDate, "yyyy-MM-dd", $invariant)
        $dtTime.Value = [datetime]::ParseExact($s.StartTime, "HH:mm", $invariant)
        foreach ($box in $dayBoxes) { $box.Checked = (@($s.DaysOfWeek) -contains $box.Tag) }
        $cmbTimeout.SelectedItem = $s.OnTimeout
        $chkMissed.Checked = [bool]$s.RunMissed
        $chkReplace.Checked = $false
        $names = @($s.Flows | Where-Object { $_ })
        $list = if ($names.Count -eq 0) { "all active flows" } else { $names -join ", " }
        $lblFlows.Text = "Saved: $($s.ConfigFile) - $list"
    })

    $btnNew.Add_Click({
        $grid.SelectedItems.Clear()
        $txtName.Text = ""
        $chkReplace.Checked = $true
        $lblFlows.Text = ""
    })

    $btnSave.Add_Click({
        try {
            $name = $txtName.Text.Trim()
            $existing = @(Get-PADSchedule -Path $SchedulePath) | Where-Object { $_.Name -eq $name } | Select-Object -First 1

            if ($chkReplace.Checked -or -not $existing) {
                $configFile = $CsvFileName
                $flows = @($SelectedFlows)
            }
            else {
                $configFile = $existing.ConfigFile
                $flows = @($existing.Flows | Where-Object { $_ })
            }

            if (-not $configFile) {
                throw "To add or rename a schedule, use a Schedule button in the main window."
            }

            # Warn when a schedule under another name already runs the same flows
            $wanted = (@($flows) | Sort-Object) -join "|"
            $twins = @(Get-PADSchedule -Path $SchedulePath | Where-Object {
                $_.Name -ne $name -and $_.ConfigFile -eq $configFile -and
                ((@($_.Flows | Where-Object { $_ }) | Sort-Object) -join "|") -eq $wanted
            })
            if ($twins.Count -gt 0) {
                $question = "These flows are already scheduled by: $($twins.Name -join ', ').`n`nSave '$name' as an additional schedule?"
                $answer = [System.Windows.Forms.MessageBox]::Show($question, "Possible duplicate", "YesNo", "Warning")
                if ($answer -ne "Yes") { return }
            }

            $invariant = [System.Globalization.CultureInfo]::InvariantCulture
            $schedule = [PSCustomObject]@{
                Name          = $name
                Enabled       = $chkEnabled.Checked
                ConfigFile    = $configFile
                Flows         = @($flows)
                Recurrence    = [string]$cmbRecur.SelectedItem
                StartDate     = $dtDate.Value.ToString("yyyy-MM-dd", $invariant)
                StartTime     = $dtTime.Value.ToString("HH:mm", $invariant)
                DaysOfWeek    = @($dayBoxes | Where-Object { $_.Checked } | ForEach-Object { $_.Tag })
                IntervalHours = [int]$numHours.Value
                OnTimeout     = [string]$cmbTimeout.SelectedItem
                RunMissed     = $chkMissed.Checked
            }

            Save-PADSchedule -Path $SchedulePath -RunnerPath $RunnerPath -Schedule $schedule
            $refresh.Invoke()
        }
        catch {
            [System.Windows.Forms.MessageBox]::Show("Could not save: $($_.Exception.Message)", "Schedule", "OK", "Error")
        }
    })

    $btnDelete.Add_Click({
        if ($grid.SelectedItems.Count -eq 0) { return }
        $name = $grid.SelectedItems[0].Text
        $answer = [System.Windows.Forms.MessageBox]::Show("Delete schedule '$name'?", "Schedule", "YesNo", "Question")
        if ($answer -ne "Yes") { return }
        try {
            Remove-PADSchedule -Path $SchedulePath -Name $name
            $refresh.Invoke()
        }
        catch {
            [System.Windows.Forms.MessageBox]::Show("Could not delete: $($_.Exception.Message)", "Schedule", "OK", "Error")
        }
    })

    $btnRun.Add_Click({
        if ($grid.SelectedItems.Count -eq 0) { return }
        try {
            Start-PADScheduleTask -Name $grid.SelectedItems[0].Text
            Start-Sleep -Seconds 1
            $refresh.Invoke()
        }
        catch {
            [System.Windows.Forms.MessageBox]::Show("Could not start: $($_.Exception.Message)", "Schedule", "OK", "Error")
        }
    })

    $btnRefresh.Add_Click({ $refresh.Invoke() })
    $btnClose.Add_Click({ $dlg.Close() })

    $refresh.Invoke()
    [void]$dlg.ShowDialog()
    $dlg.Dispose()
}

function Show-NewListDialog {
    <#
    .SYNOPSIS
    Creates a flow list, or edits an existing one, in a grid and saves it as a CSV in the Flows folder.
    Returns the file name, or $null if cancelled.
    #>
    param([string]$CsvFileName)

    $isEdit = -not [string]::IsNullOrWhiteSpace($CsvFileName)
    $existingRows = @()
    $extraColumns = @()
    if ($isEdit) {
        try {
            $existingRows = @(Import-Csv -LiteralPath (Join-Path $FlowsDir $CsvFileName) -ErrorAction Stop)
        }
        catch {
            [void][System.Windows.Forms.MessageBox]::Show("Could not read $($CsvFileName): $($_.Exception.Message)", "Edit List", "OK", "Error")
            return $null
        }
        if ($existingRows.Count -gt 0) {
            # Columns the grid does not show are carried over untouched
            $known = @("Name", "Expires", "Enabled", "RunUrl", "TimeoutMinutes", "OnTimeout")
            $extraColumns = @($existingRows[0].PSObject.Properties.Name | Where-Object { $known -notcontains $_ })
        }
    }

    $editor = New-Object System.Windows.Forms.Form
    Set-PADWindowIcon -Window $editor
    $editor.Text = if ($isEdit) { "Edit Flow List - $($CsvFileName)" } else { "Create Flow List" }
    $editor.ClientSize = New-Object System.Drawing.Size(1180, 460)
    $editor.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterParent
    $editor.MinimizeBox = $false

    $nameLabel = New-Object System.Windows.Forms.Label
    $nameLabel.Text = "List name:"
    $nameLabel.Location = New-Object System.Drawing.Point(15, 18)
    $nameLabel.Size = New-Object System.Drawing.Size(80, 20)

    $nameBox = New-Object System.Windows.Forms.TextBox
    $nameBox.Location = New-Object System.Drawing.Point(100, 15)
    $nameBox.Size = New-Object System.Drawing.Size(300, 24)

    $table = New-Object System.Windows.Forms.DataGridView
    $table.Location = New-Object System.Drawing.Point(15, 50)
    $table.Size = New-Object System.Drawing.Size(1150, 350)
    $table.Anchor = "Top, Bottom, Left, Right"

    $columns = @(
        @("Name", "Name", "DataGridViewTextBoxColumn", 160),
        @("Expires", "Expires (yyyy-MM-dd)", "DataGridViewTextBoxColumn", 130),
        @("Enabled", "Enabled", "DataGridViewCheckBoxColumn", 60),
        @("RunUrl", "RunUrl (paste from Power Automate)", "DataGridViewTextBoxColumn", 300),
        @("TimeoutMinutes", "Timeout (min)", "DataGridViewTextBoxColumn", 85),
        @("OnTimeout", "On timeout", "DataGridViewComboBoxColumn", 85)
    )
    foreach ($definition in $columns) {
        $column = New-Object "System.Windows.Forms.$($definition[2])"
        $column.Name = $definition[0]
        $column.HeaderText = $definition[1]
        $column.Width = $definition[3]
        if ($definition[0] -eq "OnTimeout") {
            [void]$column.Items.AddRange(@("", "Wait", "Kill"))
        }
        if ($definition[0] -eq "RunUrl") {
            # Takes all the remaining width, including when the window is resized
            $column.MinimumWidth = $definition[3]
            $column.AutoSizeMode = [System.Windows.Forms.DataGridViewAutoSizeColumnMode]::Fill
        }
        # Row order is run order, so header clicks must not re-sort
        $column.SortMode = [System.Windows.Forms.DataGridViewColumnSortMode]::NotSortable
        [void]$table.Columns.Add($column)
    }

    $table.Add_DefaultValuesNeeded({
        param($source, $eventData)
        $null = $source
        $eventData.Row.Cells["Enabled"].Value = $true
        $eventData.Row.Cells["Expires"].Value = "2099-12-31"
    })

    if ($isEdit) {
        $nameBox.Text = $CsvFileName -replace '\.csv$', ''
        $nameBox.ReadOnly = $true
        foreach ($item in $existingRows) {
            $index = $table.Rows.Add()
            $row = $table.Rows[$index]
            $row.Tag = $item
            $row.Cells["Name"].Value = $item.Name
            $row.Cells["Expires"].Value = $item.Expires
            $row.Cells["Enabled"].Value = ($item.Enabled -ne "0")
            $row.Cells["RunUrl"].Value = $item.RunUrl
            $row.Cells["TimeoutMinutes"].Value = $item.TimeoutMinutes
            $row.Cells["OnTimeout"].Value = switch ($item.OnTimeout) { "Wait" { "Wait" } "Kill" { "Kill" } default { "" } }
        }
    }
    else {
        # Start with one ready-to-fill row
        $first = $table.Rows.Add()
        $table.Rows[$first].Cells["Enabled"].Value = $true
        $table.Rows[$first].Cells["Expires"].Value = "2099-12-31"
    }

    $moveRow = {
        param([int]$Offset)
        [void]$table.EndEdit()
        $row = $table.CurrentRow
        if ($null -eq $row -or $row.IsNewRow) { return }
        $column = $table.CurrentCell.ColumnIndex
        $target = $row.Index + $Offset
        # The last grid line is the empty "new row", so it is not a valid target
        if ($target -lt 0 -or $target -ge ($table.Rows.Count - 1)) { return }
        $table.Rows.RemoveAt($row.Index)
        $table.Rows.Insert($target, $row)
        $table.CurrentCell = $table.Rows[$target].Cells[$column]
    }

    $upButton = New-Object System.Windows.Forms.Button
    $upButton.Text = "Move Up"
    $upButton.Location = New-Object System.Drawing.Point(260, 415)
    $upButton.Size = New-Object System.Drawing.Size(100, 32)
    $upButton.Anchor = "Bottom, Left"
    $upButton.Add_Click({ & $moveRow -1 })

    $downButton = New-Object System.Windows.Forms.Button
    $downButton.Text = "Move Down"
    $downButton.Location = New-Object System.Drawing.Point(370, 415)
    $downButton.Size = New-Object System.Drawing.Size(100, 32)
    $downButton.Anchor = "Bottom, Left"
    $downButton.Add_Click({ & $moveRow 1 })

    $removeButton = New-Object System.Windows.Forms.Button
    $removeButton.Text = "Remove Row"
    $removeButton.Location = New-Object System.Drawing.Point(480, 415)
    $removeButton.Size = New-Object System.Drawing.Size(100, 32)
    $removeButton.Anchor = "Bottom, Left"
    $removeButton.Add_Click({
        [void]$table.EndEdit()
        $row = $table.CurrentRow
        if ($null -eq $row -or $row.IsNewRow) { return }
        $table.Rows.RemoveAt($row.Index)
    })

    $saveButton = New-Object System.Windows.Forms.Button
    $saveButton.Text = "Save"
    $saveButton.Location = New-Object System.Drawing.Point(15, 415)
    $saveButton.Size = New-Object System.Drawing.Size(100, 32)
    $saveButton.Anchor = "Bottom, Left"

    $cancelButton = New-Object System.Windows.Forms.Button
    $cancelButton.Text = "Cancel"
    $cancelButton.Location = New-Object System.Drawing.Point(125, 415)
    $cancelButton.Size = New-Object System.Drawing.Size(100, 32)
    $cancelButton.Anchor = "Bottom, Left"
    $cancelButton.Add_Click({ $editor.Close() })

    $result = @{ FileName = $null }

    $saveButton.Add_Click({
        [void]$table.EndEdit()
        try {
            $listName = $nameBox.Text.Trim() -replace '\.csv$', ''
            if ($listName -notmatch '^[A-Za-z0-9 _.-]+$') {
                throw "List name: use letters, digits, spaces, dot, underscore or hyphen only."
            }

            $fileName = "$($listName).csv"
            $path = Join-Path $FlowsDir $fileName
            if (-not $isEdit -and (Test-Path -LiteralPath $path)) {
                throw "$fileName already exists. Choose another name, or use Edit on the existing file."
            }

            $records = @()
            $names = @()
            $line = 0
            foreach ($row in $table.Rows) {
                $line++
                if ($row.IsNewRow) { continue }

                $flowName = "$($row.Cells['Name'].Value)".Trim()
                $url = "$($row.Cells['RunUrl'].Value)".Trim()
                if (-not $flowName -and -not $url) { continue }

                if (-not $flowName) { throw "Row ${line}: Name is required." }
                if ($flowName -match '[\[\]|"]') { throw "Row ${line}: Name cannot contain [ ] | or a double quote." }
                if ($names -contains $flowName) { throw "Row ${line}: duplicate name '$flowName'." }
                if ($url -notlike "ms-powerautomate:*") { throw "Row ${line}: RunUrl must start with ms-powerautomate:" }

                $expires = "$($row.Cells['Expires'].Value)".Trim()
                if (-not $expires) { $expires = "2099-12-31" }
                $parsed = [datetime]::MinValue
                if (-not [datetime]::TryParse($expires, [ref]$parsed)) { throw "Row ${line}: Expires is not a date." }

                $timeout = "$($row.Cells['TimeoutMinutes'].Value)".Trim()
                if ($timeout -and $timeout -notmatch '^[1-9]\d*$') { throw "Row ${line}: Timeout must be a whole number of minutes, or blank." }

                $names += $flowName
                $record = [PSCustomObject][ordered]@{
                    Name           = $flowName
                    Expires        = $parsed.ToString("yyyy-MM-dd", [System.Globalization.CultureInfo]::InvariantCulture)
                    Enabled        = if ($row.Cells['Enabled'].Value -eq $false) { "0" } else { "1" }
                    RunUrl         = $url
                    TimeoutMinutes = $timeout
                    OnTimeout      = "$($row.Cells['OnTimeout'].Value)"
                }
                foreach ($extra in $extraColumns) {
                    $record | Add-Member -NotePropertyName $extra -NotePropertyValue "$($row.Tag.$extra)"
                }
                $records += $record
            }

            if ($isEdit) {
                # Schedules that name individual flows break if a flow is renamed or removed
                $broken = @(Get-PADSchedule -Path $SchedulePath | Where-Object {
                    $_.ConfigFile -eq $fileName -and @($_.Flows | Where-Object { $_ -and $names -notcontains $_ }).Count -gt 0
                })
                if ($broken.Count -gt 0) {
                    $question = "These schedules use a flow you renamed or removed: $($broken.Name -join ', ').`n`nSave anyway?"
                    if ([System.Windows.Forms.MessageBox]::Show($question, "Edit List", "YesNo", "Warning") -ne "Yes") { return }
                }
            }

            # Write to a temporary file first so a failed save cannot damage the list
            $tempPath = "$($path).tmp"

            if ($records.Count -gt 0) {
                $records | Export-Csv -LiteralPath $tempPath -NoTypeInformation -Encoding UTF8 -ErrorAction Stop
            }
            else {
                # Headers only: the file can be filled in later with Edit
                Set-Content -LiteralPath $tempPath -Value '"Name","Expires","Enabled","RunUrl","TimeoutMinutes","OnTimeout"' -Encoding UTF8 -ErrorAction Stop
            }

            Move-Item -LiteralPath $tempPath -Destination $path -Force -ErrorAction Stop

            $result.FileName = $fileName
            $editor.Close()
        }
        catch {
            [System.Windows.Forms.MessageBox]::Show($_.Exception.Message, $editor.Text, "OK", "Warning")
        }
    })

    $editor.Controls.AddRange(@($nameLabel, $nameBox, $table, $saveButton, $cancelButton, $upButton, $downButton, $removeButton))
    [void]$editor.ShowDialog()
    $editor.Dispose()

    return $result.FileName
}

function Show-SupportDialog {
    <#
    .SYNOPSIS
    Explains the support options before anything is opened.
    #>
    param([string]$Version)

    $support = New-Object System.Windows.Forms.Form
    Set-PADWindowIcon -Window $support
    $support.Text = "PAD Flow Runner Support"
    $support.ClientSize = New-Object System.Drawing.Size(500, 235)
    $support.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterParent
    $support.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::FixedDialog
    $support.MaximizeBox = $false
    $support.MinimizeBox = $false

    $message = New-Object System.Windows.Forms.Label
    $message.Location = New-Object System.Drawing.Point(20, 20)
    $message.Size = New-Object System.Drawing.Size(460, 145)
    $message.Text = @(
        "Support tickets are available to donors only. Donors receive basic support at no extra charge."
        ""
        "Consulting engagements are available for requests such as adding a feature, customizing the software or building strong, resilient PAD flows."
        ""
        "Alternatively, use the free GitHub Issues page, a great community tool for sharing issues and solutions."
    ) -join "`r`n"
    $support.Controls.Add($message)

    $emailButton = New-Object System.Windows.Forms.Button
    $emailButton.Text = "I am a donor"
    $emailButton.Location = New-Object System.Drawing.Point(20, 185)
    $emailButton.Size = New-Object System.Drawing.Size(145, 32)
    $emailButton.DialogResult = [System.Windows.Forms.DialogResult]::Yes

    $issueButton = New-Object System.Windows.Forms.Button
    $issueButton.Text = "GitHub Issue"
    $issueButton.Location = New-Object System.Drawing.Point(178, 185)
    $issueButton.Size = New-Object System.Drawing.Size(145, 32)
    $issueButton.DialogResult = [System.Windows.Forms.DialogResult]::No

    $donateChoice = New-Object System.Windows.Forms.Button
    $donateChoice.Text = "Donate"
    $donateChoice.Location = New-Object System.Drawing.Point(335, 185)
    $donateChoice.Size = New-Object System.Drawing.Size(145, 32)
    $donateChoice.BackColor = [System.Drawing.Color]::FromArgb(255, 196, 57)
    $donateChoice.DialogResult = [System.Windows.Forms.DialogResult]::OK

    $support.Controls.AddRange(@($emailButton, $issueButton, $donateChoice))
    $choice = $support.ShowDialog()
    $support.Dispose()

    if ($choice -eq [System.Windows.Forms.DialogResult]::Yes) {
        $body = @(
            "Hello PAD Flow Runner Support Team,"
            ""
            "I need assistance with PAD Flow Runner. Please find my details below:"
            ""
            "CONTACT INFORMATION:"
            "-------------------"
            "Name: $($env:USERNAME)"
            ""
            "ISSUE/QUESTION:"
            "--------------"
            "[Please describe your issue or question here]"
            ""
            ""
            "SYSTEM INFORMATION:"
            "------------------"
            "PAD Flow Runner Version: $($version)"
            "Windows: $([System.Environment]::OSVersion.VersionString)"
            "PowerShell: $($PSVersionTable.PSVersion)"
            "Date: $(Get-Date -Format 'G')"
            ""
            "Thank you for your support!"
            "Best regards,"
            "$($env:USERNAME)"
        ) -join "`r`n"

        $subject = "PAD Flow Runner Support Request ($($version))"
        $mailto = "mailto:$($SupportEmail)?subject=$([System.Uri]::EscapeDataString($subject))&body=$([System.Uri]::EscapeDataString($body))"
        try {
            Start-Process $mailto
        }
        catch {
            [void][System.Windows.Forms.MessageBox]::Show("No email program could be opened. Write to $($SupportEmail).", "Support")
        }
    }
    elseif ($choice -eq [System.Windows.Forms.DialogResult]::No) {
        # Issues are public: versions only, no user or computer name
        $details = @(
            "Describe the issue here."
            ""
            "PAD Flow Runner: $($Version)"
            "Windows: $([System.Environment]::OSVersion.VersionString)"
            "PowerShell: $($PSVersionTable.PSVersion)"
        ) -join "`n"
        try {
            Start-Process "$($IssuesUrl)?body=$([System.Uri]::EscapeDataString($details))"
        }
        catch {
            [void][System.Windows.Forms.MessageBox]::Show("No browser could be opened. Go to $($IssuesUrl).", "Support")
        }
    }
    elseif ($choice -eq [System.Windows.Forms.DialogResult]::OK) {
        try {
            Start-Process $DonateUrl
        }
        catch {
            [void][System.Windows.Forms.MessageBox]::Show("No browser could be opened. Go to $($DonateUrl).", "Support")
        }
    }
}

function ConvertTo-PADInlineHtml {
    param([string]$Text)

    $html = [System.Net.WebUtility]::HtmlEncode($Text)
    $html = $html -replace '`([^`]+)`', '<code>$1</code>'
    $html = $html -replace '\*\*([^*]+)\*\*', '<strong>$1</strong>'
    $html = $html -replace '!\[([^\]]*)\]\(([^)]+)\)', '<img alt="$1" src="$2">'
    $html = $html -replace '\[([^\]]+)\]\(([^)]+)\)', '<a href="$2">$1</a>'
    return $html
}

function ConvertTo-PADHelpPage {
    <#
    .SYNOPSIS
    Turns the Markdown used by the project documents into a formatted HTML page.
    Covers headings, tables, lists, code blocks, links, images, bold and inline code.
    #>
    param([string]$MarkdownPath)

    $lines = @(Get-Content -LiteralPath $MarkdownPath -Encoding UTF8)
    $body = New-Object System.Text.StringBuilder
    $open = ""       # block currently open: table, ul, ol or pre

    foreach ($line in $lines) {
        if ($line -match '^```') {
            if ($open -eq "pre") { [void]$body.AppendLine("</pre>"); $open = "" }
            else {
                if ($open) { [void]$body.AppendLine("</$($open)>") }
                [void]$body.AppendLine("<pre>"); $open = "pre"
            }
            continue
        }
        if ($open -eq "pre") { [void]$body.AppendLine([System.Net.WebUtility]::HtmlEncode($line)); continue }
        if ($line -match '^\s*<!--.*-->\s*$') { continue }

        $kind = ""
        if ($line -match '^\|') { $kind = "table" }
        elseif ($line -match '^- ') { $kind = "ul" }
        elseif ($line -match '^\d+\. ') { $kind = "ol" }

        if ($open -and $open -ne $kind) { [void]$body.AppendLine("</$($open)>"); $open = "" }

        if ($kind -eq "table") {
            if ($line -match '^\|[\s:|-]+\|\s*$') { continue }    # header separator row
            $tag = "td"
            if (-not $open) { [void]$body.AppendLine("<table>"); $open = "table"; $tag = "th" }
            $cells = $line.Trim().Trim('|') -split '\|' | ForEach-Object { "<$($tag)>$(ConvertTo-PADInlineHtml -Text $_.Trim())</$($tag)>" }
            [void]$body.AppendLine("<tr>$($cells -join '')</tr>")
        }
        elseif ($kind) {
            $null = $line -match '^(-|(\d+)\.) (.*)$'
            $number = $Matches[2]
            $item = $Matches[3]
            if (-not $open) {
                # A numbered list interrupted by a picture carries on from its own number
                $start = if ($number) { " start=`"$($number)`"" } else { "" }
                [void]$body.AppendLine("<$($kind)$($start)>"); $open = $kind
            }
            [void]$body.AppendLine("<li>$(ConvertTo-PADInlineHtml -Text $item)</li>")
        }
        elseif ($line -match '^(#{1,4}) (.*)$') {
            $level = $Matches[1].Length
            [void]$body.AppendLine("<h$($level)>$(ConvertTo-PADInlineHtml -Text $Matches[2])</h$($level)>")
        }
        elseif ($line.Trim()) {
            [void]$body.AppendLine("<p>$(ConvertTo-PADInlineHtml -Text $line)</p>")
        }
    }
    if ($open) { [void]$body.AppendLine("</$($open)>") }

    $folder = ([System.Uri](Split-Path -Parent $MarkdownPath)).AbsoluteUri
    return @"
<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<base href="$($folder)/">
<title>PAD Flow Runner - User Guide</title>
<style>
body { font-family: "Segoe UI", sans-serif; max-width: 860px; margin: 30px auto; padding: 0 20px; line-height: 1.55; color: #1f2328; }
h1, h2 { border-bottom: 1px solid #d0d7de; padding-bottom: 4px; }
table { border-collapse: collapse; margin: 12px 0; }
th, td { border: 1px solid #d0d7de; padding: 6px 12px; text-align: left; vertical-align: top; }
th { background: #f6f8fa; }
code, pre { font-family: Consolas, monospace; background: #f6f8fa; }
code { padding: 1px 4px; }
pre { padding: 12px; overflow-x: auto; }
img { max-width: 100%; }
</style>
</head>
<body>
$($body.ToString())
</body>
</html>
"@
}

function Show-LogRetentionDialog {
    <#
    .SYNOPSIS
    Sets how many days run logs are kept, and applies it immediately.
    #>

    $window = New-Object System.Windows.Forms.Form
    Set-PADWindowIcon -Window $window
    $window.Text = "Log Retention"
    $window.ClientSize = New-Object System.Drawing.Size(360, 145)
    $window.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterParent
    $window.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::FixedDialog
    $window.MaximizeBox = $false
    $window.MinimizeBox = $false

    $daysLabel = New-Object System.Windows.Forms.Label
    $daysLabel.Text = "Flow log retention in days:"
    $daysLabel.Location = New-Object System.Drawing.Point(20, 22)
    $daysLabel.Size = New-Object System.Drawing.Size(190, 20)

    $daysBox = New-Object System.Windows.Forms.NumericUpDown
    $daysBox.Location = New-Object System.Drawing.Point(215, 20)
    $daysBox.Size = New-Object System.Drawing.Size(90, 24)
    $daysBox.Maximum = 3650
    $daysBox.Value = [Math]::Min(3650, (Get-PADLogRetention -LogsDir $LogsDir))

    $note = New-Object System.Windows.Forms.Label
    $note.Text = "Older logs will be deleted. 0 keeps all logs."
    $note.Location = New-Object System.Drawing.Point(20, 55)
    $note.Size = New-Object System.Drawing.Size(320, 20)

    $okButton = New-Object System.Windows.Forms.Button
    $okButton.Text = "Save"
    $okButton.Location = New-Object System.Drawing.Point(135, 95)
    $okButton.Size = New-Object System.Drawing.Size(100, 32)
    $okButton.DialogResult = [System.Windows.Forms.DialogResult]::OK

    $cancelChoice = New-Object System.Windows.Forms.Button
    $cancelChoice.Text = "Cancel"
    $cancelChoice.Location = New-Object System.Drawing.Point(245, 95)
    $cancelChoice.Size = New-Object System.Drawing.Size(100, 32)
    $cancelChoice.DialogResult = [System.Windows.Forms.DialogResult]::Cancel

    $window.Controls.AddRange(@($daysLabel, $daysBox, $note, $okButton, $cancelChoice))
    $window.AcceptButton = $okButton
    $window.CancelButton = $cancelChoice
    $choice = $window.ShowDialog()
    $days = [int]$daysBox.Value
    $window.Dispose()

    if ($choice -ne [System.Windows.Forms.DialogResult]::OK) { return }

    $old = @(Get-PADOldLog -LogsDir $LogsDir -Days $days)
    if ($old.Count -gt 0) {
        $question = "$($old.Count) log file(s) are older than $($days) day(s) and will be permanently deleted. Continue?"
        if ([System.Windows.Forms.MessageBox]::Show($question, "Log Retention", "OKCancel", "Warning", "Button2") -ne "OK") { return }
    }

    try {
        Set-PADLogRetention -LogsDir $LogsDir -Days $days
        $null = Remove-PADOldLog -LogsDir $LogsDir -Days $days
    }
    catch {
        [void][System.Windows.Forms.MessageBox]::Show("Could not save: $($_.Exception.Message)", "Log Retention", "OK", "Error")
    }
}

function Show-FlowRunnerGui {
    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing

    $form = New-Object System.Windows.Forms.Form
    Set-PADWindowIcon -Window $form
    $form.Text = "PAD Flow Runner v1.3.10"
    $form.Size = New-Object System.Drawing.Size(780, 660)
    $form.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterScreen
    $form.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::FixedSingle
    $form.MaximizeBox = $false
    $form.MinimizeBox = $false

    $fileLabel = New-Object System.Windows.Forms.Label
    $fileLabel.Text = "Flows List:"
    $fileLabel.Location = New-Object System.Drawing.Point(20, 20)
    $fileLabel.Size = New-Object System.Drawing.Size(100, 20)
    $form.Controls.Add($fileLabel)

    $csvList = New-Object System.Windows.Forms.ListBox
    $csvList.Location = New-Object System.Drawing.Point(20, 45)
    $csvList.Size = New-Object System.Drawing.Size(270, 180)
    $csvList.SelectionMode = [System.Windows.Forms.SelectionMode]::One

    $csvFiles = Get-AvailableFlowCsvFile
    foreach ($CsvFile in $csvFiles) {
        $csvList.Items.Add([System.IO.Path]::GetFileName($CsvFile)) | Out-Null
    }

    if ($csvList.Items.Count -gt 0) {
        $csvList.SelectedIndex = 0
    }

    $form.Controls.Add($csvList)

    $editButton = New-Object System.Windows.Forms.Button
    $editButton.Text = "Edit"
    $editButton.Location = New-Object System.Drawing.Point(20, 230)
    $editButton.Size = New-Object System.Drawing.Size(78, 32)
    $editButton.Add_Click({
        if ($null -eq $csvList.SelectedItem) {
            [System.Windows.Forms.MessageBox]::Show("Please choose a CSV file first.", "No file selected", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning)
            return
        }

        $selectedCsv = Join-Path $ScriptDir "Flows\$($csvList.SelectedItem)"
        if (-not (Test-Path -LiteralPath $selectedCsv)) {
            [System.Windows.Forms.MessageBox]::Show("The selected CSV file could not be found.", "File not found", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Error)
            return
        }

        if (Show-NewListDialog -CsvFileName ([string]$csvList.SelectedItem)) {
            $updateFlowList.Invoke()
        }
    })
    $form.Controls.Add($editButton)

    $modeLabel = New-Object System.Windows.Forms.Label
    $modeLabel.Text = "Run Mode:"
    $modeLabel.Location = New-Object System.Drawing.Point(320, 20)
    $modeLabel.Size = New-Object System.Drawing.Size(120, 20)
    $form.Controls.Add($modeLabel)

    $modeGroup = New-Object System.Windows.Forms.GroupBox
    $modeGroup.Location = New-Object System.Drawing.Point(320, 45)
    $modeGroup.Size = New-Object System.Drawing.Size(420, 120)
    $modeGroup.Text = "Select the list flows run mode"
    $form.Controls.Add($modeGroup)

    $rbActive = New-Object System.Windows.Forms.RadioButton
    $rbActive.Text = "Active Flows Only"
    $rbActive.Location = New-Object System.Drawing.Point(15, 25)
    $rbActive.Size = New-Object System.Drawing.Size(180, 25)
    $rbActive.Checked = $true
    $modeGroup.Controls.Add($rbActive)

    $rbAll = New-Object System.Windows.Forms.RadioButton
    $rbAll.Text = "All Flows"
    $rbAll.Location = New-Object System.Drawing.Point(15, 55)
    $rbAll.Size = New-Object System.Drawing.Size(180, 25)
    $modeGroup.Controls.Add($rbAll)

    $rbSpecific = New-Object System.Windows.Forms.RadioButton
    $rbSpecific.Text = "Specific Flow(s)"
    $rbSpecific.Location = New-Object System.Drawing.Point(15, 85)
    $rbSpecific.Size = New-Object System.Drawing.Size(180, 25)
    $modeGroup.Controls.Add($rbSpecific)

    $flowLabel = New-Object System.Windows.Forms.Label
    $flowLabel.Text = "List Flows:"
    $flowLabel.Location = New-Object System.Drawing.Point(320, 185)
    $flowLabel.Size = New-Object System.Drawing.Size(420, 20)
    $flowLabel.AutoEllipsis = $true
    $flowLabel.UseMnemonic = $false
    $form.Controls.Add($flowLabel)

    $flowList = New-Object System.Windows.Forms.ListBox
    $flowList.Location = New-Object System.Drawing.Point(320, 210)
    $flowList.Size = New-Object System.Drawing.Size(420, 220)
    $flowList.SelectionMode = [System.Windows.Forms.SelectionMode]::MultiExtended
    $flowList.ScrollAlwaysVisible = $true
    $flowList.HorizontalScrollbar = $true
    $flowList.IntegralHeight = $false
    $flowList.Enabled = $true
    $form.Controls.Add($flowList)

    $updateFlowList = {
        $selectedFileName = $csvList.SelectedItem
        if ([string]::IsNullOrWhiteSpace($selectedFileName)) {
            $flowLabel.Text = "List Flows:"
            $flowList.Items.Clear()
            return
        }

        $flowLabel.Text = "List $([System.IO.Path]::GetFileNameWithoutExtension($selectedFileName)) Flows:"
        $selectedCsvPath = Join-Path $ScriptDir "Flows\$selectedFileName"
        $rows = Get-SelectedFlowRow -CsvPath $selectedCsvPath
        $flowList.Items.Clear()

        foreach ($Row in $rows) {
            $status = Get-FlowStatusLabel -Flow $Row
            $displayText = "{0} [{1}]" -f $Row.Name, $status
            $flowList.Items.Add($displayText) | Out-Null
        }

        $flowList.Enabled = $true
        $flowList.ClearSelected()
        if ($rbSpecific.Checked -and $flowList.Items.Count -gt 0) {
            $flowList.SelectedIndex = 0
        }
    }

    $csvList.Add_SelectedIndexChanged($updateFlowList)
    $rbSpecific.Add_CheckedChanged({
        $flowList.Enabled = $true
        $updateFlowList.Invoke()
    })

    $refreshButton = New-Object System.Windows.Forms.Button
    $refreshButton.Text = "Refresh"
    $refreshButton.Location = New-Object System.Drawing.Point(106, 230)
    $refreshButton.Size = New-Object System.Drawing.Size(78, 32)
    $refreshButton.Add_Click({
        $selectedFileName = [string]$csvList.SelectedItem

        $csvList.BeginUpdate()
        $csvList.Items.Clear()
        $csvFiles = Get-AvailableFlowCsvFile
        foreach ($CsvFile in $csvFiles) {
            $csvList.Items.Add([System.IO.Path]::GetFileName($CsvFile)) | Out-Null
        }
        $csvList.EndUpdate()

        $selectedIndex = -1
        if (-not [string]::IsNullOrWhiteSpace($selectedFileName)) {
            $selectedIndex = $csvList.Items.IndexOf($selectedFileName)
        }

        if ($csvList.Items.Count -gt 0) {
            $csvList.SelectedIndex = if ($selectedIndex -ge 0) { $selectedIndex } else { 0 }
        }
        else {
            $csvList.SelectedIndex = -1
        }

        $updateFlowList.Invoke()
    })
    $form.Controls.Add($refreshButton)

    $deleteButton = New-Object System.Windows.Forms.Button
    $deleteButton.Text = "Delete"
    $deleteButton.Location = New-Object System.Drawing.Point(192, 230)
    $deleteButton.Size = New-Object System.Drawing.Size(78, 32)
    $deleteButton.Add_Click({
        if ($null -eq $csvList.SelectedItem) {
            [void][System.Windows.Forms.MessageBox]::Show("Please choose a CSV file first.", "No file selected", "OK", "Warning")
            return
        }

        $listName = [string]$csvList.SelectedItem
        $message = "Delete $($listName)`n`nAre you sure?"

        # A schedule pointing at a deleted list would fail at its next run, so name them
        $used = @(Get-PADSchedule -Path $SchedulePath | Where-Object { $_.ConfigFile -eq $listName })
        if ($used.Count -gt 0) {
            $message += "`n`nThese schedules use this list and will stop working: $($used.Name -join ', ')"
        }

        # Cancel is the default button
        $answer = [System.Windows.Forms.MessageBox]::Show($message, "Delete list", "OKCancel", "Warning", "Button2")
        if ($answer -ne "OK") { return }

        try {
            Add-Type -AssemblyName Microsoft.VisualBasic
            [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteFile((Join-Path $FlowsDir $listName), "OnlyErrorDialogs", "SendToRecycleBin")
            $refreshButton.PerformClick()
        }
        catch {
            [void][System.Windows.Forms.MessageBox]::Show("Could not delete $($listName): $($_.Exception.Message)", "Delete failed", "OK", "Error")
        }
    })
    $form.Controls.Add($deleteButton)

    $supportButton = New-Object System.Windows.Forms.Button
    $supportButton.Text = "Support"
    $supportButton.Location = New-Object System.Drawing.Point(620, 8)
    $supportButton.Size = New-Object System.Drawing.Size(80, 26)
    $supportButton.Add_Click({
        Show-SupportDialog -Version (($form.Text -split ' ')[-1])
    })
    $form.Controls.Add($supportButton)

    $helpButton = New-Object System.Windows.Forms.Button
    $helpButton.Text = "?"
    $helpButton.Location = New-Object System.Drawing.Point(708, 8)
    $helpButton.Size = New-Object System.Drawing.Size(32, 26)
    $helpButton.Add_Click({
        $guidePath = Join-Path $ScriptDir "Doc\User-Guide.md"
        if (Test-Path -LiteralPath $guidePath) {
            try {
                $pagePath = Join-Path $env:TEMP "PAD-User-Guide.html"
                Set-Content -LiteralPath $pagePath -Value (ConvertTo-PADHelpPage -MarkdownPath $guidePath) -Encoding UTF8 -ErrorAction Stop
                Start-Process -FilePath $pagePath -ErrorAction Stop
            }
            catch {
                # No browser or no write access: the plain text is better than nothing
                Start-Process -FilePath "notepad.exe" -ArgumentList "`"$($guidePath)`""
            }
        }
        else {
            [void][System.Windows.Forms.MessageBox]::Show("User guide not found: $($guidePath)", "Help")
        }
    })
    $form.Controls.Add($helpButton)

    $runButton = New-Object System.Windows.Forms.Button
    $runButton.Text = "Run Selected"
    $runButton.Location = New-Object System.Drawing.Point(320, 460)
    $runButton.Size = New-Object System.Drawing.Size(120, 32)
    $runButton.Add_Click({
        if ($null -eq $csvList.SelectedItem) {
            [System.Windows.Forms.MessageBox]::Show("Please choose a CSV file first.", "No file selected", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning)
            return
        }

        $selectedCsv = Join-Path $ScriptDir "Flows\$($csvList.SelectedItem)"
        $rows = Get-SelectedFlowRow -CsvPath $selectedCsv
        if ($rows.Count -eq 0) {
            [System.Windows.Forms.MessageBox]::Show("The selected CSV file contains no flows.", "No flow data", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning)
            return
        }

        $mode = if ($rbActive.Checked) { 'Active' } elseif ($rbAll.Checked) { 'All' } else { 'Specific' }
        $selectedFlowNames = @()
        if ($mode -eq 'Specific') {
            foreach ($selectedItem in $flowList.SelectedItems) {
                $selectedName = $selectedItem.ToString().Split('[')[0].TrimEnd()
                if (-not [string]::IsNullOrWhiteSpace($selectedName)) {
                    $selectedFlowNames += $selectedName
                }
            }
        }

        if ($mode -eq 'Specific' -and $selectedFlowNames.Count -eq 0) {
            [System.Windows.Forms.MessageBox]::Show("Please select at least one flow from the list.", "No flow selected", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning)
            return
        }

        # Send the command to the engine in a child process so the window stays usable
        $arguments = '-NoProfile -ExecutionPolicy Bypass -File "{0}" -ConfigPath "{1}" -Trigger Gui -TimeoutMinutes {2} -FixedWaitSeconds {3}' -f $RunnerPath, $selectedCsv, $TimeoutMinutes, $FixedWaitSeconds
        if ($mode -eq 'Specific') {
            $arguments += ' -FlowName "{0}"' -f ($selectedFlowNames -join '|')
        }

        $state.Process = Start-Process -FilePath "powershell.exe" -ArgumentList $arguments -NoNewWindow -PassThru
        $null = $state.Process.Handle
        $runButton.Enabled = $false
        $statusLabel.Text = "Running (started $(Get-Date -Format 'HH:mm:ss')) - progress in the console and Logs folder"
        $timer.Start()
    })
    $form.Controls.Add($runButton)

    $state = @{ Process = $null }
    $statusLabel = New-Object System.Windows.Forms.Label
    $statusLabel.Text = "Idle"
    $statusLabel.Location = New-Object System.Drawing.Point(20, 515)
    $statusLabel.Size = New-Object System.Drawing.Size(720, 40)
    $form.Controls.Add($statusLabel)

    $timer = New-Object System.Windows.Forms.Timer
    $timer.Interval = 2000
    $timer.Add_Tick({
        if ($state.Process -and $state.Process.HasExited) {
            $timer.Stop()
            $meaning = switch ($state.Process.ExitCode) {
                0 { "OK" }
                1 { "errors" }
                2 { "timeouts" }
                3 { "launch failures" }
                4 { "busy - not run" }
                default { "code $($state.Process.ExitCode)" }
            }
            $statusLabel.Text = "Finished $(Get-Date -Format 'HH:mm:ss'): $meaning"
            $state.Process = $null
            $runButton.Enabled = $true
        }
    })

    $scheduleButton = New-Object System.Windows.Forms.Button
    $scheduleButton.Text = "Schedule Flow(s)..."
    $scheduleButton.Location = New-Object System.Drawing.Point(600, 460)
    $scheduleButton.Size = New-Object System.Drawing.Size(140, 32)
    $scheduleButton.Add_Click({
        if ($null -eq $csvList.SelectedItem) { return }
        $names = @()
        foreach ($selectedItem in $flowList.SelectedItems) {
            $names += $selectedItem.ToString().Split('[')[0].TrimEnd()
        }
        if ($names.Count -eq 0) {
            [System.Windows.Forms.MessageBox]::Show("Highlight one or more flows first. To schedule the whole file, use Schedule Entire List.", "Schedule", "OK", "Warning")
            return
        }
        $label = "$($csvList.SelectedItem), $($names.Count) flow(s)"
        Show-ScheduleDialog -CsvFileName ([string]$csvList.SelectedItem) -SelectedFlows $names -SelectionLabel $label
    })
    $form.Controls.Add($scheduleButton)

    # An empty flow list means: every active flow in the CSV at the time of the run
    $scheduleListButton = New-Object System.Windows.Forms.Button
    $scheduleListButton.Text = "Schedule Entire List..."
    $scheduleListButton.Location = New-Object System.Drawing.Point(20, 270)
    $scheduleListButton.Size = New-Object System.Drawing.Size(250, 32)
    $scheduleListButton.Add_Click({
        if ($null -eq $csvList.SelectedItem) {
            [System.Windows.Forms.MessageBox]::Show("Please choose a CSV file first.", "Schedule", "OK", "Warning")
            return
        }
        $label = "$($csvList.SelectedItem), entire list"
        Show-ScheduleDialog -CsvFileName ([string]$csvList.SelectedItem) -SelectedFlows @() -SelectionLabel $label
    })
    $form.Controls.Add($scheduleListButton)

    $manageButton = New-Object System.Windows.Forms.Button
    $manageButton.Text = "Manage Schedules..."
    $manageButton.Location = New-Object System.Drawing.Point(20, 310)
    $manageButton.Size = New-Object System.Drawing.Size(250, 32)
    $manageButton.Add_Click({ Show-ScheduleDialog })
    $form.Controls.Add($manageButton)

    $createButton = New-Object System.Windows.Forms.Button
    $createButton.Text = "Create List..."
    $createButton.Location = New-Object System.Drawing.Point(20, 350)
    $createButton.Size = New-Object System.Drawing.Size(250, 32)
    $createButton.Add_Click({
        $newFile = Show-NewListDialog
        if ($newFile) {
            $refreshButton.PerformClick()
            $csvList.SelectedItem = $newFile
        }
    })
    $form.Controls.Add($createButton)

    $logsButton = New-Object System.Windows.Forms.Button
    $logsButton.Text = "Open Logs"
    $logsButton.Location = New-Object System.Drawing.Point(20, 460)
    $logsButton.Size = New-Object System.Drawing.Size(120, 32)
    $logsButton.Add_Click({ Start-Process -FilePath $LogsDir })
    $form.Controls.Add($logsButton)

    $retentionButton = New-Object System.Windows.Forms.Button
    $retentionButton.Text = "Log Retention..."
    $retentionButton.Location = New-Object System.Drawing.Point(150, 460)
    $retentionButton.Size = New-Object System.Drawing.Size(120, 32)
    $retentionButton.Add_Click({ Show-LogRetentionDialog })
    $form.Controls.Add($retentionButton)

    $closeButton = New-Object System.Windows.Forms.Button
    $closeButton.Text = "Close"
    $closeButton.Location = New-Object System.Drawing.Point(600, 570)
    $closeButton.Size = New-Object System.Drawing.Size(140, 30)
    $closeButton.Add_Click({ $form.Close() })
    $form.Controls.Add($closeButton)

    # Footer: copyright and donate button
    $copyrightLabel = New-Object System.Windows.Forms.Label
    $copyrightLabel.Text = "Copyright 2026 Philippe Addelia"
    $copyrightLabel.Location = New-Object System.Drawing.Point(20, 578)
    $copyrightLabel.AutoSize = $true
    $form.Controls.Add($copyrightLabel)

    $donateButton = New-Object System.Windows.Forms.Button
    $donateButton.Text = "Donate"
    $donateButton.Location = New-Object System.Drawing.Point(230, 570)
    $donateButton.Size = New-Object System.Drawing.Size(100, 30)
    $donateButton.BackColor = [System.Drawing.Color]::FromArgb(255, 196, 57)
    $donateButton.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $donateButton.Add_Click({
        if ($DonateUrl -like "https://*") {
            Start-Process -FilePath $DonateUrl
        }
        else {
            [void][System.Windows.Forms.MessageBox]::Show("Donate link is not set. Add it to `$DonateUrl at the top of Run-PADFlows-Interactive.ps1.", "Donate")
        }
    })
    $form.Controls.Add($donateButton)

    $licenseButton = New-Object System.Windows.Forms.Button
    $licenseButton.Text = "License"
    $licenseButton.Location = New-Object System.Drawing.Point(340, 570)
    $licenseButton.Size = New-Object System.Drawing.Size(100, 30)
    $licenseButton.Add_Click({
        $licensePath = Join-Path $ScriptDir "LICENSE"
        if (Test-Path -LiteralPath $licensePath) {
            # LICENSE has no file extension, so open it with Notepad explicitly
            Start-Process -FilePath "notepad.exe" -ArgumentList "`"$($licensePath)`""
        }
        else {
            [void][System.Windows.Forms.MessageBox]::Show("LICENSE file not found in $($ScriptDir).", "License")
        }
    })
    $form.Controls.Add($licenseButton)

    if ($csvList.Items.Count -gt 0) {
        $updateFlowList.Invoke()
    }

    $form.ShowDialog() | Out-Null
    $timer.Dispose()
}

function Show-FlowMenu {
    <#
    .SYNOPSIS
    Displays an interactive menu of all flows from CSV with status indicators.
    Returns the selected flow object or $null if user exits.
    #>
    param(
        [array]$Flows
    )

    while ($true) {
        Write-Host ""
        Write-Host "========================================" -ForegroundColor Cyan
        Write-Host "  PAD Flow Selection Menu" -ForegroundColor Cyan
        Write-Host "========================================" -ForegroundColor Cyan
        Write-Host ""

        $index = 1
        foreach ($Flow in $Flows) {
            $ExpirationDate = [DateTime]::Parse($Flow.Expires)
            $IsExpired = $Today -gt $ExpirationDate
            $IsDisabled = $Flow.Enabled -eq "0"

            # Build status label and color
            if ($IsDisabled) {
                $Status = "[DISABLED]"
                $Color = "DarkGray"
            }
            elseif ($IsExpired) {
                $Status = "[EXPIRED $($Flow.Expires)]"
                $Color = "Yellow"
            }
            else {
                $Status = "[OK - expires $($Flow.Expires)]"
                $Color = "Green"
            }

            # Format: number, name, status
            $Label = "{0,3}. {1}" -f $index, $Flow.Name
            Write-Host "${Label} " -ForegroundColor White -NoNewline
            Write-Host $Status -ForegroundColor $Color

            $index++
        }

        Write-Host ""
        Write-Host "----------------------------------------" -ForegroundColor Cyan
        Write-Host "  Enter flow number to run, or 0 to exit" -ForegroundColor Cyan
        Write-Host "----------------------------------------" -ForegroundColor Cyan

        $Choice = Read-Host "Selection"

        # Validate input
        if ($Choice -notmatch '^\d+$') {
            Write-Host "Invalid input. Please enter a number." -ForegroundColor Red
            continue
        }

        $ChoiceInt = [int]$Choice

        # Exit
        if ($ChoiceInt -eq 0) {
            Write-Host "Exiting." -ForegroundColor Gray
            return $null
        }

        # Out of range
        if ($ChoiceInt -lt 1 -or $ChoiceInt -gt $Flows.Count) {
            Write-Host "Invalid selection. Choose between 1 and $($Flows.Count)." -ForegroundColor Red
            continue
        }

        # Return selected flow (array is 0-based)
        $SelectedFlow = $Flows[$ChoiceInt - 1]

        # Warn if disabled or expired but still allow
        $ExpirationDate = [DateTime]::Parse($SelectedFlow.Expires)
        $IsExpired = $Today -gt $ExpirationDate
        $IsDisabled = $SelectedFlow.Enabled -eq "0"

        if ($IsDisabled) {
            Write-Host ""
            Write-Host "Warning: '$($SelectedFlow.Name)' is DISABLED." -ForegroundColor Yellow
            $Confirm = Read-Host "Run anyway? (y/n)"
            if ($Confirm -ne 'y') { continue }
        }

        if ($IsExpired) {
            Write-Host ""
            Write-Host "Warning: '$($SelectedFlow.Name)' EXPIRED on $($SelectedFlow.Expires)." -ForegroundColor Yellow
            $Confirm = Read-Host "Run anyway? (y/n)"
            if ($Confirm -ne 'y') { continue }
        }

        return $SelectedFlow
    }
}

function Invoke-SingleFlow {
    <#
    .SYNOPSIS
    Runs a single selected flow with full logging and completion monitoring.
    #>
    param(
        [Parameter(Mandatory)]
        $Flow
    )

    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $RunnerPath -ConfigPath $ConfigPath -FlowName $Flow.Name `
        -IncludeInactive -TimeoutMinutes $TimeoutMinutes -FixedWaitSeconds $FixedWaitSeconds
}

# ============================================
# MAIN SCRIPT
# ============================================

Write-PADLog "========================================"
Write-PADLog "PAD Flow Runner - Started"
Write-PADLog "Script: ${ScriptDir}"
Write-PADLog "Config: ${ConfigPath}"
Write-PADLog "Timeout: ${TimeoutMinutes} minutes per flow"
Write-PADLog "Robot Process: ${RobotProcessName}"
Write-PADLog "Mode: $(if ($SelectFlow) { 'Interactive Selection' } elseif ($UseGui) { 'GUI Selection' } else { 'Run All' })"
if ($FixedWaitSeconds -gt 0) {
    Write-PADLog "Fixed Wait: ${FixedWaitSeconds} seconds (process detection disabled)"
}
Write-PADLog "========================================"

# Verify PAD executable exists
if (-not (Test-Path $PADExe)) {
    Write-PADLog "ERROR: PAD.Console.Host.exe not found at: ${PADExe}" -Color Red
    exit 1
}

if ($UseGui -or (-not $SelectFlow -and -not $PSBoundParameters.ContainsKey('ConfigPath'))) {
    Show-FlowRunnerGui
    exit 0
}

# Verify config file exists
if (-not (Test-Path $ConfigPath)) {
    Write-PADLog "ERROR: Config file not found: ${ConfigPath}" -Color Red
    exit 1
}

# Import flows from CSV
$Flows = Import-Csv -Path $ConfigPath

# ============================================
# INTERACTIVE SELECTION MODE
# ============================================
if ($SelectFlow) {
    $SelectedFlow = Show-FlowMenu -Flows $Flows

    if ($SelectedFlow) {
        Invoke-SingleFlow -Flow $SelectedFlow
    }

    exit 0
}

# ============================================
# RUN ALL MODE (sent to the engine through Run-PADFlows.ps1)
# ============================================

& powershell.exe -NoProfile -ExecutionPolicy Bypass -File $RunnerPath -ConfigPath $ConfigPath `
    -TimeoutMinutes $TimeoutMinutes -FixedWaitSeconds $FixedWaitSeconds
exit $LASTEXITCODE
