import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../models/domain_models.dart';
import '../../services/ai_router_service.dart';
import '../../services/audio_capture_service.dart';
import '../../services/audio_playback_service.dart';
import '../../services/audio_transcode_service.dart';
import '../../services/diagnostics_service.dart';
import '../../services/glossary_service.dart';
import '../../services/live_transcription_service.dart';
import '../../services/meeting_detector_service.dart';
import '../../services/wav_waveform_service.dart';
import '../app_state.dart';
import '../../l10n/ui_text.dart';

class RecordingController extends WorkspaceDomain {
  RecordingController(super.app);

  StreamSubscription<PlaybackStateSnapshot>? _playbackSub;

  @override
  Future<void> load() async {
    recoverableSessions = await db.listRecoverableSessions();
  }

  /// Subscribes to the transcription pipeline, audio playback, and the
  /// desktop meeting detector.
  @override
  void start() {
    if (audioDevices.isEmpty) {
      audioDevices = const [
        AudioDeviceInfo(
          id: 'default_mic',
          name: 'Default Microphone',
          kind: 'mic',
          isDefault: true,
        ),
        AudioDeviceInfo(
          id: 'default_system',
          name: 'System Audio Loopback',
          kind: 'system',
          isDefault: true,
        ),
      ];
    }
    _bindLiveTranscriptionStreams();
    _playbackSub?.cancel();
    _playbackSub = audioPlayback.stateStream.listen((st) {
      final previous = playbackState;
      playbackState = st;
      if (!isDisposed) live.playback.value = st;
      // Position ticks (10 Hz) only reach the playback notifier; listeners
      // rebuild just on play/pause/track/duration/error transitions.
      if (previous.isPlaying != st.isPlaying ||
          previous.audioPath != st.audioPath ||
          previous.durationMs != st.durationMs ||
          previous.speed != st.speed ||
          previous.errorMessage != st.errorMessage) {
        notifyListeners();
      }
    });
  }

  @override
  void dispose() {
    _liveTimer?.cancel();
    _meetingDetectorTimer?.cancel();
    _turnSub?.cancel();
    _partialSub?.cancel();
    _inactivitySub?.cancel();
    _levelSub?.cancel();
    _playbackSub?.cancel();
    super.dispose();
  }

  bool _liveTickInFlight = false;

  bool _stoppingLiveSession = false;

  String? activeLiveSessionId;

  PlaybackStateSnapshot playbackState = const PlaybackStateSnapshot();

  MicSelfTestResult? lastMicSelfTest;

  List<RecoverableSessionCheckpoint> recoverableSessions = [];

  DateTime? _lastRecoveryCheckpointAt;

  Timer? _liveTimer;

  StreamSubscription<TranscriptTurn>? _turnSub;

  StreamSubscription<LivePartialTranscript>? _partialSub;

  StreamSubscription<InactivityAlert>? _inactivitySub;

  StreamSubscription<AudioChannelLevels>? _levelSub;

  bool _meetingPollInFlight = false;

  List<AudioDeviceInfo> audioDevices = [];

  LiveCatchUpResult? liveCatchUpResult;

  bool isGeneratingLiveCatchUp = false;

  List<LiveCoachCue> liveCoachCues = [];

  bool isGeneratingLiveCoach = false;

  final Map<String, WavWaveformData> _waveformCache = {};

  List<BatchImportItem> batchImportQueue = [];

  bool isBatchImporting = false;

  bool _cancelBatchImportRequested = false;

  DetectedMeetingApp? detectedMeetingApp;

  final Set<String> _dismissedMeetingAppIds = {};

  Timer? _meetingDetectorTimer;

  static const _demoLiveScript = <(String, String)>[
    (
      'Maya Chen',
      'WASAPI loopback capture is now writing 16-bit WAV files cleanly alongside the microphone channel on Windows.',
    ),
    (
      'Alex',
      'Let us confirm that Private AI Mode blocks any non-loopback endpoint by default before we ship the beta.',
    ),
    (
      'Daniel Brooks',
      'Agreed — we decided every session defaults to Private AI Mode and stays on local Qwen3.5 4B or Ollama unless explicitly switched.',
    ),
    (
      'Maya Chen',
      'Action item for me: I will benchmark memory usage on 8 GB Android and iOS devices with Qwen3.5 2B by Friday.',
    ),
    (
      'Daniel Brooks',
      'Open question: should we also support automatic speaker rename propagation across recurring weekly series?',
    ),
  ];

  int _demoScriptCursor = 0;

  void _bindLiveTranscriptionStreams() {
    _turnSub?.cancel();
    _partialSub?.cancel();
    _inactivitySub?.cancel();
    _levelSub?.cancel();

    _levelSub = audioCapture.channelLevels.listen((lvl) {
      live.micLevel = lvl.micRms;
      live.systemLevel = lvl.systemRms;
      live.audioLevel = max(lvl.micRms, lvl.systemRms);
      if (!isDisposed) {
        live.levels.value = lvl;
      }
    });

    _partialSub = liveTranscription.partialTranscripts.listen((partial) {
      live.partialText = partial.isActive ? partial.text : '';
      live.partialSpeaker = partial.isActive ? partial.speakerLabel : '';
      live.partialIsInterim = partial.isActive && partial.isInterimResult;
      if (!isDisposed) {
        live.partial.value = partial.isActive ? partial : null;
      }
    });

    _turnSub = liveTranscription.finalTurns.listen((turn) async {
      await _ingestLivePipelineTurn(turn);
    });

    _inactivitySub = liveTranscription.inactivityAlerts.listen((alert) {
      live.lastInactivityAlert = alert;
      if (alert.shouldAutoStop && activeLiveSessionId != null) {
        message(
          txf('Session auto-stopped after {0}s of silence.', [
            alert.silentSeconds,
          ]),
        );
        stopLiveSession();
      } else if (alert.shouldAutoPause &&
          activeLiveSession?.status == SessionStatus.recording) {
        message(
          txf('Silence detected ({0}s) — session auto-paused.', [
            alert.silentSeconds,
          ]),
        );
        pauseOrResumeLiveSession();
      } else {
        notifyListeners();
      }
    });
  }

  Future<void> _ingestLivePipelineTurn(TranscriptTurn turn) async {
    final session = meetings.getSessionById(turn.sessionId);
    if (session == null) return;
    await db.upsertTurn(turn);
    final list = List<TranscriptTurn>.from(
      meetings.turnsForSession(session.id),
    );
    list.add(turn);
    meetings.turnsBySession[session.id] = list;

    // Ensure speaker exists & update talk time
    final dur = max(1, turn.endSeconds - turn.startSeconds);
    var speakers = List<SessionSpeaker>.from(session.speakers);
    final idx = speakers.indexWhere(
      (s) => s.id == turn.speakerId || s.name == turn.speakerName,
    );
    if (idx >= 0) {
      speakers[idx] = speakers[idx].copyWith(
        talkSeconds: speakers[idx].talkSeconds + dur,
      );
    } else {
      speakers.add(
        SessionSpeaker(
          id: turn.speakerId,
          name: turn.speakerName,
          colorHex: turn.channel == 'mic' ? '#D98A1C' : '#2563EB',
          talkSeconds: dur,
        ),
      );
    }
    final beat = aiRouter.generateTimelineBeat(
      recentTurns: list,
      offsetSeconds: turn.startSeconds,
    );
    await meetings.replaceSession(
      session.copyWith(
        durationSeconds: max(session.durationSeconds, turn.endSeconds),
        speakers: speakers,
        timeline: [...session.timeline, beat],
      ),
    );

    for (final card in knowledge.knowledgeCards.where(
      (c) => c.matchesText(turn.text),
    )) {
      if (!live.mentionedCards.any((e) => e.id == card.id)) {
        live.mentionedCards = [card, ...live.mentionedCards];
      }
    }
    unawaited(
      _saveRecoveryCheckpointForSession(
        meetings.getSessionById(session.id) ?? session,
      ),
    );
    notifyListeners();
  }

  String get liveTranscriptionBackend => liveTranscription.activeBackendLabel;

