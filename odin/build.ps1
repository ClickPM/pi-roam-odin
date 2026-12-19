param(
    [ValidateSet("Debug", "Release")]
    [string]$Configuration = "Release"
)

$ErrorActionPreference = "Stop"
$OutDir = Join-Path $PSScriptRoot "build"
New-Item -ItemType Directory -Force -Path $OutDir | Out-Null

$OptFlag = if ($Configuration -eq "Release") { "-o:speed" } else { "-debug" }
$SrcDir = Join-Path $PSScriptRoot "src"
$OutDll = Join-Path $OutDir "pi_odin.dll"

Write-Host "Building Odin shared library ($Configuration) -> $OutDll"
& odin build $SrcDir -build-mode:dll -out:$OutDll $OptFlag
if ($LASTEXITCODE -ne 0) {
    throw "odin build failed with exit code $LASTEXITCODE"
}
