# windows/ps1/winget-manifest.ps1 - Generate and validate Microsoft winget-pkgs manifests for NumKit
param(
    [string]$Version = "1.0.0-preview.1",
    [string]$Sha256 = "",
    [string]$Repo = "numkit/bundle",
    [string]$OutRoot = "",
    [string]$ReleaseDate = "",
    [switch]$SkipValidate = $false
)

& {
    $ErrorActionPreference = "Stop"
    $ProgressPreference = "SilentlyContinue"
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    } catch {}

    $cleanVer = $Version.Trim().TrimStart('v', 'V')
    $tagName  = "v$cleanVer"

    $repoRoot = if ($PSScriptRoot) { [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot "..\..")) } else { (Get-Location).Path }
    if ([string]::IsNullOrWhiteSpace($OutRoot)) {
        $OutRoot = Join-Path $repoRoot "winget"
    }
    $OutRoot = [System.IO.Path]::GetFullPath($OutRoot)

    $isLegacyPreview1 = ($cleanVer -eq "1.0.0-preview.1")
    $installerPrefix  = if ($isLegacyPreview1) { "NumKit" } else { "numkit" }
    $installerName    = "$installerPrefix-$cleanVer-windows-x64-setup.exe"
    $installerUrl     = "https://github.com/$Repo/releases/download/$tagName/$installerName"
    $shaUrl           = "$installerUrl.sha256"
    $releaseUrl       = "https://github.com/$Repo/releases/tag/$tagName"

    if ([string]::IsNullOrWhiteSpace($Sha256)) {
        Write-Host "==> Fetching SHA-256 from $shaUrl..." -ForegroundColor Cyan
        $rawSha = (Invoke-RestMethod -Uri $shaUrl).Trim()
        if ($rawSha -match "^([0-9a-fA-F]{64})\b") {
            $Sha256 = $Matches[1].ToUpperInvariant()
        } else {
            throw "Could not parse SHA-256 hash from '$shaUrl': '$rawSha'"
        }
    } else {
        $Sha256 = $Sha256.Trim().ToUpperInvariant()
        if ($Sha256 -notmatch "^[0-9A-F]{64}$") {
            throw "Invalid SHA-256 value: '$Sha256'"
        }
    }

    if ([string]::IsNullOrWhiteSpace($ReleaseDate)) {
        try {
            $relInfo = Invoke-RestMethod -Uri "https://api.github.com/repos/$Repo/releases/tags/$tagName" -Headers @{ "User-Agent" = "numkit-winget-gen" }
            if ($relInfo.published_at) {
                $ReleaseDate = ([DateTime]::Parse($relInfo.published_at).ToUniversalTime()).ToString("yyyy-MM-dd")
            }
        } catch {}
        if ([string]::IsNullOrWhiteSpace($ReleaseDate)) {
            $ReleaseDate = (Get-Date).ToUniversalTime().ToString("yyyy-MM-dd")
        }
    }

    $manifestDir = Join-Path $OutRoot "manifests\n\NumKit\NumKit\$cleanVer"
    New-Item -ItemType Directory -Force -Path $manifestDir | Out-Null

    $schemaVer = "1.10.0"
    $utf8NoBom = [System.Text.UTF8Encoding]::new($false)

    $versionYaml = @"
# Created using NumKit winget-manifest.ps1
# yaml-language-server: `$schema=https://aka.ms/winget-manifest.version.$schemaVer.schema.json

PackageIdentifier: NumKit.NumKit
PackageVersion: $cleanVer
DefaultLocale: en-US
ManifestType: version
ManifestVersion: $schemaVer
"@

    $commandsBlock = if ($isLegacyPreview1) {
@"
Commands:
- numkit
- numkit-codegen
"@
    } else {
@"
Commands:
- numkit
"@
    }

    $arpBlock = if ($isLegacyPreview1) {
@"
AppsAndFeaturesEntries:
- DisplayName: NumKit $cleanVer
  Publisher: NumKit
  ProductCode: '{8F6C3E1D-9B27-4E3A-B10F-6C4E7C14A8B2}_is1'
"@
    } else {
        "ProductCode: '{8F6C3E1D-9B27-4E3A-B10F-6C4E7C14A8B2}_is1'"
    }

    $transpilerDesc = if ($isLegacyPreview1) {
        "the numkit-codegen ahead-of-time C++20 transpiler"
    } else {
        "an ahead-of-time C++20 transpiler (numkit build / numkit codegen)"
    }

    $installerYaml = @"
