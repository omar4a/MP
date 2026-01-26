param(
  [string]$OutputDir = (Join-Path $PSScriptRoot "..\\build\\app\\outputs\\flutter-apk")
)

$ErrorActionPreference = "Stop"

$pluginsPath = Join-Path $PSScriptRoot "..\\.flutter-plugins-dependencies"
$backupPath = "$pluginsPath.bak"

if (-not (Test-Path $pluginsPath)) {
  throw "Missing .flutter-plugins-dependencies. Run 'flutter pub get' first."
}

Write-Host "Building release APK..."
Copy-Item $pluginsPath $backupPath -Force

try {
  $json = Get-Content $pluginsPath -Raw | ConvertFrom-Json
  if ($json.plugins -and $json.plugins.android) {
    $json.plugins.android = @($json.plugins.android | Where-Object { $_.name -ne "integration_test" })
  }
  if ($json.plugins -and $json.plugins.ios) {
    $json.plugins.ios = @($json.plugins.ios | Where-Object { $_.name -ne "integration_test" })
  }
  $json | ConvertTo-Json -Depth 64 | Set-Content $pluginsPath

  & flutter build apk --release
  if ($LASTEXITCODE -ne 0) {
    throw "flutter build apk failed with exit code $LASTEXITCODE"
  }

  Write-Host "APK output folder: $OutputDir"
} finally {
  if (Test-Path $backupPath) {
    Move-Item $backupPath $pluginsPath -Force
  }
}
