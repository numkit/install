# package.ps1 — Root Windows release packager delegating to windows\ps1\package.ps1
$target = Join-Path $PSScriptRoot "windows\ps1\package.ps1"
if (-not (Test-Path $target)) {
    throw "Could not locate '$target'."
}
& $target @args
exit $LASTEXITCODE
