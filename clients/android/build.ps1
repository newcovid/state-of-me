$ErrorActionPreference = 'Stop'
if (-not $env:ANDROID_HOME) { throw 'Set ANDROID_HOME to the Android SDK directory' }
& "$PSScriptRoot/gradlew.bat" -p $PSScriptRoot assembleRelease --console=plain
if ($LASTEXITCODE -ne 0) { throw 'Android build failed' }
$apkOut = "$PSScriptRoot/build/outputs/apk/release/StateOfMeAndroid-release.apk"
if (-not (Test-Path -LiteralPath $apkOut)) {
    throw "Expected release APK not found: $apkOut"
}
Copy-Item -LiteralPath $apkOut -Destination "$PSScriptRoot/build/state-of-me-0.18.0.apk" -Force
