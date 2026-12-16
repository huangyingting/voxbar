import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:voxbar/data/local_database.dart';
import 'package:voxbar/models/domain_models.dart';
import 'package:voxbar/services/ai_router_service.dart';
import 'package:voxbar/services/audio_capture_service.dart';
import 'package:voxbar/services/diagnostics_service.dart';
import 'package:voxbar/services/live_transcription_service.dart';
import 'package:voxbar/services/native_ffi_engine_service.dart';
import 'package:voxbar/services/model_download_service.dart';
import 'package:voxbar/state/app_state.dart';
import 'package:voxbar/theme/voxbar_theme.dart';
import 'package:voxbar/ui/workspace/workspace_diagnostics_sheet.dart';

import '../support/temp_dir.dart';

Uint8List _makeSinePcm16Bytes({
  int sampleRate = 16000,
  double durationSec = 1.0,
  double freqHz = 440.0,
  double amplitude = 0.35,
}) {
  final n = (sampleRate * durationSec).round();
  final bd = ByteData(n * 2);
  for (var i = 0; i < n; i++) {
    final s = math.sin(2 * math.pi * freqHz * i / sampleRate) * amplitude;
    bd.setInt16(i * 2, (s * 32767).round().clamp(-32768, 32767), Endian.little);
  }
  return bd.buffer.asUint8List();
}

Widget _wrapTheme(Widget child) {
  return MaterialApp(
    theme: VoxbarTheme.build(Brightness.light),
    darkTheme: VoxbarTheme.build(Brightness.dark),
    themeMode: ThemeMode.light,
    home: Scaffold(body: child),
  );
}

Future<void> _deleteTempDirSafely(Directory dir) async {
  if (!await dir.exists()) return;
  for (var attempt = 0; attempt < 12; attempt++) {
    try {
      await deleteTempDir(dir);
      return;
    } on FileSystemException catch (e) {
      final isWindowsLock =
          Platform.isWindows &&
          (e.osError?.errorCode == 32 || e.osError?.errorCode == 5);
      if (attempt == 11) {
        if (isWindowsLock) {
          // Transient Windows sharing/AV lock on a system temp folder after
          // handles have been closed; avoid flaking CI teardown.
          return;
        }
        rethrow;
      }
      final delayMs = (attempt + 1) * 50;
      await Future<void>.delayed(
        Duration(milliseconds: delayMs > 300 ? 300 : delayMs),
      );
    }
  }
}

