# Use the official IFW 4.11 Windows tool repository instead of the
# frozen desktop/tools_ifw package (4.7). Fail rather than fall back.
# This script is called on the build runner; never on an installed client.
param([Parameter(Mandatory)][string]$Destination)
$ErrorActionPreference='Stop'
$base='https://download.qt.io/online/qtsdkrepository/windows_x86/ifw/tools_ifw_411'
$root=New-Item -ItemType Directory -Path $Destination -ErrorAction Stop
$metadata=Join-Path $root.FullName 'Updates.xml'
Invoke-WebRequest -Uri "$base/Updates.xml" -OutFile $metadata -TimeoutSec 60
[xml]$xml=Get-Content -LiteralPath $metadata -Raw
$pkg=@($xml.Updates.PackageUpdate | Where-Object {$_.Name -eq 'qt.tools.ifw.411'})
if($pkg.Count -ne 1 -or $pkg[0].Version -notmatch '^4\.11\.[01](?:-|$)'){throw 'Unexpected official IFW package identity/version'}
$version=[string]$pkg[0].Version
$names=@(([string]$pkg[0].DownloadableArchives).Split(',') | ForEach-Object {$_.Trim()} | Where-Object {$_ -match '^ifw-(?:win|windows)(?:-[a-z0-9]+)*-x64\.7z$' -or $_ -match '^ifw-(?:win|windows)(?:-x86_64|64)\.7z$'})
if($names.Count -ne 1){throw "Unexpected IFW Windows archive list: $($pkg[0].DownloadableArchives)"}
$name=$names[0]
if($version -notmatch '^[0-9A-Za-z.-]+$'){throw 'Invalid archive version'}
$url="$base/qt.tools.ifw.411/$version$name"
$archive=Join-Path $root.FullName $name
Invoke-WebRequest -Uri "$url.sha1" -OutFile "$archive.sha1" -TimeoutSec 60
$expected=(Get-Content -LiteralPath "$archive.sha1" -Raw).Trim()
if($expected -notmatch '^[0-9a-fA-F]{40}$'){throw 'Invalid official archive checksum'}
Invoke-WebRequest -Uri $url -OutFile $archive -TimeoutSec 300
if((Get-FileHash -LiteralPath $archive -Algorithm SHA1).Hash -ine $expected){throw 'IFW archive checksum mismatch'}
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
if($LASTEXITCODE -ne 0 -or $reported -notmatch '4\.11\.[01]'){throw "Unexpected binarycreator version: $reported"}
Write-Host "IFW package=$version binarycreator=$reported"
"VOPREN_IFW_ROOT=$ifw"|Out-File -FilePath $env:GITHUB_ENV -Append -Encoding utf8
"VOPREN_IFW_VERSION=$version"|Out-File -FilePath $env:GITHUB_ENV -Append -Encoding utf8
"VOPREN_IFW_ARCHIVE_SHA256=$((Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash.ToLowerInvariant())"|Out-File -FilePath $env:GITHUB_ENV -Append -Encoding utf8
