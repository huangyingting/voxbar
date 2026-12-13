# Android STT test environment

Runs VoxBar on an Android emulator and feeds speech into its microphone,
to test on-device speech recognition end to end.

1. `scripts/build_android_native.sh x86_64` — the speech libraries for the
   emulator (`arm64-v8a` for phones).
2. `tool/android_stt/setup.sh` — the `voxbar-stt` AVD and the gRPC client.
3. `tool/android_stt/start_emulator.sh`
4. `flutter build apk --debug --target-platform android-x64`, then
   `adb install -r build/app/outputs/flutter-apk/app-debug.apk` and grant
   `RECORD_AUDIO`.
5. In the app, download the "Light" speech model (or Settings › Speech &
   models), start a recording (`adb shell am start -a
   com.voxbar.voxbar.ACTION_QUICK_RECORD -n com.voxbar.voxbar/.MainActivity`),
   and play a 16-bit WAV into the microphone:

   ```
   ~/.cache/voxbar-android-stt/.venv/bin/python -I tool/android_stt/inject_audio.py \
     ~/.cache/voxbar-android-stt/gen speech.wav
   ```

6. Stop with `…ACTION_STOP_RECORDING`, and read the transcript in the app
   (or with the Android-MCP `Snapshot` tool).

Notes
- `start_emulator.sh` runs the emulator with a window (on a virtual display
  when there is none) and PulseAudio: injecting audio into a headless or
  audio-less emulator crashes it. After a crash the emulator may wait on a
  hidden "send crash report" dialog; close it (or kill the emulator and
  delete the AVD's `*.lock` files) before starting again.
- The emulator's microphone sometimes delivers only the first seconds of a
  stream; check the recording (`run-as com.voxbar.voxbar ls
  files/recordings`). "Re-transcribe" on a recording runs the same speech
  engine on the whole file, which is deterministic.
- Routing the host's PulseAudio into the emulator (`-allow-host-audio`,
  `adb emu avd hostmicon`) also works but is less reliable than injection.