void main() {
  group('DiagnosticsService — rolling logs, redaction, WAV inspection', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('voxbar_diag_test_');
    });

    tearDown(() async {
      await _deleteTempDirSafely(tempDir);
    });

    test(
      'writes daily log file, redacts secrets, rotates on size limit',
      () async {
        final diag = DiagnosticsService(
          logDirectoryOverride: tempDir.path,
          maxLogFileBytes: 400,
          maxRotatedFiles: 2,
        );
        await diag.initialize();

        expect(diag.logDirectoryPath, tempDir.path);
        expect(diag.currentLogFilePath, isNotNull);

        diag.info(
          'stt',
          'Testing secret redaction',
          data: {
            'apiKey': 'sk-live-secret-12345',
            'authorization': 'Bearer top-secret-token',
            'model': 'whisper-base',
          },
        );
        // Write enough entries to trigger rotation.
        for (var i = 0; i < 12; i++) {
          diag.debug(
            'audio',
            'PCM frame burst #$i with padding payload text',
            data: {'seq': i, 'rms': 0.042},
          );
        }
        await diag.flush();

        final logFile = File(diag.currentLogFilePath!);
        expect(await logFile.exists(), isTrue);

        // Verify secret redaction in both memory entries and diagnostic report.
        final redactedEntry = diag.entries.firstWhere(
          (e) => e.message.contains('Testing secret redaction'),
        );
        final redactedLine = redactedEntry.formatLine();
        expect(redactedLine, isNot(contains('sk-live-secret-12345')));
        expect(redactedLine, isNot(contains('top-secret-token')));
        expect(redactedLine, contains('***'));
        expect(redactedLine, contains('whisper-base'));

        final report = diag.buildDiagnosticReport(maxRecentLogs: 50);
        expect(report, contains('VoxBar Diagnostic Report'));
        expect(report, isNot(contains('sk-live-secret-12345')));

        // Verify rotated backup file was created and capped by maxRotatedFiles.
        final rotated1 = File('${diag.currentLogFilePath!}.1');
        final rotated3 = File('${diag.currentLogFilePath!}.3');
        expect(await rotated1.exists(), isTrue);
        expect(await rotated3.exists(), isFalse);

        diag.dispose();
      },
    );

    test(
      'encodePcm16Wav & inspectWavFile distinguish audible audio from silence',
      () async {
        final silentPcm = Uint8List(16000 * 2);
        final silentWav = DiagnosticsService.encodePcm16Wav(silentPcm);
        final silentPath = p.join(tempDir.path, 'silent.wav');
        await File(silentPath).writeAsBytes(silentWav);

        final silentInfo = await DiagnosticsService.inspectWavFile(silentPath);
        expect(silentInfo.exists, isTrue);
        expect(silentInfo.sampleRate, 16000);
        expect(silentInfo.channels, 1);
        expect(silentInfo.bitsPerSample, 16);
        expect(silentInfo.durationSeconds, closeTo(1.0, 0.02));
        expect(silentInfo.hasAudibleSignal, isFalse);

        final tonePcm = _makeSinePcm16Bytes(durationSec: 1.5, amplitude: 0.4);
        final toneWav = DiagnosticsService.encodePcm16Wav(tonePcm);
        final tonePath = p.join(tempDir.path, 'tone.wav');
        await File(tonePath).writeAsBytes(toneWav);

        final toneInfo = await DiagnosticsService.inspectWavFile(tonePath);
        expect(toneInfo.exists, isTrue);
        expect(toneInfo.durationSeconds, closeTo(1.5, 0.02));
        expect(toneInfo.hasAudibleSignal, isTrue);
        expect(toneInfo.avgRms, greaterThan(0.15));
        expect(toneInfo.peakRms, greaterThan(0.2));

        final missingInfo = await DiagnosticsService.inspectWavFile(
          p.join(tempDir.path, 'missing.wav'),
        );
        expect(missingInfo.exists, isFalse);
        expect(missingInfo.hasAudibleSignal, isFalse);
      },
    );
  });

  group('LiveTranscriptionService — HTTP backoff & fast stop', () {
    test(
      'backs off an unreachable cloud STT endpoint and stops cleanly',
      () async {
        final diag = DiagnosticsService(enableFileLogging: false);
        final ffi = NativeFfiEngineService(diagnostics: diag);
        final audioCapture = AudioCaptureService(diagnostics: diag);
        var httpCalls = 0;
        final failingClient = MockClient((http.Request req) async {
          httpCalls++;
          throw const SocketException('Connection refused (simulated)');
        });
        final live = LiveTranscriptionService(
          audioCapture: audioCapture,
          httpClient: failingClient,
          ffiEngine: ffi,
          diagnostics: diag,
        );

        // A self-hosted STT server that refuses connections.
        final settings = WorkspaceSettings(
          sttBackendMode: 'custom',
          cloudSttEndpoint: 'http://127.0.0.1:9/v1/audio/transcriptions',
          activeAsrModelId: 'cohere-transcribe-2-nano-q5_k',
        );
        final pcm = _makeSinePcm16Bytes(durationSec: 1.0, amplitude: 0.3);
        final seg = VadSegment(
          channel: AudioChannel.mic,
          pcm16: pcm,
          sampleRate: 16000,
          startMs: 0,
          endMs: 1000,
          peakRms: 0.3,
          reason: VadTriggerReason.settled,
        );

        // First attempt hits connection refused and activates HTTP backoff.
        await live.transcribeSegment(
          segment: seg,
          settings: settings,
          providers: const [],
        );
        final callsAfterFirst = httpCalls;
        expect(callsAfterFirst, greaterThan(0));
        expect(diag.telemetry.localHttpBackoffSummary, isNotNull);

        // Second attempt should short-circuit immediately without making HTTP calls.
        final sw = Stopwatch()..start();
        await live.transcribeSegment(
          segment: seg,
          settings: settings,
          providers: const [],
        );
        sw.stop();
        expect(httpCalls, callsAfterFirst);
        expect(sw.elapsedMilliseconds, lessThan(200));

        // Resetting backoff clears the summary.
        live.resetHttpBackoff();
        expect(diag.telemetry.localHttpBackoffSummary, isNull);

        // Fast stop with flush + async release must not hang.
        final stopSw = Stopwatch()..start();
        await live.stop(flush: true, releaseModelsAsync: true);
        stopSw.stop();
        expect(stopSw.elapsedMilliseconds, lessThan(1500));

        diag.dispose();
      },
    );
  });

  group('AppState — local WAV retention, inspection, pruning & export', () {
    late Directory tempDir;
    late LocalDatabase db;
    late AppState state;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('voxbar_state_audio_');
      db = await LocalDatabase.open(
        customPath: p.join(tempDir.path, 'voxbar_test.db'),
        seedIfEmpty: true,
      );
      final diag = DiagnosticsService(logDirectoryOverride: tempDir.path);
      final ffi = NativeFfiEngineService(diagnostics: diag);
      final downloads = ModelDownloadService(
        customModelsDir: p.join(tempDir.path, 'models'),
      );
      state = AppState(
        db: db,
        aiRouter: AiRouterService(),
        audioCapture: AudioCaptureService(diagnostics: diag),
        modelDownloader: downloads,
        nativeFfi: ffi,
        diagnostics: diag,
      );
      await state.initialize();
      await state.diagnostics.initialize();
    });

    tearDown(() async {
      state.dispose();
      await state.diagnostics.flush();
      await db.close();
      await _deleteTempDirSafely(tempDir);
    });

    test('defaults keepAudioLocally=true, inspects WAV, prunes expired files, exports report', () async {
      expect(state.settings.keepAudioLocally, isTrue);
      expect(state.settings.audioRetentionDays, 0);

      await state.settingsController.updateSettings(
        state.settings.copyWith(audioRetentionDays: 14),
      );
      expect(state.settings.audioRetentionDays, 14);

      final recentWavPath = p.join(tempDir.path, 'recent.wav');
      final oldWavPath = p.join(tempDir.path, 'old.wav');
      final wavBytes = DiagnosticsService.encodePcm16Wav(
        _makeSinePcm16Bytes(durationSec: 1.0, amplitude: 0.35),
      );
      await File(recentWavPath).writeAsBytes(wavBytes);
      await File(oldWavPath).writeAsBytes(wavBytes);

      final recentSession = SessionRecord(
        id: 'sess_recent_wav',
        title: 'Recent Call',
        templateId: 'general',
        status: SessionStatus.completed,
        audioMode: AudioSourceMode.microphone,
        createdAt: DateTime.now().subtract(const Duration(days: 1)),
        durationSeconds: 30,
        audioFilePath: recentWavPath,
      );
      final expiredSession = SessionRecord(
        id: 'sess_old_wav',
        title: 'Old Call',
        templateId: 'general',
        status: SessionStatus.completed,
        audioMode: AudioSourceMode.microphone,
        createdAt: DateTime.now().subtract(const Duration(days: 30)),
        durationSeconds: 45,
        audioFilePath: oldWavPath,
      );

      await state.db.upsertSession(recentSession);
      await state.db.upsertSession(expiredSession);
      state.meetings.sessions = [
        recentSession,
        expiredSession,
        ...state.meetings.sessions,
      ];

      // Inspect recent session's WAV via AppState.
      final inspected = await state.recording.inspectSessionAudio(
        recentSession.id,
      );
      expect(inspected.exists, isTrue);
      expect(inspected.hasAudibleSignal, isTrue);
      expect(inspected.durationSeconds, closeTo(1.0, 0.05));

      // Prune expired WAV recordings (> 14 days old).
      final prunedCount = await state.recording.pruneExpiredSessionAudio();
      expect(prunedCount, 1);
      expect(await File(oldWavPath).exists(), isFalse);
      expect(await File(recentWavPath).exists(), isTrue);
      expect(
        state.meetings.getSessionById(expiredSession.id)?.audioFilePath,
        isNull,
      );
      expect(
        state.meetings.getSessionById(recentSession.id)?.audioFilePath,
        recentWavPath,
      );

      // Export diagnostic report to file.
      final reportPath = await state.system.exportDiagnosticReportToFile();
      expect(reportPath, isNotNull);
      expect(await File(reportPath!).exists(), isTrue);
      final reportContent = await File(reportPath).readAsString();
      expect(reportContent, contains('VoxBar Diagnostic Report'));
    });

    testWidgets(
      'WorkspaceDiagnosticsSheet and WorkspaceSessionAudioStrip render with zero overflow',
      (tester) async {
        late SessionRecord sess;
        await tester.runAsync(() async {
          final wavPath = p.join(tempDir.path, 'meeting_diag.wav');
          await File(wavPath).writeAsBytes(
            DiagnosticsService.encodePcm16Wav(
              _makeSinePcm16Bytes(durationSec: 2.0, amplitude: 0.35),
            ),
          );
          sess = SessionRecord(
            id: 'sess_ui_diag',
            title: 'Windows Debug Meeting',
            templateId: 'general',
            status: SessionStatus.completed,
            audioMode: AudioSourceMode.microphone,
            createdAt: DateTime.now(),
            durationSeconds: 120,
            audioFilePath: wavPath,
          );
          await state.db.upsertSession(sess);
          state.meetings.sessions = [sess, ...state.meetings.sessions];
        });
        state.diagnostics.info('audio', 'Sample capture log entry');
        state.diagnostics.warn('stt', 'Sample STT warning entry');

        // Test on desktop viewport (1280x800).
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          _wrapTheme(
            Column(
              children: [
                WorkspaceSessionAudioStrip(
                  state: state,
                  session: sess,
                  isZh: false,
                  onOpenDiagnostics: () {},
                ),
                Expanded(
                  child: WorkspaceDiagnosticsSheet(
                    state: state,
                    sessionId: sess.id,
                    initialTab: DiagnosticsTab.pipeline,
                  ),
                ),
              ],
            ),
          ),
        );
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 120)),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        // Switch to Audio WAV tab.
        await tester.tap(find.text('Audio WAV'));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 120)),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        expect(find.textContaining('Re-transcribe WAV'), findsOneWidget);

        // Switch to Logs tab.
        await tester.tap(find.textContaining('Logs ('));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        expect(find.textContaining('Sample capture log entry'), findsOneWidget);
        expect(tester.takeException(), isNull);

        // Unmount widgets and flush pending diagnostic file writes before
        // tearDown deletes tempDir (prevents Windows errno = 32 open-file locks).
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        await tester.runAsync(() => state.diagnostics.flush());
      },
    );

    test(
      'dispose prevents subsequent log writes from locking temp directory',
      () async {
        final diag = DiagnosticsService(
          enableFileLogging: true,
          logDirectoryOverride: tempDir.path,
        );
        await diag.initialize();
        diag.info('test', 'before dispose');
        await diag.flush();
        diag.dispose();
        // Writes queued before dispose may still land; measure after them.
        await diag.flush();

        final logFile = File(diag.currentLogFilePath!);
        final lengthAfterDispose = await logFile.length();
        diag.info('test', 'after dispose should be ignored');
        await diag.flush();
        expect(await logFile.length(), equals(lengthAfterDispose));
      },
    );
  });
}
