# install.ps1 - Official Windows PowerShell installer for NumKit (binary-first, with source fallback)
param(
    [string]$Prefix = $(if ($env:NUMKIT_PREFIX) { $env:NUMKIT_PREFIX } else { "$HOME\.numkit" }),
    [string]$Version = "",
    [switch]$Prerelease = $false,
    [switch]$RuntimeOnly = $false,
    [switch]$FromSource = $false,
    [switch]$Head = $false,
    [switch]$NoSimd = $false,
    [switch]$NoCodegen = $false,
    [switch]$NoIde = $false,
    [switch]$WithIde = $false,
    [switch]$NoToolboxes = $false,
    [switch]$AllToolboxes = $false,
    [string[]]$Toolboxes = @(),
    [ValidateSet("auto", "msvc", "zig", "all")]
    [string]$Compiler = "auto",
    [switch]$UseZig = $false,
    [switch]$KeepBuild = $false,
    [switch]$NoPathUpdate = $false,
    [int]$Jobs = [Environment]::ProcessorCount
)

& {
    $ErrorActionPreference = "Stop"
    $ProgressPreference = "SilentlyContinue"
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    } catch {}
    Add-Type -AssemblyName System.IO.Compression.FileSystem

    $Prefix       = [System.IO.Path]::GetFullPath($Prefix)
    $srcDir       = Join-Path $Prefix "src"
    $binDir       = Join-Path $Prefix "bin"
    $libDir       = Join-Path $Prefix "lib"
    $incDir       = Join-Path $Prefix "include"
    $modDir       = Join-Path $Prefix "modules"
    $cacheDir     = Join-Path $Prefix "cache"
    $toolchainDir = Join-Path $Prefix "toolchain"

    $bundleUrl   = if ($env:NUMKIT_BUNDLE_URL) { $env:NUMKIT_BUNDLE_URL } else { "https://github.com/numkit/bundle.git" }
    $releaseRepo = if ($env:NUMKIT_RELEASE_REPO) { $env:NUMKIT_RELEASE_REPO } else { "numkit/bundle" }
    $baseUrl     = if ($env:NUMKIT_INSTALL_BASE_URL) { $env:NUMKIT_INSTALL_BASE_URL.TrimEnd('/') } else { "https://raw.githubusercontent.com/numkit/install/main" }
    $archLabel   = if ($env:PROCESSOR_ARCHITECTURE -eq "ARM64") { "arm64" } else { "x64" }

    $officialToolboxes = @("signal", "control", "stats", "wavelet", "audio", "comm", "image", "cas")

    $selectedToolboxes = @()
    if ($NoToolboxes) {
        $selectedToolboxes = @()
    } elseif ($Toolboxes.Count -gt 0 -and -not $AllToolboxes) {
        foreach ($item in $Toolboxes) {
            foreach ($raw in ($item -split "[,\s;]+" | Where-Object { $_ -ne "" })) {
                $clean = $raw.Trim().ToLowerInvariant()
                if ($clean.StartsWith("numkit-")) { $clean = $clean.Substring(7) }
                if ($officialToolboxes -notcontains $clean) {
                    throw "Unknown official toolbox '$raw'. Valid toolboxes: $($officialToolboxes -join ', '). For third-party plugins, run 'numkit pkg install <repo>' after installation."
                }
                if ($selectedToolboxes -notcontains $clean) {
                    $selectedToolboxes += $clean
                }
            }
        }
    } else {
        $selectedToolboxes = $officialToolboxes
    }

    $buildIde = (-not $NoIde) -or $WithIde

    function Add-UserPathDir([string]$dirToAdd) {
        if ($NoPathUpdate -or [string]::IsNullOrWhiteSpace($dirToAdd)) { return }
        $userPath = [Environment]::GetEnvironmentVariable("Path", "User")
        if (-not $userPath) { $userPath = "" }
        $pathEntries = $userPath -split ";" | Where-Object { $_ -ne "" }
        $alreadyInPath = $false
        foreach ($entry in $pathEntries) {
            if ($entry.TrimEnd('\') -ieq $dirToAdd.TrimEnd('\')) {
                $alreadyInPath = $true
                break
            }
        }
        if (-not $alreadyInPath) {
            $newPath = if ([string]::IsNullOrWhiteSpace($userPath)) { $dirToAdd } else { "$userPath;$dirToAdd" }
            [Environment]::SetEnvironmentVariable("Path", $newPath, "User")
            Write-Host "==> Added '$dirToAdd' to your User PATH." -ForegroundColor Green
        }
        if (-not ($env:Path -split ";" | Where-Object { $_.TrimEnd('\') -ieq $dirToAdd.TrimEnd('\') })) {
            $env:Path = "$dirToAdd;$env:Path"
        }
    }

    function Invoke-DownloadFile([string]$url, [string]$outFile) {
        $tmp = "$outFile.tmp"
        if (Test-Path $tmp) { Remove-Item -Force $tmp -ErrorAction SilentlyContinue }
        $downloaded = $false
        $curlExe = "$env:SystemRoot\System32\curl.exe"
        if (Test-Path $curlExe) {
            & $curlExe -fsSL --retry 3 -o $tmp $url
            if ($LASTEXITCODE -eq 0 -and (Test-Path $tmp)) { $downloaded = $true }
        }
        if (-not $downloaded) {
            Invoke-WebRequest -Uri $url -OutFile $tmp -UseBasicParsing -Headers @{ "User-Agent" = "numkit-installer" } | Out-Null
        }
        if (-not (Test-Path $tmp)) {
            throw "Failed to download '$url'."
        }
        Move-Item -Force -Path $tmp -Destination $outFile
    }

    function Invoke-FastExtractZip([string]$zipPath, [string]$destDir) {
        if (Test-Path $destDir) { Remove-Item -Recurse -Force $destDir }
        New-Item -ItemType Directory -Force -Path $destDir | Out-Null
        $tarExe = "$env:SystemRoot\System32\tar.exe"
        if (Test-Path $tarExe) {
            & $tarExe -xf $zipPath -C $destDir
            if ($LASTEXITCODE -eq 0) { return }
        }
        [System.IO.Compression.ZipFile]::ExtractToDirectory($zipPath, $destDir)
    }

    function Select-ReleaseAsset($releaseObj, [string]$arch, [bool]$runtimeOnlyMode) {
        if (-not $releaseObj -or -not $releaseObj.assets) { return $null }
        $tag = [string]$releaseObj.tag_name
        $ver = $tag.TrimStart('v', 'V')
        $preferredNames = if ($runtimeOnlyMode) {
            @("numkit-$ver-windows-$arch.zip", "numkit-$ver-windows-$arch-sdk.zip")
        } else {
            @("numkit-$ver-windows-$arch-sdk.zip", "numkit-$ver-windows-$arch.zip")
        }
        foreach ($cand in $preferredNames) {
            $asset = $releaseObj.assets | Where-Object { $_.name -eq $cand } | Select-Object -First 1
            if ($asset) {
                $shaAsset = $releaseObj.assets | Where-Object { $_.name -eq "$cand.sha256" } | Select-Object -First 1
                return [pscustomobject]@{
                    Tag         = $tag
                    Version     = $ver
                    Prerelease  = [bool]$releaseObj.prerelease
                    AssetName   = [string]$asset.name
                    DownloadUrl = [string]$asset.browser_download_url
                    ShaUrl      = if ($shaAsset) { [string]$shaAsset.browser_download_url } else { "" }
                    IsSdk       = ($asset.name -like "*-sdk.zip")
                }
            }
        }
        return $null
    }

    function Resolve-PrebuiltRelease {
        $apiHeaders = @{
            "User-Agent" = "numkit-installer"
            "Accept"     = "application/vnd.github+json"
        }

        if (-not [string]::IsNullOrWhiteSpace($Version)) {
            $cleanVer = $Version.Trim().TrimStart('v', 'V')
            $tagName  = "v$cleanVer"
            try {
                $rel = Invoke-RestMethod -Uri "https://api.github.com/repos/$releaseRepo/releases/tags/$tagName" -Headers $apiHeaders
                $picked = Select-ReleaseAsset $rel $archLabel ([bool]$RuntimeOnly)
                if ($picked) { return $picked }
            } catch {
                # Direct URL fallback if GitHub API is rate-limited
                $assetName = if ($RuntimeOnly) { "numkit-$cleanVer-windows-$archLabel.zip" } else { "numkit-$cleanVer-windows-$archLabel-sdk.zip" }
                $dlUrl = "https://github.com/$releaseRepo/releases/download/$tagName/$assetName"
                try {
                    $null = Invoke-WebRequest -Uri $dlUrl -Method Head -UseBasicParsing -Headers @{ "User-Agent" = "numkit-installer" }
                    return [pscustomobject]@{
                        Tag         = $tagName
                        Version     = $cleanVer
                        Prerelease  = ($cleanVer -like "*-*")
                        AssetName   = $assetName
                        DownloadUrl = $dlUrl
                        ShaUrl      = "$dlUrl.sha256"
                        IsSdk       = (-not $RuntimeOnly)
                    }
                } catch {}
            }
            return $null
        }

        if (-not $Prerelease) {
            try {
                $latest = Invoke-RestMethod -Uri "https://api.github.com/repos/$releaseRepo/releases/latest" -Headers $apiHeaders
                $picked = Select-ReleaseAsset $latest $archLabel ([bool]$RuntimeOnly)
                if ($picked) { return $picked }
            } catch {}
        }

        try {
            $list = Invoke-RestMethod -Uri "https://api.github.com/repos/$releaseRepo/releases?per_page=10" -Headers $apiHeaders
            foreach ($rel in $list) {
                if ($rel.draft) { continue }
                $picked = Select-ReleaseAsset $rel $archLabel ([bool]$RuntimeOnly)
                if ($picked) { return $picked }
            }
        } catch {}

        return $null
    }

    function Install-PrebuiltRelease($rel) {
        Write-Host "==> NumKit Windows Binary Installer" -ForegroundColor Cyan
        Write-Host "    Release:   $($rel.Tag)$(if ($rel.Prerelease) { ' (pre-release)' } else { '' })"
        Write-Host "    Package:   $($rel.AssetName)"
        Write-Host "    Prefix:    $Prefix"

        $workDir = Join-Path ([System.IO.Path]::GetTempPath()) ("numkit_install_" + [Guid]::NewGuid().ToString("N").Substring(0, 8))
        New-Item -ItemType Directory -Force -Path $workDir | Out-Null

        try {
            $zipPath = Join-Path $workDir $rel.AssetName
            Write-Host "==> Downloading $($rel.AssetName)..." -ForegroundColor Cyan
            Invoke-DownloadFile $rel.DownloadUrl $zipPath

            if (-not [string]::IsNullOrWhiteSpace($rel.ShaUrl)) {
                $shaPath = Join-Path $workDir "$($rel.AssetName).sha256"
                Write-Host "==> Verifying SHA-256 checksum..." -ForegroundColor Cyan
                Invoke-DownloadFile $rel.ShaUrl $shaPath
                $shaLine = (Get-Content -Raw -Path $shaPath).Trim()
                if ($shaLine -match "^([0-9a-fA-F]{64})\b") {
                    $expected = $Matches[1].ToLowerInvariant()
                    $actual   = (Get-FileHash -Path $zipPath -Algorithm SHA256).Hash.ToLowerInvariant()
                    if ($actual -ne $expected) {
                        throw "SHA-256 verification failed for '$($rel.AssetName)' (expected $expected, got $actual)."
                    }
                    Write-Host "    SHA-256 OK ($actual)" -ForegroundColor DarkGray
                } else {
                    throw "Could not parse SHA-256 checksum from '$($rel.ShaUrl)'."
                }
            }

            $extractDir = Join-Path $workDir "extract"
            Write-Host "==> Extracting archive..." -ForegroundColor Cyan
            Invoke-FastExtractZip $zipPath $extractDir

            $stageRoot = $extractDir
            if (-not (Test-Path (Join-Path $stageRoot "bin\numkit.exe"))) {
                $sub = Get-ChildItem -Directory $extractDir | Where-Object { Test-Path (Join-Path $_.FullName "bin\numkit.exe") } | Select-Object -First 1
                if (-not $sub) {
                    throw "Downloaded archive '$($rel.AssetName)' does not contain bin\numkit.exe."
                }
                $stageRoot = $sub.FullName
            }

            New-Item -ItemType Directory -Force -Path $Prefix | Out-Null

            foreach ($subName in @("bin", "lib", "include", "modules")) {
                $srcSub = Join-Path $stageRoot $subName
                $dstSub = Join-Path $Prefix $subName
                if (Test-Path $srcSub) {
                    if (Test-Path $dstSub) {
                        Remove-Item -Recurse -Force $dstSub
                    }
                    Move-Item -Path $srcSub -Destination $dstSub
                }
            }

            foreach ($topFile in @("VERSION", "LICENSE", "NumKit CLI.cmd", "NumKit IDE.cmd")) {
                $srcFile = Join-Path $stageRoot $topFile
                if (Test-Path $srcFile) {
                    Copy-Item -Force -Path $srcFile -Destination (Join-Path $Prefix $topFile)
                }
            }
            Set-Content -Path (Join-Path $Prefix "VERSION") -Value $rel.Tag -Encoding Ascii -NoNewline

            # Ensure extracted binaries are unblocked (no Mark-of-the-Web)
            Get-ChildItem -Path $binDir -File -ErrorAction SilentlyContinue | ForEach-Object {
                try { Unblock-File -Path $_.FullName -ErrorAction SilentlyContinue } catch {}
            }

            $installedExe = Join-Path $binDir "numkit.exe"
            if (-not (Test-Path $installedExe)) {
                throw "Installation verification failed: '$installedExe' was not produced."
            }
            $verOut = (& $installedExe --version | Select-Object -First 1)
            if ($LASTEXITCODE -ne 0) {
                throw "Installation smoke-test failed: '$installedExe --version' exited with code $LASTEXITCODE."
            }

            Add-UserPathDir $binDir

            $installedToolboxes = @()
            if (Test-Path $modDir) {
                $installedToolboxes = @(Get-ChildItem -Directory $modDir | ForEach-Object { $_.Name } | Sort-Object)
            }
            $tbList = if ($installedToolboxes.Count -gt 0) { $installedToolboxes -join ", " } else { "(none)" }

            Write-Host ""
            Write-Host "==> NumKit installed successfully ($verOut, $($rel.Tag))" -ForegroundColor Green
            Write-Host "    CLI:       $installedExe" -ForegroundColor Green
            if (Test-Path (Join-Path $binDir "numkit_codegen.exe")) {
                Write-Host "    Codegen:   $(Join-Path $binDir 'numkit_codegen.exe')" -ForegroundColor Green
            } elseif (Test-Path (Join-Path $binDir "numkit-codegen.exe")) {
                Write-Host "    Codegen:   $(Join-Path $binDir 'numkit-codegen.exe')" -ForegroundColor Green
            } else {
                Write-Host "    Codegen:   $installedExe build / codegen" -ForegroundColor Green
            }
            if (Test-Path (Join-Path $binDir "numkit_ide.exe")) {
                Write-Host "    IDE:       $(Join-Path $binDir 'numkit_ide.exe')" -ForegroundColor Green
            }
            Write-Host "    Toolboxes: $tbList" -ForegroundColor Green
            $sdkCfg = Join-Path $libDir "cmake\numkitSdk\numkitSdkConfig.cmake"
            if (Test-Path $sdkCfg) {
                Write-Host "    SDK CMake: $sdkCfg" -ForegroundColor Green
            }
        } finally {
            Remove-Item -Recurse -Force $workDir -ErrorAction SilentlyContinue
        }
    }

    $wantsSourceBuild = $FromSource -or $Head -or ($env:NUMKIT_HEAD -eq "1") -or ($env:NUMKIT_FROM_SOURCE -eq "1") `
        -or $NoSimd -or $NoCodegen -or $NoIde -or $NoToolboxes -or ($Toolboxes.Count -gt 0) `
        -or $UseZig -or ($Compiler -ne "auto") -or $KeepBuild `
        -or (-not [string]::IsNullOrWhiteSpace($env:NUMKIT_BUNDLE_URL))

    if (-not $wantsSourceBuild) {
        $prebuilt = Resolve-PrebuiltRelease
        if ($prebuilt) {
            Install-PrebuiltRelease $prebuilt
            return
        }
        Write-Host "==> No matching prebuilt release found for windows-$archLabel; falling back to building from source..." -ForegroundColor Yellow
    }

    # --- Source build fallback / explicit -FromSource path ---
    New-Item -ItemType Directory -Force -Path $srcDir, $binDir, $libDir, $incDir, $modDir, $toolchainDir | Out-Null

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
            $localTc = Join-Path $PSScriptRoot "windows\ps1\toolchain.ps1"
            if (Test-Path $localTc) { return $localTc }
        }
        $tcCache = Join-Path $toolchainDir "scripts\windows\ps1"
        New-Item -ItemType Directory -Force -Path $tcCache | Out-Null
        $dest = Join-Path $tcCache "toolchain.ps1"
        Invoke-DownloadFile "$baseUrl/windows/ps1/toolchain.ps1" $dest
        return $dest
    }

    function Resolve-NumKitVersion([string]$gitExe) {
        if ($Head -or ($env:NUMKIT_HEAD -eq "1")) { return "main" }
        if (-not [string]::IsNullOrWhiteSpace($Version)) { return $Version.Trim() }
        $rawTags = @()
        try {
            $prevEap = $ErrorActionPreference
            $ErrorActionPreference = "Continue"
            $rawTags = & $gitExe ls-remote --tags --refs $bundleUrl 2>$null
            $ErrorActionPreference = $prevEap
        } catch {
            $ErrorActionPreference = "Stop"
            $rawTags = @()
        }
        $bestVer = $null
        $bestRaw = ""
        foreach ($line in $rawTags) {
            if ($line -match "refs/tags/(v(\d+)\.(\d+)(?:\.(\d+))?)$") {
                $rawTag = $Matches[1]
                $maj = [int]$Matches[2]
                $min = [int]$Matches[3]
                $pat = if ($Matches[4]) { [int]$Matches[4] } else { 0 }
                $v = [Version]::new($maj, $min, $pat)
                if (-not $bestVer -or ($v -gt $bestVer)) {
                    $bestVer = $v
                    $bestRaw = $rawTag
                }
            }
        }
        if (-not [string]::IsNullOrWhiteSpace($bestRaw)) { return $bestRaw }
        return "main"
    }

    $compilerMode    = if ($UseZig) { "zig" } else { $Compiler }
    $toolchainScript = Resolve-ToolchainScript
    $tc              = Invoke-Ps1File $toolchainScript @{
        Prefix       = $Prefix
        Compiler     = $compilerMode
        NoPathUpdate = [bool]$NoPathUpdate
        PassThru     = $true
    }

    $git            = $tc.Git
    $cmake          = $tc.CMake
    $ninja          = $tc.Ninja
    $zig            = $tc.Zig
    $useZigForBuild = [bool]$tc.UseZig

    $resolvedRef = Resolve-NumKitVersion $git
    Set-Content -Path (Join-Path $Prefix "VERSION") -Value $resolvedRef -Encoding Ascii -NoNewline

    $simdFlag    = if ($NoSimd) { "OFF" } else { "ON" }
    $codegenFlag = if ($NoCodegen) { "OFF" } else { "ON" }
    $ideFlag     = if ($buildIde) { "ON" } else { "OFF" }
    $tbDisplay   = if ($selectedToolboxes.Count -gt 0) { $selectedToolboxes -join ", " } else { "(none)" }

    Write-Host "==> NumKit Windows Source Installer" -ForegroundColor Cyan
    Write-Host "    Prefix:    $Prefix"
    Write-Host "    Bundle:    $bundleUrl ($resolvedRef)"
    Write-Host "    CMake:     $cmake"
    Write-Host "    Zig C++:   $(if ($zig) { $zig } else { '(not installed)' })"
    Write-Host "    Toolchain: $(if ($useZigForBuild) { 'Zig C++ + Ninja' } else { 'MSVC' })"
    Write-Host "    SIMD:      $simdFlag"
    Write-Host "    Codegen:   $codegenFlag"
    Write-Host "    IDE:       $ideFlag"
    Write-Host "    Toolboxes: $tbDisplay"
    Write-Host "    Jobs:      $Jobs"

    # Clean obsolete pre-bundle checkouts in <prefix>/src/* (keep only src/bundle) and stale pkg build cache
    if (Test-Path $srcDir) {
        Get-ChildItem -Force $srcDir | Where-Object { $_.Name -ine "bundle" } | ForEach-Object {
            Write-Host "==> Removing legacy source directory '$($_.FullName)'..." -ForegroundColor DarkGray
            Remove-Item -Recurse -Force $_.FullName -ErrorAction SilentlyContinue
        }
    }
    if (Test-Path $cacheDir) {
        Remove-Item -Recurse -Force $cacheDir -ErrorAction SilentlyContinue
    }

    $bundleSrc = Join-Path $srcDir "bundle"
    if (Test-Path (Join-Path $bundleSrc ".git")) {
        Write-Host "==> Updating numkit/bundle ($resolvedRef)..." -ForegroundColor Yellow
        & $git -C $bundleSrc remote set-url origin $bundleUrl | Out-Host
        & $git -C $bundleSrc fetch --depth 1 origin $resolvedRef | Out-Host
        if ($LASTEXITCODE -ne 0) { throw "Failed to fetch '$resolvedRef' from $bundleUrl" }
        & $git -C $bundleSrc checkout --force FETCH_HEAD | Out-Host
        if ($LASTEXITCODE -ne 0) { throw "Failed to checkout FETCH_HEAD in $bundleSrc" }
    } else {
        if (Test-Path $bundleSrc) { Remove-Item -Recurse -Force $bundleSrc }
        Write-Host "==> Cloning numkit/bundle ($resolvedRef)..." -ForegroundColor Green
        & $git clone --depth 1 --branch $resolvedRef $bundleUrl $bundleSrc | Out-Host
        if ($LASTEXITCODE -ne 0) {
            & $git clone --depth 1 $bundleUrl $bundleSrc | Out-Host
            if ($LASTEXITCODE -ne 0) { throw "Failed to clone $bundleUrl" }
            & $git -C $bundleSrc fetch --depth 1 origin $resolvedRef | Out-Host
            if ($LASTEXITCODE -ne 0) { throw "Failed to fetch '$resolvedRef' from $bundleUrl" }
            & $git -C $bundleSrc checkout --force FETCH_HEAD | Out-Host
            if ($LASTEXITCODE -ne 0) { throw "Failed to checkout '$resolvedRef'" }
        }
    }

    $submodules = @(
        "modules/value",
        "modules/sys",
        "modules/math",
        "modules/linalg",
        "modules/ode",
        "modules/optim",
        "modules/dsp",
        "modules/io",
        "modules/hdf5",
        "modules/str",
        "modules/time",
        "modules/table",
        "modules/crypto",
        "modules/engine",
        "modules/pkg",
        "modules/graphics",
        "modules/ide_worker"
    )
    if (-not $NoCodegen) {
        $submodules += "modules/codegen"
    }
    if ($buildIde) {
        $submodules += "modules/ide"
    }
    foreach ($tb in $selectedToolboxes) {
        $submodules += "modules/$tb"
    }

    Write-Host "==> Synchronizing $($submodules.Count) NumKit submodules..." -ForegroundColor Cyan
    & $git -C $bundleSrc submodule sync --recursive | Out-Host
    if ($LASTEXITCODE -ne 0) { throw "git submodule sync failed" }

    $subArgs = @(
        "-c", "protocol.file.allow=always",
        "-c", "url.https://github.com/.insteadOf=git@github.com:",
        "-C", $bundleSrc,
        "submodule", "update", "--init", "--depth", "1", "--"
    ) + $submodules
    & $git @subArgs | Out-Host
    if ($LASTEXITCODE -ne 0) { throw "git submodule update failed" }

    $bundleBuild    = Join-Path $bundleSrc "build"
    $cmakeToolboxes = $selectedToolboxes -join ";"

    $cacheFile = Join-Path $bundleBuild "CMakeCache.txt"
    if (Test-Path $cacheFile) {
        $cacheContent = Get-Content -Raw $cacheFile
        $cachedUsesZig = ($cacheContent -match "CMAKE_CXX_COMPILER:FILEPATH=.*zig") -or ($cacheContent -match "CMAKE_CXX_COMPILER_ARG1:STRING=c\+\+")
        $cachedIsNinja = ($cacheContent -match "CMAKE_GENERATOR:INTERNAL=Ninja")
        if (($useZigForBuild -and (-not $cachedUsesZig -or -not $cachedIsNinja)) -or ((-not $useZigForBuild) -and $cachedUsesZig)) {
            Write-Host "==> Toolchain changed since previous build; resetting CMake cache..." -ForegroundColor Yellow
            Remove-Item -Recurse -Force $bundleBuild
        }
    }

    $cfgArgs = @(
        "-Wno-deprecated",
        "-S", $bundleSrc,
        "-B", $bundleBuild,
        "-DCMAKE_BUILD_TYPE=Release",
        "-DCMAKE_INSTALL_PREFIX=$Prefix",
        "-DNUMKIT_WITH_SIMD=$simdFlag",
        "-DNUMKIT_BUILD_CLI=ON",
        "-DNUMKIT_BUILD_CODEGEN=$codegenFlag",
        "-DNUMKIT_BUILD_IDE=$ideFlag",
        "-DNUMKIT_BUILD_TESTS=OFF",
        "-DNKCAS_BUILD_TESTS=OFF",
        "-DNUMKIT_TOOLBOXES=$cmakeToolboxes",
        "-DNUMKIT_INSTALL_VERSION_REF=$resolvedRef"
    )
    if ($useZigForBuild -and -not (Test-Path (Join-Path $bundleBuild "CMakeCache.txt"))) {
        $cfgArgs += @(
            "-G", "Ninja",
            "-DCMAKE_MAKE_PROGRAM=$ninja",
            "-DCMAKE_CXX_COMPILER=$zig",
            "-DCMAKE_CXX_COMPILER_ARG1=c++",
            "-DCMAKE_C_COMPILER=$zig",
            "-DCMAKE_C_COMPILER_ARG1=cc"
        )
    }

    Write-Host "==> Configuring NumKit bundle..." -ForegroundColor Cyan
    & $cmake @cfgArgs | Out-Host
    if ($LASTEXITCODE -ne 0) { throw "CMake configure failed for NumKit bundle" }

    Write-Host "==> Building NumKit bundle (Release, $Jobs jobs)..." -ForegroundColor Cyan
    & $cmake --build $bundleBuild --config Release --parallel $Jobs | Out-Host
    if ($LASTEXITCODE -ne 0) { throw "CMake build failed for NumKit bundle" }

    # Remove pre-existing directories for selected toolboxes and any ABI-incompatible legacy plugins
    foreach ($tb in $selectedToolboxes) {
        $tbTarget = Join-Path $modDir $tb
        if (Test-Path $tbTarget) {
            Remove-Item -Recurse -Force $tbTarget -ErrorAction SilentlyContinue
        }
    }
    if (Test-Path $modDir) {
        Get-ChildItem -Directory $modDir | ForEach-Object {
            $mf = Join-Path $_.FullName "manifest.json"
            if (Test-Path $mf) {
                $mfRaw = Get-Content -Raw $mf -ErrorAction SilentlyContinue
                if ($mfRaw -notmatch '"abi_version"\s*:\s*3\b') {
                    Write-Host "==> Removing ABI-incompatible legacy plugin '$($_.Name)'..." -ForegroundColor Yellow
                    Remove-Item -Recurse -Force $_.FullName -ErrorAction SilentlyContinue
                }
            }
        }
    }

    Write-Host "==> Installing NumKit SDK & runtime into $Prefix..." -ForegroundColor Cyan
    & $cmake --install $bundleBuild --prefix $Prefix --config Release | Out-Host
    if ($LASTEXITCODE -ne 0) { throw "CMake install failed for NumKit bundle" }

    if (-not $KeepBuild) {
        Write-Host "==> Cleaning up intermediate build artifacts (pass -KeepBuild to retain)..." -ForegroundColor DarkGray
        Remove-Item -Recurse -Force $bundleBuild -ErrorAction SilentlyContinue
    }

    $installedExe = Join-Path $binDir "numkit.exe"
    if (-not (Test-Path $installedExe)) {
        throw "Installation verification failed: '$installedExe' was not produced."
    }
    $verOut = (& $installedExe --version | Select-Object -First 1)
    if ($LASTEXITCODE -ne 0) {
        throw "Installation smoke-test failed: '$installedExe --version' exited with code $LASTEXITCODE."
    }
    if (-not $NoCodegen) {
        if (-not (Test-Path (Join-Path $incDir "numkit\codegen\rt_keel.hpp")) -or
            -not (Test-Path (Join-Path $incDir "keel\core.h"))) {
            throw "Installation verification failed: missing codegen or keel headers in '$incDir'."
        }
        $cgExe = Join-Path $binDir "numkit_codegen.exe"
        if (Test-Path $cgExe) {
            $null = & $cgExe --help
        } else {
            $null = & $installedExe codegen --help
        }
        if ($LASTEXITCODE -ne 0) {
            throw "Installation smoke-test failed: codegen --help exited with code $LASTEXITCODE."
        }
    }

    Add-UserPathDir $binDir

    Write-Host ""
    Write-Host "==> NumKit installed successfully ($verOut)" -ForegroundColor Green
    Write-Host "    CLI:       $installedExe" -ForegroundColor Green
    if (-not $NoCodegen) {
        if (Test-Path (Join-Path $binDir "numkit_codegen.exe")) {
            Write-Host "    Codegen:   $(Join-Path $binDir 'numkit_codegen.exe')" -ForegroundColor Green
        } else {
            Write-Host "    Codegen:   $installedExe build / codegen" -ForegroundColor Green
        }
    }
    if ($buildIde) {
        Write-Host "    IDE:       $(Join-Path $binDir 'numkit_ide.exe')" -ForegroundColor Green
    }
    Write-Host "    Toolboxes: $tbDisplay" -ForegroundColor Green
    Write-Host "    SDK CMake: $(Join-Path $libDir 'cmake\numkitSdk\numkitSdkConfig.cmake')" -ForegroundColor Green
}
