param(
    [ValidateSet("Debug", "Release")]
    [string]$Configuration = "Release",
    [switch]$Test,
    [switch]$VisualReview
)

$ErrorActionPreference = "Stop"
$RepoRoot = Split-Path -Parent $PSScriptRoot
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

if ($VisualReview) {
    $ToolDir = Join-Path $PSScriptRoot "tools\visual_review"
    $ToolExe = Join-Path $OutDir "visual_review.exe"
    $ReviewOut = Join-Path $RepoRoot ".artifacts\visual-review"
    Write-Host "Building GPU visual review harness ($Configuration) -> $ToolExe"
    & odin build $ToolDir -out:$ToolExe $OptFlag
    if ($LASTEXITCODE -ne 0) {
        throw "odin build visual_review failed with exit code $LASTEXITCODE"
    }
    Write-Host "Running GPU visual review harness -> $ReviewOut"
    & $ToolExe --out $ReviewOut
    if ($LASTEXITCODE -ne 0) {
        throw "visual_review harness failed with exit code $LASTEXITCODE"
    }
}