  SessionRecord? get activeLiveSession =>
      meetings.getSessionById(activeLiveSessionId);

  Future<void> refreshAudioDevices() async {
    audioDevices = await audioCapture.listDevices();
    notifyListeners();
  }

  void dismissInactivityAlert() {
    live.lastInactivityAlert = null;
    notifyListeners();
  }

  Future<SessionRecord> createSession({
    required String title,
    required String templateId,
    required AudioSourceMode audioMode,
    required List<SessionSpeaker> speakers,
    String? projectId,
    String seriesName = '',
    bool privateAiOnly = true,
    bool startImmediately = true,
    String prepNotes = '',
    DateTime? scheduledFor,
  }) async {
    final now = DateTime.now();
    final session = SessionRecord(
      id: 'sess_${uuid.v4().substring(0, 8)}',
      title: title.trim().isEmpty ? 'Untitled Session' : title.trim(),
      templateId: templateId,
      status: startImmediately
          ? SessionStatus.recording
          : SessionStatus.scheduled,
      audioMode: audioMode,
      createdAt: now,
      scheduledFor: startImmediately
          ? null
          : (scheduledFor ?? now.add(const Duration(hours: 2))),
      projectId: projectId,
      seriesName: seriesName,
      privateAiOnly: privateAiOnly,
      speakers: speakers.isEmpty
          ? [
              SessionSpeaker(
                id: 'sp1',
                name: settings.userName,
                colorHex: '#D98A1C',
                role: 'Host',
              ),
              const SessionSpeaker(
                id: 'sp2',
                name: 'Guest',
                colorHex: '#2563EB',
                role: 'Participant',
              ),
            ]
          : speakers,
      prepNotes: prepNotes,
      timeline: startImmediately
          ? [
              TimelineBeat(
                id: 'tb_0',
                offsetSeconds: 0,
                text: 'Session started (${audioMode.label}).',
              ),
            ]
          : const [],
    );

    await db.upsertSession(session);
    meetings.sessions = [session, ...meetings.sessions];
    meetings.turnsBySession[session.id] = [];

    if (startImmediately) {
      await _beginLiveCapture(session);
    } else {
      meetings.activePrepSessionId = session.id;
      meetings.selectedSessionId = null;
      app.currentSection = AppSection.sessions;
      notifyListeners();
    }
    return session;
  }

  Future<void> startRecordingFromPrep(String sessionId) async {
    final existing = meetings.getSessionById(sessionId);
    if (existing == null) return;
    final updated = existing.copyWith(
      status: SessionStatus.recording,
      timeline: [
        ...existing.timeline,
        TimelineBeat(
          id: 'tb_start_${existing.durationSeconds}',
          offsetSeconds: existing.durationSeconds,
          text: 'Recording started from session prep.',
        ),
      ],
    );
    await meetings.replaceSession(updated);
    await _beginLiveCapture(updated);
  }

  Future<void> _beginLiveCapture(SessionRecord session) async {
    if (activeLiveSessionId != null && activeLiveSessionId != session.id) {
      await stopLiveSession();
    }

    live.isMicMuted = false;
    live.micStreamEnabled = session.audioMode != AudioSourceMode.systemAudio;
    live.systemStreamEnabled = session.audioMode != AudioSourceMode.microphone;
    live.lastInactivityAlert = null;
    live.partialText = '';
    live.partialSpeaker = '';
    live.partialIsInterim = false;
    live.partial.value = null;
    live.levels.value = const AudioLevelsSnapshot(mic: 0.04, system: 0.04);

    diagnostics.resetSessionTelemetry(
      keepAudioLocally: settings.keepAudioLocally,
      vadSpeechThreshold: settings.vadSpeechThreshold,
      activeAsrModelId: settings.activeAsrModelId,
      sttBackendMode: settings.sttBackendMode,
    );
    diagnostics.info(
      'session',
      'Starting liveSession capture',
      data: {
        'sessionId': session.id,
        'audioMode': session.audioMode.name,
        'micEnabled': live.micStreamEnabled,
        'systemEnabled': live.systemStreamEnabled,
        'keepAudioLocally': settings.keepAudioLocally,
        'activeAsrModelId': settings.activeAsrModelId,
        'sttBackendMode': settings.sttBackendMode,
      },
    );

    final handle = await audioCapture.startCapture(
      sessionId: session.id,
      mode: session.audioMode,
      micEnabled: live.micStreamEnabled,
      systemEnabled: live.systemStreamEnabled,
      micDeviceId: settings.selectedMicDeviceId,
      keepAudioLocally: settings.keepAudioLocally,
    );
    live.audioEngine = handle.engine;
    activeLiveSessionId = session.id;
    meetings.activePrepSessionId = null;
    meetings.selectedSessionId = null;
    app.currentSection = AppSection.sessions;
    shell.compactBarVisible = settings.compactBarAutoShow;
    live.mentionedCards = [];

    liveTranscription.start(
      sessionId: session.id,
      settings: settings,
      providers: providers,
      language: session.language.isNotEmpty
          ? session.language
          : settings.transcriptionLanguage,
      sessionPrivateOnly: session.privateAiOnly,
      translator:
          settings.liveTranslationEnabled &&
              settings.translationTargetLanguage.isNotEmpty
          ? (text, lang) => aiRouter.translateText(
              text: text,
              targetLanguage: lang,
              settings: settings,
              providers: providers,
            )
          : null,
    );

    final withAudio = session.copyWith(audioFilePath: handle.filePath);
    await meetings.replaceSession(withAudio);
    unawaited(_saveRecoveryCheckpointForSession(withAudio));
    unawaited(nativePlatform.setKeepAwake(true));
    unawaited(
      nativePlatform.startBackgroundRecordingService(
        sessionTitle: session.title,
        includeSystemAudio: live.systemStreamEnabled,
      ),
    );
    if (system.trayConfigured) {
      unawaited(
        nativePlatform.configureSystemTray(
          enabled: true,
          tooltip: 'VoxBar — Recording ${session.title}',
          isRecording: true,
        ),
      );
    }

    live.elapsedSeconds.value = session.durationSeconds;
    _liveTimer?.cancel();
    _liveTickInFlight = false;
    _liveTimer = Timer.periodic(const Duration(seconds: 1), (_) async {
      if (isDisposed || _liveTickInFlight || _stoppingLiveSession) return;
      final liveSession = activeLiveSession;
      if (liveSession == null ||
          liveSession.status != SessionStatus.recording) {
        return;
      }
      _liveTickInFlight = true;
      try {
        final level = await audioCapture.readAudioLevel();
        if (isDisposed || _stoppingLiveSession) return;
        final current = activeLiveSession;
        if (current == null || current.status != SessionStatus.recording) {
          return;
        }
        live.audioLevel = max(level, max(live.micLevel, live.systemLevel));
        final nextWaveform = [...current.waveform, live.audioLevel];
        final trimmedWave = nextWaveform.length > 64
            ? nextWaveform.sublist(nextWaveform.length - 64)
            : nextWaveform;
        final updated = current.copyWith(
          durationSeconds: current.durationSeconds + 1,
          waveform: trimmedWave,
        );
        meetings.updateSessionInMemory(updated);
        live.elapsedSeconds.value = updated.durationSeconds;
        final now = DateTime.now();
        if (_lastRecoveryCheckpointAt == null ||
            now.difference(_lastRecoveryCheckpointAt!).inSeconds >= 15) {
          _lastRecoveryCheckpointAt = now;
          unawaited(_saveRecoveryCheckpointForSession(updated));
          // Refresh list durations occasionally; the clock itself is scoped.
          notifyListeners();
        }
      } catch (_) {
        // Keep timer resilient if an audio meter probe transiently fails.
      } finally {
        _liveTickInFlight = false;
      }
    });
    notifyListeners();
  }

  Future<void> toggleMicMute() async {
    live.isMicMuted = !live.isMicMuted;
    await audioCapture.setMicMuted(live.isMicMuted);
    notifyListeners();
  }

