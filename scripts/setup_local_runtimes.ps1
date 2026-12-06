<#
.SYNOPSIS
  VoxBar Local Runtime Setup Script (Windows x64)
  Installs/builds llama-server, whisper-server, and Python ONNX speech venv
  for full offline TalkBar 0.3.7 parity.
#>
param(
  [string]$DestRoot = "$env:LOCALAPPDATA\voxbar\runtimes"
)

$ErrorActionPreference = "Stop"
$BinDir  = Join-Path $DestRoot "bin"
$SrcDir  = Join-Path $DestRoot "src"
$VenvDir = Join-Path $DestRoot "onnx_venv"
New-Item -ItemType Directory -Force -Path $BinDir, $SrcDir | Out-Null

Write-Host "==> Installing VoxBar local runtimes into $DestRoot"

if (-not (Test-Path (Join-Path $BinDir "llama-server.exe"))) {
  Write-Host "==> Building llama-server from ggml-org/llama.cpp..."
  $llamaDir = Join-Path $SrcDir "llama.cpp"
  if (-not (Test-Path $llamaDir)) {
    git clone --depth 1 https://github.com/ggml-org/llama.cpp.git $llamaDir
  }
  cmake -S $llamaDir -B (Join-Path $llamaDir "build") -DCMAKE_BUILD_TYPE=Release
  cmake --build (Join-Path $llamaDir "build") --config Release --target llama-server
  $built = Get-ChildItem -Path (Join-Path $llamaDir "build") -Filter "llama-server.exe" -Recurse | Select-Object -First 1
  if ($built) { Copy-Item $built.FullName (Join-Path $BinDir "llama-server.exe") -Force }
}

if (-not (Test-Path (Join-Path $BinDir "whisper-server.exe"))) {
  Write-Host "==> Building whisper-server & whisper-cli from ggml-org/whisper.cpp..."
  $whisperDir = Join-Path $SrcDir "whisper.cpp"
  if (-not (Test-Path $whisperDir)) {
    git clone --depth 1 https://github.com/ggml-org/whisper.cpp.git $whisperDir
  }
  cmake -S $whisperDir -B (Join-Path $whisperDir "build") -DCMAKE_BUILD_TYPE=Release
  cmake --build (Join-Path $whisperDir "build") --config Release --target whisper-server whisper-cli
  foreach ($exe in @("whisper-server.exe", "whisper-cli.exe")) {
    $built = Get-ChildItem -Path (Join-Path $whisperDir "build") -Filter $exe -Recurse | Select-Object -First 1
    if ($built) { Copy-Item $built.FullName (Join-Path $BinDir $exe) -Force }
  }
}

if (Get-Command python -ErrorAction SilentlyContinue) {
  Write-Host "==> Creating Python ONNX virtual environment at $VenvDir..."
  python -m venv $VenvDir
  & (Join-Path $VenvDir "Scripts\pip.exe") install --upgrade pip
  & (Join-Path $VenvDir "Scripts\pip.exe") install numpy onnxruntime sherpa-onnx
} else {
  Write-Warning "python not found; skipping ONNX speech worker venv."
}

Write-Host "==> Done! Binaries placed in $BinDir"
