param(
  [string]$DeviceId = "",
  [string]$AdbPath = "",
  [string]$LogDir = (Join-Path $PSScriptRoot "..\\test_logs"),
  [switch]$SkipIntegration
)

$ErrorActionPreference = "Stop"

function Write-Section([string]$title) {
  Write-Host ""
  Write-Host "== $title =="
}

function Resolve-AdbPath([string]$preferred) {
  if ($preferred -and (Test-Path $preferred)) {
    return $preferred
  }
  $cmd = Get-Command adb -ErrorAction SilentlyContinue
  if ($cmd -and $cmd.Source) {
    return $cmd.Source
  }
  $sdkRoot = $env:ANDROID_SDK_ROOT
  if (-not $sdkRoot) {
    $sdkRoot = $env:ANDROID_HOME
  }
  if ($sdkRoot) {
    $candidate = Join-Path $sdkRoot "platform-tools\\adb.exe"
    if (Test-Path $candidate) {
      return $candidate
    }
  }
  return ""
}

function Get-AdbDevice([string]$preferred, [string]$adbPath) {
  $raw = & $adbPath devices -l 2>&1 | Out-String
  $lines = $raw -split "`r?`n"
  $devices = @()
  foreach ($line in $lines) {
    if ($line -match "^\\s*(\\S+)\\s+device(\\s|$)") {
      $devices += $Matches[1]
    }
  }
  if ($preferred -and $devices -contains $preferred) {
    return $preferred
  }
  if ($preferred) {
    try {
      $state = & $adbPath -s $preferred get-state 2>$null
      if ($state -eq "device") {
        return $preferred
      }
    } catch {
      # Ignore and fall back to discovered devices.
    }
  }
  if ($devices.Count -gt 0) {
    return $devices[0]
  }
  return ""
}

$timestamp = Get-Date -Format "yyyyMMdd_HHmmss"
New-Item -ItemType Directory -Force -Path $LogDir | Out-Null
$logFile = Join-Path $LogDir "test_run_$timestamp.log"
$logcatFile = Join-Path $LogDir "logcat_$timestamp.txt"

Start-Transcript -Path $logFile -Force | Out-Null

try {
  Write-Section "Environment"
  & flutter --version

  Write-Section "Unit and Widget Tests"
  & flutter test
  if ($LASTEXITCODE -ne 0) {
    throw "flutter test failed with exit code $LASTEXITCODE"
  }

  if (-not $SkipIntegration) {
    Write-Section "ADB Devices"
    $resolvedAdb = Resolve-AdbPath -preferred $AdbPath
    if (-not $resolvedAdb) {
      throw "ADB not found. Add platform-tools to PATH or pass -AdbPath."
    }
    $device = Get-AdbDevice -preferred $DeviceId -adbPath $resolvedAdb
    if (-not $device) {
      throw "No ADB device found. Connect a device or start an emulator, or pass -SkipIntegration."
    }
    Write-Host "Using device: $device"

    & $resolvedAdb -s $device logcat -c

    Write-Section "Integration Tests"
    & flutter test integration_test\\app_workflow_test.dart -d $device
    if ($LASTEXITCODE -ne 0) {
      throw "integration tests failed with exit code $LASTEXITCODE"
    }

    Write-Section "ADB Logcat"
    & $resolvedAdb -s $device logcat -d | Out-File -FilePath $logcatFile -Encoding utf8
    Write-Host "Saved logcat to $logcatFile"
  } else {
    Write-Section "Integration Tests"
    Write-Host "Skipped integration tests."
  }

  Write-Section "Done"
  Write-Host "Saved test log to $logFile"
  exit 0
} catch {
  Write-Host "ERROR: $($_.Exception.Message)"
  Write-Host "Saved test log to $logFile"
  exit 1
} finally {
  Stop-Transcript | Out-Null
}
