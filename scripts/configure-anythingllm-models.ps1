[CmdletBinding(SupportsShouldProcess)]
param(
  [Parameter(Position = 0)]
  [string]$ConfigurationPath,

  [string]$ModelsSourcePath,

  [string]$TargetStoragePath,

  [ValidateSet("DirectExtract", "Junction")]
  [string]$DeploymentMethod,

  [switch]$Force,

  [switch]$List
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

function Assert-Arm64Architecture {
  $arch = [System.Runtime.InteropServices.RuntimeInformation]::OSArchitecture.ToString()
  if ($arch -notmatch '^(?i:arm64)$') {
    throw "Qualcomm Neural Network (QNN) NPU models require a Windows ARM64 platform. Detected architecture: '$arch'. Aborting configuration."
  }
  Write-Verbose "Architecture validation passed: $arch"
}

function Resolve-EnvString {
  param([string]$InputPath)

  if ([string]::IsNullOrWhiteSpace($InputPath)) {
    return $InputPath
  }

  $expanded = [System.Environment]::ExpandEnvironmentVariables($InputPath)
  $pattern = '\$env:([a-zA-Z0-9_]+)'
  $expanded = [regex]::Replace($expanded, $pattern, {
    param($match)
    $varName = $match.Groups[1].Value
    $val = [System.Environment]::GetEnvironmentVariable($varName)
    if ($val) { return $val } else { return $match.Value }
  })

  return $expanded
}

function Get-Configuration {
  param(
    [string]$ExplicitConfigPath,
    [string]$BaseDir
  )

  $configCandidates = @()
  if (-not [string]::IsNullOrWhiteSpace($ExplicitConfigPath)) {
    $configCandidates += $ExplicitConfigPath
  }
  $configCandidates += (Join-Path $BaseDir "..\.config\anythingllm.json")
  $configCandidates += (Join-Path $BaseDir "..\.config\anythingllm.json.example")

  $loadedConfig = $null
  foreach ($candidate in $configCandidates) {
    if (Test-Path -LiteralPath $candidate) {
      Write-Verbose "Loading configuration from: $candidate"
      try {
        $loadedConfig = Get-Content -LiteralPath $candidate -Raw -Encoding utf8 | ConvertFrom-Json
        break
      } catch {
        Write-Warning "Failed to parse JSON configuration at '$candidate': $_"
      }
    }
  }

  return $loadedConfig
}

function Test-ModelDirectoryValid {
  param([string]$ModelDir)

  if (-not (Test-Path -LiteralPath $ModelDir)) {
    return $false
  }

  $genieConfig = Join-Path $ModelDir "genie_config.json"
  if (-not (Test-Path -LiteralPath $genieConfig)) {
    return $false
  }

  $binFiles = Get-ChildItem -LiteralPath $ModelDir -Filter "*.bin" -File -ErrorAction SilentlyContinue
  return ($null -ne $binFiles -and $binFiles.Count -gt 0)
}

function Extract-ZipArchiveNormalized {
  param(
    [Parameter(Mandatory = $true)]
    [string]$ZipPath,

    [Parameter(Mandatory = $true)]
    [string]$DestinationPath
  )

  Write-Host "Extracting archive: $(Split-Path -Leaf $ZipPath)..." -ForegroundColor Cyan

  if (-not (Test-Path -LiteralPath $DestinationPath)) {
    [System.IO.Directory]::CreateDirectory($DestinationPath) | Out-Null
  }

  $archive = [System.IO.Compression.ZipFile]::OpenRead($ZipPath)
  try {
    $nonEmptyEntries = $archive.Entries | Where-Object { -not $_.FullName.EndsWith("/") }
    $topLevelDirs = $archive.Entries | Where-Object { $_.FullName -like "*/*" } | ForEach-Object {
      $_.FullName.Split('/')[0]
    } | Select-Object -Unique

    $stripPrefix = $null
    if ($topLevelDirs -and ($topLevelDirs -is [string] -or $topLevelDirs.Count -eq 1)) {
      $candidatePrefix = if ($topLevelDirs -is [string]) { $topLevelDirs } else { $topLevelDirs[0] }
      $hasOutsiders = $nonEmptyEntries | Where-Object { -not $_.FullName.StartsWith("$candidatePrefix/") }
      if (-not $hasOutsiders) {
        $stripPrefix = "$candidatePrefix/"
        Write-Verbose "Detected single internal root folder '$candidatePrefix/'. Normalizing path."
      }
    }

    $total = $nonEmptyEntries.Count
    $current = 0

    foreach ($entry in $archive.Entries) {
      if ($entry.FullName.EndsWith("/")) {
        continue
      }

      $current++
      $relativeName = if ($stripPrefix) {
        $entry.FullName.Substring($stripPrefix.Length)
      } else {
        $entry.FullName
      }

      $relativeName = $relativeName -replace '/', [System.IO.Path]::DirectorySeparatorChar
      $targetFilePath = [System.IO.Path]::Combine($DestinationPath, $relativeName)

      $targetParentDir = [System.IO.Path]::GetDirectoryName($targetFilePath)
      if (-not (Test-Path -LiteralPath $targetParentDir)) {
        [System.IO.Directory]::CreateDirectory($targetParentDir) | Out-Null
      }

      [System.IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $targetFilePath, $true)
    }
  } finally {
    $archive.Dispose()
  }
}

# 1. Strict architecture validation
Assert-Arm64Architecture

$scriptDir = if ($PSScriptRoot) { $PSScriptRoot } else { (Get-Location).Path }
$config = Get-Configuration -ExplicitConfigPath $ConfigurationPath -BaseDir $scriptDir

# 2. Parameter resolution
$resolvedSourcePath = if (-not [string]::IsNullOrWhiteSpace($ModelsSourcePath)) {
  $ModelsSourcePath
} elseif ($config -and $config.PSObject.Properties['modelsSourcePath']) {
  $config.modelsSourcePath
} else {
  Join-Path ([Environment]::GetFolderPath("MyDocuments")) "AI Local Models"
}
$resolvedSourcePath = Resolve-EnvString $resolvedSourcePath

$resolvedTargetPath = if (-not [string]::IsNullOrWhiteSpace($TargetStoragePath)) {
  $TargetStoragePath
} elseif ($config -and $config.PSObject.Properties['targetStoragePath']) {
  $config.targetStoragePath
} else {
  Join-Path $env:APPDATA "anythingllm-desktop\storage\models\QNN"
}
$resolvedTargetPath = Resolve-EnvString $resolvedTargetPath

$resolvedMethod = if (-not [string]::IsNullOrWhiteSpace($DeploymentMethod)) {
  $DeploymentMethod
} elseif ($config -and $config.PSObject.Properties['deploymentMethod']) {
  $config.deploymentMethod
} else {
  "DirectExtract"
}

Write-Host "AnythingLLM QNN Configuration" -ForegroundColor Cyan
Write-Host "Source Models Path:    $resolvedSourcePath"
Write-Host "Target Storage Path:   $resolvedTargetPath"
Write-Host "Deployment Method:     $resolvedMethod"

if (-not (Test-Path -LiteralPath $resolvedSourcePath)) {
  throw "Models source path not found: '$resolvedSourcePath'"
}

if (-not (Test-Path -LiteralPath $resolvedTargetPath)) {
  Write-Verbose "Creating target storage directory: $resolvedTargetPath"
  [System.IO.Directory]::CreateDirectory($resolvedTargetPath) | Out-Null
}

$zipArchives = Get-ChildItem -LiteralPath $resolvedSourcePath -Filter "*.zip" -File -ErrorAction SilentlyContinue
$sourceDirs = Get-ChildItem -LiteralPath $resolvedSourcePath -Directory -ErrorAction SilentlyContinue |
  Where-Object { Test-ModelDirectoryValid $_.FullName }

$availableModels = @()

if ($zipArchives) {
  foreach ($zip in $zipArchives) {
    $availableModels += [PSCustomObject]@{
      Name       = [System.IO.Path]::GetFileNameWithoutExtension($zip.Name)
      Type       = "ZipArchive"
      SourcePath = $zip.FullName
      SizeMB     = [math]::Round($zip.Length / 1MB, 2)
    }
  }
}

if ($sourceDirs) {
  foreach ($dir in $sourceDirs) {
    if (-not ($availableModels | Where-Object { $_.Name -eq $dir.Name })) {
      $availableModels += [PSCustomObject]@{
        Name       = $dir.Name
        Type       = "ExtractedFolder"
        SourcePath = $dir.FullName
        SizeMB     = $null
      }
    }
  }
}

if ($List) {
  Write-Host "`nDiscovered Models in Source:" -ForegroundColor Cyan
  $availableModels | Select-Object Name, Type, SizeMB | Format-Table -AutoSize

  Write-Host "Currently Configured in Target Storage ($resolvedTargetPath):" -ForegroundColor Cyan
  $configured = Get-ChildItem -LiteralPath $resolvedTargetPath -Directory -ErrorAction SilentlyContinue |
    Where-Object { Test-ModelDirectoryValid $_.FullName }
  if ($configured) {
    $configured | Select-Object Name | Format-Table -AutoSize
  } else {
    Write-Host "No valid QNN models currently configured." -ForegroundColor Yellow
  }
  return
}

if ($availableModels.Count -eq 0) {
  Write-Host "No model archives (.zip) or valid model folders found in '$resolvedSourcePath'." -ForegroundColor Yellow
  return
}

$deployedCount = 0
$skippedCount = 0

foreach ($model in $availableModels) {
  $targetModelDir = Join-Path $resolvedTargetPath $model.Name
  $isValid = Test-ModelDirectoryValid $targetModelDir

  if ($isValid -and -not $Force) {
    Write-Host "Model '$($model.Name)' is already configured and valid. Skipping. (Use -Force to re-deploy)." -ForegroundColor DarkGray
    $skippedCount++
    continue
  }

  if ($PSCmdlet.ShouldProcess($targetModelDir, "Deploy QNN model '$($model.Name)' using $resolvedMethod")) {
    if ($resolvedMethod -eq "Junction") {
      $extractedLocalDir = Join-Path $resolvedSourcePath $model.Name
      if ($model.Type -eq "ZipArchive") {
        if (-not (Test-ModelDirectoryValid $extractedLocalDir) -or $Force) {
          Extract-ZipArchiveNormalized -ZipPath $model.SourcePath -DestinationPath $extractedLocalDir
        }
      }

      if (Test-Path -LiteralPath $targetModelDir) {
        $item = Get-Item -LiteralPath $targetModelDir -Force
        if ($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) {
          $item.Delete()
        } else {
          Remove-Item -LiteralPath $targetModelDir -Recurse -Force
        }
      }

      Write-Host "Creating NTFS junction for '$($model.Name)'..." -ForegroundColor Cyan
      New-Item -ItemType Junction -Path $targetModelDir -Target $extractedLocalDir | Out-Null
    } else {
      # DirectExtract
      if (Test-Path -LiteralPath $targetModelDir) {
        Remove-Item -LiteralPath $targetModelDir -Recurse -Force
      }

      if ($model.Type -eq "ZipArchive") {
        Extract-ZipArchiveNormalized -ZipPath $model.SourcePath -DestinationPath $targetModelDir
      } else {
        Write-Host "Copying folder '$($model.Name)' to target storage..." -ForegroundColor Cyan
        Copy-Item -LiteralPath $model.SourcePath -Destination $targetModelDir -Recurse -Force
      }
    }

    if (Test-ModelDirectoryValid $targetModelDir) {
      Write-Host "Model '$($model.Name)' configured and verified successfully." -ForegroundColor Green
      $deployedCount++
    } else {
      Write-Warning "Model '$($model.Name)' was extracted but failed validation (missing genie_config.json or .bin files)."
    }
  }
}

Write-Host "`nSummary: $deployedCount deployed/updated, $skippedCount up to date." -ForegroundColor Green

$runningAnythingLLM = Get-Process -Name "AnythingLLM" -ErrorAction SilentlyContinue
if ($runningAnythingLLM) {
  Write-Host "`n[NOTE] AnythingLLM is currently running. Please restart the app for the new QNN models to appear in Settings > LLM Preference > Local (QNN)." -ForegroundColor Yellow
} else {
  Write-Host "`n[SUCCESS] Models configured. Start AnythingLLM and select Local (QNN) in Settings > LLM Preference." -ForegroundColor Green
}