  Future<void> setCaptureStreamEnabled({bool? mic, bool? system}) async {
    if (mic != null) {
      live.micStreamEnabled = mic;
      await audioCapture.setCaptureStreamEnabled('mic', mic);
    }
    if (system != null) {
      live.systemStreamEnabled = system;
      await audioCapture.setCaptureStreamEnabled('system', system);
    }
    notifyListeners();
  }

  Future<void> pauseOrResumeLiveSession() async {
    final liveSession = activeLiveSession;
    if (liveSession == null) return;
    if (liveSession.status == SessionStatus.recording) {
      await audioCapture.pauseCapture();
      await liveTranscription.pause();
      live.audioLevel = 0.0;
      live.micLevel = 0.0;
      live.systemLevel = 0.0;
      live.partialText = '';
      live.partialSpeaker = '';
      live.partialIsInterim = false;
      live.partial.value = null;
      live.levels.value = const AudioLevelsSnapshot(mic: 0.04, system: 0.04);
      await meetings.replaceSession(
        liveSession.copyWith(status: SessionStatus.paused),
      );
    } else if (liveSession.status == SessionStatus.paused) {
      await audioCapture.resumeCapture();
      liveTranscription.resume();
      await meetings.replaceSession(
        liveSession.copyWith(status: SessionStatus.recording),
      );
    }
  }

  Future<void> addSessionMarker(
    String sessionId, {
    required String label,
    String kind = 'highlight',
  }) async {
    final s = meetings.getSessionById(sessionId);
    if (s == null || label.trim().isEmpty) return;
    final marker = SessionMarker(
      id: 'mk_${uuid.v4().substring(0, 8)}',
      offsetSeconds: s.durationSeconds,
      label: label.trim(),
      kind: kind,
    );
    await meetings.replaceSession(s.copyWith(markers: [...s.markers, marker]));
  }

  /// Imports a WAV file (path or raw bytes) into a new or existing session via
  /// the TalkBar-style VAD + STT pipeline.
  Future<SessionRecord?> importAudioWavBytes({
    required Uint8List wavBytes,
    required String fileName,
    String? existingSessionId,
    String? title,
  }) async {
    isBusy = true;
    notifyListeners();
    try {
      SessionRecord target;
      if (existingSessionId != null &&
          meetings.getSessionById(existingSessionId) != null) {
        target = meetings.getSessionById(existingSessionId)!;
      } else {
        target = SessionRecord(
          id: 'sess_${uuid.v4().substring(0, 8)}',
          title: (title?.trim().isNotEmpty == true)
              ? title!.trim()
              : fileName.replaceAll(
                  RegExp(r'\.wav$', caseSensitive: false),
                  '',
                ),
          templateId: 'general',
          status: SessionStatus.completed,
          audioMode: AudioSourceMode.uploadedFile,
          createdAt: DateTime.now(),
          privateAiOnly: settings.privateAiMode,
          speakers: [
            SessionSpeaker(
              id: 'sp_imported',
              name: 'Speaker 1',
              colorHex: '#2563EB',
            ),
          ],
        );
        await db.upsertSession(target);
        meetings.sessions = [target, ...meetings.sessions];
        meetings.turnsBySession[target.id] = [];
      }

      final importedTurns = await liveTranscription.importWavBytes(
        wavBytes: wavBytes,
        sessionId: target.id,
        settings: settings,
        providers: providers,
        sessionPrivateOnly: target.privateAiOnly,
      );
      final merged = [...meetings.turnsForSession(target.id), ...importedTurns];
      for (final t in importedTurns) {
        await db.upsertTurn(t);
      }
      meetings.turnsBySession[target.id] = merged;

      final totalDuration = importedTurns.isEmpty
          ? target.durationSeconds
          : importedTurns.map((t) => t.endSeconds).reduce(max);
      await meetings.replaceSession(
        target.copyWith(
          durationSeconds: max(target.durationSeconds, totalDuration),
          status: SessionStatus.completed,
        ),
      );
      await meetings.regenerateSessionSummary(target.id);
      meetings.selectedSessionId = target.id;
      app.currentSection = AppSection.sessions;
      message(
        txf('Imported {0} speech segment(s) from {1}.', [
          importedTurns.length,
          fileName,
        ]),
      );
      return meetings.getSessionById(target.id);
    } catch (e) {
      message(txf('WAV import failed: {0}', [e]));
      return null;
    } finally {
      isBusy = false;
      notifyListeners();
    }
  }

  Future<void> appendLiveTurn({
    required String speakerId,
    required String text,
  }) async {
    final liveSession = activeLiveSession;
    if (liveSession == null || text.trim().isEmpty) return;

    final speaker = liveSession.speakers.firstWhere(
      (s) => s.id == speakerId,
      orElse: () => liveSession.speakers.first,
    );
    final existingTurns = List<TranscriptTurn>.from(
      meetings.turnsForSession(liveSession.id),
    );
    final start = liveSession.durationSeconds;
    final correctedText = GlossaryService.applyReplacements(
      text.trim(),
      settings.glossaryReplacements,
    );
    final turnDuration = max(
      4,
      min(25, correctedText.split(' ').length ~/ 2 + 2),
    );
    final turn = TranscriptTurn(
      id: 'turn_${uuid.v4().substring(0, 8)}',
      sessionId: liveSession.id,
      speakerId: speaker.id,
      speakerName: speaker.name,
      startSeconds: start,
      endSeconds: start + turnDuration,
      text: correctedText,
    );
    await db.upsertTurn(turn);
    existingTurns.add(turn);
    meetings.turnsBySession[liveSession.id] = existingTurns;

    // Trigger asynchronous liveSession bilingual subtitle translation when enabled.
    if (settings.liveTranslationEnabled &&
        settings.liveTranslationTarget.trim().isNotEmpty) {
      unawaited(translateLiveTurnInBackground(liveSession.id, turn.id));
    }

    // Update speaker talk time & rolling timeline beat.
    final updatedSpeakers = [
      for (final sp in liveSession.speakers)
        sp.id == speaker.id
            ? sp.copyWith(talkSeconds: sp.talkSeconds + turnDuration)
            : sp,
    ];
    final beat = aiRouter.generateTimelineBeat(
      recentTurns: existingTurns,
      offsetSeconds: start,
    );
    final updatedSession = liveSession.copyWith(
      durationSeconds: max(liveSession.durationSeconds, start + turnDuration),
      speakers: updatedSpeakers,
      timeline: [...liveSession.timeline, beat],
    );
    await meetings.replaceSession(updatedSession);

    // Surface matching knowledge cards in real time.
    final matched = knowledge.knowledgeCards.where(
      (c) => c.matchesText(turn.text),
    );
    for (final card in matched) {
      if (!live.mentionedCards.any((e) => e.id == card.id)) {
        live.mentionedCards = [card, ...live.mentionedCards];
      }
    }
    notifyListeners();
  }

  Future<void> simulateNextDemoTurn() async {
    final liveSession = activeLiveSession;
    if (liveSession == null) return;
    final entry = _demoLiveScript[_demoScriptCursor % _demoLiveScript.length];
    _demoScriptCursor++;
    final speaker = liveSession.speakers.firstWhere(
      (s) => s.name.toLowerCase() == entry.$1.toLowerCase(),
      orElse: () =>
          liveSession.speakers[_demoScriptCursor % liveSession.speakers.length],
    );
    await appendLiveTurn(speakerId: speaker.id, text: entry.$2);
  }

