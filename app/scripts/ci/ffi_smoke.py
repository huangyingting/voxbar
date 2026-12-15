"""CI: loads both speech shims from the release's own folder, as the app
does, and checks the basics: each reports its capabilities (sherpa 2,
CrispASR 8), a model that isn't there fails as a model (not because
onnxruntime is missing), and paths with Chinese characters are handled
without crashing.

Usage: python3 -I ffi_smoke.py <folder with the shims>
"""
import ctypes
import os
import sys
import tempfile

d = os.path.abspath(sys.argv[1])
if os.name == "nt":
    os.add_dll_directory(d)
    names = {"sherpa": "voxbar_sherpa.dll", "crispasr": "voxbar_crispasr.dll"}
elif sys.platform == "darwin":
    names = {"sherpa": "libvoxbar_sherpa.dylib", "crispasr": "libvoxbar_crispasr.dylib"}
else:
    names = {"sherpa": "libvoxbar_sherpa.so", "crispasr": "libvoxbar_crispasr.so"}

libs = {}
total = 0
for key, mask in (("sherpa", 2), ("crispasr", 8)):
    lib = ctypes.CDLL(os.path.join(d, names[key]))
    lib.voxbar_shim_capabilities.restype = ctypes.c_int
    caps = lib.voxbar_shim_capabilities()
    print(f"{names[key]}: caps=0x{caps:x}")
    assert caps & mask == mask, f"{names[key]} lacks capability {mask}: {caps}"
    total |= caps
    libs[key] = lib
assert total == 10, f"expected capabilities 0xa, got {total:#x}"

sherpa, crisp = libs["sherpa"], libs["crispasr"]

# A missing model fails as a model, so onnxruntime was found.
sherpa.voxbar_vad_open.restype = ctypes.c_void_p
sherpa.voxbar_vad_open.argtypes = [ctypes.c_char_p, ctypes.c_int32]
sherpa.voxbar_last_error.restype = ctypes.c_char_p
zh_dir = os.path.join(tempfile.gettempdir(), "voxbar_中文测试路径")
os.makedirs(zh_dir, exist_ok=True)
assert sherpa.voxbar_vad_open(os.path.join(zh_dir, "silero_vad.onnx").encode(), 1) is None
err = sherpa.voxbar_last_error().decode("utf-8", "replace")
print("voxbar_vad_open(missing):", ascii(err))  # ascii(): Windows consoles
assert "onnxruntime" not in err, "the speech models can't find onnxruntime: " + ascii(err)

# Paths with Chinese characters: an error, not a crash or a hang.
pcm = (ctypes.c_float * 3200)()
for lib, fn, path in (
    (sherpa, "voxbar_sherpa_transcribe_pcm16", zh_dir),
    (crisp, "voxbar_crispasr_transcribe_pcm16", os.path.join(zh_dir, "missing_模型.bin")),
):
    f = getattr(lib, fn)
    f.argtypes = [ctypes.c_char_p, ctypes.POINTER(ctypes.c_float), ctypes.c_int32,
                  ctypes.c_int32, ctypes.c_char_p, ctypes.c_int32]
    f.restype = ctypes.c_void_p
    assert f(path.encode("utf-8"), pcm, 3200, 16000, b"auto", 2) is None, fn

for lib in libs.values():
    lib.voxbar_release_cached_models.restype = None
    lib.voxbar_release_cached_models()
print("Both shims load and behave (capabilities 0xa).")
