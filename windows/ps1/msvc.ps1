# windows/ps1/msvc.ps1 - Visual Studio 2022 C++ Build Tools (VCTools + Windows SDK) locator & installer
param(
    [switch]$Check = $false,
    [switch]$Quiet = $false,
    [switch]$PassThru = $false
)

& {
    $ErrorActionPreference = "Stop"
    $ProgressPreference = "SilentlyContinue"
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    } catch {}

    function Write-Info([string]$msg, [string]$color = "Cyan") {
        if (-not $Quiet) { Write-Host $msg -ForegroundColor $color }
    }

    function Find-MsvcInstallation {
        $vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
        if (-not (Test-Path $vswhere)) {
            return [pscustomobject]@{ Found = $false; InstallPath = ""; VcVars = ""; Version = "" }
        }
        $comp = if ($env:PROCESSOR_ARCHITECTURE -eq "ARM64") {
            "Microsoft.VisualStudio.Component.VC.Tools.ARM64"
        } else {
            "Microsoft.VisualStudio.Component.VC.Tools.x86.x64"
        }
        $vsPath = (& $vswhere -latest -products * -requires $comp -property installationPath 2>$null | Select-Object -First 1)
        if ([string]::IsNullOrWhiteSpace($vsPath) -and $env:PROCESSOR_ARCHITECTURE -eq "ARM64") {
            $vsPath = (& $vswhere -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath 2>$null | Select-Object -First 1)
        }
        if ([string]::IsNullOrWhiteSpace($vsPath)) {
            return [pscustomobject]@{ Found = $false; InstallPath = ""; VcVars = ""; Version = "" }
        }
        $vsVer = (& $vswhere -path $vsPath -property installationVersion 2>$null | Select-Object -First 1)
        if ([string]::IsNullOrWhiteSpace($vsVer) -or ($vsVer -match "Error")) {
            $vsVer = (& $vswhere -latest -products * -requires $comp -property installationVersion 2>$null | Select-Object -First 1)
        }
        $vcvarsName = if ($env:PROCESSOR_ARCHITECTURE -eq "ARM64" -and (Test-Path (Join-Path $vsPath "VC\Auxiliary\Build\vcvarsarm64.bat"))) {
            "vcvarsarm64.bat"
        } else {
            "vcvars64.bat"
        }
        $vcvars = Join-Path $vsPath "VC\Auxiliary\Build\$vcvarsName"
        if (-not (Test-Path $vcvars)) {
            return [pscustomobject]@{ Found = $false; InstallPath = $vsPath; VcVars = ""; Version = $vsVer }
        }
        return [pscustomobject]@{ Found = $true; InstallPath = $vsPath; VcVars = $vcvars; Version = $vsVer }
    }

    $msvc = Find-MsvcInstallation

    if ($Check) {
        if (-not $Quiet) {
            if ($msvc.Found) {
                Write-Host ("  [OK]      MSVC C++  : {0} (VS {1})" -f $msvc.InstallPath, $msvc.Version) -ForegroundColor Green
            } else {
                Write-Host "  [MISSING] MSVC C++  : Visual Studio C++ Build Tools not installed (optional if using Zig C++)" -ForegroundColor Yellow
            }
        }
        if ($PassThru) { return $msvc }
        if (-not $msvc.Found) {
            if ($PSCommandPath) { exit 1 }
            $global:LASTEXITCODE = 1
        }
        return
    }

    if (-not $msvc.Found) {
        $bootstrapper = Join-Path $env:TEMP "vs_BuildTools.exe"
        $url = "https://aka.ms/vs/17/release/vs_BuildTools.exe"

        Write-Info "==> Downloading Visual Studio 2022 Build Tools bootstrapper..."
        $curlExe = "$env:SystemRoot\System32\curl.exe"
        if (Test-Path $curlExe) {
            & $curlExe -fL --retry 3 -o $bootstrapper $url | Out-Host
        }
        if (-not (Test-Path $bootstrapper)) {
            Invoke-WebRequest -Uri $url -OutFile $bootstrapper -UseBasicParsing | Out-Null
        }

        $vcComp = if ($env:PROCESSOR_ARCHITECTURE -eq "ARM64") {
            "Microsoft.VisualStudio.Component.VC.Tools.ARM64"
        } else {
            "Microsoft.VisualStudio.Component.VC.Tools.x86.x64"
        }

        $vsArgs = @(
            "--quiet",
            "--wait",
            "--norestart",
            "--nocache",
            "--add", "Microsoft.VisualStudio.Workload.VCTools",
            "--add", $vcComp,
            "--includeRecommended"
        )

        $isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
            [Security.Principal.WindowsBuiltInRole]::Administrator
        )

        Write-Info "==> Installing Visual Studio 2022 C++ Build Tools & Windows SDK (this may take several minutes)..." "Yellow"
        if ($isAdmin) {
            $proc = Start-Process -FilePath $bootstrapper -ArgumentList $vsArgs -Wait -PassThru
        } else {
            Write-Info "    Requesting Administrator elevation (UAC) for Visual Studio Installer..." "Yellow"
            $proc = Start-Process -FilePath $bootstrapper -ArgumentList $vsArgs -Verb RunAs -Wait -PassThru
        }
        Remove-Item -Force $bootstrapper -ErrorAction SilentlyContinue

        if ($proc.ExitCode -ne 0 -and $proc.ExitCode -ne 3010) {
            throw "Visual Studio Build Tools installer exited with code $($proc.ExitCode)."
        }

        $msvc = Find-MsvcInstallation
        if (-not $msvc.Found) {
            throw "MSVC C++ Build Tools installation finished, but vcvars64.bat could not be located."
        }
        if ($proc.ExitCode -eq 3010) {
            Write-Info "==> Note: Windows recommends a reboot (exit code 3010), though MSVC tools are already usable." "Yellow"
        }
    }

    Write-Info "==> MSVC C++ ready: $($msvc.InstallPath) (VS $($msvc.Version))" "Green"
    if ($PassThru) { return $msvc }
}
