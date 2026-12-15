# CI: every DLL that voxbar.exe and the bundled DLLs import is either in
# the Release folder or part of Windows, and no debug runtime slipped in,
# so the app starts on a clean PC.
# Usage: windows_dll_audit.ps1 <Release folder>
param([string]$Release)
$ErrorActionPreference = 'Stop'
$releaseDir = (Resolve-Path $Release).Path
$vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
$vsRoot = & $vswhere -latest -products * -property installationPath
$dumpbin = Get-ChildItem -Path "$vsRoot\VC\Tools\MSVC" -Recurse -Filter "dumpbin.exe" |
  Where-Object { $_.FullName -match '\\Hostx64\\x64\\dumpbin\.exe$' } |
  Sort-Object FullName -Descending |
  Select-Object -First 1
if (-not $dumpbin) { throw "dumpbin.exe not found" }

$bundled = @{}
foreach ($f in Get-ChildItem -Path $releaseDir -Filter "*.dll") {
  $bundled[$f.Name.ToLowerInvariant()] = $true
}

$forbidden = @("vcomp140d.dll", "vcruntime140d.dll", "msvcp140d.dll", "ucrtbased.dll")
$systemAllowed = @(
  "kernel32.dll","kernelbase.dll","user32.dll","gdi32.dll","advapi32.dll",
  "shell32.dll","ole32.dll","oleaut32.dll","comdlg32.dll","comctl32.dll",
  "shlwapi.dll","ws2_32.dll","bcrypt.dll","crypt32.dll","secur32.dll",
  "rpcrt4.dll","ntdll.dll","ucrtbase.dll","dwmapi.dll","imm32.dll",
  "winmm.dll","version.dll","uxtheme.dll","propsys.dll","iphlpapi.dll",
  "dbghelp.dll","psapi.dll","setupapi.dll","cfgmgr32.dll","powrprof.dll",
  "userenv.dll","netapi32.dll","winhttp.dll","wininet.dll","dnsapi.dll",
  "shcore.dll","d3d11.dll","dxgi.dll","d2d1.dll","dwrite.dll",
  "mfplat.dll","mfreadwrite.dll","mfuuid.dll","avrt.dll","mmdevapi.dll",
  "audioclient.dll","wintrust.dll","ncrypt.dll","normaliz.dll","wlanapi.dll",
  "wtsapi32.dll","glu32.dll","opengl32.dll","hid.dll","winspool.drv",
  "combase.dll","runtimeobject.dll","twinapi.appcore.dll","dcomp.dll",
  "d3d12.dll","vulkan-1.dll","msimg32.dll","mswsock.dll","mpr.dll",
  "pdh.dll","wevtapi.dll","sechost.dll","dxcore.dll","dxguid.dll",
  "bcryptprimitives.dll","cryptbase.dll","wldap32.dll","oleacc.dll",
  "uiautomationcore.dll","urlmon.dll","msi.dll","cabinet.dll"
)

$targets = @(Get-Item "$releaseDir\voxbar.exe") + @(Get-ChildItem "$releaseDir\*.dll")
$missing = @()
foreach ($bin in $targets) {
  $out = & $dumpbin.FullName /nologo /dependents $bin.FullName
  if ($LASTEXITCODE -ne 0) { throw "dumpbin failed on $($bin.Name)" }
  $inDeps = $false
  foreach ($line in $out) {
    if ($line -match 'Image has the following dependencies:') { $inDeps = $true; continue }
    if ($line -match '^\s*Summary\s*$') { $inDeps = $false; continue }
    if (-not $inDeps) { continue }
    if ($line -match '^\s+([A-Za-z0-9_.\-]+\.(?:dll|drv))\s*$') {
      $dep = $Matches[1].ToLowerInvariant()
      if ($forbidden -contains $dep -or $dep -like 'libomp*.dll') {
        throw "Forbidden runtime dependency $dep imported by $($bin.Name)"
      }
      if ($bundled.ContainsKey($dep)) { continue }
      if ($dep -like 'api-ms-win-*' -or $dep -like 'ext-ms-win-*') { continue }
      if ($systemAllowed -contains $dep) { continue }
      if ($bin.Name -ieq 'dartjni.dll' -and $dep -eq 'jvm.dll') { continue }
      $missing += "$($bin.Name) -> $dep"
    }
  }
}
if ($missing.Count -gt 0) {
  throw ("Unbundled non-OS DLL dependencies detected:`n" + ($missing -join "`n"))
}
Write-Host "PE dependency closure audit passed for $($targets.Count) Windows binaries."
