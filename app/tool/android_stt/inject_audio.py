"""Plays a WAV (16-bit PCM) into the Android emulator's microphone over gRPC.

inject_audio.py GEN_DIR FILE.wav [host:port]
"""
import sys, time, wave

sys.path.insert(0, sys.argv[1])
import grpc  # noqa: E402
import emulator_controller_pb2 as pb  # noqa: E402
import emulator_controller_pb2_grpc as pbg  # noqa: E402

path = sys.argv[2]
target = sys.argv[3] if len(sys.argv) > 3 else "localhost:8554"
w = wave.open(path)
assert w.getsampwidth() == 2, "16-bit PCM only"
fmt = pb.AudioFormat(
    samplingRate=w.getframerate(),
    channels=pb.AudioFormat.Mono if w.getnchannels() == 1 else pb.AudioFormat.Stereo,
    format=pb.AudioFormat.AUD_FMT_S16,
)
frames_per_packet = w.getframerate() // 50  # 20 ms


def packets():
    first = True
    while True:
        data = w.readframes(frames_per_packet)
        if not data:
            break
        yield pb.AudioPacket(format=fmt if first else None, audio=data,
                             timestamp=int(time.time() * 1e6))
        first = False


stub = pbg.EmulatorControllerStub(grpc.insecure_channel(target))
stub.setMicrophoneState(pb.MicrophoneState(realAudioEnabled=False))
start = time.time()
stub.injectAudio(packets())
print(f"injected {w.getnframes() / w.getframerate():.1f}s of audio in {time.time() - start:.1f}s")
