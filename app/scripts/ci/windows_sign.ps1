# CI: signs Windows binaries with the code-signing certificate in
# WINDOWS_CERT_PFX_BASE64 / WINDOWS_CERT_PASSWORD (SHA-256, timestamped).
# Usage: windows_sign.ps1 <file> [<file> …]
$ErrorActionPreference = 'Stop'
if (-not $env:WINDOWS_CERT_PFX_BASE64) { throw 'WINDOWS_CERT_PFX_BASE64 is not set' }
$signtool = Get-ChildItem "${env:ProgramFiles(x86)}\Windows Kits\10\bin" -Recurse -Filter signtool.exe |
  Where-Object { $_.FullName -match '\\x64\\' } | Sort-Object FullName -Descending | Select-Object -First 1
if (-not $signtool) { throw 'signtool.exe not found' }
$pfx = Join-Path $env:RUNNER_TEMP 'voxbar-codesign.pfx'
[IO.File]::WriteAllBytes($pfx, [Convert]::FromBase64String($env:WINDOWS_CERT_PFX_BASE64))
try {
  & $signtool.FullName sign /f $pfx /p $env:WINDOWS_CERT_PASSWORD /fd sha256 `
    /tr http://timestamp.digicert.com /td sha256 /d VoxBar $args
  if ($LASTEXITCODE -ne 0) { throw "signtool failed ($LASTEXITCODE)" }
  & $signtool.FullName verify /pa $args
  if ($LASTEXITCODE -ne 0) { throw "signature check failed ($LASTEXITCODE)" }
} finally {
  Remove-Item -Force $pfx
}