  Future<void> stopLiveSession() async {
    if (_stoppingLiveSession) return;
    final liveSession = activeLiveSession;
    if (liveSession == null) return;
    _stoppingLiveSession = true;
    final stopStartedAt = DateTime.now();
    final totalSw = Stopwatch()..start();
    final stepDurations = <String, int>{};
    var uiUnlockMs = 0;
    try {
      diagnostics.info(
        'stop',
        'Stop liveSession session requested',
        data: {
          'sessionId': liveSession.id,
          'keepAudioLocally': settings.keepAudioLocally,
          'turnsSoFar': meetings.turnsForSession(liveSession.id).length,
        },
      );

      // 1. Unlock UI immediately so the Stop button never feels frozen.
      _liveTimer?.cancel();
      _liveTimer = null;
      live.audioLevel = 0.0;
      live.micLevel = 0.0;
      live.systemLevel = 0.0;
      live.partialText = '';
      live.partialSpeaker = '';
      live.partialIsInterim = false;
      live.partial.value = null;
      live.levels.value = const AudioLevelsSnapshot(mic: 0.04, system: 0.04);
      shell.compactBarVisible = false;
      activeLiveSessionId = null;
      meetings.selectedSessionId = liveSession.id;
      app.currentSection = AppSection.sessions;
      uiUnlockMs = totalSw.elapsedMilliseconds;
      stepDurations['uiUnlock'] = uiUnlockMs;
      notifyListeners();

      // 2. Stop audio capture FIRST so no new PCM frames enter the queue and
      //    the WAV file finishes writing promptly (bounded by 3.5s safety cap).
      String? savedPath;
      final audioSw = Stopwatch()..start();
      try {
        savedPath = await audioCapture.stopCapture().timeout(
          const Duration(milliseconds: 3500),
        );
      } catch (e) {
        diagnostics.warn(
          'stop',
          'audioCapture.stopCapture timed out or failed: $e',
        );
      }
      audioSw.stop();
      stepDurations['audioStop'] = audioSw.elapsedMilliseconds;

      // 3. Flush trailing VAD audio and stop STT without blocking on FFI model
      //    teardown (bounded by 3.5s outer cap).
      final sttSw = Stopwatch()..start();
      try {
        await liveTranscription
            .stop(flush: true, releaseModelsAsync: true)
            .timeout(const Duration(milliseconds: 3500));
      } catch (e) {
        diagnostics.warn(
          'stop',
          'liveTranscription.stop timed out or failed: $e',
        );
      }
      sttSw.stop();
      stepDurations['sttFlushStop'] = sttSw.elapsedMilliseconds;

      unawaited(nativePlatform.setKeepAwake(false));
      unawaited(nativePlatform.stopBackgroundRecordingService());
      if (system.trayConfigured) {
        unawaited(
          nativePlatform.configureSystemTray(
            enabled: true,
            tooltip: 'VoxBar — Ready',
            isRecording: false,
          ),
        );
      }

      // 4. Enforce local audio retention preference and inspect retained WAV.
      final candidatePath = (savedPath ?? liveSession.audioFilePath ?? '')
          .trim();
      var audioRetained = false;
      String? retainedPath;
      if (candidatePath.isNotEmpty) {
        if (settings.keepAudioLocally) {
          final inspection = await DiagnosticsService.inspectWavFile(
            candidatePath,
          );
          if (inspection.exists) {
            audioRetained = true;
            retainedPath = candidatePath;
            diagnostics.info(
              'audio',
              'Retained session WAV recording',
              data: {
                'path': candidatePath,
                'bytes': inspection.byteSize,
                'durationSec': inspection.durationSeconds.toStringAsFixed(2),
                'avgRms': inspection.avgRms.toStringAsFixed(4),
                'peakRms': inspection.peakRms.toStringAsFixed(4),
              },
            );
            diagnostics.updateTelemetry(
              (cur) => cur.copyWith(
                recordingWavPath: candidatePath,
                recordingWavBytes: inspection.byteSize,
                keepAudioLocally: true,
              ),
              immediate: true,
            );
          } else {
            diagnostics.warn(
              'audio',
              'Expected session WAV file not found after stop',
              data: {'path': candidatePath, 'error': inspection.error},
            );
          }
        } else {
          try {
            final f = File(candidatePath);
            if (await f.exists()) {
              await f.delete();
              diagnostics.info(
                'audio',
                'Deleted session WAV per keepAudioLocally=false',
                data: {'path': candidatePath},
              );
            }
          } catch (e) {
            diagnostics.warn(
              'audio',
              'Failed deleting temporary WAV file: $e',
              data: {'path': candidatePath},
            );
          }
        }
      }

      final latestSession =
          meetings.getSessionById(liveSession.id) ?? liveSession;
      final completed = latestSession.copyWith(
        status: SessionStatus.completed,
        audioFilePath: audioRetained ? retainedPath : null,
        clearAudioFilePath: !audioRetained,
        durationSeconds: max(latestSession.durationSeconds, 12),
      );
      await meetings.replaceSession(completed);
      await clearRecoveryCheckpoint(completed.id);

      // Automatically generate summary, action items, extract keywords, run
      // knowledge scan, execute enabled session_stopped workflows, and dispatch
      // auto-exports — isolating each post-stop step so completion succeeds.
      Future<void> runStep(
        String label,
        Future<Object?> Function() step,
      ) async {
        final sw = Stopwatch()..start();
        try {
          await step();
        } catch (e) {
          diagnostics.warn('stop', 'Post-stop step "$label" failed: $e');
        }
        sw.stop();
        stepDurations[label] = sw.elapsedMilliseconds;
      }

      await runStep(
        'summary',
        () => meetings.regenerateSessionSummary(completed.id),
      );
      await runStep(
        'keywords',
        () => meetings.extractSessionKeywords(completed.id, silent: true),
      );
      await runStep(
        'knowledgeScan',
        () => knowledge.runKnowledgeScan(completed.id),
      );
      await runStep(
        'workflows',
        () => automation.runMatchingWorkflows(
          WorkflowTrigger.sessionStopped,
          session: meetings.getSessionById(completed.id),
        ),
      );
      await runStep(
        'autoExport',
        () => automation.runAutoExportRulesForSession(completed.id),
      );

      totalSw.stop();
      final trace = StopSessionTrace(
        sessionId: completed.id,
        startedAt: stopStartedAt,
        totalMs: totalSw.elapsedMilliseconds,
        uiUnlockMs: uiUnlockMs,
        stepDurationsMs: stepDurations,
        savedAudioPath: retainedPath,
        audioRetained: audioRetained,
      );
      diagnostics.updateTelemetry(
        (cur) => cur.copyWith(lastStopTrace: trace),
        immediate: true,
      );
      diagnostics.info(
        'stop',
        'Stop liveSession session completed',
        data: {
          'sessionId': completed.id,
          'uiUnlockMs': uiUnlockMs,
          'totalMs': totalSw.elapsedMilliseconds,
          'audioRetained': audioRetained,
          'stepsMs': stepDurations,
        },
      );

      meetings.selectedSessionId = completed.id;
      app.currentSection = AppSection.sessions;
      notifyListeners();
    } finally {
      _stoppingLiveSession = false;
    }
  }

  /// Inspects a session's retained WAV file on disk for troubleshooting
  /// (duration, byte size, sample rate, average and peak RMS).
  Future<WavFileInspection> inspectSessionAudio(String sessionId) async {
    final s = meetings.getSessionById(sessionId);
    final path = s?.audioFilePath;
    if (path == null || path.isEmpty) {
      return const WavFileInspection(path: '', exists: false);
    }
    return DiagnosticsService.inspectWavFile(path);
  }

