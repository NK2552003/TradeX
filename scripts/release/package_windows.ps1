# Build and package AlphaJournal for Windows x64:
# - Inno Setup graphical installer (.exe)
# - Standalone portable archive (.zip)
# - Windows MSIX App Package (.msix) when Windows SDK makeappx.exe is present
param(
  [string]$DistDir = "",
  [switch]$SkipBuild,
  [switch]$NoObfuscate
)

$ErrorActionPreference = "Stop"

if ($env:CI -eq "true" -and $NoObfuscate) {
  throw "-NoObfuscate is forbidden in CI release builds."
}

$RootDir = (Resolve-Path (Join-Path $PSScriptRoot "..\..")).Path
Set-Location $RootDir

if ([string]::IsNullOrWhiteSpace($DistDir)) {
  $DistDir = Join-Path $RootDir "dist"
}
$SymbolsOutDir = Join-Path $RootDir "build\release-symbols"
$SymbolsWork = Join-Path $RootDir "build\symbols\windows-x64"

New-Item -ItemType Directory -Force -Path $DistDir | Out-Null
New-Item -ItemType Directory -Force -Path $SymbolsOutDir | Out-Null
if (Test-Path $SymbolsWork) { Remove-Item -Recurse -Force $SymbolsWork }
New-Item -ItemType Directory -Force -Path $SymbolsWork | Out-Null

$MetaJson = python scripts/release/version_manager.py show | ConvertFrom-Json
$Version = $MetaJson.version
$BuildNumber = $MetaJson.build_number
$WinNumericVersion = $MetaJson.windows_numeric_version

Write-Host "==> Packaging AlphaJournal $Version+$BuildNumber ($WinNumericVersion) for Windows x64"

if (-not $SkipBuild) {
  Write-Host "==> Preparing public client configuration"
  python scripts/prepare_client_config.py
  flutter pub get

  $BuildArgs = @(
    "build", "windows", "--release",
    "--tree-shake-icons",
    "--build-name=$Version",
    "--build-number=$BuildNumber",
    "--dart-define=APP_SEMVER_VERSION=$Version",
    "--dart-define=APP_BUILD_NUMBER=$BuildNumber"
  )
  if (-not $NoObfuscate) {
    $BuildArgs += @("--obfuscate", "--split-debug-info=$SymbolsWork")
  }

  Write-Host "==> Running: flutter $($BuildArgs -join ' ')"
  & flutter @BuildArgs
  if ($LASTEXITCODE -ne 0) {
    throw "flutter build windows failed with exit code $LASTEXITCODE"
  }
}

$ReleaseDir = Join-Path $RootDir "build\windows\x64\runner\Release"
$ExePath = Join-Path $ReleaseDir "AlphaJournal.exe"
if (-not (Test-Path $ExePath)) {
  throw "Built executable not found at $ExePath"
}

# Move MSVC debug symbols (*.pdb) into private symbols workspace and scrub
# linker/debug intermediates before packaging portable ZIP, installer, or MSIX.
$NativePdbDir = Join-Path $SymbolsWork "native-pdb"
$PdbFiles = Get-ChildItem -Path $ReleaseDir -Recurse -File -Include "*.pdb" -ErrorAction SilentlyContinue
if ($PdbFiles) {
  New-Item -ItemType Directory -Force -Path $NativePdbDir | Out-Null
  foreach ($pdb in $PdbFiles) {
    Move-Item -Path $pdb.FullName -Destination (Join-Path $NativePdbDir $pdb.Name) -Force
  }
}
Get-ChildItem -Path $ReleaseDir -Recurse -File -Include "*.pdb","*.exp","*.lib","*.ilk","*.iobj","*.ipdb","*.map","*.symbols",".DS_Store","Thumbs.db" -ErrorAction SilentlyContinue |
  Remove-Item -Force -ErrorAction SilentlyContinue

