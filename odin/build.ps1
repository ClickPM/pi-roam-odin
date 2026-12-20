param(
    [ValidateSet("Debug", "Release")]
    [string]$Configuration = "Release",
    [switch]$Test
)

$ErrorActionPreference = "Stop"
$OutDir = Join-Path $PSScriptRoot "build"
New-Item -ItemType Directory -Force -Path $OutDir | Out-Null

$OptFlag = if ($Configuration -eq "Release") { "-o:speed" } else { "-debug" }
$SrcDir = Join-Path $PSScriptRoot "src"
$OutDll = Join-Path $OutDir "pi_odin.dll"

if ($Test) {
    Write-Host "Running Odin unit tests ($SrcDir)..."
    & odin test $SrcDir -all-packages -define:ODIN_TEST_THREADS=1
    if ($LASTEXITCODE -ne 0) {
        throw "odin test failed with exit code $LASTEXITCODE"
    }
}

Write-Host "Building Odin shared library ($Configuration) -> $OutDll"
& odin build $SrcDir -build-mode:dll -out:$OutDll $OptFlag
if ($LASTEXITCODE -ne 0) {
    throw "odin build failed with exit code $LASTEXITCODE"
}
