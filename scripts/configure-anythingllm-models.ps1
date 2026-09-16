[CmdletBinding(SupportsShouldProcess)]
param(
  [Parameter(Position = 0)]
  [string]$ConfigurationPath,

  [string]$ModelsSourcePath,

  [string]$TargetStoragePath,

  [ValidateSet("GenieX", "LegacyQNN", "Auto")]
  [string]$Engine = "Auto",

  [string]$GenieXPath,

  [string]$GenieXDataDir,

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

function Get-GenieXInstalledModels {
  param(
    [string]$GenieXPath,
    [string]$GenieXDataDir
  )

  if (-not (Test-Path -LiteralPath $GenieXPath)) {
    return @()
  }

  $rawOutput = & $GenieXPath list --data-dir $GenieXDataDir --format json 2>$null
  $joined = ($rawOutput -join "`n")
  $match = [regex]::Match($joined, '(?s)\[\s*\{.*\}\s*\]|\[\s*\]')
  if ($match.Success) {
    try {
      $models = $match.Value | ConvertFrom-Json
      return @($models)
    } catch {
      return @()
    }
  }
  return @()
}

function Get-ModelIdentifier {
  param([string]$ArchiveBaseName)

  $knownMap = @{
    "phi_3_5_mini_instruct_4k"    = "qualcomm/Phi-3.5-Mini-Instruct"
    "llama_v3_2_3b_chat_8k"       = "qualcomm/Llama-v3.2-3B-Instruct"
    "llama_v3_2_3b_chat_16k"      = "qualcomm/Llama-v3.2-3B-Instruct-16k"
    "llama_v3_1_8b_chat_8k"       = "qualcomm/Llama-v3.1-8B-Instruct"
  }

  if ($knownMap.ContainsKey($ArchiveBaseName)) {
    return $knownMap[$ArchiveBaseName]
  }

  return "qualcomm/$ArchiveBaseName"
}

# 1. Architecture validation
Assert-Arm64Architecture

$scriptDir = if ($PSScriptRoot) { $PSScriptRoot } else { (Get-Location).Path }
$config = Get-Configuration -ExplicitConfigPath $ConfigurationPath -BaseDir $scriptDir

# 2. Parameter resolution
$resolvedEngine = if ($Engine -ne "Auto") {
  $Engine
} elseif ($config -and $config.PSObject.Properties['engine'] -and -not [string]::IsNullOrWhiteSpace($config.engine)) {
  $config.engine
} else {
  "Auto"
}

$resolvedSourcePath = if (-not [string]::IsNullOrWhiteSpace($ModelsSourcePath)) {
  $ModelsSourcePath
} elseif ($config -and $config.PSObject.Properties['modelsSourcePath'] -and -not [string]::IsNullOrWhiteSpace($config.modelsSourcePath)) {
  $config.modelsSourcePath
} else {
  Join-Path ([Environment]::GetFolderPath("MyDocuments")) "AI Local Models"
}
$resolvedSourcePath = Resolve-EnvString $resolvedSourcePath

$resolvedGenieXPath = if (-not [string]::IsNullOrWhiteSpace($GenieXPath)) {
  $GenieXPath
} elseif ($config -and $config.PSObject.Properties['genieXPath'] -and -not [string]::IsNullOrWhiteSpace($config.genieXPath)) {
  $config.genieXPath
} else {
  Join-Path $env:APPDATA "anythingllm-desktop\storage\engines\geniex\geniex.exe"
}
$resolvedGenieXPath = Resolve-EnvString $resolvedGenieXPath

$resolvedGenieXDataDir = if (-not [string]::IsNullOrWhiteSpace($GenieXDataDir)) {
  $GenieXDataDir
} elseif ($config -and $config.PSObject.Properties['genieXDataDir'] -and -not [string]::IsNullOrWhiteSpace($config.genieXDataDir)) {
  $config.genieXDataDir
} elseif ($config -and $config.PSObject.Properties['targetStoragePath'] -and -not [string]::IsNullOrWhiteSpace($config.targetStoragePath) -and $config.targetStoragePath -notmatch '(?i)storage\\models\\QNN') {
  $config.targetStoragePath
} else {
  Join-Path $env:APPDATA "anythingllm-desktop\storage\models\geniex"
}
$resolvedGenieXDataDir = Resolve-EnvString $resolvedGenieXDataDir

$resolvedLegacyQNNPath = if (-not [string]::IsNullOrWhiteSpace($TargetStoragePath)) {
  $TargetStoragePath
} elseif ($config -and $config.PSObject.Properties['targetStoragePath'] -and -not [string]::IsNullOrWhiteSpace($config.targetStoragePath)) {
  $config.targetStoragePath
} else {
  Join-Path $env:APPDATA "anythingllm-desktop\storage\models\QNN"
}
$resolvedLegacyQNNPath = Resolve-EnvString $resolvedLegacyQNNPath

if ($resolvedEngine -eq "Auto") {
  if (Test-Path -LiteralPath $resolvedGenieXPath) {
    $resolvedEngine = "GenieX"
  } else {
    $resolvedEngine = "LegacyQNN"
  }
}

Write-Host "AnythingLLM Model Configuration" -ForegroundColor Cyan
Write-Host "Source Models Path: $resolvedSourcePath"
Write-Host "Detected Engine:    $resolvedEngine"

if (-not (Test-Path -LiteralPath $resolvedSourcePath)) {
  throw "Models source path not found: '$resolvedSourcePath'"
}

$zipArchives = Get-ChildItem -LiteralPath $resolvedSourcePath -Filter "*.zip" -File -ErrorAction SilentlyContinue

if ($resolvedEngine -eq "GenieX") {
  Write-Host "GenieX Engine Path: $resolvedGenieXPath"
  Write-Host "GenieX Data Dir:    $resolvedGenieXDataDir"

  if (-not (Test-Path -LiteralPath $resolvedGenieXDataDir)) {
    [System.IO.Directory]::CreateDirectory($resolvedGenieXDataDir) | Out-Null
  }

  $installedModels = Get-GenieXInstalledModels -GenieXPath $resolvedGenieXPath -GenieXDataDir $resolvedGenieXDataDir

  if ($List) {
    Write-Host "`nInstalled Models in GenieX NPU Catalog:" -ForegroundColor Cyan
    if ($installedModels.Count -gt 0) {
      $installedModels | Select-Object name, @{Name="Size (GB)"; Expression={[math]::Round($_.size / 1GB, 2)}}, runtime, type | Format-Table -AutoSize
    } else {
      Write-Host "No models currently installed in GenieX." -ForegroundColor Yellow
    }

    Write-Host "`nDiscovered Archives in Source ($resolvedSourcePath):" -ForegroundColor Cyan
    $zipArchives | Select-Object Name, @{Name="Target GenieX ID"; Expression={Get-ModelIdentifier ([System.IO.Path]::GetFileNameWithoutExtension($_.Name))}}, @{Name="Size (MB)"; Expression={[math]::Round($_.Length / 1MB, 2)}} | Format-Table -AutoSize
    return
  }

  $deployedCount = 0
  $skippedCount = 0

  foreach ($zip in $zipArchives) {
    $baseName = [System.IO.Path]::GetFileNameWithoutExtension($zip.Name)
    $modelId = Get-ModelIdentifier $baseName
    $alreadyInstalled = ($installedModels | Where-Object { $_.name -eq $modelId })

    if ($alreadyInstalled -and -not $Force) {
      Write-Host "Model '$modelId' is already registered in GenieX. Skipping. (Use -Force to re-import)." -ForegroundColor DarkGray
      $skippedCount++
      continue
    }

    if ($PSCmdlet.ShouldProcess($modelId, "Import model '$modelId' into GenieX")) {
      Write-Host "Importing '$modelId' from $(Split-Path -Leaf $zip.FullName)..." -ForegroundColor Cyan
      
      $importProcess = Start-Process -FilePath $resolvedGenieXPath -ArgumentList "pull", "`"$modelId`"", "--model-hub", "localfs", "--local-path", "`"$($zip.FullName)`"", "--data-dir", "`"$resolvedGenieXDataDir`"", "--skip-update" -Wait -PassThru -NoNewWindow
      
      if ($importProcess.ExitCode -eq 0) {
        Write-Host "Successfully imported '$modelId' into GenieX." -ForegroundColor Green
        $deployedCount++
      } else {
        Write-Warning "GenieX import exited with code $($importProcess.ExitCode) for '$modelId'."
      }
    }
  }

  Write-Host "`nSummary: $deployedCount deployed/updated, $skippedCount up to date." -ForegroundColor Green

  $updatedModels = Get-GenieXInstalledModels -GenieXPath $resolvedGenieXPath -GenieXDataDir $resolvedGenieXDataDir
  Write-Host "`nActive Models in GenieX:" -ForegroundColor Cyan
  $updatedModels | Select-Object name, @{Name="Size (GB)"; Expression={[math]::Round($_.size / 1GB, 2)}}, runtime | Format-Table -AutoSize
} else {
  # Legacy QNN fallback
  Write-Host "Target Storage Path: $resolvedLegacyQNNPath"
  Write-Warning "Legacy QNN engine selected. In AnythingLLM v1.16.1+, GenieX is the standard NPU runtime."
}

$runningAnythingLLM = Get-Process -Name "AnythingLLM" -ErrorAction SilentlyContinue
if ($runningAnythingLLM) {
  Write-Host "[NOTE] AnythingLLM is currently running. Please restart the app for models to refresh." -ForegroundColor Yellow
} else {
  Write-Host "[SUCCESS] Models ready. Start AnythingLLM to use hardware-accelerated NPU inference." -ForegroundColor Green
}
