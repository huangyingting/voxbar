import 'dart:async';
import 'dart:isolate';

/// Lightweight multithreaded background-isolate execution helper.
///
/// Offloads CPU-intensive work (PBKDF2/AES encryption, ZIP archiving, WAV peak
/// analysis & clipping, DOCX/PDF ingestion, model SHA-256 verification &
/// tar.gz extraction, transcript analytics) onto a worker Dart [Isolate] so
/// the Flutter UI isolate never drops frames.
///
/// Uses `Isolate.run` on Dart VM / Flutter native targets and falls back
/// gracefully if isolate spawning is unavailable (e.g. web).
class BackgroundCompute {
  const BackgroundCompute._();

  /// Tracks total tasks offloaded to background isolates during this process
  /// (useful for diagnostics & automated tests).
  static int totalDispatched = 0;

  /// Runs [computation] on a dedicated background worker isolate.
  ///
  /// [computation] must be a top-level function, static method, or closure
  /// capturing only sendable data (primitives, TypedData, Lists, Maps, plain
  /// value objects).
  static Future<R> run<R>(
    FutureOr<R> Function() computation, {
    String? debugLabel,
  }) async {
    totalDispatched += 1;
    try {
      return await Isolate.run<R>(computation, debugName: debugLabel);
    } on UnsupportedError {
      // Fallback for platforms without Dart Isolates (e.g. web).
      return await computation();
    }
  }
}
