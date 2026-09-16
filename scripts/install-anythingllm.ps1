[CmdletBinding()]
param(
  [switch]$CheckOnly,
  [switch]$Force,
  [string]$InstallerPath
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

function Get-PropertyValue {
  param($Object, [string]$PropertyName)
  if ($null -ne $Object -and $null -ne $Object.PSObject.Properties[$PropertyName]) {
    return $Object.$PropertyName
  }
  return $null
}

function Get-HostArchitecture {
  $arch = [System.Runtime.InteropServices.RuntimeInformation]::OSArchitecture.ToString()
  switch -Regex ($arch) {
    '^(?i:arm64)$' {
      return [PSCustomObject]@{
        Arch         = "Arm64"
        AssetPattern = "*Arm64*.exe"
      }
    }
    '^(?i:x64|amd64)$' {
      return [PSCustomObject]@{
        Arch         = "x64"
        AssetPattern = "AnythingLLMDesktop.exe"
      }
    }
    default {
      throw "Unsupported architecture: '$arch'. AnythingLLM Desktop supports Arm64 and x64."
    }
  }
}

function Get-InstalledAnythingLLM {
  $uninstallKeys = @(
    "HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*",
    "HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*",
    "HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*"
  )

  foreach ($keyPattern in $uninstallKeys) {
    $apps = Get-ItemProperty -Path $keyPattern -ErrorAction SilentlyContinue |
      Where-Object { (Get-PropertyValue $_ 'DisplayName') -match "^AnythingLLM" }

    if ($apps) {
      $app = $apps | Select-Object -First 1
      return [PSCustomObject]@{
        DisplayName     = (Get-PropertyValue $app 'DisplayName')
        DisplayVersion  = (Get-PropertyValue $app 'DisplayVersion')
        InstallLocation = (Get-PropertyValue $app 'InstallLocation')
        UninstallString = (Get-PropertyValue $app 'UninstallString')
      }
    }
  }

  $defaultExe = Join-Path $env:LOCALAPPDATA "Programs\AnythingLLM\AnythingLLM.exe"
  if (Test-Path -LiteralPath $defaultExe) {
    $versionInfo = (Get-Item -LiteralPath $defaultExe).VersionInfo
    return [PSCustomObject]@{
      DisplayName     = "AnythingLLM"
      DisplayVersion  = $versionInfo.ProductVersion
      InstallLocation = (Split-Path -Parent $defaultExe)
      UninstallString = $null
    }
  }

  return $null
}

function Stop-RunningAnythingLLM {
  $processes = Get-Process -Name "AnythingLLM" -ErrorAction SilentlyContinue
  if ($processes) {
    Write-Host "Closing running AnythingLLM instances to prevent locked files..." -ForegroundColor Yellow
    $processes | Stop-Process -Force -ErrorAction SilentlyContinue
    Start-Sleep -Seconds 2
  }
}

function Assert-CurlExists {
  $curl = Get-Command -Name "curl.exe" -ErrorAction SilentlyContinue
  if (-not $curl) {
    throw "curl.exe is not installed or not in PATH. Please install it using '.\scripts\apply-winget-configuration.ps1 -Package Microsoft.Coreutils' (or 'winget install cURL.cURL') and try again."
  }
  return $curl.Source
}

$archInfo = Get-HostArchitecture
Write-Host "Detected OS Architecture: $($archInfo.Arch)" -ForegroundColor Cyan

$installed = Get-InstalledAnythingLLM
if ($installed -and $installed.DisplayVersion) {
  Write-Host "Current AnythingLLM installation detected: $($installed.DisplayVersion)" -ForegroundColor Cyan
} else {
  Write-Host "No current AnythingLLM installation detected." -ForegroundColor Yellow
}

$repoUrl = "https://api.github.com/repos/Mintplex-Labs/anything-llm/releases/latest"
Write-Host "Checking latest release from GitHub ($repoUrl)..."
$headers = @{
  "User-Agent" = "PowerShell-Installer"
  "Accept"     = "application/vnd.github.v3+json"
}

try {
  $release = Invoke-RestMethod -Uri $repoUrl -Headers $headers -Method Get -TimeoutSec 30
} catch {
  throw "Failed to fetch latest release metadata from GitHub: $_"
}

$latestTag = $release.tag_name
$latestVerString = $latestTag.TrimStart('v')
$matchingAsset = $release.assets |
  Where-Object { $_.name -like $archInfo.AssetPattern -and $_.name -notlike "*.AppImage*" -and $_.name -notlike "*.dmg*" } |
  Select-Object -First 1

if (-not $matchingAsset) {
  throw "No compatible asset found for architecture '$($archInfo.Arch)' matching pattern '$($archInfo.AssetPattern)' in release $latestTag."
}

Write-Host "Latest release available: $latestTag ($($matchingAsset.name))" -ForegroundColor Cyan

$needsInstall = $false
$isUpgrade = $false

if ($installed -and $installed.DisplayVersion) {
  $cleanInstalled = ($installed.DisplayVersion -replace '[^\d\.]', '').TrimEnd('.')
  $cleanLatest = ($latestVerString -replace '[^\d\.]', '').TrimEnd('.')

  try {
    $vInstalled = [version]$cleanInstalled
    $vLatest = [version]$cleanLatest

    if ($vInstalled -lt $vLatest) {
      $needsInstall = $true
      $isUpgrade = $true
      Write-Host "An update is available: $vInstalled -> $vLatest" -ForegroundColor Green
    } elseif ($Force) {
      $needsInstall = $true
      Write-Host "Force flag specified. Reinstalling version $latestVerString..." -ForegroundColor Yellow
    } else {
      Write-Host "AnythingLLM is already up to date ($vInstalled)." -ForegroundColor Green
    }
  } catch {
    Write-Warning "Could not parse versions as semver ($cleanInstalled vs $cleanLatest). Comparing as string."
    if ($cleanInstalled -ne $cleanLatest -or $Force) {
      $needsInstall = $true
    }
  }
} else {
  $needsInstall = $true
}

if ($CheckOnly) {
  Write-Host "Check-only requested. Exiting without changes." -ForegroundColor Cyan
  return
}

if (-not $needsInstall -and -not $Force) {
  return
}

$downloadTarget = $InstallerPath
$cleanupDownload = $false

if ([string]::IsNullOrWhiteSpace($downloadTarget)) {
  $curlPath = Assert-CurlExists
  $downloadTarget = Join-Path $env:TEMP $matchingAsset.name
  Write-Host "Downloading $($matchingAsset.name) ($([math]::Round($matchingAsset.size / 1MB, 2)) MB) via curl..." -ForegroundColor Cyan
  $cleanupDownload = $true

  & $curlPath -L -# -o $downloadTarget $matchingAsset.browser_download_url
} else {
  if (-not (Test-Path -LiteralPath $downloadTarget)) {
    throw "Specified local installer not found: '$downloadTarget'"
  }
  Write-Host "Using provided local installer: $downloadTarget" -ForegroundColor Cyan
}

Stop-RunningAnythingLLM

Write-Host "Running silent installer (/S /currentuser)..." -ForegroundColor Cyan
Write-Host "Unpacking and installing application (typically takes 1-2 minutes)..." -ForegroundColor DarkGray
$installProcess = Start-Process -FilePath $downloadTarget -ArgumentList "/S", "/currentuser" -PassThru

$stopwatch = [System.Diagnostics.Stopwatch]::StartNew()
while (-not $installProcess.HasExited) {
  Start-Sleep -Seconds 5
  if (-not $installProcess.HasExited) {
    Write-Host "Installing in progress... ($([math]::Round($stopwatch.Elapsed.TotalSeconds))s elapsed)" -ForegroundColor DarkGray
  }
}
$stopwatch.Stop()

if ($installProcess.ExitCode -ne 0) {
  throw "Installer failed with exit code $($installProcess.ExitCode)."
}

Start-Sleep -Seconds 3

if ($cleanupDownload -and (Test-Path -LiteralPath $downloadTarget)) {
  Remove-Item -LiteralPath $downloadTarget -Force -ErrorAction SilentlyContinue
}

$updated = Get-InstalledAnythingLLM
if ($updated -and $updated.DisplayVersion) {
  Write-Host "Successfully installed/updated AnythingLLM to version $($updated.DisplayVersion) ($($archInfo.Arch))." -ForegroundColor Green
} else {
  Write-Host "Installation completed, but could not retrieve updated version from registry." -ForegroundColor Yellow
}
