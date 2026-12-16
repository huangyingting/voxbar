import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:voxbar/data/app_catalogs.dart';
import 'package:voxbar/data/local_database.dart';
import 'package:voxbar/models/domain_models.dart';
import 'package:voxbar/services/ai_router_service.dart';
import 'package:voxbar/services/audio_capture_service.dart';
import 'package:voxbar/services/model_download_service.dart';
import 'package:voxbar/state/app_state.dart';

import '../support/temp_dir.dart';

/// A cloud chat model that translates, proofreads and recaps.
class _FakeCloud {
  final requests = <String>[];

  /// Multi-line batches containing this text get one line too few back.
  String? dropLineWhen;

  http.Response _reply(String text) => http.Response(
    jsonEncode({
      'choices': [
        {
          'message': {'content': text},
        },
      ],
    }),
    200,
    headers: {'content-type': 'application/json; charset=utf-8'},
  );

  Future<http.Response> handle(http.Request request) async {
    if (request.headers['authorization'] != 'Bearer good-key') {
      return http.Response('{"error": "invalid key"}', 401);
    }
    final messages = (jsonDecode(request.body) as Map)['messages'] as List;
    final system = (messages.first as Map)['content'] as String;
    final user = (messages.last as Map)['content'] as String;
    requests.add(system);
    if (system.startsWith('Reply with OK')) return _reply('OK');
    if (system.contains('catch up')) {
      return _reply(
        '```json\n${jsonEncode({
          'summary': 'The team agreed to ship the beta next week.',
          'bullets': ['Beta ships next week', 'Docs need a review'],
          'for_you': 'Maya asked you to review the docs.',
        })}\n```',
      );
    }
    final lines = [
      for (final l in (jsonDecode(user) as Map)['lines'] as List) '$l',
    ];
    final language = RegExp(r'into (\w+)\.').firstMatch(system)?.group(1);
    var answer = [
      for (final l in lines)
        language != null
            ? '[$language] $l'
            : l
                  .replaceAll(RegExp(r'\b(um|uh),?\s*'), '')
                  .replaceFirstMapped(
                    RegExp('^[a-z]'),
                    (m) => m[0]!.toUpperCase(),
                  ),
    ];
    if (lines.length > 1 && lines.any((l) => l == dropLineWhen)) {
      answer = answer.sublist(1);
    }
    return _reply(jsonEncode({'lines': answer}));
  }
}

void main() {
  late Directory dir;
  late LocalDatabase db;
  late AppState state;
  late _FakeCloud cloud;

  final openAi = AppCatalogs.cloudLlmPresets.firstWhere(
    (p) => p.id == 'openai-byok',
  );

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('voxbar_cloud_ai_');
    db = await LocalDatabase.open(
      customPath: p.join(dir.path, 'cloud.db'),
      seedIfEmpty: false,
    );
    cloud = _FakeCloud();
    state = AppState(
      db: db,
      aiRouter: AiRouterService(httpClient: MockClient(cloud.handle)),
      audioCapture: AudioCaptureService(),
      modelDownloader: ModelDownloadService(
        customModelsDir: p.join(dir.path, 'models'),
      ),
    );
    await state.initialize();
    for (final (id, private) in [
      ('sess_open', false),
      ('sess_private', true),
    ]) {
      await db.upsertSession(
        SessionRecord(
          id: id,
          title: 'Launch sync',
          templateId: 'meeting',
          status: SessionStatus.completed,
          audioMode: AudioSourceMode.microphone,
          createdAt: DateTime.now(),
          durationSeconds: 30,
          privateAiOnly: private,
        ),
      );
      await db.batchUpsertTurns([
        for (final (i, text) in const [
          'um we ship the beta next week.',
          'The docs need a review.',
          'uh who owns the release notes?',
        ].indexed)
          TranscriptTurn(
            id: '${id}_$i',
            sessionId: id,
            speakerId: 'sp_you',
            speakerName: 'You',
            startSeconds: i * 10,
            endSeconds: i * 10 + 8,
            text: text,
          ),
      ]);
    }
    await state.meetings.load();
  });

  tearDown(() async {
    state.dispose();
    await db.close();
    await deleteTempDir(dir);
  });

  Future<void> connect() async {
    final provider = await state.settingsController.connectCloudAi(
      preset: openAi,
      apiKey: 'good-key',
    );
    expect(provider, isNotNull);
  }

  List<TranscriptTurn> turns(String id) => state.meetings.turnsForSession(id);

  test('Cloud AI stays off until a cloud model answers', () async {
    final settings = state.settingsController;
    // Not signed in to VoxBar Cloud and no key of your own.
    expect(settings.cloudAiBlock(), CloudAiBlock.signIn);

    final rejected = await settings.connectCloudAi(
      preset: openAi,
      apiKey: 'bad-key',
    );
    expect(rejected, isNull);
    expect(settings.cloudAiProvider, isNull);
    expect(settings.cloudAiBlock(), CloudAiBlock.signIn);

    await connect();
    expect(settings.cloudAiProvider?.id, 'openai-byok');
    expect(settings.settings.privateAiMode, isFalse);
    final open = state.meetings.getSessionById('sess_open');
    final private = state.meetings.getSessionById('sess_private');
    expect(settings.cloudAiBlock(open), isNull);
    expect(settings.cloudAiBlock(private), CloudAiBlock.privateNote);
    // The other AI features stay on VoxBar Cloud.
    expect(settings.settings.operationProviderMap['summary'], 'voxbar-cloud');

    await settings.setPrivateAiMode(true);
    expect(settings.cloudAiFor(open), isNull);
    expect(settings.cloudAiBlock(open), CloudAiBlock.privateMode);
  });

  test('translates a transcript and switches or hides the language', () async {
    await connect();
    final meetings = state.meetings;
    await meetings.translateTranscript('sess_open', 'Spanish');
    expect(turns('sess_open').map((t) => t.translatedText), [
      '[Spanish] um we ship the beta next week.',
      '[Spanish] The docs need a review.',
      '[Spanish] uh who owns the release notes?',
    ]);
    expect(meetings.getSessionById('sess_open')!.translationTarget, 'Spanish');
    expect(state.settings.translationLanguage, 'Spanish');

    await meetings.translateTranscript('sess_open', 'French');
    expect(
      turns('sess_open').every((t) => t.translatedText.startsWith('[French]')),
      isTrue,
    );

    // A new line of a translated note is translated too.
    final next = TranscriptTurn(
      id: 'sess_open_3',
      sessionId: 'sess_open',
      speakerId: 'sp_you',
      speakerName: 'You',
      startSeconds: 30,
      endSeconds: 34,
      text: 'Thanks everyone.',
    );
    await db.upsertTurn(next);
    meetings.turnsBySession['sess_open'] = [...turns('sess_open'), next];
    await meetings.translatePending('sess_open');
    expect(turns('sess_open').last.translatedText, '[French] Thanks everyone.');

    await meetings.clearSessionTranslations('sess_open');
    expect(turns('sess_open').every((t) => t.translatedText.isEmpty), isTrue);
    expect(meetings.getSessionById('sess_open')!.translationTarget, isEmpty);
    // Persisted, not just in memory.
    expect(
      (await db.listTurns('sess_open')).every((t) => t.translatedText.isEmpty),
      isTrue,
    );
  });

  test('a batch answered with the wrong line count is split up', () async {
    await connect();
    cloud.dropLineWhen = 'The docs need a review.';
    await state.meetings.translateTranscript('sess_open', 'German');
    expect(
      turns('sess_open').every((t) => t.translatedText.startsWith('[German]')),
      isTrue,
    );
  });

  test('a polished transcript is reviewed, applied and undone', () async {
    await connect();
    final meetings = state.meetings;
    final changed = await meetings.polishTranscript('sess_open');
    expect(changed, 2);
    final candidate = meetings
        .getSessionById('sess_open')!
        .enhancementCandidate;
    expect(candidate?.engineLabel, 'OpenAI');
    // Nothing changes until the user applies it.
    expect(turns('sess_open').first.text, 'um we ship the beta next week.');

    final before = await meetings.applyPolish('sess_open');
    expect(meetings.getSessionById('sess_open')!.enhancementCandidate, isNull);
    expect(turns('sess_open').map((t) => t.text), [
      'We ship the beta next week.',
      'The docs need a review.',
      'Who owns the release notes?',
    ]);
    expect(turns('sess_open').first.isEdited, isTrue);

    await meetings.restoreTranscriptRevision('sess_open', before!);
    expect(turns('sess_open').first.text, 'um we ship the beta next week.');
  });

  test('a private note is never sent to the cloud', () async {
    await connect();
    expect(await state.meetings.polishTranscript('sess_private'), 0);
    await state.meetings.translateTranscript('sess_private', 'Spanish');
    expect(
      turns('sess_private').every((t) => t.translatedText.isEmpty),
      isTrue,
    );
    expect(cloud.requests.where((r) => !r.startsWith('Reply')), isEmpty);
  });

  test('"Catch me up" recaps the live note', () async {
    await connect();
    final session = await state.recording.createSession(
      title: 'Standup',
      templateId: 'general',
      audioMode: AudioSourceMode.microphone,
      speakers: const [
        SessionSpeaker(id: 'sp_you', name: 'You', colorHex: '#D98A1C'),
      ],
      startImmediately: true,
    );
    expect(await state.recording.catchUp(), isNull); // nothing said yet

    final line = TranscriptTurn(
      id: 'live_0',
      sessionId: session.id,
      speakerId: 'sp_you',
      speakerName: 'You',
      startSeconds: 0,
      endSeconds: 6,
      text: 'Let us ship the beta next week.',
    );
    await db.upsertTurn(line);
    state.meetings.turnsBySession[session.id] = [line];

    final recap = await state.recording.catchUp();
    expect(recap!.summary, contains('beta'));
    expect(recap.bullets, hasLength(2));
    expect(recap.forYou, contains('review the docs'));
    expect(recap.providerName, 'OpenAI');
    expect(state.recording.liveCatchUp, same(recap));

    await state.recording.stopLiveSession();
    expect(state.recording.liveCatchUp, isNull);
  });

  test('a cloud model that stops answering surfaces an error', () async {
    await connect();
    await state.settingsController.upsertProvider(
      state.settingsController.cloudAiProvider!.copyWith(apiKey: 'expired'),
    );
    expect(
      () => state.meetings.polishTranscript('sess_open'),
      throwsA(isA<CloudAiException>()),
    );
  });
}