# Optional Authenticode signing helper when WINDOWS_CERT_PFX_BASE64 is configured
$TempPfx = $null
$SignTool = $null
if (-not [string]::IsNullOrWhiteSpace($env:WINDOWS_CERT_PFX_BASE64) -and -not [string]::IsNullOrWhiteSpace($env:WINDOWS_CERT_PASSWORD)) {
  $SignTool = Get-ChildItem -Path "${env:ProgramFiles(x86)}\Windows Kits\10\bin" -Filter "signtool.exe" -Recurse -ErrorAction SilentlyContinue |
    Where-Object { $_.FullName -match "\\x64\\" } |
    Sort-Object FullName -Descending |
    Select-Object -First 1 -ExpandProperty FullName
  if ($SignTool) {
    $TempPfx = Join-Path $env:TEMP "alphajournal-sign.pfx"
    [IO.File]::WriteAllBytes($TempPfx, [Convert]::FromBase64String($env:WINDOWS_CERT_PFX_BASE64))
    Write-Host "==> Signing AlphaJournal.exe with Authenticode certificate"
    & $SignTool sign /f $TempPfx /p $env:WINDOWS_CERT_PASSWORD /fd SHA256 /tr http://timestamp.digicert.com /td SHA256 $ExePath
  }
}

try {
  # 1. Standalone Portable ZIP
  $PortableStage = Join-Path $env:TEMP ("alphajournal-win-portable-" + [Guid]::NewGuid().ToString("N"))
  New-Item -ItemType Directory -Force -Path $PortableStage | Out-Null
  try {
    Copy-Item -Path (Join-Path $ReleaseDir "*") -Destination $PortableStage -Recurse -Force
    $RepoSlug = if (-not [string]::IsNullOrWhiteSpace($env:GITHUB_REPOSITORY)) {
      $env:GITHUB_REPOSITORY
    } else {
      (python3 -c "import sys; sys.path.insert(0, 'scripts/release'); from version_manager import resolve_repo; print(resolve_repo())").Trim()
    }
    $SmartScreenNote = if ($SignTool) {
      "3. This build is Authenticode signed."
    } else {
      "3. If Windows Defender SmartScreen prompts for an unsigned build,`r`n   select `"More info`" -> `"Run anyway`"."
    }
    @"
AlphaJournal $Version (build $BuildNumber) - Windows x64 Portable
==================================================================

1. Extract this entire folder (keep AlphaJournal.exe, all .dll files, and data\ together).
2. Run AlphaJournal.exe.
$SmartScreenNote

Release notes & updates:
https://github.com/$RepoSlug/releases/tag/v$Version
"@ | Set-Content -Path (Join-Path $PortableStage "README-Portable.txt") -Encoding UTF8

    $ZipPath = Join-Path $DistDir "AlphaJournal-$Version-windows-x64-portable.zip"
    if (Test-Path $ZipPath) { Remove-Item -Force $ZipPath }
    Write-Host "==> Creating portable Windows ZIP: $(Split-Path -Leaf $ZipPath)"
    Compress-Archive -Path (Join-Path $PortableStage "*") -DestinationPath $ZipPath -CompressionLevel Optimal
  } finally {
    if (Test-Path $PortableStage) { Remove-Item -Recurse -Force $PortableStage }
  }

  # 2. Inno Setup Graphical Installer (.exe)
  $IsccCandidates = @(
    (Get-Command iscc -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Source -ErrorAction SilentlyContinue),
    "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe",
    "${env:ProgramFiles}\Inno Setup 6\ISCC.exe",
    "C:\ProgramData\chocolatey\bin\ISCC.exe"
  ) | Where-Object { $_ -and (Test-Path $_) }
  $Iscc = $IsccCandidates | Select-Object -First 1

  if (-not $Iscc) {
    throw "Inno Setup compiler (ISCC.exe) not found. Install Inno Setup 6 (e.g. choco install innosetup)."
  }

  $SetupBase = "AlphaJournal-$Version-windows-x64-setup"
  $IssPath = Join-Path $RootDir "packaging\windows\alphajournal.iss"
  Write-Host "==> Building Windows Installer (.exe) via Inno Setup: $SetupBase.exe"
  & $Iscc `
    "/DAppVersion=$Version" `
    "/DAppNumericVersion=$WinNumericVersion" `
    "/DBuildDir=$ReleaseDir" `
    "/DOutputDir=$DistDir" `
    "/DOutputBaseFilename=$SetupBase" `
    "/DRepoRoot=$RootDir" `
    $IssPath
  if ($LASTEXITCODE -ne 0) {
    throw "ISCC failed with exit code $LASTEXITCODE"
  }

  $SetupExe = Join-Path $DistDir "$SetupBase.exe"
  if ($SignTool -and $TempPfx -and (Test-Path $SetupExe)) {
    Write-Host "==> Signing installer $SetupBase.exe"
    & $SignTool sign /f $TempPfx /p $env:WINDOWS_CERT_PASSWORD /fd SHA256 /tr http://timestamp.digicert.com /td SHA256 $SetupExe
  }

  # 3. Windows App Package (.msix) via Windows SDK makeappx.exe (when available)
  $MakeAppx = Get-ChildItem -Path "${env:ProgramFiles(x86)}\Windows Kits\10\bin" -Filter "makeappx.exe" -Recurse -ErrorAction SilentlyContinue |
    Where-Object { $_.FullName -match "\\x64\\" } |
    Sort-Object FullName -Descending |
    Select-Object -First 1 -ExpandProperty FullName

  if ($MakeAppx) {
    $MsixStage = Join-Path $env:TEMP ("alphajournal-msix-" + [Guid]::NewGuid().ToString("N"))
    New-Item -ItemType Directory -Force -Path (Join-Path $MsixStage "Assets") | Out-Null
    try {
      Copy-Item -Path (Join-Path $ReleaseDir "*") -Destination $MsixStage -Recurse -Force
      $IconSrc = Join-Path $RootDir "assets\icon\logo-512.png"
      if (-not (Test-Path $IconSrc)) { $IconSrc = Join-Path $RootDir "assets\icon\icon.png" }
      Copy-Item -Path $IconSrc -Destination (Join-Path $MsixStage "Assets\StoreLogo.png") -Force
      Copy-Item -Path $IconSrc -Destination (Join-Path $MsixStage "Assets\Square44x44Logo.png") -Force
      Copy-Item -Path $IconSrc -Destination (Join-Path $MsixStage "Assets\Square150x150Logo.png") -Force

      $ManifestTemplate = Get-Content (Join-Path $RootDir "packaging\windows\AppxManifest.xml.template") -Raw
      $ManifestContent = $ManifestTemplate.Replace("__WINDOWS_NUMERIC_VERSION__", $WinNumericVersion).Replace("__APP_VERSION__", $Version)
      [IO.File]::WriteAllText((Join-Path $MsixStage "AppxManifest.xml"), $ManifestContent, [Text.UTF8Encoding]::new($false))

      $MsixPath = Join-Path $DistDir "AlphaJournal-$Version-windows-x64.msix"
      if (Test-Path $MsixPath) { Remove-Item -Force $MsixPath }
      Write-Host "==> Building Windows MSIX package: $(Split-Path -Leaf $MsixPath)"
      & $MakeAppx pack /d $MsixStage /p $MsixPath /nv /o
      if ($LASTEXITCODE -eq 0 -and $SignTool -and $TempPfx) {
        & $SignTool sign /f $TempPfx /p $env:WINDOWS_CERT_PASSWORD /fd SHA256 /tr http://timestamp.digicert.com /td SHA256 $MsixPath
      } elseif ($LASTEXITCODE -ne 0) {
        Write-Warning "makeappx returned exit code $LASTEXITCODE; continuing with .exe installer and portable .zip."
        if (Test-Path $MsixPath) { Remove-Item -Force $MsixPath }
      }
    } finally {
      if (Test-Path $MsixStage) { Remove-Item -Recurse -Force $MsixStage }
    }
  } else {
    Write-Host "==> Windows SDK makeappx.exe not present; skipping .msix package."
  }

  # Archive split debug symbols separately from public dist/
  if ((Test-Path $SymbolsWork) -and ((Get-ChildItem $SymbolsWork).Count -gt 0)) {
    $SymbolsZip = Join-Path $SymbolsOutDir "AlphaJournal-$Version-windows-x64-symbols.zip"
    if (Test-Path $SymbolsZip) { Remove-Item -Force $SymbolsZip }
    Compress-Archive -Path (Join-Path $SymbolsWork "*") -DestinationPath $SymbolsZip -CompressionLevel Optimal
  }

  $HygieneArgs = @("scripts/release/verify_release_hygiene.py")
  if ($env:ENVIRONMENT -eq "production" -or $env:CI -eq "true") {
    $HygieneArgs += "--require-production"
  }
  $HygieneArgs += $DistDir
  & python @HygieneArgs
  if ($LASTEXITCODE -ne 0) {
    throw "Release hygiene verification failed with exit code $LASTEXITCODE"
  }
} finally {
  if ($TempPfx -and (Test-Path $TempPfx)) {
    Remove-Item -Force $TempPfx
  }
}

Get-ChildItem -Path $DistDir -Filter "AlphaJournal-$Version-windows*" | Format-Table Name, Length -AutoSize
Write-Host "==> Windows packaging complete."
