# windows/ps1/package.ps1 - Portable Windows .zip & SDK Release Packager for NumKit
param(
    [string]$OutDir = "",
    [string]$SourceDir = "",
    [string]$BuildDir = "",
    [string]$Prefix = $(if ($env:NUMKIT_PREFIX) { $env:NUMKIT_PREFIX } else { "$HOME\.numkit" }),
    [string]$Version = "",
    [switch]$Head = $false,
    [ValidateSet("all", "runtime", "sdk")]
    [string]$Mode = "all",
    [switch]$NoSimd = $false,
    [switch]$NoCodegen = $false,
    [switch]$NoIde = $false,
    [switch]$NoToolboxes = $false,
    [string[]]$Toolboxes = @(),
    [ValidateSet("auto", "msvc", "zig")]
    [string]$Compiler = "auto",
    [switch]$KeepBuild = $false,
    [int]$Jobs = [Environment]::ProcessorCount
)

& {
    $ErrorActionPreference = "Stop"
    $ProgressPreference = "SilentlyContinue"
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    } catch {}
    Add-Type -AssemblyName System.IO.Compression.FileSystem

    $Prefix    = [System.IO.Path]::GetFullPath($Prefix)
    $bundleUrl = if ($env:NUMKIT_BUNDLE_URL) { $env:NUMKIT_BUNDLE_URL } else { "https://github.com/numkit/bundle.git" }
    $baseUrl   = if ($env:NUMKIT_INSTALL_BASE_URL) { $env:NUMKIT_INSTALL_BASE_URL.TrimEnd('/') } else { "https://raw.githubusercontent.com/numkit/install/main" }

    $repoRoot = if ($PSScriptRoot) { [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot "..\..")) } else { (Get-Location).Path }
    if ([string]::IsNullOrWhiteSpace($OutDir)) {
        $OutDir = Join-Path $repoRoot "dist"
    }
    $OutDir = [System.IO.Path]::GetFullPath($OutDir)
    New-Item -ItemType Directory -Force -Path $OutDir | Out-Null

    $officialToolboxes = @("signal", "control", "stats", "wavelet", "audio", "comm", "image", "cas")
    $selectedToolboxes = @()
    if ($NoToolboxes) {
        $selectedToolboxes = @()
    } elseif ($Toolboxes.Count -gt 0) {
        foreach ($item in $Toolboxes) {
            foreach ($raw in ($item -split "[,\s;]+" | Where-Object { $_ -ne "" })) {
                $clean = $raw.Trim().ToLowerInvariant()
                if ($clean.StartsWith("numkit-")) { $clean = $clean.Substring(7) }
                if ($officialToolboxes -notcontains $clean) {
                    throw "Unknown official toolbox '$raw'. Valid: $($officialToolboxes -join ', ')"
                }
                if ($selectedToolboxes -notcontains $clean) { $selectedToolboxes += $clean }
            }
        }
    } else {
        $selectedToolboxes = $officialToolboxes
    }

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

    function Resolve-ToolchainScript {
        if ($PSScriptRoot) {
            $localTc = Join-Path $PSScriptRoot "toolchain.ps1"
            if (Test-Path $localTc) { return $localTc }
        }
        $tcCache = Join-Path $Prefix "toolchain\scripts\windows\ps1"
        New-Item -ItemType Directory -Force -Path $tcCache | Out-Null
        $dest = Join-Path $tcCache "toolchain.ps1"
        $tmp  = "$dest.tmp"
        $url  = "$baseUrl/windows/ps1/toolchain.ps1"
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

    $tcScript = Resolve-ToolchainScript
    $tc       = Invoke-Ps1File $tcScript @{
        Prefix       = $Prefix
        Compiler     = $Compiler
        NoPathUpdate = $true
        PassThru     = $true
    }
    $git      = $tc.Git
    $cmake    = $tc.CMake
    $ninja    = $tc.Ninja
    $zig      = $tc.Zig
    $useZig   = [bool]$tc.UseZig

    if ((-not $useZig) -and $tc.VcVars -and (-not $env:VCINSTALLDIR) -and (Test-Path $tc.VcVars)) {
        $vcDump = & cmd.exe /d /c "call `"$($tc.VcVars)`" >nul && set"
        if ($LASTEXITCODE -eq 0) {
            foreach ($line in $vcDump) {
                $eq = $line.IndexOf('=')
                if ($eq -gt 0) {
                    [System.Environment]::SetEnvironmentVariable($line.Substring(0, $eq), $line.Substring($eq + 1), "Process")
                }
            }
        }
    }

    $workRoot = Join-Path ([System.IO.Path]::GetTempPath()) ("numkit_pkg_win_" + [Guid]::NewGuid().ToString("N").Substring(0, 8))
    New-Item -ItemType Directory -Force -Path $workRoot | Out-Null

    try {
        $resolvedSource = ""
        $resolvedRef    = "local"
        if (-not [string]::IsNullOrWhiteSpace($SourceDir)) {
            $resolvedSource = [System.IO.Path]::GetFullPath($SourceDir)
            if (-not (Test-Path (Join-Path $resolvedSource "CMakeLists.txt"))) {
                throw "SourceDir '$resolvedSource' does not contain CMakeLists.txt."
            }
        } elseif ([string]::IsNullOrWhiteSpace($Version) -and (-not $Head) -and (Test-Path (Join-Path $repoRoot "..\bundle\CMakeLists.txt"))) {
            $resolvedSource = [System.IO.Path]::GetFullPath((Join-Path $repoRoot "..\bundle"))
        } else {
            if ($Head) {
                $resolvedRef = "main"
            } elseif (-not [string]::IsNullOrWhiteSpace($Version)) {
                $resolvedRef = $Version.Trim()
            } else {
                $rawTags = @()
                try {
                    $prevEap = $ErrorActionPreference
                    $ErrorActionPreference = "Continue"
                    $rawTags = & $git ls-remote --tags --refs $bundleUrl 2>$null
                    $ErrorActionPreference = $prevEap
                } catch {
                    $ErrorActionPreference = "Stop"
                    $rawTags = @()
                }
                $bestVer = $null; $bestRaw = ""
                foreach ($line in $rawTags) {
                    if ($line -match "refs/tags/(v(\d+)\.(\d+)(?:\.(\d+))?)$") {
                        $v = [Version]::new([int]$Matches[2], [int]$Matches[3], $(if ($Matches[4]) { [int]$Matches[4] } else { 0 }))
                        if (-not $bestVer -or ($v -gt $bestVer)) { $bestVer = $v; $bestRaw = $Matches[1] }
                    }
                }
                $resolvedRef = if ($bestRaw) { $bestRaw } else { "main" }
            }

            $resolvedSource = Join-Path $workRoot "bundle"
            Write-Host "==> Cloning numkit/bundle ($resolvedRef)..." -ForegroundColor Cyan
            & $git clone --depth 1 --branch $resolvedRef $bundleUrl $resolvedSource | Out-Host
            if ($LASTEXITCODE -ne 0) {
                & $git clone --depth 1 $bundleUrl $resolvedSource | Out-Host
                if ($LASTEXITCODE -ne 0) { throw "Failed to clone $bundleUrl" }
                & $git -C $resolvedSource fetch --depth 1 origin $resolvedRef | Out-Host
                & $git -C $resolvedSource checkout --force FETCH_HEAD | Out-Host
            }

            $submodules = @(
                "modules/value", "modules/sys", "modules/math", "modules/linalg",
                "modules/ode", "modules/optim", "modules/dsp", "modules/io",
                "modules/hdf5", "modules/str", "modules/time", "modules/table",
                "modules/crypto", "modules/engine", "modules/pkg", "modules/graphics",
                "modules/ide_worker"
            )
            if (-not $NoCodegen) { $submodules += "modules/codegen" }
            if (-not $NoIde)     { $submodules += "modules/ide" }
            foreach ($tb in $selectedToolboxes) { $submodules += "modules/$tb" }

            & $git -C $resolvedSource submodule sync --recursive | Out-Host
            $subArgs = @(
                "-c", "protocol.file.allow=always",
                "-c", "url.https://github.com/.insteadOf=git@github.com:",
                "-C", $resolvedSource,
                "submodule", "update", "--init", "--depth", "1", "--"
            ) + $submodules
            & $git @subArgs | Out-Host
            if ($LASTEXITCODE -ne 0) { throw "Submodule initialization failed" }
        }

        $shortSha = ""
        if (Test-Path (Join-Path $resolvedSource ".git")) {
            $shortSha = (& $git -C $resolvedSource rev-parse --short HEAD 2>$null | Select-Object -First 1)
        }

        $activeBuild = if (-not [string]::IsNullOrWhiteSpace($BuildDir)) {
            [System.IO.Path]::GetFullPath($BuildDir)
        } else {
            Join-Path $workRoot "build"
        }

        $simdFlag      = if ($NoSimd) { "OFF" } else { "ON" }
        $codegenFlag   = if ($NoCodegen) { "OFF" } else { "ON" }
        $ideFlag       = if ($NoIde) { "OFF" } else { "ON" }
        $cmakeTbs      = $selectedToolboxes -join ";"
        $manifestVer   = if ($Version) { $Version } elseif ($resolvedRef -ne "local") { $resolvedRef } else { "main" }
        $archLabel     = if ($env:PROCESSOR_ARCHITECTURE -eq "ARM64") { "arm64" } else { "x64" }

        Write-Host "==> NumKit Windows Release Packager" -ForegroundColor Cyan
        Write-Host "    Source:    $resolvedSource"
        Write-Host "    Build:     $activeBuild"
        Write-Host "    Output:    $OutDir"
        Write-Host "    Mode:      $Mode"
        Write-Host "    Arch:      windows-$archLabel"

        $cfgArgs = @(
            "-Wno-deprecated",
            "-S", $resolvedSource,
            "-B", $activeBuild,
            "-DCMAKE_BUILD_TYPE=Release",
            "-DNUMKIT_BUNDLE_SYSTEM_RUNTIME=ON",
            "-DNUMKIT_WITH_SIMD=$simdFlag",
            "-DNUMKIT_BUILD_CLI=ON",
            "-DNUMKIT_BUILD_CODEGEN=$codegenFlag",
            "-DNUMKIT_BUILD_IDE=$ideFlag",
            "-DNUMKIT_BUILD_TESTS=OFF",
            "-DNKCAS_BUILD_TESTS=OFF",
            "-DNUMKIT_TOOLBOXES=$cmakeTbs",
            "-DNUMKIT_INSTALL_VERSION_REF=$manifestVer"
        )
        if ($useZig -and -not (Test-Path (Join-Path $activeBuild "CMakeCache.txt"))) {
            $cfgArgs += @(
                "-G", "Ninja",
                "-DCMAKE_MAKE_PROGRAM=$ninja",
                "-DCMAKE_CXX_COMPILER=$zig",
                "-DCMAKE_CXX_COMPILER_ARG1=c++",
                "-DCMAKE_C_COMPILER=$zig",
                "-DCMAKE_C_COMPILER_ARG1=cc"
            )
        }

        Write-Host "==> Configuring Release build..." -ForegroundColor Cyan
        & $cmake @cfgArgs | Out-Host
        if ($LASTEXITCODE -ne 0) { throw "CMake configure failed" }

        Write-Host "==> Compiling Release targets ($Jobs jobs)..." -ForegroundColor Cyan
        & $cmake --build $activeBuild --config Release --parallel $Jobs | Out-Host
        if ($LASTEXITCODE -ne 0) { throw "CMake build failed" }

        # Determine version string from compiled binary or git tag
        $verLabel = ""
        if ($Version -and $Version -match "^v?\d+\.\d+") {
            $verLabel = $Version.TrimStart('v', 'V')
        } elseif ($resolvedRef -match "^v(\d+\.\d+.*)$") {
            $verLabel = $Matches[1]
        } else {
            $verLabel = "1.0.0"
            if ($shortSha) { $verLabel = "$verLabel-$shortSha" }
        }

        function Write-StageMetadataAndLaunchers([string]$stageDir) {
            Set-Content -Path (Join-Path $stageDir "VERSION") -Value $verLabel -Encoding Ascii -NoNewline
            $cliCmd = "@echo off`r`n`"%~dp0bin\numkit.exe`" %*`r`n"
            Set-Content -Path (Join-Path $stageDir "NumKit CLI.cmd") -Value $cliCmd -Encoding Ascii
            if (Test-Path (Join-Path $stageDir "bin\numkit_ide.exe")) {
                $ideCmd = "@echo off`r`nstart `"`" `"%~dp0bin\numkit_ide.exe`" %*`r`n"
                Set-Content -Path (Join-Path $stageDir "NumKit IDE.cmd") -Value $ideCmd -Encoding Ascii
            }
        }

        function New-ZipWithChecksum([string]$stageParent, [string]$folderName, [string]$zipPath) {
            if (Test-Path $zipPath) { Remove-Item -Force $zipPath }
            $tarExe = "$env:SystemRoot\System32\tar.exe"
            $packed = $false
            if (Test-Path $tarExe) {
                & $tarExe -a -cf $zipPath -C $stageParent $folderName | Out-Host
                if ($LASTEXITCODE -eq 0 -and (Test-Path $zipPath)) { $packed = $true }
            }
            if (-not $packed) {
                [System.IO.Compression.ZipFile]::CreateFromDirectory(
                    (Join-Path $stageParent $folderName),
                    $zipPath,
                    [System.IO.Compression.CompressionLevel]::Optimal,
                    $true
                )
            }
            $hash = (Get-FileHash -Path $zipPath -Algorithm SHA256).Hash.ToLowerInvariant()
            $zipLeaf = Split-Path -Leaf $zipPath
            Set-Content -Path "$zipPath.sha256" -Value "$hash  $zipLeaf`n" -Encoding Ascii -NoNewline
            $sizeMb = [Math]::Round(((Get-Item $zipPath).Length / 1MB), 2)
            Write-Host "==> Created $zipPath ($sizeMb MB)" -ForegroundColor Green
            Write-Host "    SHA256: $hash" -ForegroundColor DarkGray
        }

        $stageParent = Join-Path $workRoot "stage"
        New-Item -ItemType Directory -Force -Path $stageParent | Out-Null
        $produced = @()

        if ($Mode -eq "runtime" -or $Mode -eq "all") {
            $rtName  = "numkit-$verLabel-windows-$archLabel"
            $rtStage = Join-Path $stageParent $rtName
            Write-Host "==> Staging portable runtime ($rtName)..." -ForegroundColor Cyan
            & $cmake --install $activeBuild --prefix $rtStage --component runtime --config Release | Out-Null
            if ($LASTEXITCODE -ne 0) { throw "cmake --install --component runtime failed" }
            Write-StageMetadataAndLaunchers $rtStage

            # Smoke test staged portable binary
            $null = & (Join-Path $rtStage "bin\numkit.exe") --version
            if ($LASTEXITCODE -ne 0) { throw "Portable runtime smoke test failed" }

            $rtZip = Join-Path $OutDir "$rtName.zip"
            New-ZipWithChecksum $stageParent $rtName $rtZip
            $produced += $rtZip
        }

        if ($Mode -eq "sdk" -or $Mode -eq "all") {
            $sdkName  = "numkit-$verLabel-windows-$archLabel-sdk"
            $sdkStage = Join-Path $stageParent $sdkName
            Write-Host "==> Staging full SDK + runtime ($sdkName)..." -ForegroundColor Cyan
            & $cmake --install $activeBuild --prefix $sdkStage --config Release | Out-Null
            if ($LASTEXITCODE -ne 0) { throw "cmake --install (SDK) failed" }
            Write-StageMetadataAndLaunchers $sdkStage

            $sdkZip = Join-Path $OutDir "$sdkName.zip"
            New-ZipWithChecksum $stageParent $sdkName $sdkZip
            $produced += $sdkZip
        }

        Write-Host ""
        Write-Host "==> Packaging complete! Artifacts in ${OutDir}:" -ForegroundColor Green
        foreach ($p in $produced) { Write-Host "    - $p" -ForegroundColor Green }
    } finally {
        if ($KeepBuild -and [string]::IsNullOrWhiteSpace($BuildDir)) {
            Write-Host "==> Retained temporary workspace: $workRoot" -ForegroundColor Yellow
        } else {
            Remove-Item -Recurse -Force $workRoot -ErrorAction SilentlyContinue
        }
    }
}
