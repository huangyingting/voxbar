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
import 'package:voxbar/services/op_trace.dart';
import 'package:voxbar/services/voxbar_cloud_api.dart';
import 'package:voxbar/state/app_state.dart';

import '../support/temp_dir.dart';

class _MemorySecrets implements CloudSecretStore {
  final values = <String, String>{};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async => values[key] = value;

  @override
  Future<void> delete(String key) async => values.remove(key);
}

/// Just enough of the VoxBar Cloud API (see `server/internal/api`).
class _FakeServer {
  String plan = 'free';
  String? refreshToken;
  int issued = 0;
  final chats = <Map<String, dynamic>>[];
  final paths = <String>[];
  final headers = <Map<String, String>>[];

  /// Problem reports received.
  final feedback = <Map<String, dynamic>>[];

  /// Answers `/v1/ai/chat` with this error code instead.
  String? chatError;

  static const _free = {'summary', 'ask', 'dictation', 'notes', 'knowledge'};

  bool _includes(String feature) => plan == 'pro' || _free.contains(feature);

  http.Response _json(Object body, [int status = 200]) => http.Response(
    jsonEncode(body),
    status,
    headers: {'content-type': 'application/json; charset=utf-8'},
  );

  http.Response _error(int status, String code) => _json({
    'error': {'code': code, 'message': code},
  }, status);

  http.Response _tokens() {
    issued++;
    refreshToken = 'refresh-$issued';
    return _json({
      'access_token': 'access-$issued',
      'refresh_token': refreshToken,
      'expires_in': 3600,
    });
  }

  bool _authorized(http.Request r) =>
      r.headers['Authorization'] == 'Bearer access-$issued';

  Future<http.Response> handle(http.Request r) async {
    paths.add('${r.method} ${r.url.path}');
    headers.add(r.headers);
    final body = r.body.isEmpty
        ? const <String, dynamic>{}
        : jsonDecode(r.body) as Map<String, dynamic>;
    switch ('${r.method} ${r.url.path}') {
      case 'POST /v1/auth/signup':
        return _tokens();
      case 'POST /v1/auth/login':
        return body['password'] == 'correct horse'
            ? _tokens()
            : _error(401, 'invalid_credentials');
      case 'POST /v1/auth/refresh':
        return body['refresh_token'] == refreshToken
            ? _tokens()
            : _error(401, 'unauthorized');
      case 'POST /v1/auth/logout':
        refreshToken = null;
        return http.Response('', 204);
      case 'GET /v1/account':
        if (!_authorized(r)) return _error(401, 'unauthorized');
        return _json({
          'id': 'acct_1',
          'email': 'ada@example.com',
          'plan': plan,
          'billing': true,
          'usage': {'tokens_used': 50000, 'tokens_limit': 200000},
          'features': [
            for (final f in const [
              'summary',
              'ask',
              'catch_up',
              'translate',
              'polish',
            ])
              {'name': f, 'included': _includes(f)},
          ],
        });
      case 'DELETE /v1/account':
        if (!_authorized(r)) return _error(401, 'unauthorized');
        refreshToken = null;
        return http.Response('', 204);
      case 'GET /v1/status':
        return _json({
          'notice': {
            'level': 'warning',
            'en': 'AI answers are slow right now.',
            'zh': 'AI 回答当前较慢。',
          },
          'min_app_version': '1.4.60',
        });
      case 'POST /v1/feedback':
        feedback.add({...body, 'signedIn': _authorized(r)});
        return _json({'id': '1a2b3c4d0000', 'reference': 'FB-1A2B3C4D'}, 201);
      case 'POST /v1/billing/checkout':
        if (!_authorized(r)) return _error(401, 'unauthorized');
        return _json({'url': 'https://checkout.stripe.com/c/pay/cs_test'});
      case 'POST /v1/ai/chat':
        if (!_authorized(r)) return _error(401, 'unauthorized');
        chats.add(body);
        final feature = body['feature'] as String;
        if (!_includes(feature)) return _error(403, 'upgrade_required');
        if (chatError != null) return _error(429, chatError!);
        final messages = body['messages'] as List;
        final user = (messages.last as Map)['content'] as String;
        final String text;
        if (feature == 'translate') {
          text = jsonEncode({
            'lines': [
              for (final l in (jsonDecode(user) as Map)['lines'] as List)
                '[es] $l',
            ],
          });
        } else {
          text = 'Cloud answer for $feature';
        }
        if (body['stream'] == true) {
          return http.Response(
            [
              for (final part in ['Cloud ', 'answer'])
                'data: ${jsonEncode({'delta': part})}\n\n',
              'data: ${jsonEncode({
                'done': true,
                'usage': {'input_tokens': 10, 'output_tokens': 2},
              })}\n\n',
            ].join(),
            200,
            headers: {'content-type': 'text/event-stream'},
          );
        }
        return _json({
          'text': text,
          'usage': {'input_tokens': 10, 'output_tokens': 5},
        });
    }
    return _error(404, 'not_found');
  }
}

