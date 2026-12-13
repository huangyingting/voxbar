import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import '../models/domain_models.dart';
import 'audio_capture_service.dart';

/// Records on Linux through PulseAudio, or PipeWire's PulseAudio server (the
/// default on current desktops): `parec` reads the microphone (the default
/// source) and the system audio (the default output's monitor) as 16 kHz
/// mono PCM16, and the two are mixed into the session WAV.
///
/// Falls back to PipeWire's `pw-record` when `parec` is not installed.
class LinuxAudioCapture {
  LinuxAudioCapture({required this.onFrame});

  /// One 100 ms frame of one channel.
  final void Function(AudioChannel channel, Uint8List pcm16) onFrame;

  static const int sampleRate = 16000;
  static const int _frameBytes = sampleRate * 2 ~/ 10; // 100 ms

  final Map<AudioChannel, Process> _processes = {};
  final Map<AudioChannel, BytesBuilder> _pending = {};
  final Map<AudioChannel, List<Uint8List>> _mixQueue = {};
  final Map<AudioChannel, int> _restarts = {};
  RandomAccessFile? _wav;
  int _wavDataBytes = 0;
  bool _stopping = false;
  bool paused = false;
  bool micMuted = false;

  /// The recorder found on this system, or null.
  static Future<String?> recorder() async {
    final dirs = (Platform.environment['PATH'] ?? '/usr/bin:/bin').split(':');
    for (final tool in const ['parec', 'pw-record']) {
      for (final dir in dirs) {
        if (dir.isNotEmpty && await File('$dir/$tool').exists()) return tool;
      }
    }
    return null;
  }

  /// Starts the enabled channels and the WAV at [wavPath] (null: no WAV).
  /// Returns a description of the engine, or null when nothing started.
  Future<String?> start({
    required bool mic,
    required bool system,
    String? micDevice,
    String? systemDevice,
    String? wavPath,
  }) async {
    final tool = await recorder();
    if (tool == null) return null;
    _stopping = false;
    if (wavPath != null && wavPath.isNotEmpty) {
      _wav = await File(wavPath).open(mode: FileMode.write);
      await _wav!.writeFrom(_wavHeader(0));
    }
    if (mic) await _spawn(tool, AudioChannel.mic, micDevice);
    if (system) await _spawn(tool, AudioChannel.system, systemDevice);
    if (_processes.isEmpty) {
      await stop();
      return null;
    }
    return '${tool == 'parec' ? 'PulseAudio' : 'PipeWire'} '
        '(${[if (_processes.containsKey(AudioChannel.mic)) 'mic', if (_processes.containsKey(AudioChannel.system)) 'system audio'].join(' + ')}, 16 kHz PCM)';
  }

  Future<void> _spawn(String tool, AudioChannel channel, String? device) async {
    final system = channel == AudioChannel.system;
    final pickDevice =
        device != null && device.isNotEmpty && !device.startsWith('default');
    final args = tool == 'parec'
        ? [
            '--format=s16le',
            '--rate=$sampleRate',
            '--channels=1',
            '--latency-msec=100',
            '--raw',
            if (pickDevice)
              '--device=$device'
            else if (system)
              '--device=@DEFAULT_MONITOR@',
            '--client-name=VoxBar',
            '--stream-name=${system ? 'VoxBar system audio' : 'VoxBar microphone'}',
          ]
        : [
            '--rate',
            '$sampleRate',
            '--channels',
            '1',
            '--format',
            's16',
            if (pickDevice) ...['--target', device],
            if (system && !pickDevice) ...[
              '-P',
              '{ stream.capture.sink=true }',
            ],
            '-',
          ];
    try {
      final process = await Process.start(tool, args);
      if (_stopping) {
        // Stopped while this was starting (a restart): don't leave it on.
        process.kill();
        return;
      }
      _processes[channel] = process;
      _pending[channel] = BytesBuilder(copy: false);
      process.stdout.listen((chunk) => _onBytes(channel, chunk));
      process.stderr.drain<void>();
      // The audio server restarted or the device went away: start again,
      // a few times.
      unawaited(
        process.exitCode.then((_) async {
          if (_stopping || _processes[channel] != process) return;
          final n = _restarts[channel] = (_restarts[channel] ?? 0) + 1;
          if (n > 5) return;
          await Future<void>.delayed(const Duration(seconds: 1));
          if (!_stopping && _processes[channel] == process) {
            await _spawn(tool, channel, device);
          }
        }),
      );
    } catch (_) {
      // The channel stays off; the other may still record.
    }
  }

