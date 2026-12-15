# Use the official IFW 4.11 Windows tool repository instead of the
# frozen desktop/tools_ifw package (4.7). Fail rather than fall back.
# This script is called on the build runner; never on an installed client.
param([Parameter(Mandatory)][string]$Destination)
$ErrorActionPreference='Stop'
# Exact official Windows x64 archive published 2026-12-07.
# Vendor mirror list was independently checked for the SHA256.
$version='4.11.1-0-202612021339'
$sha='f97a2911755d0d7022e12b1e87eafa130e4a22ab3bacbc49d47b314e89983b6f'
$url='https://download.qt.io/online/qtsdkrepository/windows_x86/ifw/tools_ifw_411/qt.tools.ifw.411/4.11.1-0-202612021339ifw-win-x64.7z'
$root=New-Item -ItemType Directory -Path $Destination -ErrorAction Stop
$archive=Join-Path $root.FullName 'ifw-win-x64.7z'
Invoke-WebRequest -Uri $url -OutFile $archive -TimeoutSec 300
if((Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash -ine $sha){throw 'Pinned IFW 4.11.1 SHA256 mismatch'}
$unpack=Join-Path $root.FullName 'unpacked'
New-Item -ItemType Directory -Path $unpack|Out-Null
& 7z.exe x $archive "-o$unpack" -y
if($LASTEXITCODE -ne 0){throw 'IFW archive extraction failed'}
$tools=@(Get-ChildItem -LiteralPath $unpack -Filter binarycreator.exe -File -Recurse)
if($tools.Count -ne 1){throw 'Expected one IFW binarycreator'}
$ifw=$tools[0].Directory.Parent.FullName
$baseExe=Join-Path $tools[0].Directory.FullName 'installerbase.exe'
if(!(Test-Path -LiteralPath $baseExe -PathType Leaf)){throw 'Missing installerbase'}
$reported=(& $tools[0].FullName --version 2>&1 | Out-String).Trim()
if($LASTEXITCODE -ne 0 -or $reported -notmatch '4\.11\.1'){throw "Unexpected binarycreator version: $reported"}
Write-Host "IFW package=$version binarycreator=$reported"
"VOPREN_IFW_ROOT=$ifw"|Out-File -FilePath $env:GITHUB_ENV -Append -Encoding utf8
"VOPREN_IFW_VERSION=$version"|Out-File -FilePath $env:GITHUB_ENV -Append -Encoding utf8
"VOPREN_IFW_ARCHIVE_SHA256=$((Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash.ToLowerInvariant())"|Out-File -FilePath $env:GITHUB_ENV -Append -Encoding utf8
