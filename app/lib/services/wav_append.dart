import 'dart:io';
import 'dart:typed_data';

import 'live_transcription_service.dart' show WavCodec;

/// Where a WAV file's format and samples are.
class _WavLayout {
  const _WavLayout(
    this.format,
    this.dataSizeOffset,
    this.dataOffset,
    this.dataSize,
  );

  /// The `fmt ` chunk's first 16 bytes: format, channels, rate, bits.
  final List<int> format;
  final int dataSizeOffset;
  final int dataOffset;
  final int dataSize;

  bool sameFormat(_WavLayout other) {
    for (var i = 0; i < 16; i++) {
      if (format[i] != other.format[i]) return false;
    }
    return true;
  }
}

Future<_WavLayout?> _layout(RandomAccessFile f) async {
  final length = await f.length();
  await f.setPosition(0);
  final head = await f.read(12);
  if (head.length < 12 ||
      String.fromCharCodes(head.sublist(0, 4)) != 'RIFF' ||
      String.fromCharCodes(head.sublist(8, 12)) != 'WAVE') {
    return null;
  }
  List<int>? format;
  var offset = 12;
  while (offset + 8 <= length) {
    await f.setPosition(offset);
    final chunk = await f.read(8);
    final id = String.fromCharCodes(chunk.sublist(0, 4));
    final size = ByteData.sublistView(chunk).getUint32(4, Endian.little);
    if (id == 'fmt ' && size >= 16) {
      format = await f.read(16);
    } else if (id == 'data') {
      if (format == null) return null;
      // A header never finalized (a crash) says 0: use the file's length.
      final dataSize = size == 0 || offset + 8 + size > length
          ? length - offset - 8
          : size;
      return _WavLayout(format, offset + 4, offset + 8, dataSize);
    }
    offset += 8 + size + (size.isOdd ? 1 : 0);
  }
  return null;
}

/// Adds the audio of the WAV at [partPath] to the end of the WAV at
/// [targetPath] (a continued recording), then deletes the part. Same
/// formats are joined as they are; different ones become 16 kHz mono.
Future<void> appendWavFile(String targetPath, String partPath) async {
  final part = File(partPath);
  if (!await part.exists()) return;
  final target = File(targetPath);
  if (!await target.exists()) {
    await part.rename(targetPath);
    return;
  }
  final t = await target.open(mode: FileMode.append);
  final s = await part.open();
  try {
    final tl = await _layout(t);
    final sl = await _layout(s);
    if (sl == null || sl.dataSize <= 0) return;
    if (tl == null) {
      // The earlier audio is unreadable: keep the new part.
      await t.close();
      await s.close();
      await part.rename(targetPath);
      return;
    }
    if (tl.sameFormat(sl)) {
      // The samples follow the target's data chunk, which ends the file.
      await t.truncate(tl.dataOffset + tl.dataSize);
      await t.setPosition(tl.dataOffset + tl.dataSize);
      await s.setPosition(sl.dataOffset);
      var left = sl.dataSize;
      while (left > 0) {
        final chunk = await s.read(left < 1 << 20 ? left : 1 << 20);
        if (chunk.isEmpty) break;
        await t.writeFrom(chunk);
        left -= chunk.length;
      }
      final total = tl.dataSize + sl.dataSize - left;
      final sizes = ByteData(4);
      sizes.setUint32(0, total, Endian.little);
      await t.setPosition(tl.dataSizeOffset);
      await t.writeFrom(sizes.buffer.asUint8List());
      sizes.setUint32(0, tl.dataOffset - 8 + total, Endian.little);
      await t.setPosition(4);
      await t.writeFrom(sizes.buffer.asUint8List());
    } else {
      await t.close();
      await s.close();
      final a = WavCodec.decodeWavTo16kMono(await target.readAsBytes());
      final b = WavCodec.decodeWavTo16kMono(await part.readAsBytes());
      final joined = Uint8List(a.pcm16.length + b.pcm16.length)
        ..setAll(0, a.pcm16)
        ..setAll(a.pcm16.length, b.pcm16);
      await target.writeAsBytes(WavCodec.encodePcm16ToWav(joined), flush: true);
    }
  } finally {
    try {
      await t.close();
    } catch (_) {}
    try {
      await s.close();
    } catch (_) {}
    if (await part.exists()) await part.delete();
  }
}
