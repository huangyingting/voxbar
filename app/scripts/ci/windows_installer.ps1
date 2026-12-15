# CI: builds the Inno Setup installer from the Release folder, then installs
# it silently for the current user, checks voxbar.exe landed and uninstalls.
# Usage: windows_installer.ps1 <Release folder> <version> <output dir>
param([string]$Release, [string]$Version, [string]$OutDir)
$ErrorActionPreference = 'Stop'
$iscc = @(
  "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe",
  "$env:ProgramFiles\Inno Setup 6\ISCC.exe"
) | Where-Object { Test-Path $_ } | Select-Object -First 1
if (-not $iscc) {
  choco install innosetup -y --no-progress | Out-Null
  $iscc = "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe"
}
$Release = (Resolve-Path $Release).Path
New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
$OutDir = (Resolve-Path $OutDir).Path
& $iscc "/DAppVersion=$Version" "/DSourceDir=$Release" "/DOutputDir=$OutDir" `
  (Join-Path $PSScriptRoot '..\..\windows\installer\voxbar.iss')
if ($LASTEXITCODE -ne 0) { throw "ISCC failed ($LASTEXITCODE)" }
$setup = Join-Path $OutDir 'voxbar-windows-x64-setup.exe'

# Install, check, uninstall.
$dir = Join-Path $env:RUNNER_TEMP 'voxbar-install-test'
$p = Start-Process $setup -ArgumentList '/VERYSILENT', '/SUPPRESSMSGBOXES', '/CURRENTUSER', '/NORESTART', "/DIR=$dir" -Wait -PassThru
if ($p.ExitCode -ne 0) { throw "installer exited with $($p.ExitCode)" }
if (-not (Test-Path (Join-Path $dir 'voxbar.exe'))) { throw 'voxbar.exe was not installed' }
if (-not (Test-Path (Join-Path $dir 'voxbar_sherpa.dll'))) { throw 'the speech libraries were not installed' }
$uninstaller = Get-ChildItem $dir -Filter 'unins*.exe' | Select-Object -First 1
$p = Start-Process $uninstaller.FullName -ArgumentList '/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART' -Wait -PassThru
if ($p.ExitCode -ne 0) { throw "uninstaller exited with $($p.ExitCode)" }
Get-Item $setup | Format-Table Name, Length
