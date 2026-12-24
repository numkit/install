# windows/ps1/toolchain.ps1 - Complete C++20 build toolchain orchestrator & diagnostic tool for Windows
param(
    [string]$Prefix = $(if ($env:NUMKIT_PREFIX) { $env:NUMKIT_PREFIX } else { "$HOME\.numkit" }),
    [ValidateSet("auto", "msvc", "zig", "all")]
    [string]$Compiler = "auto",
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

    $Prefix       = [System.IO.Path]::GetFullPath($Prefix)
    $toolchainDir = Join-Path $Prefix "toolchain"
    $scriptsCache = Join-Path $toolchainDir "scripts\windows\ps1"
    $baseUrl      = if ($env:NUMKIT_INSTALL_BASE_URL) { $env:NUMKIT_INSTALL_BASE_URL.TrimEnd('/') } else { "https://raw.githubusercontent.com/numkit/install/main" }

    function Invoke-Ps1File([string]$Path, [hashtable]$Params) {
        if ($PSScriptRoot) {
            return (& $Path @Params)
        }
        $rawCode = Get-Content -Raw -Path $Path -Encoding UTF8
        if ($rawCode.Length -gt 0 -and [int]$rawCode[0] -eq 0xFEFF) {
            $rawCode = $rawCode.Substring(1)
        }
        $sb = [scriptblock]::Create($rawCode)
        return (& $sb @Params)
    }

    function Resolve-ModuleScript([string]$name) {
        if ($PSScriptRoot -and ($PSScriptRoot.TrimEnd('\') -ine $scriptsCache.TrimEnd('\'))) {
            $localCand = Join-Path $PSScriptRoot "$name.ps1"
            if (Test-Path $localCand) { return $localCand }
        }
        New-Item -ItemType Directory -Force -Path $scriptsCache | Out-Null
        $dest = Join-Path $scriptsCache "$name.ps1"
        $tmp  = "$dest.tmp"
        $url  = "$baseUrl/windows/ps1/$name.ps1"
        if (Test-Path $tmp) { Remove-Item -Force $tmp -ErrorAction SilentlyContinue }
        $downloaded = $false
        $curlExe = "$env:SystemRoot\System32\curl.exe"
        if (Test-Path $curlExe) {
            & $curlExe -fsSL --retry 3 -o $tmp $url | Out-Host
            if ($LASTEXITCODE -eq 0 -and (Test-Path $tmp)) { $downloaded = $true }
        }
        if (-not $downloaded) {
            Invoke-WebRequest -Uri $url -OutFile $tmp -UseBasicParsing | Out-Null
        }
        Move-Item -Force -Path $tmp -Destination $dest
        return $dest
    }

    $gitScript   = Resolve-ModuleScript "git"
    $cmakeScript = Resolve-ModuleScript "cmake"
    $zigScript   = Resolve-ModuleScript "zig"
    $msvcScript  = Resolve-ModuleScript "msvc"

    if ($Check) {
        if (-not $Quiet) {
            Write-Host "==> NumKit Windows C++20 Toolchain Status (Prefix: $Prefix)" -ForegroundColor Cyan
        }
        $gitInfo   = Invoke-Ps1File $gitScript   @{ Prefix = $Prefix; Check = $true; Quiet = [bool]$Quiet; PassThru = $true }
        $cmakeInfo = Invoke-Ps1File $cmakeScript @{ Prefix = $Prefix; Check = $true; Quiet = [bool]$Quiet; PassThru = $true }
        $msvcInfo  = Invoke-Ps1File $msvcScript  @{ Check = $true; Quiet = [bool]$Quiet; PassThru = $true }
        $zigInfo   = Invoke-Ps1File $zigScript   @{ Prefix = $Prefix; Check = $true; Quiet = [bool]$Quiet; PassThru = $true }

        $hasCompiler = $msvcInfo.Found -or $zigInfo.Found
        $ready = $gitInfo.Found -and $cmakeInfo.CMakeFound -and ($msvcInfo.Found -or ($zigInfo.Found -and $cmakeInfo.NinjaFound))
        if (-not $Quiet) {
            $activeDesc = if ($msvcInfo.Found) { "MSVC (Visual Studio $($msvcInfo.Version))" } elseif ($zigInfo.Found) { "Zig C++ ($($zigInfo.Version))" } else { "NONE" }
            Write-Host ("  Active C++20 Compiler : {0}" -f $activeDesc) -ForegroundColor $(if ($hasCompiler) { "Green" } else { "Red" })
            Write-Host ("  Build Readiness       : {0}" -f $(if ($ready) { "READY" } else { "INCOMPLETE (run windows\toolchain.cmd to install missing tools)" })) -ForegroundColor $(if ($ready) { "Green" } else { "Yellow" })
        }
        if ($PassThru) {
            return [pscustomobject]@{
                Ready   = $ready
                Git     = $gitInfo.Path
                CMake   = $cmakeInfo.CMakePath
                Ninja   = $cmakeInfo.NinjaPath
                Zig     = $zigInfo.Path
                HasMsvc = $msvcInfo.Found
                VcVars  = $msvcInfo.VcVars
                UseZig  = (-not $msvcInfo.Found)
            }
        }
        if (-not $ready) {
            if ($PSCommandPath) { exit 1 }
            $global:LASTEXITCODE = 1
        }
        return
    }

    if (-not $Quiet) {
        Write-Host "==> Provisioning NumKit Windows C++20 Toolchain (Mode: $Compiler, Prefix: $Prefix)" -ForegroundColor Cyan
    }

    New-Item -ItemType Directory -Force -Path $toolchainDir | Out-Null

    $gitInfo  = Invoke-Ps1File $gitScript  @{ Prefix = $Prefix; NoPathUpdate = [bool]$NoPathUpdate; Quiet = [bool]$Quiet; PassThru = $true }
    $msvcInfo = Invoke-Ps1File $msvcScript @{ Check = $true; Quiet = $true; PassThru = $true }

    if ($Compiler -eq "msvc" -or $Compiler -eq "all") {
        $msvcInfo = Invoke-Ps1File $msvcScript @{ Quiet = [bool]$Quiet; PassThru = $true }
    }

    $useZigCompiler = ($Compiler -eq "zig") -or (-not $msvcInfo.Found)
    $needNinja      = $useZigCompiler -or ($Compiler -eq "all")
    $cmakeInfo      = Invoke-Ps1File $cmakeScript @{ Prefix = $Prefix; SkipNinja = (-not $needNinja); NoPathUpdate = [bool]$NoPathUpdate; Quiet = [bool]$Quiet; PassThru = $true }

    $zigInfo = [pscustomobject]@{ Found = $false; Path = ""; Version = "" }
    if ($Compiler -ne "msvc") {
        $zigInfo = Invoke-Ps1File $zigScript @{ Prefix = $Prefix; NoPathUpdate = [bool]$NoPathUpdate; Quiet = [bool]$Quiet; PassThru = $true }
    } else {
        $zigInfo = Invoke-Ps1File $zigScript @{ Prefix = $Prefix; Check = $true; Quiet = $true; PassThru = $true }
    }

    # Generate env.cmd and env.ps1 for instant shell activation
    $pathDirs = @()
    foreach ($exe in @($cmakeInfo.CMakePath, $cmakeInfo.NinjaPath, $zigInfo.Path, $gitInfo.Path, (Join-Path $Prefix "bin\numkit.exe"))) {
        if (-not [string]::IsNullOrWhiteSpace($exe)) {
            $dir = Split-Path -Parent $exe
            if ($dir -and ($pathDirs -notcontains $dir)) { $pathDirs += $dir }
        }
    }

    $envCmdLines = @("@echo off")
    if ($pathDirs.Count -gt 0) {
        $envCmdLines += "set `"PATH=$($pathDirs -join ';');%PATH%`""
    }
    if ($msvcInfo.Found -and $msvcInfo.VcVars) {
        $envCmdLines += "call `"$($msvcInfo.VcVars)`" >nul"
    }
    $envCmdPath = Join-Path $toolchainDir "env.cmd"
    Set-Content -Path $envCmdPath -Value ($envCmdLines -join "`r`n") -Encoding Ascii

    $envPs1Lines = @()
    foreach ($d in $pathDirs) {
        $envPs1Lines += "if (-not (`$env:Path -split ';' | Where-Object { `$_.TrimEnd('\') -ieq '$d' })) { `$env:Path = '$d;' + `$env:Path }"
    }
    $envPs1Path = Join-Path $toolchainDir "env.ps1"
    Set-Content -Path $envPs1Path -Value ($envPs1Lines -join "`r`n") -Encoding UTF8

    if (-not $Quiet) {
        Write-Host "==> Toolchain ready!" -ForegroundColor Green
        Write-Host "    Activate in cmd.exe    : call `"$envCmdPath`"" -ForegroundColor DarkGray
        Write-Host "    Activate in PowerShell : . `"$envPs1Path`"" -ForegroundColor DarkGray
    }

    if ($PassThru) {
        return [pscustomobject]@{
            Ready   = $true
            Git     = $gitInfo.Path
            CMake   = $cmakeInfo.CMakePath
            Ninja   = $cmakeInfo.NinjaPath
            Zig     = $zigInfo.Path
            HasMsvc = $msvcInfo.Found
            VcVars  = $msvcInfo.VcVars
            UseZig  = $useZigCompiler
            EnvCmd  = $envCmdPath
            EnvPs1  = $envPs1Path
        }
    }
}
