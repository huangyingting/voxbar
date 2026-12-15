import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:voxbar/services/crash_reporter.dart';
import 'package:voxbar/services/diagnostics_service.dart';

/// A crash in native code leaves a record of what was running, read on the
/// next launch. A child process (Python, through ctypes) loads the speech
/// shim, installs the guard, notes what it is doing and crashes.
void main() {
  final env = Platform.environment;
  final nativeDir =
      env['VOXBAR_NATIVE_LIB_DIR'] ?? '${Directory.current.path}/build/native';
  final shim = [
    '$nativeDir/libvoxbar_sherpa.so',
    '$nativeDir/voxbar_sherpa.dll',
    '$nativeDir/libvoxbar_sherpa.dylib',
  ].firstWhere((path) => File(path).existsSync(), orElse: () => '');
  final required = env['VOXBAR_REQUIRE_NATIVE'] == '1';
  final python = Platform.isWindows ? 'python' : 'python3';

  Future<bool> hasPython() async {
    try {
      return (await Process.run(python, ['--version'])).exitCode == 0;
    } catch (_) {
      return false;
    }
  }

  late Directory dir;
  setUp(() async => dir = await Directory.systemTemp.createTemp('vb_crash_'));
  tearDown(() => dir.delete(recursive: true));

  for (final (kind, what) in const [(0, 'a bad pointer'), (1, 'an abort')]) {
    test(
      'a native crash through $what is recorded with what was running',
      () async {
        if (shim.isEmpty || !await hasPython()) {
          if (required) fail('needs the speech shim and $python');
          markTestSkipped('needs the speech shim and $python');
          return;
        }
        final record = p.join(dir.path, 'native_crash.txt');
        final script =
            '''
import ctypes, os, sys
shim = sys.argv[1]
if os.name == "nt":
    os.add_dll_directory(os.path.dirname(shim))
    # No "has stopped working" dialog waiting for a click on CI.
    ctypes.windll.kernel32.SetErrorMode(0x0002)
lib = ctypes.CDLL(shim)
assert lib.voxbar_crash_guard_install(sys.argv[2].encode()) == 1
lib.voxbar_crash_note(2, b"asr: sherpa sensevoice-small.int8.onnx 4.2 s")
lib.voxbar_crash_note(1, b"recording: speech detection, echo canceller")
if os.name == "nt":
    # ctypes catches exceptions in the calls it makes (an access violation
    # becomes an OSError): crash on a native thread, as the app's engines do.
    k = ctypes.windll.kernel32
    k.CreateThread.restype = ctypes.c_void_p
    k.CreateThread.argtypes = [ctypes.c_void_p, ctypes.c_size_t, ctypes.c_void_p,
                               ctypes.c_void_p, ctypes.c_uint32, ctypes.c_void_p]
    k.WaitForSingleObject.argtypes = [ctypes.c_void_p, ctypes.c_uint32]
    start = ctypes.cast(lib.voxbar_crash_guard_test, ctypes.c_void_p)
    thread = k.CreateThread(None, 0, start, ctypes.c_void_p($kind), 0, None)
    k.WaitForSingleObject(thread, 20000)
else:
    lib.voxbar_crash_guard_test($kind)
''';
        final result = await Process.run(python, ['-c', script, shim, record]);
        expect(
          result.exitCode,
          isNot(0),
          reason: 'the child should have crashed',
        );
        final text = File(record).readAsStringSync();
        expect(
          text,
          matches(RegExp(r'^(signal \d+ SIG\w+|exception 0x[0-9a-f]+)\n')),
        );
        expect(
          text,
          contains('doing recording: speech detection, echo canceller\n'),
        );
        expect(
          text,
          contains('doing asr: sherpa sensevoice-small.int8.onnx 4.2 s\n'),
        );
        expect(text, contains('stack\n'));
        expect(text, contains(p.basename(shim)));

        // The next launch reads it, logs it and keeps a copy.
        final diagnostics = DiagnosticsService(enableFileLogging: false);
        CrashReporter.attach(diagnostics);
        addTearDown(() => CrashReporter.detach(diagnostics));
        final taken = await CrashReporter.takeNativeCrash(dir.path);
        expect(taken, text.trim());
        expect(File(record).existsSync(), isFalse);
        expect(
          dir.listSync().where((f) => p.basename(f.path).startsWith('crash-')),
          hasLength(1),
        );
        expect(
          CrashReporter.crashActivity(taken!),
          'recording: speech detection, echo canceller; '
          'asr: sherpa sensevoice-small.int8.onnx 4.2 s',
        );
        expect(
          diagnostics.entries.any(
            (e) => e.message.contains('closed unexpectedly'),
          ),
          isTrue,
        );
        expect(await CrashReporter.takeNativeCrash(dir.path), isNull);
      },
      timeout: const Timeout(Duration(minutes: 1)),
    );
  }

  test('only the last five crash records are kept', () async {
    for (var i = 0; i < 7; i++) {
      File(p.join(dir.path, 'crash-2026-12-0${i}T00-00-00.txt'))
          .writeAsStringSync('old');
    }
    File(p.join(dir.path, 'native_crash.txt'))
        .writeAsStringSync('signal 11 SIGSEGV\n');
    await CrashReporter.takeNativeCrash(dir.path);
    expect(
      dir.listSync().where((f) => p.basename(f.path).startsWith('crash-')),
      hasLength(5),
    );
  });

  test('a stalled UI isolate is logged', () {
    final diagnostics = DiagnosticsService(enableFileLogging: false);
    CrashReporter.attach(diagnostics);
    addTearDown(() => CrashReporter.detach(diagnostics));
    final before = CrashReporter.stalls;
    CrashReporter.noteStall(3200);
    expect(CrashReporter.stalls, before + 1);
    expect(
      diagnostics.entries.last.formatLine(),
      allOf(contains('UI stalled'), contains('"ms":3200')),
    );
  });
}
