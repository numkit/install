# windows/ps1/zig.ps1 - Standalone portable Zig C++20 toolchain installer & locator for Windows
param(
    [string]$Prefix = $(if ($env:NUMKIT_PREFIX) { $env:NUMKIT_PREFIX } else { "$HOME\.numkit" }),
    [string]$ZigVersion = "0.13.0",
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
    $portableZig  = Join-Path $toolchainDir "zig\zig.exe"

    function Write-Info([string]$msg, [string]$color = "Cyan") {
        if (-not $Quiet) { Write-Host $msg -ForegroundColor $color }
    }

    function Add-UserPathEntry([string]$dirToAdd) {
        if ($NoPathUpdate -or [string]::IsNullOrWhiteSpace($dirToAdd)) { return }
        if (-not ($env:Path -split ";" | Where-Object { $_.TrimEnd('\') -ieq $dirToAdd.TrimEnd('\') })) {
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

    function Find-ExistingZig {
        if (Test-Path $portableZig) { return $portableZig }
        if (-not $ForcePortable) {
            $cmd = Get-Command zig -ErrorAction SilentlyContinue
            if ($cmd) { return $cmd.Source }
        }
        return ""
    }

    $foundZig = Find-ExistingZig
    if ($Check) {
        $ver = if ($foundZig) { (& $foundZig version 2>$null) -join " " } else { "" }
        if (-not $Quiet) {
            if ($foundZig) {
                Write-Host ("  [OK]      Zig C++   : {0} (zig {1})" -f $foundZig, $ver) -ForegroundColor Green
            } else {
                Write-Host "  [MISSING] Zig C++   : not installed" -ForegroundColor Yellow
            }
        }
        if ($PassThru) {
            return [pscustomobject]@{ Found = [bool]$foundZig; Path = $foundZig; Version = $ver }
        }
        if (-not $foundZig) {
            if ($PSCommandPath) { exit 1 }
            $global:LASTEXITCODE = 1
        }
        return
    }

    if (-not $foundZig) {
        New-Item -ItemType Directory -Force -Path $toolchainDir | Out-Null
        $arch       = if ($env:PROCESSOR_ARCHITECTURE -eq "ARM64") { "aarch64" } else { "x86_64" }
        $zipName    = "zig-windows-$arch-$ZigVersion"
        $url        = "https://ziglang.org/download/$ZigVersion/$zipName.zip"
        $zipPath    = Join-Path $toolchainDir "$zipName.zip"
        $extractDir = Join-Path $toolchainDir "zig_tmp"
        $destDir    = Join-Path $toolchainDir "zig"

        Write-Info "==> Downloading portable Zig C++ toolchain ($ZigVersion, $arch)..."
        $curlExe = "$env:SystemRoot\System32\curl.exe"
        if (Test-Path $curlExe) {
            & $curlExe -fL --retry 3 -o $zipPath $url | Out-Host
            if ($LASTEXITCODE -ne 0) { Remove-Item -Force $zipPath -ErrorAction SilentlyContinue }
        }
        if (-not (Test-Path $zipPath)) {
            Invoke-WebRequest -Uri $url -OutFile $zipPath -UseBasicParsing | Out-Null
        }

        Write-Info "==> Extracting Zig C++ toolchain..."
        if (Test-Path $extractDir) { Remove-Item -Recurse -Force $extractDir }
        New-Item -ItemType Directory -Force -Path $extractDir | Out-Null
        $tarExe = "$env:SystemRoot\System32\tar.exe"
        $extracted = $false
        if (Test-Path $tarExe) {
            & $tarExe -xf $zipPath -C $extractDir | Out-Host
            if ($LASTEXITCODE -eq 0) { $extracted = $true }
        }
        if (-not $extracted) {
            [System.IO.Compression.ZipFile]::ExtractToDirectory($zipPath, $extractDir)
        }
        if (Test-Path $destDir) { Remove-Item -Recurse -Force $destDir }
        Move-Item -Path (Join-Path $extractDir $zipName) -Destination $destDir
        Remove-Item -Recurse -Force $extractDir, $zipPath -ErrorAction SilentlyContinue
        $foundZig = $portableZig
    }

    if (-not (Test-Path $foundZig)) { throw "Zig C++ installation failed." }
    Add-UserPathEntry (Split-Path -Parent $foundZig)
    $zigVerStr = (& $foundZig version 2>$null) -join " "
    Write-Info "==> Zig C++ ready: $foundZig (zig $zigVerStr)" "Green"

    if ($PassThru) {
        return [pscustomobject]@{ Found = $true; Path = $foundZig; Version = $zigVerStr }
    }
}