  void _onBytes(AudioChannel channel, List<int> chunk) {
    final pending = _pending[channel];
    if (pending == null) return;
    pending.add(chunk);
    if (pending.length < _frameBytes) return;
    final bytes = pending.takeBytes();
    var offset = 0;
    while (bytes.length - offset >= _frameBytes) {
      var frame = Uint8List.sublistView(bytes, offset, offset + _frameBytes);
      offset += _frameBytes;
      if (paused) continue;
      if (channel == AudioChannel.mic && micMuted) {
        frame = Uint8List(_frameBytes);
      } else {
        frame = Uint8List.fromList(frame);
      }
      onFrame(channel, frame);
      _queueForWav(channel, frame);
    }
    if (offset < bytes.length) pending.add(bytes.sublist(offset));
  }

  /// Mixes the channels frame by frame into the WAV.
  void _queueForWav(AudioChannel channel, Uint8List frame) {
    if (_wav == null) return;
    if (_processes.length < 2) {
      _writeWav(frame);
      return;
    }
    (_mixQueue[channel] ??= []).add(frame);
    final mic = _mixQueue[AudioChannel.mic];
    final sys = _mixQueue[AudioChannel.system];
    while ((mic?.isNotEmpty ?? false) && (sys?.isNotEmpty ?? false)) {
      _writeWav(_mix(mic!.removeAt(0), sys!.removeAt(0)));
    }
    // One channel ahead by more than a second: the other is silent or gone.
    for (final queue in [mic, sys]) {
      while (queue != null && queue.length > 10) {
        _writeWav(queue.removeAt(0));
      }
    }
  }

  static Uint8List _mix(Uint8List a, Uint8List b) {
    final out = Uint8List(a.length);
    final da = ByteData.sublistView(a);
    final db = ByteData.sublistView(b);
    final dOut = ByteData.sublistView(out);
    for (var i = 0; i + 1 < a.length; i += 2) {
      final s = da.getInt16(i, Endian.little) + db.getInt16(i, Endian.little);
      dOut.setInt16(i, s.clamp(-32768, 32767), Endian.little);
    }
    return out;
  }

  void _writeWav(Uint8List pcm) {
    final wav = _wav;
    if (wav == null) return;
    wav.writeFromSync(pcm);
    _wavDataBytes += pcm.length;
  }

  /// Stops recording and completes the WAV.
  Future<void> stop() async {
    _stopping = true;
    for (final p in _processes.values) {
      p.kill();
    }
    for (final p in _processes.values) {
      await p.exitCode.timeout(
        const Duration(seconds: 2),
        onTimeout: () {
          p.kill(ProcessSignal.sigkill);
          return -1;
        },
      );
    }
    _processes.clear();
    for (final queue in _mixQueue.values) {
      for (final frame in queue) {
        _writeWav(frame);
      }
    }
    _mixQueue.clear();
    _pending.clear();
    final wav = _wav;
    _wav = null;
    if (wav != null) {
      await wav.setPosition(0);
      await wav.writeFrom(_wavHeader(_wavDataBytes));
      await wav.close();
    }
  }

  static Uint8List _wavHeader(int dataBytes) {
    final h = ByteData(44);
    void str(int offset, String s) {
      for (var i = 0; i < s.length; i++) {
        h.setUint8(offset + i, s.codeUnitAt(i));
      }
    }

    str(0, 'RIFF');
    h.setUint32(4, 36 + dataBytes, Endian.little);
    str(8, 'WAVE');
    str(12, 'fmt ');
    h.setUint32(16, 16, Endian.little);
    h.setUint16(20, 1, Endian.little); // PCM
    h.setUint16(22, 1, Endian.little); // mono
    h.setUint32(24, sampleRate, Endian.little);
    h.setUint32(28, sampleRate * 2, Endian.little);
    h.setUint16(32, 2, Endian.little);
    h.setUint16(34, 16, Endian.little);
    str(36, 'data');
    h.setUint32(40, dataBytes, Endian.little);
    return h.buffer.asUint8List();
  }

  /// The microphones and outputs (as their monitors) PulseAudio knows.
  static Future<List<AudioDeviceInfo>> listDevices() async {
    try {
      final defaults = await Process.run('pactl', ['info']);
      String defaultOf(String key) =>
          RegExp(
            '^$key: (.*)\$',
            multiLine: true,
          ).firstMatch('${defaults.stdout}')?.group(1)?.trim() ??
          '';
      final defaultSource = defaultOf('Default Source');
      final defaultSink = defaultOf('Default Sink');
      final r = await Process.run('pactl', ['list', 'short', 'sources']);
      if (r.exitCode != 0) return const [];
      final devices = <AudioDeviceInfo>[];
      for (final line in '${r.stdout}'.split('\n')) {
        final cols = line.split('\t');
        if (cols.length < 2) continue;
        final name = cols[1];
        final monitor = name.endsWith('.monitor');
        devices.add(
          AudioDeviceInfo(
            id: name,
            name: monitor ? 'Output: ${name.replaceAll('.monitor', '')}' : name,
            kind: monitor ? 'system' : 'mic',
            isDefault: monitor
                ? name == '$defaultSink.monitor'
                : name == defaultSource,
          ),
        );
      }
      return devices;
    } catch (_) {
      return const [];
    }
  }
}
