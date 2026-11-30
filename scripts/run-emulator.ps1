[CmdletBinding()]
param(
    [string]$Avd = 'Orientir_Test',
    [switch]$NoWindow
)

$ErrorActionPreference = 'Stop'
$project = Split-Path -Parent $PSScriptRoot
$sdk = $env:ANDROID_HOME
if (!$sdk) { $sdk = Join-Path $env:LOCALAPPDATA 'Android/Sdk' }
$adb = Join-Path $sdk 'platform-tools/adb.exe'
$emulator = Join-Path $sdk 'emulator/emulator.exe'
$apk = Join-Path $project 'build/app/outputs/flutter-apk/app-x86_64-release.apk'
$python = Join-Path $project '.venv/Scripts/python.exe'

function Read-Adb {
    # An emulator may not have an ADB transport yet while it is booting.
    $ErrorActionPreference = 'SilentlyContinue'
    & $adb @args 2>$null
}

foreach ($path in @($adb, $emulator, $apk, $python)) {
    if (!(Test-Path -LiteralPath $path -PathType Leaf)) {
        throw "File not found: $path. See README.md for setup and build instructions."
    }
}

$localAvds = Join-Path $project '.toolchain/avd'
if (Test-Path -LiteralPath (Join-Path $localAvds "$Avd.ini") -PathType Leaf) {
    $env:ANDROID_AVD_HOME = $localAvds
}

Push-Location -LiteralPath $project
try {
    $devices = @(& $adb devices)
    if ($LASTEXITCODE -ne 0) { throw 'ADB is unavailable.' }
    $emulatorDevices = @($devices | ForEach-Object {
        if ($_ -match '^(emulator-\d+)\s+') { $Matches[1] }
    })
    $serial = $null
    foreach ($device in $emulatorDevices) {
        $name = @(Read-Adb -s $device emu avd name)
        if ($name -contains $Avd) {
            $serial = $device
            break
        }
    }
    if (!$serial) {
        $port = 5554..5564 | Where-Object {
            $_ % 2 -eq 0 -and "emulator-$_" -notin $emulatorDevices
        } | Select-Object -First 1
        if (!$port) { throw 'No free Android emulator slot.' }
        $serial = "emulator-$port"
        $arguments = @('-avd', $Avd, '-port', $port, '-gpu', 'swiftshader_indirect')
        if ($NoWindow) {
            Start-Process -FilePath $emulator -ArgumentList ($arguments + '-no-window') -WindowStyle Hidden
        } else {
            # This is the window the operator needs for the voice test.
            Start-Process -FilePath $emulator -ArgumentList $arguments
        }
    }

    Write-Host "Waiting for $Avd ($serial) to boot..."
    $deadline = (Get-Date).AddMinutes(2)
    do {
        $boot = @(Read-Adb -s $serial shell getprop sys.boot_completed)
        if ($boot -contains '1') { break }
        Start-Sleep -Seconds 1
    } while ((Get-Date) -lt $deadline)
    if ($boot -notcontains '1') { throw "The emulator did not finish booting: $serial" }

    & $adb -s $serial install -r $apk
    if ($LASTEXITCODE -ne 0) { throw 'APK installation failed.' }
    & $adb -s $serial reverse tcp:8765 tcp:8765
    if ($LASTEXITCODE -ne 0) { throw 'Could not link the emulator to the local server.' }
    & $adb -s $serial shell am start -n app.orientir.local/com.example.cam_preview.MainActivity
    if ($LASTEXITCODE -ne 0) { throw 'Could not open Orientir.' }

    Write-Host 'In Orientir, enter 127.0.0.1:8765 and the eight-digit code printed below.'
    Write-Host 'Keep this PowerShell window open while testing. Ctrl+C stops the local server.'
    & $python -X utf8 -B server.py --host 127.0.0.1
    if ($LASTEXITCODE -ne 0) { throw "The local server exited with code $LASTEXITCODE." }
} finally {
    Pop-Location
}