  /// Re-transcribes a session's retained WAV audio using the currently selected
  /// ASR model / backend so users can compare live transcription against an
  /// offline re-run on the exact recorded audio.
  Future<int> retranscribeSessionAudio(
    String sessionId, {
    bool replaceExisting = false,
  }) async {
    final s = meetings.getSessionById(sessionId);
    if (s == null) return 0;
    final audioPath = s.audioFilePath;
    if (audioPath == null || audioPath.trim().isEmpty) {
      message(tx('No saved WAV recording found for this session.'));
      return 0;
    }
    final file = File(audioPath);
    if (!await file.exists()) {
      message(tx('Saved WAV recording no longer exists on disk.'));
      return 0;
    }

    diagnostics.info(
      'stt',
      'Re-transcribing saved session WAV',
      data: {
        'sessionId': sessionId,
        'path': audioPath,
        'replaceExisting': replaceExisting,
        'activeAsrModelId': settings.activeAsrModelId,
        'sttBackendMode': settings.sttBackendMode,
      },
    );

    final bytes = await file.readAsBytes();
    final recoveredTurns = await liveTranscription.importWavBytes(
      wavBytes: bytes,
      sessionId: sessionId,
      settings: settings,
      providers: providers,
      sessionPrivateOnly: s.privateAiOnly,
      channel: s.audioMode == AudioSourceMode.systemAudio
          ? AudioChannel.system
          : AudioChannel.mic,
    );

    final mergedTurns = replaceExisting
        ? recoveredTurns
        : <TranscriptTurn>[
            ...meetings.turnsForSession(sessionId),
            ...recoveredTurns,
          ];
    if (replaceExisting) {
      await db.replaceSessionTurns(sessionId, mergedTurns);
    } else {
      for (final t in recoveredTurns) {
        await db.upsertTurn(t);
      }
    }
    meetings.turnsBySession[sessionId] = mergedTurns;
    notifyListeners();

    diagnostics.info(
      'stt',
      'Re-transcription finished',
      data: {
        'sessionId': sessionId,
        'recoveredTurns': recoveredTurns.length,
        'totalTurns': mergedTurns.length,
      },
    );
    message(
      recoveredTurns.isEmpty
          ? 'Re-transcription returned 0 speech segments — open Diagnostics to inspect RMS & STT logs.'
          : 'Re-transcribed ${recoveredTurns.length} segment(s) from saved WAV.',
    );
    return recoveredTurns.length;
  }

  /// Returns the local directory where session WAV recordings are saved.
  Future<String> getRecordingsDirectoryPath() async {
    final dir = await getApplicationSupportDirectory();
    final recDir = Directory(p.join(dir.path, 'recordings'));
    if (!await recDir.exists()) {
      await recDir.create(recursive: true);
    }
    return recDir.path;
  }

  /// Opens the recordings folder (or highlights one session's WAV file) in the
  /// OS file explorer.
  Future<bool> openRecordingsFolder({String? sessionId}) async {
    if (sessionId != null) {
      final s = meetings.getSessionById(sessionId);
      final path = s?.audioFilePath;
      if (path != null && path.isNotEmpty && await File(path).exists()) {
        return DiagnosticsService.openInFileExplorer(path);
      }
    }
    final dirPath = await getRecordingsDirectoryPath();
    return DiagnosticsService.openInFileExplorer(dirPath);
  }

  /// Removes local WAV recordings older than [WorkspaceSettings.audioRetentionDays]
  /// (when retention > 0) while preserving transcripts and summaries.
  Future<int> pruneExpiredSessionAudio() async {
    final days = settings.audioRetentionDays;
    if (days <= 0) return 0;
    final cutoff = DateTime.now().subtract(Duration(days: days));
    var pruned = 0;
    for (final s in List<SessionRecord>.from(meetings.sessions)) {
      if (s.status == SessionStatus.recording) continue;
      final audioPath = s.audioFilePath;
      if (audioPath == null || audioPath.isEmpty) continue;
      if (s.createdAt.isBefore(cutoff)) {
        try {
          final f = File(audioPath);
          if (await f.exists()) {
            await f.delete();
          }
          await meetings.replaceSession(s.copyWith(clearAudioFilePath: true));
          pruned++;
        } catch (_) {}
      }
    }
    if (pruned > 0) {
      diagnostics.info(
        'audio',
        'Pruned $pruned expired local WAV recording(s)',
        data: {'retentionDays': days},
      );
    }
    return pruned;
  }

  Future<void> loadSessionAudioForPlayback(SessionRecord session) async {
    final path = session.audioFilePath;
    final fallbackMs = max(1000, session.durationSeconds * 1000);
    if (path != null && path.isNotEmpty) {
      await audioPlayback.load(path, durationMs: fallbackMs);
    } else {
      await audioPlayback.load('', durationMs: fallbackMs);
    }
  }

  Future<void> toggleAudioPlayback(SessionRecord session) async {
    final currentPath = playbackState.audioPath ?? '';
    final targetPath = session.audioFilePath ?? '';
    if (playbackState.durationMs == 0 ||
        (targetPath.isNotEmpty && currentPath != targetPath)) {
      await loadSessionAudioForPlayback(session);
    }
    if (playbackState.isPlaying) {
      await audioPlayback.pause();
    } else {
      await audioPlayback.play(
        audioPath: targetPath.isNotEmpty ? targetPath : null,
        durationMs: max(1000, session.durationSeconds * 1000),
      );
    }
  }

  Future<void> seekAudioPlaybackSeconds(int seconds) async {
    await audioPlayback.seekTo(max(0, seconds) * 1000);
  }

  Future<void> setAudioPlaybackSpeed(double speed) async {
    await audioPlayback.setSpeed(speed);
  }

  TranscriptTurn? activePlaybackTurnForSession(String sessionId) {
    final turns = meetings.turnsForSession(sessionId);
    if (turns.isEmpty) return null;
    if (!playbackState.isPlaying && playbackState.positionMs == 0) {
      return null;
    }
    final idx = AudioPlaybackService.activeTurnIndexForPosition(
      turns,
      playbackState.positionMs,
    );
    if (idx < 0 || idx >= turns.length) return null;
    return turns[idx];
  }

  Future<SessionRecord?> importMultiFormatAudioFile({
    required String inputPath,
    String? title,
  }) async {
    isBusy = true;
    notifyListeners();
    try {
      if (!await File(inputPath).exists()) {
        message(txf('Audio file not found: {0}', [inputPath]));
        return null;
      }
      final docsDir = await getApplicationDocumentsDirectory();
      final outDir = Directory(p.join(docsDir.path, 'voxbar_audio'));
      await outDir.create(recursive: true);

      final res = await audioTranscode.importAudioToWav(
        sourcePath: inputPath,
        outputDirectoryPath: outDir.path,
      );
      final bytes = await File(res.wavPath).readAsBytes();
      if (bytes.isEmpty) {
        message(
          txf('Transcoded audio file is empty: {0}', [p.basename(inputPath)]),
        );
        return null;
      }
      final session = await importAudioWavBytes(
        wavBytes: Uint8List.fromList(bytes),
        fileName: p.basename(inputPath),
        title: title,
      );
      if (session != null) {
        await meetings.replaceSession(
          session.copyWith(audioFilePath: res.wavPath),
        );
      }
      return meetings.getSessionById(session?.id);
    } catch (e) {
      message(txf('Audio import/transcode failed: {0}', [e]));
      return null;
    } finally {
      isBusy = false;
      notifyListeners();
    }
  }

  Future<MicSelfTestResult> runMicrophoneSelfTest() async {
    isBusy = true;
    notifyListeners();
    try {
      final samples = <double>[];
      for (var i = 0; i < 6; i++) {
        final level = await audioCapture.readAudioLevel();
        samples.add(level);
        await Future<void>.delayed(const Duration(milliseconds: 120));
      }
      final res = audioTranscode.evaluateMicSamples(rmsSamples: samples);
      lastMicSelfTest = res;
      message(txf('Mic self-test: {0}', [res.message]));
      return res;
    } finally {
      isBusy = false;
      notifyListeners();
    }
  }

  Future<void> setLiveTranslationEnabled(bool enabled) async {
    await settingsController.updateSettings(
      settings.copyWith(liveTranslationEnabled: enabled),
    );
    if (enabled && activeLiveSessionId != null) {
      unawaited(translateRecentUntranslatedLiveTurns(activeLiveSessionId!));
    }
  }

  Future<void> setLiveTranslationTarget(String targetLanguage) async {
    final cleaned = targetLanguage.trim();
    if (cleaned.isEmpty) return;
    await settingsController.updateSettings(
      settings.copyWith(liveTranslationTarget: cleaned),
    );
  }

