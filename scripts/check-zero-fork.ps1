$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent $PSScriptRoot
Push-Location $Root
try {
    Write-Host "[1/2] Checking read-only vendor/pi submodule..."
    if (-not (Test-Path "vendor/pi/.git")) {
        throw "vendor/pi submodule is not initialized. Run: git submodule update --init --depth 1"
    }
    $Dirty = git -C vendor/pi status --porcelain
    if ($LASTEXITCODE -ne 0) { throw "git status inside vendor/pi failed" }
    if ($Dirty) {
        throw "Zero-fork invariant violated! vendor/pi is not clean:`n$Dirty"
    }
    $Sha = git -C vendor/pi rev-parse HEAD
    Write-Host "      OK - vendor/pi is 100% clean at $Sha"

    Write-Host "[2/2] Checking required project structure..."
    $Required = @(
        "odin/abi/pi_odin.h",
        "plugin/plugin.json",
        "plugin/package.json",
        "hosts/macos/Package.swift",
        "hosts/windows/PiRemastered.csproj",
        "Directory.Build.props"
    )
    foreach ($Path in $Required) {
        if (-not (Test-Path $Path)) {
            throw "Missing required file: $Path"
        }
    }
    Write-Host "      OK - repository structure verified"
} finally {
    Pop-Location
}
