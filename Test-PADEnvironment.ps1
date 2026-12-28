<#
Script            : PAD Environment Check
FileName          : Test-PADEnvironment.ps1
Author            : Philippe Addelia
Created           : 2026-12-27 16:33 EST
Modified          : 2026-12-27 16:48 EST
Preferred Location: Scripts\PAD (project root)
Version           : 1.3.2
Purpose           : Checks that this computer can run PAD Flow Runner: Windows, PowerShell,
                    Power Automate for desktop, the robot (PAD.RobotV2) and the project files.
                    Changes nothing apart from a temporary write test in the project folder.
                    Exit code 0 = no failures, 1 = at least one failure.
#>

[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingWriteHost', '', Justification = 'Console output with colour is intended')]
param()

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$PADFolder = "C:\Program Files (x86)\Power Automate Desktop"
$PADExe = "$($PADFolder)\PAD.Console.Host.exe"
$Results = New-Object System.Collections.Generic.List[object]

function Add-Check {
    param([string]$Check, [string]$Result, [string]$Detail)
    $Results.Add([PSCustomObject]@{ Result = $Result; Check = $Check; Detail = $Detail })
}

# Windows
$IsWindowsHost = ($env:OS -eq "Windows_NT")
if ($IsWindowsHost) {
    Add-Check -Check "Windows" -Result "PASS" -Detail ([System.Environment]::OSVersion.VersionString)
}
else {
    Add-Check -Check "Windows" -Result "FAIL" -Detail "PAD Flow Runner runs on Windows only."
}

# PowerShell
$Version = $PSVersionTable.PSVersion
if (($Version.Major -gt 5) -or ($Version.Major -eq 5 -and $Version.Minor -ge 1)) {
    Add-Check -Check "PowerShell 5.1 or later" -Result "PASS" -Detail "Version $($Version)"
}
else {
    Add-Check -Check "PowerShell 5.1 or later" -Result "FAIL" -Detail "Version $($Version). Install Windows Management Framework 5.1."
}

# Power Automate for desktop (MSI installation)
if (Test-Path -LiteralPath $PADExe) {
    Add-Check -Check "Power Automate for desktop" -Result "PASS" -Detail $PADExe
}
else {
    $Store = $null
    try { $Store = Get-AppxPackage -Name "Microsoft.PowerAutomateDesktop" -ErrorAction Stop } catch { $Store = $null }
    if ($Store) {
        Add-Check -Check "Power Automate for desktop" -Result "FAIL" -Detail "Microsoft Store version found. These scripts need the MSI installer version."
    }
    else {
        Add-Check -Check "Power Automate for desktop" -Result "FAIL" -Detail "Not found: $($PADExe). Install it with the MSI installer."
    }
}

# Robot
$Robot = $null
if (Test-Path -LiteralPath $PADFolder) {
    $Robot = Get-ChildItem -LiteralPath $PADFolder -Filter "PAD.RobotV2.exe" -Recurse -ErrorAction SilentlyContinue |
        Select-Object -First 1
}
if ($Robot) {
    Add-Check -Check "Robot (PAD.RobotV2)" -Result "PASS" -Detail $Robot.FullName
}
else {
    Add-Check -Check "Robot (PAD.RobotV2)" -Result "FAIL" -Detail "PAD.RobotV2.exe not found. Repair or reinstall Power Automate for desktop."
}

# Run URL handler
if ($IsWindowsHost -and (Test-Path -LiteralPath "Registry::HKEY_CLASSES_ROOT\ms-powerautomate")) {
    Add-Check -Check "ms-powerautomate run URLs" -Result "PASS" -Detail "Protocol is registered."
}
else {
    Add-Check -Check "ms-powerautomate run URLs" -Result "WARN" -Detail "Protocol registration not found."
}

# Task Scheduler cmdlets (needed for schedules)
if (Get-Command -Name Register-ScheduledTask -ErrorAction SilentlyContinue) {
    Add-Check -Check "Task Scheduler cmdlets" -Result "PASS" -Detail "Available."
}
else {
    Add-Check -Check "Task Scheduler cmdlets" -Result "FAIL" -Detail "ScheduledTasks module missing. Schedules will not work."
}

# Windows Forms (needed for the GUI)
try {
    Add-Type -AssemblyName System.Windows.Forms -ErrorAction Stop
    Add-Check -Check "Windows Forms" -Result "PASS" -Detail "Available."
}
catch {
    Add-Check -Check "Windows Forms" -Result "FAIL" -Detail "The GUI cannot start: $($_.Exception.Message)"
}

# Project files
foreach ($File in @("Modules\Run-PADFlows.ps1", "Run-PADFlows-Interactive.ps1", "Modules\PADEngine.psm1")) {
    if (Test-Path -LiteralPath (Join-Path $ScriptDir $File)) {
        Add-Check -Check "File $($File)" -Result "PASS" -Detail "Present."
    }
    else {
        Add-Check -Check "File $($File)" -Result "FAIL" -Detail "Missing. Download the project again."
    }
}

# Folder must be writable (lists, schedules and logs are saved here)
$TestFile = Join-Path $ScriptDir "write-test-$($PID).tmp"
try {
    Set-Content -LiteralPath $TestFile -Value "test" -ErrorAction Stop
    Remove-Item -LiteralPath $TestFile -ErrorAction SilentlyContinue
    Add-Check -Check "Project folder is writable" -Result "PASS" -Detail $ScriptDir
}
catch {
    Add-Check -Check "Project folder is writable" -Result "FAIL" -Detail "Move the project to a folder you can write to, e.g. Documents."
}

# Files downloaded from the internet are blocked by Windows
if ($IsWindowsHost) {
    $Blocked = @(Get-ChildItem -LiteralPath $ScriptDir -Recurse -Include *.ps1, *.psm1 -ErrorAction SilentlyContinue |
        Where-Object { Get-Item -LiteralPath $_.FullName -Stream "Zone.Identifier" -ErrorAction SilentlyContinue })
    if ($Blocked.Count -eq 0) {
        Add-Check -Check "Scripts not blocked" -Result "PASS" -Detail "No downloaded-file marks."
    }
    else {
        Add-Check -Check "Scripts not blocked" -Result "WARN" -Detail "$($Blocked.Count) file(s) blocked. Run: Get-ChildItem -Recurse | Unblock-File"
    }
}

# Cannot be tested from a script
Add-Check -Check "Signed in to Power Automate" -Result "CHECK" -Detail "Open Power Automate and confirm you are signed in."
Add-Check -Check "No confirmation on external start" -Result "CHECK" -Detail "Power Automate settings: turn off the confirmation dialog for flows invoked externally."

$Results | Format-Table -Property Result, Check, Detail -Wrap | Out-String -Width 120 | Write-Host

$Failures = @($Results | Where-Object { $_.Result -eq "FAIL" }).Count
if ($Failures -gt 0) {
    Write-Host "$($Failures) check(s) failed. Fix them before running flows." -ForegroundColor Red
    exit 1
}
Write-Host "No failures. Review any WARN or CHECK lines above." -ForegroundColor Green
exit 0