# Created using NumKit winget-manifest.ps1
# yaml-language-server: `$schema=https://aka.ms/winget-manifest.installer.$schemaVer.schema.json

PackageIdentifier: NumKit.NumKit
PackageVersion: $cleanVer
InstallerType: inno
UpgradeBehavior: install
$commandsBlock
FileExtensions:
- m
ReleaseDate: $ReleaseDate
$arpBlock
Installers:
- Architecture: x64
  Scope: user
  InstallerUrl: $installerUrl
  InstallerSha256: $Sha256
  InstallerSwitches:
    Custom: /CURRENTUSER
- Architecture: x64
  Scope: machine
  InstallerUrl: $installerUrl
  InstallerSha256: $Sha256
  InstallerSwitches:
    Custom: /ALLUSERS
ManifestType: installer
ManifestVersion: $schemaVer
"@

    $localeYaml = @"
# Created using NumKit winget-manifest.ps1
# yaml-language-server: `$schema=https://aka.ms/winget-manifest.defaultLocale.$schemaVer.schema.json

PackageIdentifier: NumKit.NumKit
PackageVersion: $cleanVer
PackageLocale: en-US
Publisher: NumKit
PublisherUrl: https://github.com/numkit
PublisherSupportUrl: https://github.com/numkit/bundle/issues
Author: NumKit Contributors
PackageName: NumKit
PackageUrl: https://github.com/numkit/bundle
License: 0BSD
LicenseUrl: https://github.com/numkit/bundle/blob/main/LICENSE
Copyright: Copyright (c) NumKit Contributors
ShortDescription: High-performance C++20 scientific computing runtime, AOT transpiler, and desktop IDE
Description: |-
  NumKit is an open-source high-performance numerical and scientific computing environment written in C++20.
  It includes the NumKit CLI/REPL runtime, $transpilerDesc,
  a native GPU-accelerated desktop IDE with interactive 2D/3D plotting, a package manager,
  and eight official domain toolboxes (signal, control, stats, wavelet, audio, comm, image, and cas).
Moniker: numkit
Tags:
- scientific-computing
- numerical
- mathematics
- signal-processing
- plotting
- ide
- cpp20
- cli
ReleaseNotesUrl: $releaseUrl
ManifestType: defaultLocale
ManifestVersion: $schemaVer
"@

    $files = @{
        "NumKit.NumKit.yaml"              = $versionYaml
        "NumKit.NumKit.installer.yaml"    = $installerYaml
        "NumKit.NumKit.locale.en-US.yaml" = $localeYaml
    }
    foreach ($name in $files.Keys) {
        $text = ($files[$name] -replace "`r`n", "`n").TrimEnd("`n") + "`n"
        [System.IO.File]::WriteAllText((Join-Path $manifestDir $name), $text, $utf8NoBom)
    }

    Write-Host "==> Generated winget manifests in: $manifestDir" -ForegroundColor Green

    if (-not $SkipValidate) {
        $wingetCmd = Get-Command winget -ErrorAction SilentlyContinue
        if ($wingetCmd) {
            Write-Host "==> Validating manifests with winget validate..." -ForegroundColor Cyan
            & $wingetCmd.Source validate --manifest $manifestDir | Out-Host
            if ($LASTEXITCODE -ne 0) {
                throw "winget validate failed with exit code $LASTEXITCODE"
            }
        } else {
            Write-Host "==> [WARN] winget CLI not found; skipped schema validation." -ForegroundColor Yellow
        }
    }
}