  /// Translates one live transcript turn asynchronously and updates the turn
  /// in SQLite and reactive memory.
  Future<void> translateLiveTurnInBackground(
    String sessionId,
    String turnId,
  ) async {
    if (!settings.liveTranslationEnabled) return;
    final target = settings.liveTranslationTarget.trim();
    if (target.isEmpty) return;
    final list = meetings.turnsForSession(sessionId);
    final idx = list.indexWhere((t) => t.id == turnId);
    if (idx < 0) return;
    final turn = list[idx];
    if (turn.text.trim().isEmpty || turn.translatedText.trim().isNotEmpty) {
      return;
    }

    try {
      final translated = await aiRouter.translateText(
        text: turn.text,
        targetLanguage: target,
        settings: settings,
        providers: providers,
      );
      if (isDisposed || translated == null) return;
      final trimmed = translated.trim();
      if (trimmed.isEmpty) return;
      final latestList = List<TranscriptTurn>.from(
        meetings.turnsForSession(sessionId),
      );
      final latestIdx = latestList.indexWhere((t) => t.id == turnId);
      if (latestIdx < 0) return;
      final updated = latestList[latestIdx].copyWith(translatedText: trimmed);
      await db.upsertTurn(updated);
      latestList[latestIdx] = updated;
      meetings.turnsBySession[sessionId] = latestList;
      notifyListeners();
    } catch (_) {
      // Best-effort live translation; never disrupt recording.
    }
  }

  Future<void> translateRecentUntranslatedLiveTurns(
    String sessionId, {
    int maxTurns = 6,
  }) async {
    final list = meetings.turnsForSession(sessionId);
    final candidates = list
        .where(
          (t) => t.translatedText.trim().isEmpty && t.text.trim().isNotEmpty,
        )
        .toList();
    final slice = candidates.length > maxTurns
        ? candidates.sublist(candidates.length - maxTurns)
        : candidates;
    for (final turn in slice) {
      if (isDisposed || !settings.liveTranslationEnabled) break;
      await translateLiveTurnInBackground(sessionId, turn.id);
    }
  }

  /// Generates a 3-bullet "Catch-up" recap of the most recent live turns.
  Future<LiveCatchUpResult?> requestLiveCatchUp({
    int recentTurnCount = 8,
  }) async {
    final liveSession = activeLiveSession;
    if (liveSession == null) return null;
    isGeneratingLiveCatchUp = true;
    notifyListeners();
    try {
      final result = await aiRouter.generateLiveCatchUp(
        recentTurns: meetings.turnsForSession(liveSession.id),
        settings: settings,
        providers: providers,
        maxTurns: recentTurnCount,
      );
      if (!isDisposed) {
        liveCatchUpResult = result;
      }
      return result;
    } finally {
      if (!isDisposed) {
        isGeneratingLiveCatchUp = false;
        notifyListeners();
      }
    }
  }

  /// Refreshes real-time coaching cues (questions, objections, memory references)
  /// for the active live meeting.
  Future<List<LiveCoachCue>> refreshLiveCoachCues() async {
    final liveSession = activeLiveSession;
    if (liveSession == null) return const [];
    isGeneratingLiveCoach = true;
    notifyListeners();
    try {
      final cues = await aiRouter.generateLiveCoachCues(
        recentTurns: meetings.turnsForSession(liveSession.id),
        cards: knowledge.knowledgeCards,
        documents: knowledge.documents,
        settings: settings,
        providers: providers,
      );
      if (!isDisposed) {
        liveCoachCues = cues;
      }
      return cues;
    } finally {
      if (!isDisposed) {
        isGeneratingLiveCoach = false;
        notifyListeners();
      }
    }
  }

  void clearLiveAssistState() {
    liveCatchUpResult = null;
    liveCoachCues = [];
    notifyListeners();
  }

  WavWaveformData? cachedWaveformForSession(String sessionId) =>
      _waveformCache[sessionId];

  void invalidateWaveformCache(String sessionId) {
    _waveformCache.remove(sessionId);
  }

  Future<WavWaveformData> loadWaveformForSession(
    String sessionId, {
    int bucketCount = 88,
    bool forceRefresh = false,
  }) async {
    if (!forceRefresh && _waveformCache.containsKey(sessionId)) {
      return _waveformCache[sessionId]!;
    }
    final session = meetings.getSessionById(sessionId);
    final turns = meetings.turnsForSession(sessionId);
    WavWaveformData? env;
    final audioPath = session?.audioFilePath;
    if (audioPath != null && audioPath.isNotEmpty) {
      env = await WavWaveformService.extractEnvelope(
        audioPath,
        bucketCount: bucketCount,
      );
    }
    env ??= WavWaveformService.syntheticEnvelopeForTurns(
      turns,
      session?.durationSeconds ?? 0,
      bucketCount: bucketCount,
    );
    _waveformCache[sessionId] = env;
    if (!isDisposed) notifyListeners();
    return env;
  }

