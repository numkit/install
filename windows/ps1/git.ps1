# windows/ps1/git.ps1 - Standalone Git installer & locator for Windows (winget or portable MinGit)
param(
    [string]$Prefix = $(if ($env:NUMKIT_PREFIX) { $env:NUMKIT_PREFIX } else { "$HOME\.numkit" }),
    [switch]$ForcePortable = $false,
    [switch]$Check = $false,
    [switch]$NoPathUpdate = $false,
    [switch]$Quiet = $false,
    [switch]$PassThru = $false
)

& {
    $ErrorActionPreference = "Stop"
    $ProgressPreference = "SilentlyContinue"
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    } catch {}
    Add-Type -AssemblyName System.IO.Compression.FileSystem

    $Prefix       = [System.IO.Path]::GetFullPath($Prefix)
    $toolchainDir = Join-Path $Prefix "toolchain"
    $portableDir  = Join-Path $toolchainDir "git"
    $portableGit  = Join-Path $portableDir "cmd\git.exe"

    function Write-Info([string]$msg, [string]$color = "Cyan") {
        if (-not $Quiet) { Write-Host $msg -ForegroundColor $color }
    }

    function Add-UserPathEntry([string]$dirToAdd) {
        if ($NoPathUpdate -or [string]::IsNullOrWhiteSpace($dirToAdd)) { return }
        if ($env:Path -split ";" | Where-Object { $_.TrimEnd('\') -ieq $dirToAdd.TrimEnd('\') }) {
            # Already in current process PATH
        } else {
            $env:Path = "$dirToAdd;$env:Path"
        }
        $userPath = [Environment]::GetEnvironmentVariable("Path", "User")
        if (-not $userPath) { $userPath = "" }
        $exists = $false
        foreach ($entry in ($userPath -split ";" | Where-Object { $_ -ne "" })) {
            if ($entry.TrimEnd('\') -ieq $dirToAdd.TrimEnd('\')) { $exists = $true; break }
        }
        if (-not $exists) {
            $newPath = if ([string]::IsNullOrWhiteSpace($userPath)) { $dirToAdd } else { "$userPath;$dirToAdd" }
            [Environment]::SetEnvironmentVariable("Path", $newPath, "User")
            Write-Info "==> Added '$dirToAdd' to User PATH." "Green"
        }
    }

    function Find-ExistingGit {
        if (Test-Path $portableGit) { return $portableGit }
        if (-not $ForcePortable) {
            $cmd = Get-Command git -ErrorAction SilentlyContinue
            if ($cmd) { return $cmd.Source }
            foreach ($cand in @(
                "C:\Program Files\Git\cmd\git.exe",
                "C:\Program Files\Git\bin\git.exe",
                "C:\Program Files (x86)\Git\cmd\git.exe"
            )) {
                if (Test-Path $cand) { return $cand }
            }
        }
        return ""
    }

    $foundGit = Find-ExistingGit
    if ($Check) {
        $ver = if ($foundGit) { (& $foundGit --version 2>$null) -join " " } else { "" }
        if (-not $Quiet) {
            if ($foundGit) {
                Write-Host ("  [OK]      Git       : {0} ({1})" -f $foundGit, $ver) -ForegroundColor Green
            } else {
                Write-Host "  [MISSING] Git       : not installed" -ForegroundColor Yellow
            }
        }
        if ($PassThru) {
            return [pscustomobject]@{ Found = [bool]$foundGit; Path = $foundGit; Version = $ver }
        }
        if (-not $foundGit) {
            if ($PSCommandPath) { exit 1 }
            $global:LASTEXITCODE = 1
        }
        return
    }

    if (-not $foundGit -and -not $ForcePortable) {
        if (Get-Command winget -ErrorAction SilentlyContinue) {
            Write-Info "==> Installing Git via winget..." "Yellow"
            & winget install --id Git.Git -e --source winget --accept-package-agreements --accept-source-agreements | Out-Host
            $foundGit = Find-ExistingGit
        }
    }

    if (-not $foundGit) {
        New-Item -ItemType Directory -Force -Path $toolchainDir | Out-Null
        $gitVer = "2.47.1"
        $archTag = if ($env:PROCESSOR_ARCHITECTURE -eq "ARM64") { "arm64" } else { "64-bit" }
        $zipName = "MinGit-$gitVer-$archTag.zip"
        $url     = "https://github.com/git-for-windows/git/releases/download/v$gitVer.windows.1/$zipName"
        $zipPath = Join-Path $toolchainDir $zipName

        Write-Info "==> Downloading portable MinGit ($gitVer, $archTag)..."
        $curlExe = "$env:SystemRoot\System32\curl.exe"
        if (Test-Path $curlExe) {
            & $curlExe -fL --retry 3 -o $zipPath $url | Out-Host
            if ($LASTEXITCODE -ne 0) { Remove-Item -Force $zipPath -ErrorAction SilentlyContinue }
        }
        if (-not (Test-Path $zipPath)) {
            Invoke-WebRequest -Uri $url -OutFile $zipPath -UseBasicParsing | Out-Null
        }

        if (Test-Path $portableDir) { Remove-Item -Recurse -Force $portableDir }
        New-Item -ItemType Directory -Force -Path $portableDir | Out-Null
        $tarExe = "$env:SystemRoot\System32\tar.exe"
        $extracted = $false
        if (Test-Path $tarExe) {
            & $tarExe -xf $zipPath -C $portableDir | Out-Host
            if ($LASTEXITCODE -eq 0) { $extracted = $true }
        }
        if (-not $extracted) {
            [System.IO.Compression.ZipFile]::ExtractToDirectory($zipPath, $portableDir)
        }
        Remove-Item -Force $zipPath -ErrorAction SilentlyContinue
        $foundGit = $portableGit
    }

    if (-not (Test-Path $foundGit)) {
        throw "Git installation failed: '$foundGit' not found."
    }

    Add-UserPathEntry (Split-Path -Parent $foundGit)
    $gitVerStr = (& $foundGit --version 2>$null) -join " "
    Write-Info "==> Git ready: $foundGit ($gitVerStr)" "Green"

    if ($PassThru) {
        return [pscustomobject]@{ Found = $true; Path = $foundGit; Version = $gitVerStr }
    }
}
