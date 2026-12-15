# CI: starts voxbar.exe with an empty profile, checks its window keeps
# answering (no "Not Responding") while startup work runs, then closes it
# with WM_CLOSE and expects a clean exit.
# Usage: windows_launch_smoke.ps1 <Release folder>
param([string]$Release)
$ErrorActionPreference = 'Stop'
$releaseDir = (Resolve-Path $Release).Path
$exePath = Join-Path $releaseDir "voxbar.exe"
$smokeHome = Join-Path $env:TEMP "voxbar-win-smoke"
if (Test-Path $smokeHome) { Remove-Item -Recurse -Force $smokeHome }
New-Item -ItemType Directory -Force -Path "$smokeHome\AppData\Roaming", "$smokeHome\AppData\Local" | Out-Null

Add-Type -TypeDefinition @"
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;

public static class Win32HangCheck {
    public delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lParam);

    [DllImport("user32.dll")]
    public static extern bool EnumWindows(EnumWindowsProc lpEnumFunc, IntPtr lParam);

    [DllImport("user32.dll")]
    public static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint lpdwProcessId);

    [DllImport("user32.dll")]
    public static extern bool IsHungAppWindow(IntPtr hWnd);

    [DllImport("user32.dll")]
    public static extern bool IsWindowVisible(IntPtr hWnd);

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    public static extern IntPtr SendMessageTimeoutW(
        IntPtr hWnd, uint Msg, UIntPtr wParam, IntPtr lParam,
        uint fuFlags, uint uTimeout, out UIntPtr lpdwResult);

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    public static extern bool PostMessageW(IntPtr hWnd, uint Msg, UIntPtr wParam, IntPtr lParam);

    public static List<IntPtr> FindProcessWindows(int pid) {
        var list = new List<IntPtr>();
        EnumWindows((hWnd, lParam) => {
            uint wpid;
            GetWindowThreadProcessId(hWnd, out wpid);
            if (wpid == (uint)pid) {
                list.Add(hWnd);
            }
            return true;
        }, IntPtr.Zero);
        return list;
    }
}
"@

$psi = New-Object System.Diagnostics.ProcessStartInfo
$psi.FileName = $exePath
$psi.WorkingDirectory = $releaseDir
$psi.UseShellExecute = $false
$psi.RedirectStandardOutput = $true
$psi.RedirectStandardError = $true
$psi.EnvironmentVariables["USERPROFILE"] = $smokeHome
$psi.EnvironmentVariables["APPDATA"] = "$smokeHome\AppData\Roaming"
$psi.EnvironmentVariables["LOCALAPPDATA"] = "$smokeHome\AppData\Local"

$proc = [System.Diagnostics.Process]::Start($psi)
$stdoutTask = $proc.StandardOutput.ReadToEndAsync()
$stderrTask = $proc.StandardError.ReadToEndAsync()
try {
  $hwnd = [IntPtr]::Zero
  $deadline = (Get-Date).AddSeconds(20)
  while ((Get-Date) -lt $deadline) {
    if ($proc.HasExited) {
      $stdout = $stdoutTask.GetAwaiter().GetResult()
      $stderr = $stderrTask.GetAwaiter().GetResult()
      throw "voxbar.exe exited prematurely with code $($proc.ExitCode).`nSTDOUT: $stdout`nSTDERR: $stderr"
    }
    $wins = [Win32HangCheck]::FindProcessWindows($proc.Id)
    if ($wins.Count -gt 0) {
      $visible = $wins | Where-Object { [Win32HangCheck]::IsWindowVisible($_) } | Select-Object -First 1
      if ($visible) {
        $hwnd = $visible
        break
      }
      if ($hwnd -eq [IntPtr]::Zero) { $hwnd = $wins[0] }
    }
    Start-Sleep -Milliseconds 250
  }
  if ($hwnd -eq [IntPtr]::Zero) {
    throw "voxbar.exe created no Win32 window within 20 seconds."
  }
  Write-Host "Found voxbar.exe window HWND=$hwnd (visible=$([Win32HangCheck]::IsWindowVisible($hwnd)))"

  # Poll message pump 10 times over ~6s across startup tasks (FFI probe, benchmark, device scan, meeting detector)
  for ($i = 1; $i -le 10; $i++) {
    if ($proc.HasExited) {
      throw "voxbar.exe crashed during startup window (poll #$i, exit code $($proc.ExitCode))."
    }
    if ([Win32HangCheck]::IsHungAppWindow($hwnd)) {
      throw "Win32 reported IsHungAppWindow=true on poll #$i!"
    }
    [UIntPtr]$msgResult = [UIntPtr]::Zero
    $ok = [Win32HangCheck]::SendMessageTimeoutW($hwnd, 0, [UIntPtr]::Zero, [IntPtr]::Zero, 2, 2000, [ref]$msgResult)
    if ($ok -eq [IntPtr]::Zero) {
      throw "Win32 SendMessageTimeoutW(WM_NULL) timed out / failed on poll #$i (UI thread hung)!"
    }
    Start-Sleep -Milliseconds 600
  }
  Write-Host "Win32 message loop stayed responsive across all 10 startup anti-hang probes."

  # Request clean shutdown via WM_CLOSE and assert no WASAPI/shutdown hang
  [void][Win32HangCheck]::PostMessageW($hwnd, 0x0010, [UIntPtr]::Zero, [IntPtr]::Zero)
  if (-not $proc.WaitForExit(10000)) {
    throw "voxbar.exe hung on WM_CLOSE (did not exit within 10s)!"
  }
  if ($proc.ExitCode -ne 0) {
    $stderr = $stderrTask.GetAwaiter().GetResult()
    throw "voxbar.exe exited with non-zero code $($proc.ExitCode) after WM_CLOSE.`nSTDERR: $stderr"
  }
  Write-Host "voxbar.exe exited cleanly (exit code 0) after WM_CLOSE."
} finally {
  if (-not $proc.HasExited) {
    try { $proc.Kill() } catch {}
  }
  $proc.Dispose()
  if (Test-Path $smokeHome) { Remove-Item -Recurse -Force $smokeHome }
}
