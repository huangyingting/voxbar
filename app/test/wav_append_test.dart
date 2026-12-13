import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:voxbar/services/live_transcription_service.dart';
import 'package:voxbar/services/wav_append.dart';

Uint8List _pcm(int samples, int value) {
  final b = ByteData(samples * 2);
  for (var i = 0; i < samples; i++) {
    b.setInt16(i * 2, value, Endian.little);
  }
  return b.buffer.asUint8List();
}

void main() {
  late Directory dir;
  setUp(() async => dir = await Directory.systemTemp.createTemp('wav_append'));
  tearDown(() => dir.delete(recursive: true));

  test('a continued recording is added to the end of the note\'s', () async {
    final target = p.join(dir.path, 'note.wav');
    final part = p.join(dir.path, 'note.part.wav');
    await File(target)
        .writeAsBytes(WavCodec.encodePcm16ToWav(_pcm(16000, 100)));
    await File(part).writeAsBytes(WavCodec.encodePcm16ToWav(_pcm(8000, 200)));

    await appendWavFile(target, part);

    expect(File(part).existsSync(), isFalse);
    final wav = WavCodec.decodeWavTo16kMono(await File(target).readAsBytes());
    expect(wav.durationMs, 1500);
    final samples = ByteData.sublistView(wav.pcm16);
    expect(samples.getInt16(0, Endian.little), 100);
    expect(samples.getInt16(16000 * 2, Endian.little), 200);
  });

  test('different formats are joined as 16 kHz mono', () async {
    final target = p.join(dir.path, 'note.wav');
    final part = p.join(dir.path, 'note.part.wav');
    await File(target).writeAsBytes(
      WavCodec.encodePcm16ToWav(_pcm(48000, 100), sampleRate: 48000),
    );
    await File(part).writeAsBytes(WavCodec.encodePcm16ToWav(_pcm(16000, 200)));

    await appendWavFile(target, part);

    final wav = WavCodec.decodeWavTo16kMono(await File(target).readAsBytes());
    expect(wav.originalSampleRate, 16000);
    expect(wav.durationMs, closeTo(2000, 5));
  });

  test('without earlier audio the part becomes the recording', () async {
    final target = p.join(dir.path, 'note.wav');
    final part = p.join(dir.path, 'note.part.wav');
    await File(part).writeAsBytes(WavCodec.encodePcm16ToWav(_pcm(16000, 50)));
    await appendWavFile(target, part);
    expect(File(part).existsSync(), isFalse);
    final wav = WavCodec.decodeWavTo16kMono(await File(target).readAsBytes());
    expect(wav.durationMs, 1000);
  });
}
