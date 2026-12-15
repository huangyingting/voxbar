import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:voxbar/data/local_database.dart';
import 'package:voxbar/services/ai_router_service.dart';
import 'package:voxbar/services/audio_capture_service.dart';
import 'package:voxbar/services/model_download_service.dart';
import 'package:voxbar/state/app_state.dart';

import '../support/temp_dir.dart';

/// The app lock locks after its idle time, and Settings › Privacy's one
/// backup restores everything on another install, encrypted or not.
void main() {
  late Directory dir;
  final opened = <(AppState, LocalDatabase)>[];

  Future<AppState> newApp(String name) async {
    final db = await LocalDatabase.open(
      customPath: p.join(dir.path, '$name.db'),
      seedIfEmpty: false,
    );
    final state = AppState(
      db: db,
      aiRouter: AiRouterService(),
      audioCapture: AudioCaptureService(),
      modelDownloader: ModelDownloadService(
        customModelsDir: p.join(dir.path, '$name-models'),
      ),
    );
    await state.initialize();
    opened.add((state, db));
    return state;
  }

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('voxbar_security_');
  });

  tearDown(() async {
    for (final (state, db) in opened) {
      state.dispose();
      await db.close();
    }
    opened.clear();
    await deleteTempDir(dir);
  });

  group('App lock', () {
    test('locks after the idle time, not before', () async {
      final app = await newApp('lock');
      final security = app.security;
      await security.enableVaultPassphrase(
        passphrase: 'correct horse',
        autoLockMinutes: 5,
      );
      final active = DateTime.now();
      security.recordUserActivity();

      security.checkAutoLock(now: active.add(const Duration(minutes: 4)));
      expect(security.isVaultLocked, isFalse);
      security.checkAutoLock(now: active.add(const Duration(minutes: 6)));
      expect(security.isVaultLocked, isTrue);

      expect(security.unlockVaultWithPassphrase('wrong horse'), isFalse);
      expect(security.isVaultLocked, isTrue);
      expect(security.unlockVaultWithPassphrase('correct horse'), isTrue);
      expect(security.isVaultLocked, isFalse);
    });

    test('never locks by itself when off or with no idle time', () async {
      final app = await newApp('nolock');
      final security = app.security;
      final later = DateTime.now().add(const Duration(days: 1));
      security.checkAutoLock(now: later);
      expect(security.isVaultLocked, isFalse);

      await security.enableVaultPassphrase(
        passphrase: '2468',
        autoLockMinutes: 0,
      );
      security.checkAutoLock(now: later);
      expect(security.isVaultLocked, isFalse);

      await security.disableVaultPassphrase();
      security.lockVaultNow();
      expect(security.isVaultLocked, isFalse);
    });
  });

  group('Backup and restore', () {
    for (final password in ['', 'backup secret']) {
      final kind = password.isEmpty ? 'a ZIP' : 'an encrypted .voxvault';
      test('$kind backup restores the notes on another install', () async {
        final source = await newApp('source');
        await source.recording.startNewMeetingNote(
          title: 'Quarterly planning',
          startRecording: false,
        );
        final backup = await source.security.backUp(password: password);
        expect(
          p.extension(backup.archivePath),
          password.isEmpty ? '.zip' : '.voxvault',
        );
        expect(File(backup.archivePath).existsSync(), isTrue);

        final target = await newApp('target');
        expect(
          target.meetings.sessions.map((s) => s.title),
          isNot(contains('Quarterly planning')),
        );
        await target.security.restoreBackup(
          backup.archivePath,
          password: password,
        );
        expect(
          target.meetings.sessions.map((s) => s.title),
          contains('Quarterly planning'),
        );
      });
    }

    test('an encrypted backup needs its password', () async {
      final source = await newApp('source');
      await source.recording.startNewMeetingNote(
        title: 'Board minutes',
        startRecording: false,
      );
      final backup = await source.security.backUp(password: 'right');
      final target = await newApp('target');
      await expectLater(
        target.security.restoreBackup(backup.archivePath, password: 'wrong'),
        throwsA(anything),
      );
      expect(
        target.meetings.sessions.map((s) => s.title),
        isNot(contains('Board minutes')),
      );
    });
  });
}
