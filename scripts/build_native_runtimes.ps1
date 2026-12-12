<#
.SYNOPSIS
  Builds the 4 VoxBar in-process AI shims for Windows x64 and stages them
  (plus their runtime DLL dependencies and the MSVC CRT/OpenMP redistributables)
  in windows\native_libs\, which windows\CMakeLists.txt installs next to
  voxbar.exe on every `flutter run -d windows` / `flutter build windows`.

  Without these DLLs the app still runs, but on-device speech recognition and
  local LLM generation are unavailable and transcription falls back to
  placeholder text. CI performs the same steps for release bundles.

.EXAMPLE
  powershell -ExecutionPolicy Bypass -File scripts\build_native_runtimes.ps1
#>
param(
  [string]$WorkDir = "$env:TEMP\voxbar-native-win",
  [string]$WhisperTag = "v1.8.3",
  [string]$LlamaTag = "b5092",
  [string]$SherpaVersion = "v1.12.40",
  [string]$CrispAsrVersion = "v0.8.59"
)

$ErrorActionPreference = "Stop"
$Root = Resolve-Path (Join-Path $PSScriptRoot "..")
$OutDir = Join-Path $Root "windows\native_libs"
New-Item -ItemType Directory -Force -Path $WorkDir, $OutDir | Out-Null

function Invoke-Checked([scriptblock]$Command) {
  & $Command
  if ($LASTEXITCODE -ne 0) { throw "Command failed with exit code $LASTEXITCODE" }
}

function Build-Shim([string]$Target, [string[]]$CMakeArgs) {
  $buildDir = Join-Path $WorkDir "build-$Target"
  Write-Host "==> Building voxbar_$Target.dll"
  Invoke-Checked { cmake -S (Join-Path $Root "native") -B $buildDir -A x64 "-DVOXBAR_TARGET=$Target" @CMakeArgs }
  Invoke-Checked { cmake --build $buildDir --config Release --parallel }
  Copy-Item -Force (Join-Path $buildDir "Release\voxbar_$Target.dll") $OutDir
}

