[CmdletBinding()]
param(
    [ValidateSet('Emulator', 'Phone', 'Release', 'Debug')]
    [string]$Target = 'Emulator',
    [string]$RelayUrl,
    [switch]$LiveExperiment,
    [switch]$TestInstall
)

$ErrorActionPreference = 'Stop'
$project = Split-Path -Parent $PSScriptRoot
Push-Location -LiteralPath $project
try {
    $tools = Join-Path $project '.toolchain'
    $flutter = Join-Path $tools 'flutter/bin/flutter.bat'
    if (!(Test-Path -LiteralPath $flutter)) {
        $flutter = (Get-Command flutter -ErrorAction Stop).Source
    }
    $jdk = Get-ChildItem -LiteralPath $tools -Directory -Filter 'jdk-17*' -ErrorAction SilentlyContinue |
        Select-Object -First 1
    if ($jdk) { $env:JAVA_HOME = $jdk.FullName }
    if (!$env:ANDROID_HOME) { $env:ANDROID_HOME = Join-Path $env:LOCALAPPDATA 'Android/Sdk' }
    $env:PUB_CACHE = Join-Path $tools 'pub-cache'
    $env:GRADLE_USER_HOME = Join-Path $tools 'gradle'
    $wakeModel = Join-Path $project 'android/app/src/main/assets/vosk-model-small-ru-0.22.zip'
    $wakeChecksum = '961D5FF98A17F4AA6DE69864D0AA71FA5BAC682301D2B5D17A3F24C5C99A46D4'
    if (!(Test-Path -LiteralPath $wakeModel)) {
        New-Item -ItemType Directory -Path (Split-Path -Parent $wakeModel) -Force | Out-Null
        $wakeDownload = "$wakeModel.download"
        Invoke-WebRequest -UseBasicParsing -Uri 'https://alphacephei.com/vosk/models/vosk-model-small-ru-0.22.zip' -OutFile $wakeDownload
        if ((Get-FileHash -LiteralPath $wakeDownload).Hash -ne $wakeChecksum) {
            Remove-Item -LiteralPath $wakeDownload
            throw 'Unexpected Vosk model checksum.'
        }
        Move-Item -LiteralPath $wakeDownload -Destination $wakeModel
    }
    if ((Get-FileHash -LiteralPath $wakeModel).Hash -ne $wakeChecksum) {
        throw 'Unexpected Vosk model checksum.'
    }
    & $flutter pub get
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
    $buildOptions = switch ($Target) {
        'Emulator' { '--release'; '--split-per-abi'; '--target-platform'; 'android-x64' }
        'Phone' { '--release'; '--target-platform'; 'android-arm64' }
        'Release' { '--release'; '--split-per-abi'; '--target-platform'; 'android-arm64,android-x64' }
        'Debug' { '--debug' }
    }
    if ($RelayUrl) {
        $buildOptions += "--dart-define=ORIENTIR_RELAY_URL=$RelayUrl"
    }
    if ($LiveExperiment) {
        $buildOptions += '--dart-define=ORIENTIR_EXPERIMENTAL_LIVE=true'
    }
    if ($TestInstall) {
        $testVariant = if ($LiveExperiment) { 'live' } else { 'alpha' }
        $buildOptions += "--dart-define=ORIENTIR_ANDROID_TEST_VARIANT=$testVariant"
    }
    & $flutter build apk --no-pub @buildOptions
    exit $LASTEXITCODE
} finally {
    Pop-Location
}