void main() {
  late Directory dir;
  late LocalDatabase db;
  late _FakeServer server;
  late _MemorySecrets secrets;
  late List<Uri> opened;
  final states = <AppState>[];

  Future<AppState> newState() async {
    final client = MockClient(server.handle);
    final state = AppState(
      db: db,
      aiRouter: AiRouterService(httpClient: client),
      cloudApi: VoxbarCloudApi(client: client),
      cloudSecrets: secrets,
      audioCapture: AudioCaptureService(),
      modelDownloader: ModelDownloadService(
        customModelsDir: p.join(dir.path, 'models'),
      ),
    );
    states.add(state);
    await state.initialize();
    return state;
  }

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('voxbar_cloud_');
    db = await LocalDatabase.open(
      customPath: p.join(dir.path, 'cloud.db'),
      seedIfEmpty: false,
    );
    server = _FakeServer();
    secrets = _MemorySecrets();
    opened = [];
  });

  tearDown(() async {
    for (final s in states) {
      s.dispose();
    }
    states.clear();
    await db.close();
    await deleteTempDir(dir);
  });

  test('signing up unlocks the free features and keeps the session', () async {
    final state = await newState();
    final settings = state.settingsController;
    expect(state.cloud.signedIn, isFalse);
    expect(settings.cloudAiBlock(null, 'summary'), CloudAiBlock.signIn);
    expect(state.models.modelReadiness.llmReady, isFalse);

    await state.cloud.signIn('ada@example.com', 'correct horse', create: true);
    expect(state.cloud.signedIn, isTrue);
    expect(state.cloud.account?.plan, 'free');
    expect(state.cloud.account?.usage, closeTo(0.25, 1e-9));
    expect(secrets.values.values, ['refresh-1']);
    expect(settings.cloudAiBlock(null, 'summary'), isNull);
    expect(settings.cloudAiProviderFor('summary')?.id, 'voxbar-cloud');
    expect(state.models.modelReadiness.llmReady, isTrue);
    // Pro features ask for an upgrade.
    expect(settings.cloudAiBlock(null, 'translate'), CloudAiBlock.upgrade);

    // The next launch restores the session and rotates the refresh token.
    final next = await newState();
    expect(next.cloud.signedIn, isTrue);
    await next.cloud.refreshAccount();
    expect(next.cloud.account?.email, 'ada@example.com');
    expect(secrets.values.values, ['refresh-2']);
  });

  test('a wrong password reports the server code', () async {
    final state = await newState();
    await expectLater(
      state.cloud.signIn('ada@example.com', 'nope'),
      throwsA(
        isA<CloudApiException>().having(
          (e) => e.code,
          'code',
          'invalid_credentials',
        ),
      ),
    );
    expect(state.cloud.signedIn, isFalse);
    expect(secrets.values, isEmpty);
  });

  test('AI calls go to /v1/ai/chat with the feature and token', () async {
    final state = await newState();
    await state.cloud.signIn('ada@example.com', 'correct horse');
    server.plan = 'pro';
    await state.cloud.refreshAccount();
    final cloud = state.settingsController.cloudAiProviderFor('translate')!;
    expect(cloud.type, AiProviderType.voxbarCloud);

    final translated = await state.aiRouter.translateLines(
      provider: cloud,
      lines: const ['hola', 'adiós'],
      language: 'Spanish',
    );
    expect(translated, ['[es] hola', '[es] adiós']);
    expect(server.chats.single['feature'], 'translate');

    final streamed = await state.aiRouter
        .streamChatCompletion(
          provider: cloud,
          privateMode: false,
          trustedLocalHosts: const [],
          systemPrompt: 'Be brief.',
          userPrompt: 'Hi',
        )
        .join();
    expect(streamed, 'Cloud answer');
    expect(server.chats.last['feature'], 'ask');
    expect(server.chats.last['stream'], isTrue);
  });

  test('server refusals surface as CloudAiException codes', () async {
    final state = await newState();
    await state.cloud.signIn('ada@example.com', 'correct horse');
    final cloud = AppCatalogs.voxbarCloudProvider;

    // The plan does not include translation.
    await expectLater(
      state.aiRouter.translateLines(
        provider: cloud,
        lines: const ['hola'],
        language: 'Spanish',
      ),
      throwsA(
        isA<CloudAiException>().having(
          (e) => e.code,
          'code',
          'upgrade_required',
        ),
      ),
    );

    server
      ..plan = 'pro'
      ..chatError = 'quota_exceeded';
    await expectLater(
      state.aiRouter.translateLines(
        provider: cloud,
        lines: const ['hola'],
        language: 'Spanish',
      ),
      throwsA(
        isA<CloudAiException>().having((e) => e.code, 'code', 'quota_exceeded'),
      ),
    );
  });

  test('cloud requests are traced, and a failure on the server quotes '
      'its request', () async {
    OpTrace.reset();
    final state = await newState();
    await state.cloud.signIn('ada@example.com', 'correct horse');
    server.plan = 'pro';
    final cloud = AppCatalogs.voxbarCloudProvider;
    await state.aiRouter.translateLines(
      provider: cloud,
      lines: const ['hola'],
      language: 'Spanish',
    );
    final sent = server.headers.last;
    expect(sent['X-VoxBar-Client'], matches(RegExp(r'^voxbar/\S+ \(\w+')));
    expect(
      sent['traceparent'],
      matches(RegExp(r'^00-[0-9a-f]{32}-[0-9a-f]{16}-01$')),
    );
    expect(sent['X-Request-ID'], matches(RegExp(r'^[0-9a-f]{16}$')));

    server.chatError = 'upstream_error';
    final failure = await state.aiRouter
        .translateLines(
          provider: cloud,
          lines: const ['hola'],
          language: 'Spanish',
        )
        .then<CloudAiException?>(
          (_) => null,
          onError: (Object e) => e as CloudAiException,
        );
    final ref = server.headers.last['X-Request-ID']!;
    expect(failure!.ref, ref);
    expect(failure.userMessage, contains('(ref ${ref.substring(0, 8)})'));
    final span = OpTrace.recent.lastWhere((s) => s.area == 'cloud-ai');
    expect(span.failed, isTrue);
    expect(span.error, 'upstream_error');
    expect(span.requestId, ref);

    // What the user can act on doesn't need a reference.
    server.chatError = 'quota_exceeded';
    final quota = await state.aiRouter
        .translateLines(
          provider: cloud,
          lines: const ['hola'],
          language: 'Spanish',
        )
        .then<CloudAiException?>(
          (_) => null,
          onError: (Object e) => e as CloudAiException,
        );
    expect(quota!.userMessage, isNot(contains('ref')));
  });

  test('a problem report goes to VoxBar Cloud with the support report, '
      'which holds no content, emails or keys', () async {
    final state = await newState();
    await state.settingsController.upsertProvider(
      const AiProviderProfile(
        id: 'my-openai',
        name: 'My OpenAI',
        type: AiProviderType.openAiCompatible,
        baseUrl: 'https://api.openai.com/v1',
        modelId: 'gpt-x',
        apiKey: 'sk-secret-key-1234567890abcdef',
      ),
    );
    await state.recording.createSession(
      title: 'Acquisition of Northwind',
      templateId: AppCatalogs.adaptiveFormatId,
      audioMode: AudioSourceMode.microphone,
      speakers: const [],
      startImmediately: false,
    );

    // Signed out: an email for a reply.
    final ref = await state.system.sendProblemReport(
      message: 'The transcript stopped.',
      contact: 'reply@example.com',
    );
    expect(ref, 'FB-1A2B3C4D');
    final sent = server.feedback.single;
    expect(sent['message'], 'The transcript stopped.');
    expect(sent['contact'], 'reply@example.com');
    expect(sent['signedIn'], isFalse);
    final report = sent['report'] as String;
    for (final part in [
      'App: voxbar/',
      'Device: ',
      'Speech: ',
      'Installed models: ',
      '=== VoxBar Diagnostic Report ===',
    ]) {
      expect(report, contains(part));
    }
    expect(report, isNot(contains('Northwind')));
    expect(report, isNot(contains('sk-secret-key')));
    expect(server.headers.last['X-VoxBar-Client'], startsWith('voxbar/'));

    // Signed in: with the account, without the report when not wanted.
    await state.cloud.signIn('ada@example.com', 'correct horse');
    await state.system.sendProblemReport(
      message: 'Summary failed (ref 3f9a1c2b)',
      includeReport: false,
    );
    expect(server.feedback.last['signedIn'], isTrue);
    expect(server.feedback.last['report'], '');
    expect(
      state.system.buildSupportReport(),
      isNot(contains('ada@example.com')),
    );
  });

  test('the operators\' notice is shown until closed; a refusal for an '
      'old app asks for an update', () async {
    final state = await newState();
    await state.cloud.refreshStatus();
    expect(state.cloud.notice(zh: false), 'AI answers are slow right now.');
    expect(state.cloud.notice(zh: true), 'AI 回答当前较慢。');
    expect(state.cloud.noticeIsWarning, isTrue);
    state.cloud.dismissNotice(zh: false);
    expect(state.cloud.notice(zh: false), isEmpty);

    // Development builds have no version to compare; a refusal still tells.
    expect(state.cloud.appUpdateRequired, isFalse);
    await state.cloud.signIn('ada@example.com', 'correct horse');
    server
      ..plan = 'pro'
      ..chatError = 'app_update_required';
    final error = await state.aiRouter
        .translateLines(
          provider: AppCatalogs.voxbarCloudProvider,
          lines: const ['hola'],
          language: 'Spanish',
        )
        .then<CloudAiException?>(
          (_) => null,
          onError: (Object e) => e as CloudAiException,
        );
    expect(error!.userMessage, 'Update VoxBar to keep using VoxBar Cloud.');
    expect(state.cloud.appUpdateRequired, isTrue);
  });

  test(
    'upgrade opens Stripe Checkout; sign out and delete clear the session',
    () async {
      final state = await newState();
      // Tests cannot open a browser: record the page instead.
      final controller = CloudController(
        api: VoxbarCloudApi(client: MockClient(server.handle)),
        secrets: secrets,
        settingsController: state.settingsController,
        openUrl: (url) async {
          opened.add(url);
          return true;
        },
      );
      addTearDown(controller.dispose);
      await controller.signIn('ada@example.com', 'correct horse');
      await controller.upgrade();
      expect(opened.single.host, 'checkout.stripe.com');

      await controller.signOut();
      expect(controller.signedIn, isFalse);
      expect(secrets.values, isEmpty);
      await Future<void>.delayed(Duration.zero);
      expect(server.paths, contains('POST /v1/auth/logout'));

      await controller.signIn('ada@example.com', 'correct horse');
      await controller.deleteAccount();
      expect(controller.signedIn, isFalse);
      expect(server.paths, contains('DELETE /v1/account'));
    },
  );

  test('a revoked refresh token signs out', () async {
    final state = await newState();
    await state.cloud.signIn('ada@example.com', 'correct horse');
    // Another device signed out everywhere; this launch cannot refresh.
    server.refreshToken = 'elsewhere';
    final next = await newState();
    await next.cloud.refreshAccount();
    expect(next.cloud.signedIn, isFalse);
    expect(secrets.values, isEmpty);
  });

  test('Private AI mode keeps VoxBar Cloud off', () async {
    final state = await newState();
    await state.cloud.signIn('ada@example.com', 'correct horse');
    await state.settingsController.setPrivateAiMode(true);
    expect(
      state.settingsController.cloudAiBlock(null, 'summary'),
      CloudAiBlock.privateMode,
    );
    final answer = await state.aiRouter.answerGroundedQuestion(
      question: 'What did we decide?',
      sessions: const [],
      turnsBySession: const {},
      documents: const [],
      notes: const [],
      cards: const [],
      settings: state.settings,
      providers: state.providers,
    );
    expect(answer.usedRemoteEndpoint, isFalse);
    expect(server.chats, isEmpty);
  });
}
