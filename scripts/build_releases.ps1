# Builds both prebuilt apps into releases/ (Windows dev box: Flutter on Windows, Linux build in WSL).
#   powershell -ExecutionPolicy Bypass -File scripts\build_releases.ps1
# The Android APK is signed with the key named in app/android/key.properties (not in git).
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
$flutter = 'C:\Workspace\tools\flutter\bin\flutter.bat'
$version = ((Select-String -Path "$repo\app\pubspec.yaml" -Pattern '^version:\s*([^+\s]+)').Matches[0].Groups[1].Value)
New-Item -ItemType Directory -Force "$repo\releases" | Out-Null
if (-not (Test-Path "$repo\app\android\key.properties")) { Write-Warning 'No key.properties: the APK will be debug-signed.' }

# Android: one APK per ABI; arm64-v8a covers every current phone.
Push-Location "$repo\app"
& $flutter build apk --release --split-per-abi
if ($LASTEXITCODE -ne 0) { throw 'APK build failed' }
Pop-Location
Copy-Item "$repo\app\build\app\outputs\flutter-apk\app-arm64-v8a-release.apk" "$repo\releases\taskmania-$version-android-arm64.apk" -Force

# Linux, in WSL.
$wslRepo = (wsl -e wslpath -a ($repo -replace '\\', '/')).Trim()
wsl -e bash -lc "export PATH=`$HOME/tools/flutter/bin:`$PATH; bash '$wslRepo/scripts/package_linux.sh'"
if ($LASTEXITCODE -ne 0) { throw 'Linux build failed' }

Get-ChildItem "$repo\releases" -File | Where-Object { $_.Name -like "taskmania-$version-*" } | ForEach-Object {
  $h = (Get-FileHash $_.FullName -Algorithm SHA256).Hash.ToLower()
  "{0}  {1}  ({2:N1} MB)" -f $h, $_.Name, ($_.Length / 1MB)
}