  /// Exports a byte-accurate WAV highlight clip `[startSeconds, endSeconds]`
  /// for a session into `voxbar_clips` inside application documents.
  Future<WavClipExportResult?> exportSessionAudioClip({
    required String sessionId,
    required double startSeconds,
    required double endSeconds,
    String? clipLabel,
    String? customOutputDirectory,
  }) async {
    final session = meetings.getSessionById(sessionId);
    final audioPath = session?.audioFilePath;
    if (session == null || audioPath == null || audioPath.isEmpty) {
      message(
        isZh
            ? '该会话没有可导出的本地 WAV 音频文件'
            : 'No local WAV audio file available for clip export.',
      );
      return null;
    }

    final dirPath =
        customOutputDirectory ??
        p.join((await getApplicationDocumentsDirectory()).path, 'voxbar_clips');
    await Directory(dirPath).create(recursive: true);

    final rawBase = (clipLabel?.trim().isNotEmpty == true)
        ? clipLabel!.trim()
        : '${session.title}_${startSeconds.round()}s_${endSeconds.round()}s';
    var safeName = rawBase
        .replaceAll(RegExp(r'[^a-zA-Z0-9\u4e00-\u9fff_-]+'), '_')
        .replaceAll(RegExp(r'_+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    if (safeName.isEmpty) safeName = 'clip_${session.id}';
    if (safeName.length > 64) safeName = safeName.substring(0, 64);

    final outPath = p.join(dirPath, '$safeName.wav');
    final clipSeconds = await WavWaveformService.exportWavClip(
      sourcePath: audioPath,
      outputPath: outPath,
      startSeconds: startSeconds,
      endSeconds: endSeconds,
    );
    if (clipSeconds == null) {
      message(
        isZh
            ? '无法剪辑音频：源文件不是有效的 WAV 文件'
            : 'Clip export failed: source audio is not a valid WAV file.',
      );
      return null;
    }
    final result = WavClipExportResult(
      outputPath: outPath,
      durationSeconds: clipSeconds,
    );
    message(
      isZh
          ? '已导出精彩音频片段：${p.basename(result.outputPath)} (${result.durationSeconds.toStringAsFixed(1)}s)'
          : 'Exported highlight WAV clip: ${p.basename(result.outputPath)} (${result.durationSeconds.toStringAsFixed(1)}s)',
    );
    notifyListeners();
    return result;
  }

  Future<void> enqueueBatchAudioFiles(List<String> filePaths) async {
    final valid = filePaths
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    if (valid.isEmpty) return;
    final newItems = [
      for (final path in valid)
        BatchImportItem(
          id: 'batch_${uuid.v4().substring(0, 8)}',
          filePath: path,
          fileName: p.basename(path),
        ),
    ];
    batchImportQueue = [...batchImportQueue, ...newItems];
    notifyListeners();
    if (!isBatchImporting) {
      unawaited(_processBatchImportQueue());
    }
  }

  Future<void> _processBatchImportQueue() async {
    if (isBatchImporting) return;
    isBatchImporting = true;
    _cancelBatchImportRequested = false;
    notifyListeners();

    try {
      while (!isDisposed && !_cancelBatchImportRequested) {
        final nextIdx = batchImportQueue.indexWhere(
          (item) => item.status == BatchImportStatus.queued,
        );
        if (nextIdx < 0) break;

        final item = batchImportQueue[nextIdx];
        batchImportQueue = [
          for (var i = 0; i < batchImportQueue.length; i++)
            i == nextIdx
                ? item.copyWith(status: BatchImportStatus.processing)
                : batchImportQueue[i],
        ];
        notifyListeners();

        try {
          final created = await importMultiFormatAudioFile(
            inputPath: item.filePath,
          );
          if (isDisposed) break;
          final doneItem = created != null
              ? item.copyWith(
                  status: BatchImportStatus.completed,
                  sessionId: created.id,
                )
              : item.copyWith(
                  status: BatchImportStatus.failed,
                  error: 'Import returned no session',
                );
          batchImportQueue = [
            for (final e in batchImportQueue) e.id == item.id ? doneItem : e,
          ];
        } catch (e) {
          if (isDisposed) break;
          final errItem = item.copyWith(
            status: BatchImportStatus.failed,
            error: e.toString(),
          );
          batchImportQueue = [
            for (final e in batchImportQueue) e.id == item.id ? errItem : e,
          ];
        }
        notifyListeners();
      }

      if (_cancelBatchImportRequested && !isDisposed) {
        batchImportQueue = [
          for (final e in batchImportQueue)
            e.status == BatchImportStatus.queued
                ? e.copyWith(status: BatchImportStatus.cancelled)
                : e,
        ];
      }
    } finally {
      isBatchImporting = false;
      _cancelBatchImportRequested = false;
      if (!isDisposed) notifyListeners();
    }
  }

  void cancelBatchImport() {
    _cancelBatchImportRequested = true;
    notifyListeners();
  }

  void clearFinishedBatchImports() {
    batchImportQueue = batchImportQueue
        .where(
          (e) =>
              e.status == BatchImportStatus.queued ||
              e.status == BatchImportStatus.processing,
        )
        .toList();
    notifyListeners();
  }

  void initMeetingDetectorLoop() {
    _meetingDetectorTimer?.cancel();
    if (!settings.meetingDetectorEnabled) return;
    if (!(Platform.isWindows || Platform.isLinux || Platform.isMacOS)) return;
    app.runStartupTask(pollMeetingDetectorNow);
    _meetingDetectorTimer = Timer.periodic(const Duration(seconds: 45), (_) {
      if (!isDisposed && settings.meetingDetectorEnabled) {
        unawaited(pollMeetingDetectorNow());
      }
    });
  }

  Future<void> setMeetingDetectorEnabled(bool enabled) async {
    await settingsController.updateSettings(
      settings.copyWith(meetingDetectorEnabled: enabled),
    );
    if (enabled) {
      initMeetingDetectorLoop();
    } else {
      _meetingDetectorTimer?.cancel();
      detectedMeetingApp = null;
      notifyListeners();
    }
  }

  Future<DetectedMeetingApp?> pollMeetingDetectorNow() async {
    if (_meetingPollInFlight) return detectedMeetingApp;
    if (!settings.meetingDetectorEnabled || activeLiveSessionId != null) {
      if (detectedMeetingApp != null) {
        detectedMeetingApp = null;
        if (!isDisposed) notifyListeners();
      }
      return null;
    }
    _meetingPollInFlight = true;
    try {
      final detectedList = await meetingDetector.detectActiveMeetings();
      if (isDisposed) return null;
      DetectedMeetingApp? found;
      for (final candidate in detectedList) {
        if (!_dismissedMeetingAppIds.contains(candidate.appId)) {
          found = candidate;
          break;
        }
      }
      if (found == null) {
        if (detectedMeetingApp != null) {
          detectedMeetingApp = null;
          notifyListeners();
        }
        return null;
      }
      if (detectedMeetingApp?.appId != found.appId) {
        detectedMeetingApp = found;
        notifyListeners();
      }
      return found;
    } finally {
      _meetingPollInFlight = false;
    }
  }

  void dismissDetectedMeeting() {
    final current = detectedMeetingApp;
    if (current != null) {
      _dismissedMeetingAppIds.add(current.appId);
    }
    detectedMeetingApp = null;
    notifyListeners();
  }

  Future<SessionRecord?> startRecordingForDetectedMeeting() async {
    final meetingApp = detectedMeetingApp;
    if (meetingApp == null) return null;
    detectedMeetingApp = null;
    final label = isZh ? meetingApp.nameZh : meetingApp.nameEn;
    final title = isZh ? '$label 会议记录' : '$label Meeting';
    return createSession(
      title: title,
      templateId: 'general',
      audioMode: AudioSourceMode.micAndSystem,
      speakers: const [],
      startImmediately: true,
    );
  }

  bool get isRecording =>
      activeLiveSession != null &&
      (activeLiveSession!.status == SessionStatus.recording ||
          activeLiveSession!.status == SessionStatus.paused);

  bool get isPaused => activeLiveSession?.status == SessionStatus.paused;

  Duration get recordingDuration =>
      Duration(seconds: activeLiveSession?.durationSeconds ?? 0);

  Future<void> setLiveTranslation({
    required bool enabled,
    String? targetLanguage,
  }) async {
    final target = (targetLanguage != null && targetLanguage.trim().isNotEmpty)
        ? targetLanguage.trim()
        : (enabled && settings.liveTranslationTarget.trim().isEmpty
              ? (isZh ? 'English' : 'Chinese')
              : settings.liveTranslationTarget);
    await settingsController.updateSettings(
      settings.copyWith(
        liveTranslationEnabled: enabled,
        liveTranslationTarget: target,
      ),
    );
  }

  /// Creates a new meeting note (optionally starting live audio capture
  /// immediately) and selects it as the active notepad document.
  Future<SessionRecord> startNewMeetingNote({
    String? title,
    String? folderId,
    String? templateId,
    bool startRecording = true,
  }) async {
    final now = DateTime.now();
    final isZh = settings.uiLocale.startsWith('zh');
    final fallbackTitle = isZh
        ? '会议笔记 · ${DateFormat('MM/dd HH:mm').format(now)}'
        : 'Meeting · ${DateFormat('MMM d, h:mm a').format(now)}';
    final effectiveTitle = (title != null && title.trim().isNotEmpty)
        ? title.trim()
        : fallbackTitle;
    final effectiveAudioMode = settings.pocketMode
        ? AudioSourceMode.microphone
        : settings.defaultAudioMode;

    final session = await createSession(
      title: effectiveTitle,
      templateId: templateId ?? settings.defaultTemplateId,
      audioMode: effectiveAudioMode,
      speakers: const [
        SessionSpeaker(
          id: 'sp_you',
          name: 'You',
          colorHex: '#6F8B58',
          talkSeconds: 0,
        ),
      ],
      projectId: folderId ?? meetings.selectedProjectFilter,
      privateAiOnly: settings.privateAiMode,
      startImmediately: startRecording,
    );
    meetings.selectedSessionId = session.id;
    notifyListeners();
    return session;
  }

  /// Starts a live meeting note directly from an auto-detected
  /// conferencing app (Teams, Zoom, Tencent Meeting, Feishu, DingTalk, Webex)
  /// and dismisses the prompt banner.
  Future<SessionRecord?> startMeetingNoteForDetectedCall() async {
    final meetingApp = detectedMeetingApp;
    if (meetingApp == null) return null;
    final isZh = settings.uiLocale.startsWith('zh');
    final appTitle = isZh ? meetingApp.nameZh : meetingApp.nameEn;
    final nowLabel = DateFormat('HH:mm').format(DateTime.now());
    final session = await startNewMeetingNote(
      title: isZh ? '$appTitle · $nowLabel' : '$appTitle · $nowLabel',
      startRecording: true,
    );
    dismissDetectedMeeting();
    return session;
  }

  /// True when neither an on-device ASR model/server nor an active cloud STT
  /// provider is ready, so the live caption strip should show a 1-tap setup CTA.
  bool get liveAsrNeedsSetup =>
      !models.modelReadiness.sttReady ||
      liveTranscription.usedFallbackInSession;

  String? get liveAsrFallbackReason => liveTranscription.lastFallbackReason;

  /// Starts or resumes live audio capture on an existing note.
  Future<void> startRecordingOnNote(String sessionId) async {
    if (activeLiveSessionId == sessionId) {
      if (activeLiveSession?.status == SessionStatus.paused) {
        await pauseOrResumeLiveSession();
      }
      return;
    }
    await startRecordingFromPrep(sessionId);
    meetings.selectedSessionId = sessionId;
    notifyListeners();
  }

  Future<void> _saveRecoveryCheckpointForSession(SessionRecord session) async {
    try {
      final turns = meetings.turnsForSession(session.id);
      final cp = RecoverableSessionCheckpoint(
        sessionId: session.id,
        title: session.title,
        audioPath: session.audioFilePath ?? '',
        durationSeconds: session.durationSeconds,
        turnCount: turns.length,
        audioMode: session.audioMode.name,
        savedAt: DateTime.now(),
      );
      await db.upsertRecoverableSession(cp);
      recoverableSessions = [
        cp,
        ...recoverableSessions.where((e) => e.sessionId != cp.sessionId),
      ];
    } catch (_) {
      // Best-effort crash checkpoint; never interrupt active recording.
    }
  }

  Future<void> clearRecoveryCheckpoint(String sessionId) async {
    await db.deleteRecoverableSession(sessionId);
    recoverableSessions = recoverableSessions
        .where((e) => e.sessionId != sessionId)
        .toList();
    notifyListeners();
  }

  /// Recovers an interrupted live session from its saved checkpoint,
  /// marking it completed and optionally regenerating its summary.
  Future<SessionRecord?> recoverInterruptedSession(
    String sessionId, {
    bool resumeRecording = false,
  }) async {
    final cp = recoverableSessions
        .where((e) => e.sessionId == sessionId)
        .firstOrNull;
    var session = meetings.getSessionById(sessionId);
    if (session == null && cp != null) {
      final parsedMode = AudioSourceMode.values.firstWhere(
        (m) => m.name == cp.audioMode,
        orElse: () => AudioSourceMode.microphone,
      );
      session = SessionRecord(
        id: cp.sessionId,
        title: cp.title,
        createdAt: cp.savedAt,
        durationSeconds: cp.durationSeconds,
        status: SessionStatus.completed,
        audioMode: parsedMode,
        templateId: 'general',
        speakers: [
          SessionSpeaker(
            id: 'sp1',
            name: settings.userName,
            colorHex: '#D98A1C',
          ),
        ],
        audioFilePath: (cp.audioPath == null || cp.audioPath!.isEmpty)
            ? null
            : cp.audioPath,
      );
      await db.upsertSession(session);
      meetings.sessions = [session, ...meetings.sessions];
    }
    if (session == null) {
      await clearRecoveryCheckpoint(sessionId);
      return null;
    }

    if (resumeRecording) {
      await clearRecoveryCheckpoint(sessionId);
      await continueSessionRecording(session.id);
      message(txf('Resumed interrupted session "{0}".', [session.title]));
      return meetings.getSessionById(session.id);
    }

    final recovered = session.copyWith(
      status: SessionStatus.completed,
      durationSeconds: max(session.durationSeconds, cp?.durationSeconds ?? 0),
    );
    await meetings.replaceSession(recovered);
    await clearRecoveryCheckpoint(sessionId);
    meetings.selectedSessionId = recovered.id;
    app.currentSection = AppSection.sessions;
    message(txf('Recovered session "{0}".', [recovered.title]));
    return recovered;
  }

  Future<void> discardRecoverableSession(String sessionId) async {
    await clearRecoveryCheckpoint(sessionId);
    message(tx('Dismissed crash recovery notice.'));
  }

  Future<SessionRecord?> pickAndImportAudioFile() async {
    final picked = await nativePlatform.pickLocalFile(
      title: 'Import Audio / Video Recording',
      allowedExtensions: const [
        'wav',
        'mp3',
        'm4a',
        'aac',
        'ogg',
        'flac',
        'opus',
        'webm',
        'mp4',
        'mkv',
        'mov',
      ],
    );
    if (picked == null || picked.isEmpty) return null;
    return importMultiFormatAudioFile(inputPath: picked);
  }

  Future<bool> requestAndroidSystemAudioCapture() async {
    final granted = await nativePlatform.requestAndroidSystemAudioPermission();
    message(
      granted
          ? 'Android system audio capture permission granted.'
          : 'Android system audio capture requires MediaProjection approval.',
    );
    return granted;
  }

  /// One-tap mobile pocket microphone recording: immediately creates a mic-only
  /// session in the user's preferred language and starts live transcription.
  Future<SessionRecord> quickStartPocketRecording({String? title}) async {
    final isZh = settings.uiLocale.startsWith('zh');
    final now = DateTime.now();
    final hh = now.hour.toString().padLeft(2, '0');
    final mm = now.minute.toString().padLeft(2, '0');
    final resolvedTitle = (title != null && title.trim().isNotEmpty)
        ? title.trim()
        : (isZh ? '随身语音记录 $hh:$mm' : 'Pocket Voice Note $hh:$mm');
    final meName = settings.userName.trim().isNotEmpty
        ? settings.userName.trim()
        : (isZh ? '我' : 'Me');
    return createSession(
      title: resolvedTitle,
      templateId: 'general',
      audioMode: AudioSourceMode.microphone,
      speakers: [
        SessionSpeaker(
          id: 'sp_me',
          name: meName,
          colorHex: '#D98A1C',
          role: isZh ? '本人' : 'Host',
        ),
      ],
      privateAiOnly: settings.privateAiMode,
      startImmediately: true,
    );
  }

  /// Reopens a completed/trashed session into live recording mode while
  /// preserving its existing turns, notes, markers, and accumulated duration.
  Future<void> continueSessionRecording(String sessionId) async {
    final existing = meetings.getSessionById(sessionId);
    if (existing == null) return;
    if (activeLiveSessionId == sessionId) return;
    final reopened = existing.copyWith(
      status: SessionStatus.recording,
      isTrashed: false,
      timeline: [
        ...existing.timeline,
        TimelineBeat(
          id: 'tb_cont_${DateTime.now().millisecondsSinceEpoch}',
          offsetSeconds: existing.durationSeconds,
          text: 'Continued recording on existing session.',
        ),
      ],
    );
    await meetings.replaceSession(reopened);
    await _beginLiveCapture(reopened);
    message(txf('Continued recording "{0}".', [reopened.title]));
  }

  /// Deletes the local audio file from disk while keeping the session,
  /// transcript, notes, and summary intact.
  Future<bool> deleteSessionAudio(String sessionId) async {
    final session = meetings.getSessionById(sessionId);
    if (session == null) return false;
    final audioPath = session.audioFilePath;
    if (audioPath != null && audioPath.isNotEmpty) {
      try {
        final f = File(audioPath);
        if (await f.exists()) {
          await f.delete();
        }
      } catch (_) {}
    }
    await meetings.replaceSession(session.copyWith(clearAudioFilePath: true));
    message(tx('Deleted audio file (transcript & summary preserved).'));
    return true;
  }

  /// Copies the session's recorded WAV audio to a destination path (or the
  /// default `VoxBar/Exports` directory).
  Future<String?> exportSessionAudioWav(
    String sessionId, {
    String? destinationPath,
  }) async {
    final session = meetings.getSessionById(sessionId);
    if (session == null) return null;
    final srcPath = session.audioFilePath;
    if (srcPath == null || srcPath.isEmpty) {
      message(tx('No recorded audio file available for this session.'));
      return null;
    }
    final srcFile = File(srcPath);
    if (!await srcFile.exists()) {
      message(tx('Audio file no longer exists on disk.'));
      return null;
    }
    final safeId = session.id.replaceAll(RegExp(r'[^A-Za-z0-9_-]+'), '_');
    final targetPath =
        destinationPath ??
        p.join(
          await app.defaultSubdir('Exports'),
          '${safeId}_${DateTime.now().millisecondsSinceEpoch}.wav',
        );
    try {
      final targetFile = File(targetPath);
      await targetFile.parent.create(recursive: true);
      final tmpFile = File('$targetPath.tmp');
      await srcFile.copy(tmpFile.path);
      await tmpFile.rename(targetFile.path);
      message(txf('Exported WAV audio to {0}', [targetFile.path]));
      return targetFile.path;
    } catch (e) {
      message(txf('WAV audio export failed: {0}', [e]));
      return null;
    }
  }
}