# 1) whisper.cpp -> voxbar_whisper.dll
$whisperDir = Join-Path $WorkDir "whisper.cpp"
if (-not (Test-Path $whisperDir)) {
  Invoke-Checked { git clone --depth 1 --branch $WhisperTag https://github.com/ggml-org/whisper.cpp.git $whisperDir }
}
Build-Shim "whisper" @("-DVOXBAR_WHISPER_DIR=$whisperDir")

# 2) llama.cpp -> voxbar_llm.dll
$llamaDir = Join-Path $WorkDir "llama.cpp"
if (-not (Test-Path $llamaDir)) {
  Invoke-Checked { git clone --depth 1 --branch $LlamaTag https://github.com/ggml-org/llama.cpp.git $llamaDir }
}
Build-Shim "llm" @("-DVOXBAR_LLAMA_DIR=$llamaDir")

# 3) sherpa-onnx prebuilt shared libs -> voxbar_sherpa.dll (SenseVoice/Parakeet/...)
$sherpaRoot = Join-Path $WorkDir "sherpa-win"
$sherpaInc = Join-Path $WorkDir "sherpa-inc"
if (-not (Get-ChildItem -Path $sherpaRoot -Recurse -Filter "sherpa-onnx-c-api.lib" -ErrorAction SilentlyContinue)) {
  New-Item -ItemType Directory -Force -Path $sherpaRoot, (Join-Path $sherpaInc "sherpa-onnx\c-api") | Out-Null
  $archive = Join-Path $WorkDir "sherpa-win.tar.bz2"
  Invoke-Checked { curl.exe -fsSL "https://github.com/k2-fsa/sherpa-onnx/releases/download/$SherpaVersion/sherpa-onnx-$SherpaVersion-win-x64-shared-MD-Release-no-tts-lib.tar.bz2" -o $archive }
  Invoke-Checked { tar.exe -xf $archive -C $sherpaRoot }
  Invoke-Checked { curl.exe -fsSL "https://raw.githubusercontent.com/k2-fsa/sherpa-onnx/$SherpaVersion/sherpa-onnx/c-api/c-api.h" -o (Join-Path $sherpaInc "sherpa-onnx\c-api\c-api.h") }
}
$sherpaLib = (Get-ChildItem -Path $sherpaRoot -Recurse -Filter "sherpa-onnx-c-api.lib" | Select-Object -First 1).FullName
Build-Shim "sherpa" @("-DVOXBAR_SHERPA_INCLUDE_DIR=$sherpaInc", "-DVOXBAR_SHERPA_LIBS=$sherpaLib")
$sherpaDllDir = (Get-ChildItem -Path $sherpaRoot -Recurse -Filter "sherpa-onnx-c-api.dll" | Select-Object -First 1).DirectoryName
foreach ($dll in @("sherpa-onnx-c-api.dll", "onnxruntime.dll", "onnxruntime_providers_shared.dll")) {
  $src = Join-Path $sherpaDllDir $dll
  if (Test-Path $src) { Copy-Item -Force $src $OutDir }
}

# 4) CrispASR prebuilt SDK -> voxbar_crispasr.dll
$crispRoot = Join-Path $WorkDir "crispasr-win"
if (-not (Get-ChildItem -Path $crispRoot -Recurse -Filter "crispasr.lib" -ErrorAction SilentlyContinue)) {
  New-Item -ItemType Directory -Force -Path $crispRoot | Out-Null
  $archive = Join-Path $WorkDir "crispasr-win.tar.gz"
  Invoke-Checked { curl.exe -fsSL "https://github.com/CrispStrobe/CrispASR/releases/download/$CrispAsrVersion/libcrispasr-windows-x86_64-cpu-legacy.tar.gz" -o $archive }
  Invoke-Checked { tar.exe -xf $archive -C $crispRoot }
}
$crispHeader = Get-ChildItem -Path $crispRoot -Recurse -Filter "crispasr_session.h" | Select-Object -First 1
$crispLib = (Get-ChildItem -Path $crispRoot -Recurse -Filter "crispasr.lib" | Select-Object -First 1).FullName
Build-Shim "crispasr" @("-DVOXBAR_CRISPASR_INCLUDE_DIR=$($crispHeader.DirectoryName)", "-DVOXBAR_CRISPASR_LIBS=$crispLib")
$crispDllDir = (Get-ChildItem -Path $crispRoot -Recurse -Filter "crispasr.dll" | Select-Object -First 1).DirectoryName
foreach ($dll in Get-ChildItem -Path $crispDllDir -Filter "*.dll") {
  # voxbar_whisper.dll links whisper.cpp statically; keep sherpa's onnxruntime.
  if ($dll.Name -ieq "whisper.dll") { continue }
  $dest = Join-Path $OutDir $dll.Name
  if ($dll.Name -like "onnxruntime*.dll" -and (Test-Path $dest)) { continue }
  Copy-Item -Force $dll.FullName $dest
}

# MSVC CRT + OpenMP so clean PCs without the VC++ Redistributable can load the shims.
$vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
$vsRoot = & $vswhere -latest -products * -property installationPath
if ($vsRoot) {
  $crtDir = Get-ChildItem -Path "$vsRoot\VC\Redist\MSVC" -Directory -Recurse -Filter "Microsoft.VC*.CRT" |
    Where-Object { $_.FullName -match '\\x64\\' -and $_.FullName -notmatch 'onecore' } |
    Sort-Object FullName -Descending | Select-Object -First 1
  if ($crtDir) {
    foreach ($f in @("vcruntime140.dll", "vcruntime140_1.dll", "msvcp140.dll", "msvcp140_1.dll", "msvcp140_2.dll", "concrt140.dll")) {
      $src = Join-Path $crtDir.FullName $f
      if (Test-Path $src) { Copy-Item -Force $src $OutDir }
    }
  }
  $ompDir = Get-ChildItem -Path "$vsRoot\VC\Redist\MSVC" -Directory -Recurse -Filter "Microsoft.VC*.OpenMP" |
    Where-Object { $_.FullName -match '\\x64\\' -and $_.FullName -notmatch 'onecore' } |
    Sort-Object FullName -Descending | Select-Object -First 1
  if ($ompDir -and (Test-Path (Join-Path $ompDir.FullName "vcomp140.dll"))) {
    Copy-Item -Force (Join-Path $ompDir.FullName "vcomp140.dll") $OutDir
  }
} else {
  Write-Warning "Visual Studio not found via vswhere; MSVC redistributable DLLs were not staged."
}

Write-Host "==> Staged native runtime DLLs in $OutDir"
Get-ChildItem $OutDir -Filter "*.dll" | Format-Table Name, Length
Write-Host "Next: flutter run -d windows   (or flutter build windows) bundles them next to voxbar.exe."
