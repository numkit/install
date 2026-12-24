# windows/ps1/cmake.ps1 - Standalone CMake (>= 3.21) + Ninja installer & locator for Windows
param(
    [string]$Prefix = $(if ($env:NUMKIT_PREFIX) { $env:NUMKIT_PREFIX } else { "$HOME\.numkit" }),
    [string]$CMakeVersion = "3.30.5",
    [string]$NinjaVersion = "1.12.1",
    [switch]$ForcePortable = $false,
    [switch]$SkipNinja = $false,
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

    $Prefix        = [System.IO.Path]::GetFullPath($Prefix)
    $toolchainDir  = Join-Path $Prefix "toolchain"
    $portableCMake = Join-Path $toolchainDir "cmake\bin\cmake.exe"
    $portableNinja = Join-Path $toolchainDir "ninja\ninja.exe"

    function Write-Info([string]$msg, [string]$color = "Cyan") {
        if (-not $Quiet) { Write-Host $msg -ForegroundColor $color }
    }

    function Invoke-FastDownload([string]$url, [string]$outFile) {
        $curlExe = "$env:SystemRoot\System32\curl.exe"
        if (Test-Path $curlExe) {
            & $curlExe -fL --retry 3 -o $outFile $url | Out-Host
            if ($LASTEXITCODE -eq 0 -and (Test-Path $outFile)) { return }
        }
        Invoke-WebRequest -Uri $url -OutFile $outFile -UseBasicParsing | Out-Null
    }

    function Invoke-FastExtract([string]$zipPath, [string]$destDir) {
        if (Test-Path $destDir) { Remove-Item -Recurse -Force $destDir }
        New-Item -ItemType Directory -Force -Path $destDir | Out-Null
        $tarExe = "$env:SystemRoot\System32\tar.exe"
        if (Test-Path $tarExe) {
            & $tarExe -xf $zipPath -C $destDir | Out-Host
            if ($LASTEXITCODE -eq 0) { return }
        }
        [System.IO.Compression.ZipFile]::ExtractToDirectory($zipPath, $destDir)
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

    function Test-CMakeMinVersion([string]$exe) {
        if (-not $exe -or -not (Test-Path $exe)) { return $false }
        $firstLine = (& $exe --version 2>$null | Select-Object -First 1)
        if ($firstLine -match "(\d+)\.(\d+)(?:\.(\d+))?") {
            $v = [Version]::new([int]$Matches[1], [int]$Matches[2], $(if ($Matches[3]) { [int]$Matches[3] } else { 0 }))
            return ($v -ge [Version]::new(3, 21, 0))
        }
        return $false
    }

    function Find-ExistingCMake {
        if ((Test-Path $portableCMake) -and (Test-CMakeMinVersion $portableCMake)) { return $portableCMake }
        if (-not $ForcePortable) {
            $cmd = Get-Command cmake -ErrorAction SilentlyContinue
            if ($cmd -and (Test-CMakeMinVersion $cmd.Source)) { return $cmd.Source }
            foreach ($c in @(
                "C:\Program Files\CMake\bin\cmake.exe",
                "C:\Program Files\Microsoft Visual Studio\2022\Community\Common7\IDE\CommonExtensions\Microsoft\CMake\CMake\bin\cmake.exe",
                "C:\Program Files\Microsoft Visual Studio\2022\Professional\Common7\IDE\CommonExtensions\Microsoft\CMake\CMake\bin\cmake.exe",
                "C:\Program Files\Microsoft Visual Studio\2022\Enterprise\Common7\IDE\CommonExtensions\Microsoft\CMake\CMake\bin\cmake.exe",
                "C:\Program Files\Microsoft Visual Studio\2022\BuildTools\Common7\IDE\CommonExtensions\Microsoft\CMake\CMake\bin\cmake.exe"
            )) {
                if (Test-CMakeMinVersion $c) { return $c }
            }
        }
        return ""
    }

    function Find-ExistingNinja {
        if (Test-Path $portableNinja) { return $portableNinja }
        if (-not $ForcePortable) {
            $cmd = Get-Command ninja -ErrorAction SilentlyContinue
            if ($cmd) { return $cmd.Source }
            foreach ($c in @(
                "C:\Program Files\Microsoft Visual Studio\2022\Community\Common7\IDE\CommonExtensions\Microsoft\CMake\Ninja\ninja.exe",
                "C:\Program Files\Microsoft Visual Studio\2022\Professional\Common7\IDE\CommonExtensions\Microsoft\CMake\Ninja\ninja.exe",
                "C:\Program Files\Microsoft Visual Studio\2022\Enterprise\Common7\IDE\CommonExtensions\Microsoft\CMake\Ninja\ninja.exe",
                "C:\Program Files\Microsoft Visual Studio\2022\BuildTools\Common7\IDE\CommonExtensions\Microsoft\CMake\Ninja\ninja.exe"
            )) {
                if (Test-Path $c) { return $c }
            }
        }
        return ""
    }

    $foundCMake = Find-ExistingCMake
    $foundNinja = if ($SkipNinja) { "" } else { Find-ExistingNinja }

    if ($Check) {
        $cmakeVer = if ($foundCMake) { (& $foundCMake --version 2>$null | Select-Object -First 1) } else { "" }
        $ninjaVer = if ($foundNinja) { (& $foundNinja --version 2>$null | Select-Object -First 1) } else { "" }
        if (-not $Quiet) {
            if ($foundCMake) {
                Write-Host ("  [OK]      CMake     : {0} ({1})" -f $foundCMake, $cmakeVer) -ForegroundColor Green
            } else {
                Write-Host "  [MISSING] CMake     : >= 3.21 not installed" -ForegroundColor Yellow
            }
            if (-not $SkipNinja) {
                if ($foundNinja) {
                    Write-Host ("  [OK]      Ninja     : {0} (ninja {1})" -f $foundNinja, $ninjaVer) -ForegroundColor Green
                } else {
                    Write-Host "  [MISSING] Ninja     : not installed" -ForegroundColor Yellow
                }
            }
        }
        if ($PassThru) {
            return [pscustomobject]@{
                CMakeFound   = [bool]$foundCMake
                CMakePath    = $foundCMake
                CMakeVersion = $cmakeVer
                NinjaFound   = [bool]$foundNinja
                NinjaPath    = $foundNinja
                NinjaVersion = $ninjaVer
            }
        }
        if (-not $foundCMake -or (-not $SkipNinja -and -not $foundNinja)) {
            if ($PSCommandPath) { exit 1 }
            $global:LASTEXITCODE = 1
        }
        return
    }

    New-Item -ItemType Directory -Force -Path $toolchainDir | Out-Null

    if (-not $foundCMake) {
        $cmakeArch  = if ($env:PROCESSOR_ARCHITECTURE -eq "ARM64") { "windows-arm64" } else { "windows-x86_64" }
        $zipName    = "cmake-$CMakeVersion-$cmakeArch"
        $url        = "https://github.com/Kitware/CMake/releases/download/v$CMakeVersion/$zipName.zip"
        $zipPath    = Join-Path $toolchainDir "$zipName.zip"
        $extractDir = Join-Path $toolchainDir "cmake_tmp"
        $destDir    = Join-Path $toolchainDir "cmake"

        Write-Info "==> Downloading portable CMake ($CMakeVersion, $cmakeArch)..."
        Invoke-FastDownload $url $zipPath
        Invoke-FastExtract $zipPath $extractDir
        if (Test-Path $destDir) { Remove-Item -Recurse -Force $destDir }
        Move-Item -Path (Join-Path $extractDir $zipName) -Destination $destDir
        Remove-Item -Recurse -Force $extractDir, $zipPath -ErrorAction SilentlyContinue
        $foundCMake = $portableCMake
    }

    if (-not $SkipNinja -and -not $foundNinja) {
        $ninjaZip = if ($env:PROCESSOR_ARCHITECTURE -eq "ARM64") { "ninja-winarm64.zip" } else { "ninja-win.zip" }
        $url      = "https://github.com/ninja-build/ninja/releases/download/v$NinjaVersion/$ninjaZip"
        $zipPath  = Join-Path $toolchainDir $ninjaZip
        $destDir  = Join-Path $toolchainDir "ninja"

        Write-Info "==> Downloading portable Ninja ($NinjaVersion)..."
        Invoke-FastDownload $url $zipPath
        Invoke-FastExtract $zipPath $destDir
        Remove-Item -Force $zipPath -ErrorAction SilentlyContinue
        $foundNinja = $portableNinja
    }

    if (-not (Test-Path $foundCMake)) { throw "CMake installation failed." }
    Add-UserPathEntry (Split-Path -Parent $foundCMake)
    $cmakeVerOut = (& $foundCMake --version 2>$null | Select-Object -First 1)
    Write-Info "==> CMake ready: $foundCMake ($cmakeVerOut)" "Green"

    $ninjaVerOut = ""
    if (-not $SkipNinja) {
        if (-not (Test-Path $foundNinja)) { throw "Ninja installation failed." }
        Add-UserPathEntry (Split-Path -Parent $foundNinja)
        $ninjaVerOut = (& $foundNinja --version 2>$null | Select-Object -First 1)
        Write-Info "==> Ninja ready: $foundNinja (ninja $ninjaVerOut)" "Green"
    }

    if ($PassThru) {
        return [pscustomobject]@{
            CMakeFound   = $true
            CMakePath    = $foundCMake
            CMakeVersion = $cmakeVerOut
            NinjaFound   = (-not $SkipNinja)
            NinjaPath    = $foundNinja
            NinjaVersion = $ninjaVerOut
        }
    }
}
