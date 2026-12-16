import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../data/app_catalogs.dart';
import '../../models/domain_models.dart';
import '../../services/ai_router_service.dart';
import '../../services/audio_capture_service.dart';
import '../../services/audio_playback_service.dart';
import '../../services/audio_transcode_service.dart';
import '../../services/device_kind.dart';
import '../../services/diagnostics_service.dart';
import '../../services/disk_space.dart';
import '../../services/echo_filter.dart';
import '../../services/external_connectors_service.dart';
import '../../services/live_transcription_service.dart';
import '../../services/meeting_detector_service.dart';
import '../../services/speaker_pipeline.dart';
import '../app_state.dart';
import '../../l10n/ui_text.dart';
import '../../services/op_trace.dart';
import '../../services/usage_stats.dart';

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
    unawaited(_settleInterruptedRecordings());
    settingsController.addListener(_applyLivePowerMode);
    _applyLivePowerMode();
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

  /// The system asks to save power (battery saver, running hot): the
  /// recording then runs as in low-power mode.
  bool _systemSavesPower = false;

  /// Low-power mode applies to a recording in progress, not just the next.
  void _applyLivePowerMode() {
    final save = settings.lowPowerMode || _systemSavesPower;
    liveTranscription.setLowPowerMode(save);
    audioCapture.savePower = save;
  }

  /// Checks the system's power state (once a minute while recording).
  Future<void> _checkSystemPower() async {
    final state = await audioCapture.readPowerState();
    if (state == null || isDisposed) return;
    final saves = state.saver || state.hot;
    if (saves == _systemSavesPower) return;
    _systemSavesPower = saves;
    diagnostics.info(
      'power',
      saves
          ? 'The system saves power: recording in low-power mode'
          : 'Back to normal power',
      data: {'batterySaver': state.saver, 'hot': state.hot},
    );
    _applyLivePowerMode();
  }

  @override
  void dispose() {
    settingsController.removeListener(_applyLivePowerMode);
    _liveTimer?.cancel();
    _elapsedTimer?.cancel();
    _meetingDetectorTimer?.cancel();
    _turnSub?.cancel();
    _partialSub?.cancel();
    _speakerSub?.cancel();
    _inactivitySub?.cancel();
    _interruptionSub?.cancel();
    _blockedSub?.cancel();
    _retractSub?.cancel();
    _levelSub?.cancel();
    _playbackSub?.cancel();
    super.dispose();
  }

  bool _liveTickInFlight = false;

  /// The recording's length, shown on the clock by [_showElapsed].
  int? _elapsed;
  Timer? _elapsedTimer;

  void _showElapsed() {
    _elapsedTimer?.cancel();
    final elapsed = _elapsed;
    if (elapsed != null && !isDisposed) live.elapsedSeconds.value = elapsed;
  }

  bool _stoppingLiveSession = false;

  String? activeLiveSessionId;

  PlaybackStateSnapshot playbackState = const PlaybackStateSnapshot();

  MicSelfTestResult? lastMicSelfTest;

  List<RecoverableSessionCheckpoint> recoverableSessions = [];

  DateTime? _lastRecoveryCheckpointAt;

  Timer? _liveTimer;

  StreamSubscription<TranscriptTurn>? _turnSub;

  StreamSubscription<LivePartialTranscript>? _partialSub;

  StreamSubscription<SpeakerUpdate>? _speakerSub;
  Future<void> _speakerWork = Future.value();
  Future<void> _turnWork = Future.value();

  StreamSubscription<InactivityAlert>? _inactivitySub;
  StreamSubscription<bool>? _interruptionSub;
  StreamSubscription<String>? _blockedSub;
  StreamSubscription<(int, int)>? _retractSub;

  /// Where in the recording the microphone was taken (a call), while it is.
  int? _interruptedAtSeconds;

  StreamSubscription<AudioChannelLevels>? _levelSub;

  /// The check running now; the next one waits for it.
  Future<DetectedMeetingApp?>? _meetingPoll;

  List<AudioDeviceInfo> audioDevices = [];

  /// The latest "Catch me up" recap of the live note.
  LiveCatchUpResult? liveCatchUp;

  bool catchingUp = false;

  /// A call in progress (a meeting app has the microphone), offered as a
  /// prompt to take notes.
  DetectedMeetingApp? detectedMeetingApp;

  /// Apps whose prompt was dismissed, until their call ends.
  final Set<String> _dismissedMeetingAppIds = {};

  /// How many checks in a row each app has been in a call.
  final Map<String, int> _callStreaks = {};

  /// The recording started for a detected call, stopped when the call ends.
  ({String sessionId, String appId})? _callRecording;

  /// Checks in a row the recorded call's app has been out of the call.
  int _callGoneChecks = 0;

  static const Duration _meetingPollInterval = Duration(seconds: 10);

  /// About a minute without the call before its recording stops.
  static const int _callEndedChecks = 6;

  Timer? _meetingDetectorTimer;

  void _bindLiveTranscriptionStreams() {
    _turnSub?.cancel();
    _partialSub?.cancel();
    _speakerSub?.cancel();
    _inactivitySub?.cancel();
    _interruptionSub?.cancel();
    _blockedSub?.cancel();
    _retractSub?.cancel();
    _levelSub?.cancel();

    _levelSub = audioCapture.channelLevels.listen((lvl) {
      live.micLevel = lvl.mic;
      live.systemLevel = lvl.system;
      live.audioLevel = max(lvl.mic, lvl.system);
      if (!isDisposed) {
        _showElapsed();
        live.levels.value = lvl;
      }
    });

    _partialSub = liveTranscription.partialTranscripts.listen((partial) {
      // Someone speaks again: the "Still recording?" question is answered.
      if (partial.isActive &&
          live.notice.value?.kind == LiveNoticeKind.stillRecording) {
        live.notice.value = null;
        unawaited(app.meetingReminders.cancelStillRecording());
      }
      live.partialText = partial.isActive ? partial.text : '';
      live.partialSpeaker = partial.isActive ? partial.speakerLabel : '';
      live.partialIsInterim = partial.isActive && partial.isInterimResult;
      if (!isDisposed) {
        live.partial.value = partial.isActive ? partial : null;
      }
    });

    // One turn at a time: each reads and rewrites the session's turns.
    _turnSub = liveTranscription.finalTurns.listen((turn) {
      _turnWork = _turnWork
          .then((_) => _ingestLivePipelineTurn(turn))
          .catchError((Object e) {
            diagnostics.warn('stt', 'Saving a transcript turn failed: $e');
          });
    });
    _retractSub = liveTranscription.echoRetractions.listen((range) {
      _turnWork = _turnWork
          .then((_) => _retractEchoTurns(range.$1, range.$2))
          .catchError((Object e) {
            diagnostics.warn('stt', 'Removing echo turns failed: $e');
          });
    });

    // One update at a time: each rewrites the session's speakers.
    _speakerSub = liveTranscription.speakerUpdates.listen((update) {
      _speakerWork = _speakerWork
          .then((_) => _applySpeakerUpdate(update))
          .catchError((Object e) {
            diagnostics.warn('diarization', 'Speaker update failed: $e');
          });
    });

    _interruptionSub = audioCapture.micInterruptions.listen(_onMicInterruption);
    _blockedSub = audioCapture.captureBlocked.listen(_onCaptureBlocked);

    _inactivitySub = liveTranscription.inactivityAlerts.listen((alert) {
      final session = activeLiveSession;
      if (session == null) return;
      final minutes = alert.silentSeconds ~/ 60;
      if (alert.shouldAutoStop) {
        live.notice.value = null;
        message(
          txf('Recording stopped after {0} min without speech.', [minutes]),
        );
        unawaited(
          app.meetingReminders.notifyRecordingStopped(
            title: session.title,
            minutes: minutes,
          ),
        );
        unawaited(stopLiveSession());
      } else if (alert.shouldRemind) {
        live.notice.value = LiveNotice(
          LiveNoticeKind.stillRecording,
          minutes: minutes,
        );
        unawaited(
          app.meetingReminders.notifyStillRecording(
            title: session.title,
            minutes: minutes,
          ),
        );
      }
    });
  }

  static const int timelineBeatSpacingSeconds = 60;

  /// The session timeline with a beat for the newest turn, or `null` (keep
  /// as is) when the last beat is under [timelineBeatSpacingSeconds] old: a
  /// beat per turn would copy the whole transcript into the session record.
  List<TimelineBeat>? _timelineWithBeat(
    SessionRecord session,
    List<TranscriptTurn> turns,
    int offsetSeconds,
  ) {
    final last = session.timeline.isEmpty ? null : session.timeline.last;
    if (last != null &&
        offsetSeconds - last.offsetSeconds < timelineBeatSpacingSeconds) {
      return null;
    }
    return [
      ...session.timeline,
      aiRouter.generateTimelineBeat(
        recentTurns: turns,
        offsetSeconds: offsetSeconds,
      ),
    ];
  }

  /// A turn joined from live segments stays under this long.
  static const int maxJoinedTurnSeconds = 60;

  /// [speakers] after the [echoes] turns went: less talk time, and gone if
  /// they were only ever heard as an echo ([remaining] turns).
  static List<SessionSpeaker> _withoutEchoes(
    List<SessionSpeaker> speakers,
    List<TranscriptTurn> echoes,
    List<TranscriptTurn> remaining,
  ) {
    final out = List<SessionSpeaker>.from(speakers);
    for (final echo in echoes) {
      final i = out.indexWhere((s) => s.id == echo.speakerId);
      if (i < 0) continue;
      if (!remaining.any((t) => t.speakerId == echo.speakerId)) {
        out.removeAt(i);
        continue;
      }
      out[i] = out[i].copyWith(
        talkSeconds: max(
          0,
          out[i].talkSeconds - max(1, echo.endSeconds - echo.startSeconds),
        ),
      );
    }
    return out;
  }

  /// Mic turns from [fromMs] to [toMs] turned out to be the system audio's
  /// echo (heard while the echo canceller was still learning): they go.
  Future<void> _retractEchoTurns(int fromMs, int toMs) async {
    final sessionId = activeLiveSessionId;
    final session = sessionId == null
        ? null
        : meetings.getSessionById(sessionId);
    if (session == null) return;
    final list = List<TranscriptTurn>.from(
      meetings.turnsForSession(session.id),
    );
    final from = fromMs ~/ 1000;
    final to = (toMs / 1000).ceil();
    final gone = [
      for (final t in list)
        if (t.channel == AudioChannel.mic.name &&
            !t.isEdited &&
            t.startSeconds >= from - 1 &&
            t.endSeconds <= to + 1)
          t,
    ];
    if (gone.isEmpty) return;
    await db.deleteTurns([for (final t in gone) t.id]);
    list.removeWhere(gone.contains);
    meetings.turnsBySession[session.id] = list;
    await meetings.replaceSession(
      session.copyWith(speakers: _withoutEchoes(session.speakers, gone, list)),
      reindex: false,
    );
    notifyListeners();
  }

  Future<void> _ingestLivePipelineTurn(TranscriptTurn turn) async {
    final session = meetings.getSessionById(turn.sessionId);
    if (session == null) return;
    await meetings.ensureTurnsLoaded([session.id]);
    final list = List<TranscriptTurn>.from(
      meetings.turnsForSession(session.id),
    );
    // On a call through speakers the mic hears the other side too: keep
    // the system audio's copy and drop the mic's.
    final recent = list.length > 12 ? list.sublist(list.length - 12) : list;
    if (recent.any((t) => EchoFilter.isEcho(turn, t))) return;
    final echoes = [
      for (final t in recent)
        if (EchoFilter.isEcho(t, turn)) t,
    ];
    if (echoes.isNotEmpty) {
      await db.deleteTurns([for (final t in echoes) t.id]);
      list.removeWhere(echoes.contains);
    }
    // The same voice going on after a short pause: one turn, as written.
    final prev = list.isEmpty ? null : list.last;
    if (turn.continuesPrevious &&
        prev != null &&
        prev.speakerId == turn.speakerId &&
        prev.channel == turn.channel &&
        !prev.isEdited &&
        turn.endSeconds - prev.startSeconds <= maxJoinedTurnSeconds) {
      var joined = prev.joinedWith(turn);
      if (session.translationTarget.isNotEmpty) {
        joined = joined.copyWith(translatedText: '');
      }
      await db.upsertTurn(joined);
      list[list.length - 1] = joined;
    } else {
      await db.upsertTurn(turn);
      list.add(turn);
    }
    meetings.turnsBySession[session.id] = list;

    // Ensure speaker exists & update talk time
    final dur = max(1, turn.endSeconds - turn.startSeconds);
    var speakers = _withoutEchoes(session.speakers, echoes, list);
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
    await meetings.replaceSession(
      session.copyWith(
        durationSeconds: max(session.durationSeconds, turn.endSeconds),
        speakers: speakers,
        timeline: _timelineWithBeat(session, list, turn.startSeconds),
      ),
      // Re-indexed once when the recording stops.
      reindex: false,
    );

    for (final card in knowledge.knowledgeCards.where(
      (c) => c.matchesText(turn.text),
    )) {
      if (!live.mentionedCards.any((e) => e.id == card.id)) {
        live.mentionedCards = [card, ...live.mentionedCards];
      }
    }
    if (session.translationTarget.isNotEmpty) {
      unawaited(
        meetings.translatePending(session.id).catchError((Object e) {
          diagnostics.warn('cloud-ai', 'Live translation failed: $e');
        }),
      );
    }
    unawaited(
      _saveRecoveryCheckpointForSession(
        meetings.getSessionById(session.id) ?? session,
      ),
    );
    notifyListeners();
  }

  SessionRecord? get activeLiveSession =>
      meetings.getSessionById(activeLiveSessionId);

  Future<void> refreshAudioDevices() async {
    audioDevices = await audioCapture.listDevices();
    notifyListeners();
  }

  Future<SessionRecord> createSession({
    required String title,
    required String templateId,
    required AudioSourceMode audioMode,
    required List<SessionSpeaker> speakers,
    String? projectId,
    String seriesName = '',
    bool startImmediately = true,
    String prepNotes = '',
    DateTime? scheduledFor,
    String? calendarEventId,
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
      calendarEventId: calendarEventId,
      seriesName: seriesName,
      // New notes follow Private AI mode.
      privateAiOnly: settings.privateAiMode,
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
    live.notice.value = null;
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

    // The microphone first: Android won't start a microphone service
    // without it, and a recording that hears nothing is no use.
    if (live.micStreamEnabled) {
      final mic = await audioCapture.requestMicPermission();
      if (!mic.granted) {
        await _abandonStart(session, canAsk: mic.canAsk);
        return;
      }
    }

    if ((Platform.isAndroid || Platform.isMacOS) &&
        live.systemStreamEnabled &&
        session.audioMode != AudioSourceMode.microphone) {
      final granted = await nativePlatform.requestSystemAudioPermission();
      if (!granted) {
        live.systemStreamEnabled = false;
        live.micStreamEnabled = true;
        message(
          Platform.isMacOS
              ? tx(
                  'To hear the other side of calls, allow VoxBar in System Settings › Privacy & Security › Screen & System Audio Recording, then reopen VoxBar. Recording the microphone only.',
                )
              : tx(
                  'System audio needs screen-capture permission; recording the microphone only.',
                ),
        );
      }
    }
    // The foreground service runs before capture starts: Android grants
    // system-audio capture only to a running media-projection service.
    await nativePlatform.startBackgroundRecordingService(
      sessionTitle: session.title,
      includeSystemAudio: live.systemStreamEnabled,
      chinese: isZh,
    );

    final handle = await audioCapture.startCapture(
      sessionId: session.id,
      mode: session.audioMode,
      micEnabled: live.micStreamEnabled,
      systemEnabled: live.systemStreamEnabled,
      micDeviceId: settings.preferredMicDeviceId,
      keepAudioLocally: settings.keepAudioLocally,
      voiceProcessing: settings.platformVoiceProcessing,
    );
    live.audioEngine = handle.message;
    UsageStats.instance?.count('recordings_started');
    if (handle.failed) {
      UsageStats.instance?.count('recordings_failed');
      message(
        Platform.isLinux
            ? tx(
                'Could not record: install PulseAudio tools (parec) or PipeWire (pw-record), e.g. sudo apt install pulseaudio-utils.',
              )
            : tx(
                'Could not start recording. Check the microphone permission and device in Settings.',
              ),
      );
    }
    // Continuing an existing note appends to its transcript.
    await meetings.ensureTurnsLoaded([session.id]);
    activeLiveSessionId = session.id;
    liveCatchUp = null;
    meetings.activePrepSessionId = null;
    meetings.selectedSessionId = null;
    // A phone shows the recording controls in the note and the
    // notification; the floating bar is for leaving the note.
    shell.compactBarVisible =
        DeviceKind.isComputer && settings.compactBarEnabled;
    live.mentionedCards = [];

    final speakers = await _speakerDirectoryFor(session);
    liveTranscription.start(
      sessionId: session.id,
      settings: settings,
      providers: providers,
      audioMode: !live.systemStreamEnabled
          ? AudioSourceMode.microphone
          : !live.micStreamEnabled
          ? AudioSourceMode.systemAudio
          : session.audioMode,
      speakers: speakers,
      language: session.language.isNotEmpty
          ? session.language
          : settings.transcriptionLanguage,
      sessionPrivateOnly: session.privateAiOnly,
      // Continuing a recording: new turns follow the earlier ones.
      offsetMs: session.durationSeconds * 1000,
      // The meeting's people (a calendar meeting's attendees): their names
      // are the words a recognizer most often gets wrong.
      names: [
        for (final s in session.speakers)
          if (!s.name.startsWith('Speaker ')) s.name,
      ],
    );

    final withAudio = session.copyWith(audioFilePath: handle.filePath);
    await meetings.replaceSession(withAudio);
    unawaited(_checkDiskAtStart(withAudio));
    unawaited(_saveRecoveryCheckpointForSession(withAudio));
    unawaited(nativePlatform.setKeepAwake(true));
    if (system.trayConfigured) {
      unawaited(
        nativePlatform.configureSystemTray(
          enabled: true,
          tooltip: 'VoxBar — Recording ${session.title}',
          isRecording: true,
        ),
      );
    }

    _elapsed = session.durationSeconds;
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
        _elapsed = updated.durationSeconds;
        // The clock shows with the next meter update, in the same frame;
        // without one (silence) it shows by itself.
        _elapsedTimer?.cancel();
        _elapsedTimer = Timer(
          audioCapture.levelInterval + const Duration(milliseconds: 50),
          _showElapsed,
        );
        final now = DateTime.now();
        if (_lastRecoveryCheckpointAt == null ||
            now.difference(_lastRecoveryCheckpointAt!).inSeconds >= 15) {
          _lastRecoveryCheckpointAt = now;
          _checkpointWrite = _saveRecoveryCheckpointForSession(updated);
          // Refresh list durations occasionally; the clock itself is scoped.
          notifyListeners();
        }
        if (updated.durationSeconds % 60 == 30) {
          unawaited(_checkDiskDuringRecording(updated));
        }
        if (updated.durationSeconds % 60 == 5) {
          unawaited(_checkSystemPower());
        }
      } catch (_) {
        // Keep timer resilient if an audio meter probe transiently fails.
      } finally {
        _liveTickInFlight = false;
      }
    });
    notifyListeners();
  }

  /// The microphone was refused: no recording starts, and the note stays
  /// open to record again once it is allowed.
  Future<void> _abandonStart(
    SessionRecord session, {
    required bool canAsk,
  }) async {
    await meetings.replaceSession(
      session.copyWith(status: SessionStatus.completed),
    );
    message(
      canAsk
          ? tx('VoxBar needs the microphone to record. Allow it when asked.')
          : tx(
              'The microphone is off for VoxBar. Allow it in Settings › Permissions, then record again.',
            ),
    );
    if (!canAsk) await audioCapture.openAppSettings();
    notifyListeners();
  }

  /// Below this a recording stops (and is kept) rather than fill the disk.
  static const _diskStopBytes = 200 * 1024 * 1024;

  /// Below this a recording warns when it starts.
  static const _diskWarnBytes = 1024 * 1024 * 1024;

  bool _warnedLowDisk = false;

  Future<int?> _recordingDiskFree(SessionRecord session) async {
    final path = session.audioFilePath;
    if (!settings.keepAudioLocally || path == null || path.isEmpty) {
      return null;
    }
    return DiskSpace.freeBytes(p.dirname(path));
  }

  Future<void> _checkDiskAtStart(SessionRecord session) async {
    _warnedLowDisk = false;
    final free = await _recordingDiskFree(session);
    if (free == null || free >= _diskWarnBytes) return;
    _warnedLowDisk = true;
    message(
      txf(
        'Low disk space: {0} free. The recording stops by itself before the disk is full.',
        [DiskSpace.format(free)],
      ),
    );
  }

  Future<void> _checkDiskDuringRecording(SessionRecord session) async {
    final free = await _recordingDiskFree(session);
    if (free == null || isDisposed || activeLiveSessionId != session.id) return;
    if (free < _diskStopBytes) {
      message(
        txf(
          'The disk is almost full ({0} free): the recording was stopped and saved.',
          [DiskSpace.format(free)],
        ),
      );
      await stopLiveSession();
    } else if (free < _diskWarnBytes && !_warnedLowDisk) {
      _warnedLowDisk = true;
      message(
        txf(
          'Low disk space: {0} free. The recording stops by itself before the disk is full.',
          [DiskSpace.format(free)],
        ),
      );
    }
  }

  Future<void> toggleMicMute() async {
    live.isMicMuted = !live.isMicMuted;
    await audioCapture.setMicMuted(live.isMicMuted);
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
    int? offsetSeconds,
  }) async {
    final s = meetings.getSessionById(sessionId);
    if (s == null || label.trim().isEmpty) return;
    final marker = SessionMarker(
      id: 'mk_${uuid.v4().substring(0, 8)}',
      offsetSeconds: offsetSeconds ?? s.durationSeconds,
      label: label.trim(),
      kind: kind,
    );
    await meetings.replaceSession(s.copyWith(markers: [...s.markers, marker]));
  }

  /// Imports a WAV file (path or raw bytes) into a new or existing session via
  /// the VAD + speech-to-text pipeline.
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
          templateId: AppCatalogs.adaptiveFormatId,
          status: SessionStatus.completed,
          audioMode: AudioSourceMode.uploadedFile,
          createdAt: DateTime.now(),
          privateAiOnly: settings.privateAiMode,
          speakers: const [],
        );
        await db.upsertSession(target);
        meetings.sessions = [target, ...meetings.sessions];
        meetings.turnsBySession[target.id] = [];
      }

      final directory = await _speakerDirectoryFor(target);
      final importedTurns = await liveTranscription.importWavBytes(
        wavBytes: wavBytes,
        sessionId: target.id,
        settings: settings,
        providers: providers,
        sessionPrivateOnly: target.privateAiOnly,
        speakers: directory,
      );
      await meetings.ensureTurnsLoaded([target.id]);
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
          speakers: _pipelineSpeakers(target.speakers, merged, directory),
        ),
      );
      await meetings.regenerateSessionSummary(target.id);
      meetings.selectedSessionId = target.id;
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

  // ---- Speakers (diarization and voice identity) ----

  static const _speakerColors = [
    '#2563EB',
    '#16A34A',
    '#9333EA',
    '#DB2777',
    '#0891B2',
    '#CA8A04',
    '#DC2626',
    '#4F46E5',
  ];

  /// Speakers the pipeline knows for [session]: its earlier speakers (when
  /// recording continues) and the saved voices of named people.
  Future<SpeakerDirectory> _speakerDirectoryFor(SessionRecord session) async =>
      SpeakerDirectory(
        sessionId: session.id,
        youName: 'You',
        savedVoices: await db.loadVoiceprints(),
        existing: [
          for (final s in session.speakers)
            if (s.id.startsWith('sp_'))
              SessionVoice(
                id: s.id,
                name: s.name,
                contactId: s.contactId,
                voiceprint: s.voiceprint.isEmpty
                    ? null
                    : Voiceprint(
                        name: s.name,
                        vector: s.voiceprint,
                        contactId: s.contactId,
                        isYou: s.id == SpeakerDirectory.youId,
                      ),
              ),
        ],
      );

  /// [current] with the pipeline's speakers (ids `sp_…`) rebuilt from
  /// [turns]: talk time, contact links and voiceprints. A name the user gave
  /// a speaker wins over the pipeline's generic "Speaker N".
  List<SessionSpeaker> _pipelineSpeakers(
    List<SessionSpeaker> current,
    List<TranscriptTurn> turns, [
    SpeakerDirectory? directory,
  ]) {
    final talk = <String, int>{};
    final names = <String, String>{};
    for (final t in turns) {
      talk[t.speakerId] =
          (talk[t.speakerId] ?? 0) + max(1, t.endSeconds - t.startSeconds);
      names[t.speakerId] = t.speakerName;
    }
    final byId = {for (final s in current) s.id: s};
    final result = <SessionSpeaker>[
      for (final s in current)
        if (!s.id.startsWith('sp_'))
          s
        else if (talk.containsKey(s.id))
          s.copyWith(
            talkSeconds: talk[s.id],
            voiceprint: directory?.voices[s.id]?.voiceprint?.vector,
            contactId: directory?.voices[s.id]?.contactId,
          ),
    ];
    var color = result.length;
    for (final id in talk.keys) {
      if (byId.containsKey(id) || !id.startsWith('sp_')) continue;
      final voice = directory?.voices[id];
      result.add(
        SessionSpeaker(
          id: id,
          name: names[id] ?? voice?.name ?? id,
          colorHex: id == SpeakerDirectory.youId
              ? '#D98A1C'
              : _speakerColors[color++ % _speakerColors.length],
          talkSeconds: talk[id] ?? 0,
          contactId: voice?.contactId,
          voiceprint: voice?.voiceprint?.vector ?? const [],
        ),
      );
    }
    return result;
  }

  static bool _isGenericSpeakerName(String name) =>
      name == 'Others' || RegExp(r'^Speaker \d+$').hasMatch(name);

  /// Moves a turn to the speaker that diarization or voice identification
  /// found for it.
  Future<void> _applySpeakerUpdate(SpeakerUpdate update) async {
    final session = meetings.getSessionById(update.sessionId);
    if (session == null) return;
    await meetings.ensureTurnsLoaded([session.id]);
    final turns = List<TranscriptTurn>.from(
      meetings.turnsForSession(session.id),
    );
    final index = turns.indexWhere((t) => t.id == update.turnId);
    if (index < 0) return;
    final existing = session.speakers
        .where((s) => s.id == update.speakerId)
        .firstOrNull;
    final name = existing != null && !_isGenericSpeakerName(existing.name)
        ? existing.name
        : update.speakerName;
    final old = turns[index];
    if (old.speakerId == update.speakerId && old.speakerName == name) return;
    // An identified speaker's name applies to all of their turns.
    for (var i = 0; i < turns.length; i++) {
      final t = turns[i];
      if (i == index ||
          (t.speakerId == update.speakerId && t.speakerName != name)) {
        turns[i] = t.copyWith(speakerId: update.speakerId, speakerName: name);
        await db.upsertTurn(turns[i]);
      }
    }
    meetings.turnsBySession[session.id] = turns;
    final speakers = _pipelineSpeakers(session.speakers, turns);
    await meetings.replaceSession(
      session.copyWith(
        speakers: [
          for (final s in speakers)
            s.id == update.speakerId
                ? s.copyWith(name: name, contactId: update.contactId)
                : s,
        ],
      ),
      reindex: false,
    );
    notifyListeners();
  }

  /// Stores voiceprints once every turn of [sessionId] has its final
  /// speaker, and learns the user's own voice from their microphone.
  Future<void> _saveSessionVoices(String sessionId) async {
    await liveTranscription.speakersSettled;
    await _speakerWork;
    final directory = liveTranscription.speakerDirectory;
    final session = meetings.getSessionById(sessionId);
    if (directory == null ||
        directory.sessionId != sessionId ||
        session == null) {
      return;
    }
    await meetings.replaceSession(
      session.copyWith(
        speakers: _pipelineSpeakers(
          session.speakers,
          meetings.turnsForSession(sessionId),
          directory,
        ),
      ),
      reindex: false,
    );
    final you = directory.voices[SpeakerDirectory.youId]?.voiceprint;
    if (you != null && you.count > 0) {
      final saved = List<Voiceprint>.from(await db.loadVoiceprints());
      final i = saved.indexWhere((v) => v.isYou);
      if (i >= 0) {
        saved[i] = saved[i].merge(you.vector, weight: you.count);
      } else {
        saved.add(you);
      }
      await db.saveVoiceprints(saved);
    }
    await nameSoleGuest(sessionId);
    notifyListeners();
  }

  /// A meeting with one other person invited and one other voice heard:
  /// that voice is them (named once, and their voice remembered; the
  /// speakers dialog renames it if not).
  @visibleForTesting
  Future<void> nameSoleGuest(String sessionId) async {
    final session = meetings.getSessionById(sessionId);
    final eventId = session?.calendarEventId;
    if (session == null || eventId == null) return;
    final event = calendar.calendarEvents
        .where((e) => e.id == eventId)
        .firstOrNull;
    if (event == null) return;
    final myName = settings.userName.trim().toLowerCase();
    final myEmail = (app.cloud.account?.email ?? '').trim().toLowerCase();
    final others = <String>{
      for (final a in event.attendees)
        if (Attendee.name(a).trim().toLowerCase() != myName &&
            (myEmail.isEmpty || Attendee.email(a).toLowerCase() != myEmail))
          Attendee.name(a).trim(),
    }..removeWhere((n) => n.isEmpty || n.contains('@'));
    if (others.length != 1) return;
    final voices = [
      for (final s in session.speakers)
        if (s.id != SpeakerDirectory.youId && !s.isExcluded) s,
    ];
    if (voices.length != 1 || !SessionSpeaker.isUnnamed(voices.single.name)) {
      return;
    }
    final name = others.single;
    await meetings.renameSpeakerInSession(
      sessionId: sessionId,
      speakerId: voices.single.id,
      newName: name,
    );
    message(
      txf('Named the other voice "{0}", the one other person invited.', [name]),
    );
  }

  /// The system won't let VoxBar record [source] (macOS privacy settings):
  /// say where to allow it.
  void _onCaptureBlocked(String source) {
    message(
      source == 'systemAudio'
          ? tx(
              'To hear the other side of calls, allow VoxBar in System Settings › Privacy & Security › Screen & System Audio Recording, then reopen VoxBar. Recording the microphone only.',
            )
          : tx(
              'The microphone is off for VoxBar. Allow it in Settings › Permissions, then record again.',
            ),
    );
  }

  /// The microphone was taken by a call ([taken]) or is back: say why the
  /// recording is quiet, and mark the gap in the note.
  void _onMicInterruption(bool taken) {
    final session = activeLiveSession;
    if (session == null) return;
    liveTranscription.micInterrupted = taken;
    if (taken) {
      _interruptedAtSeconds ??= session.durationSeconds;
      live.notice.value = const LiveNotice(LiveNoticeKind.micInterrupted);
      return;
    }
    final from = _interruptedAtSeconds;
    _interruptedAtSeconds = null;
    if (live.notice.value?.kind == LiveNoticeKind.micInterrupted) {
      live.notice.value = null;
    }
    liveTranscription.keepRecording();
    if (from == null) return;
    unawaited(
      addSessionMarker(
        session.id,
        label: txf('Phone call {0}–{1}', [
          _clock(from),
          _clock(session.durationSeconds),
        ]),
        kind: 'interruption',
        offsetSeconds: from,
      ),
    );
  }

  static String _clock(int seconds) {
    final h = seconds ~/ 3600;
    final m = (seconds ~/ 60) % 60;
    final s = seconds % 60;
    String two(int v) => v.toString().padLeft(2, '0');
    return h > 0 ? '$h:${two(m)}:${two(s)}' : '${two(m)}:${two(s)}';
  }

  /// "Still recording?" answered Keep: the silence count starts again.
  void keepRecording() {
    liveTranscription.keepRecording();
    if (live.notice.value?.kind == LiveNoticeKind.stillRecording) {
      live.notice.value = null;
    }
    unawaited(app.meetingReminders.cancelStillRecording());
  }

  /// A finished recording, for the (opt-in) usage statistics: its length,
  /// how its transcription went and how fast the speech model was.
  void _countRecording(SessionRecord session) {
    final stats = UsageStats.instance;
    if (stats == null || !stats.enabled) return;
    final t = diagnostics.telemetry;
    final seconds = max(session.durationSeconds, live.elapsedSeconds.value);
    stats
      ..count('recordings_completed')
      ..count('recorded_minutes', (seconds / 60).round())
      ..count('segments_ok', t.sttSegmentsSucceeded)
      ..count('segments_empty', t.sttSegmentsEmpty)
      ..count('segments_failed', t.sttSegmentsFailed);
    final perf = liveTranscription.lastPerformance;
    if (perf != null && perf.finalAudioSeconds > 0) {
      stats.rtf(
        settings.activeAsrModelId,
        perf.finalDecodeSeconds / perf.finalAudioSeconds,
      );
    }
  }

  Future<void> stopLiveSession() async {
    if (_stoppingLiveSession) return;
    final liveSession = activeLiveSession;
    if (liveSession == null) return;
    _stoppingLiveSession = true;
    _stoppingSessionId = liveSession.id;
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
      live.notice.value = null;
      unawaited(app.meetingReminders.cancelStillRecording());
      live.levels.value = const AudioLevelsSnapshot(mic: 0.04, system: 0.04);
      shell.compactBarVisible = false;
      activeLiveSessionId = null;
      liveCatchUp = null;
      meetings.selectedSessionId = liveSession.id;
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
        unawaited(_saveSessionVoices(liveSession.id));
      } catch (e) {
        diagnostics.warn(
          'stop',
          'liveTranscription.stop timed out or failed: $e',
        );
      }
      // The flushed turns are saved before the notes read them.
      await _turnWork.timeout(const Duration(seconds: 3), onTimeout: () {});
      sttSw.stop();
      stepDurations['sttFlushStop'] = sttSw.elapsedMilliseconds;
      _countRecording(liveSession);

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
      // A checkpoint still being written would bring the session back as
      // "interrupted".
      await _checkpointWrite;
      await clearRecoveryCheckpoint(completed.id);

      // Generate the summary and action items, extract keywords, scan for
      // knowledge and run the automation rules, isolating each step so the
      // note completes even if one fails.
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

      await runStep('summary', () async {
        await meetings.regenerateSessionSummary(completed.id);
        // Back in the pocket after the meeting: say the notes are ready.
        if (!app.appInForeground) {
          await app.meetingReminders.notifyNotesReady(
            sessionId: completed.id,
            title: completed.title,
          );
        }
        return null;
      });
      await runStep(
        'keywords',
        () => meetings.extractSessionKeywords(completed.id, silent: true),
      );
      await runStep(
        'knowledgeScan',
        () => knowledge.runKnowledgeScan(completed.id),
      );
      await runStep(
        'automations',
        () => automation.runRulesAfterMeeting(completed.id),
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
      notifyListeners();
    } finally {
      _stoppingLiveSession = false;
      _stoppingSessionId = null;
      // A model that became ready during the recording: catch up the
      // recordings made before it.
      unawaited(transcribeWaitingRecordings());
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
    bool quiet = false,
  }) async {
    await meetings.ensureTurnsLoaded([sessionId]);
    final s = meetings.getSessionById(sessionId);
    if (s == null) return 0;
    void say(String text) {
      if (!quiet) message(text);
    }

    final audioPath = s.audioFilePath;
    if (audioPath == null || audioPath.trim().isEmpty) {
      say(tx('No saved WAV recording found for this session.'));
      return 0;
    }
    final file = File(audioPath);
    if (!await file.exists()) {
      say(tx('Saved WAV recording no longer exists on disk.'));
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
    // The saved recording is one stream: its speakers come from diarization
    // and voice identity (which also recognizes "You").
    final directory = await _speakerDirectoryFor(s);
    final recoveredTurns = await liveTranscription.importWavBytes(
      wavBytes: bytes,
      sessionId: sessionId,
      settings: settings,
      providers: providers,
      sessionPrivateOnly: s.privateAiOnly,
      speakers: directory,
    );

    // Nothing heard (no model, silent audio): keep the transcript there is.
    if (recoveredTurns.isEmpty) {
      say(
        tx(
          'No speech was found in the recording; the transcript is unchanged.',
        ),
      );
      return 0;
    }

    final mergedTurns =
        (replaceExisting
              ? List<TranscriptTurn>.of(recoveredTurns)
              : <TranscriptTurn>[
                  ...meetings.turnsForSession(sessionId),
                  ...recoveredTurns,
                ])
          ..sort((a, b) => a.startSeconds.compareTo(b.startSeconds));
    if (replaceExisting) {
      await db.replaceSessionTurns(sessionId, mergedTurns);
    } else {
      for (final t in recoveredTurns) {
        await db.upsertTurn(t);
      }
    }
    meetings.turnsBySession[sessionId] = mergedTurns;
    await meetings.replaceSession(
      s.copyWith(
        speakers: _pipelineSpeakers(s.speakers, mergedTurns, directory),
      ),
      reindex: false,
    );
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
    say(txf('Re-transcribed: {0} line(s).', [recoveredTurns.length]));
    return recoveredTurns.length;
  }

  bool _catchingUpTranscripts = false;
  final Set<String> _catchUpTried = {};

  /// Recordings made before a speech model was ready (their transcript is
  /// placeholders) are transcribed once one is: newest first, while
  /// nothing records, and their notes rewritten.
  Future<void> transcribeWaitingRecordings() async {
    if (_catchingUpTranscripts ||
        activeLiveSessionId != null ||
        !models.modelReadiness.sttReady) {
      return;
    }
    _catchingUpTranscripts = true;
    try {
      final since = DateTime.now().subtract(const Duration(days: 30));
      final candidates =
          meetings.sessions
              .where(
                (s) =>
                    s.status == SessionStatus.completed &&
                    (s.audioFilePath ?? '').isNotEmpty &&
                    s.createdAt.isAfter(since) &&
                    !_catchUpTried.contains(s.id),
              )
              .toList()
            ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
      for (final s in candidates.take(20)) {
        if (activeLiveSessionId != null) break;
        await meetings.ensureTurnsLoaded([s.id]);
        final turns = meetings.turnsForSession(s.id);
        if (turns.isEmpty ||
            !turns.every(
              (t) => LiveTranscriptionService.isPlaceholder(t.text),
            )) {
          continue;
        }
        _catchUpTried.add(s.id);
        final lines = await retranscribeSessionAudio(
          s.id,
          replaceExisting: true,
          quiet: true,
        );
        // Speech recognition said it was ready but still couldn't: leave it.
        if (lines == 0 ||
            meetings
                .turnsForSession(s.id)
                .every((t) => LiveTranscriptionService.isPlaceholder(t.text))) {
          continue;
        }
        message(
          txf('Transcribed "{0}" now that speech recognition is ready.', [
            s.title,
          ]),
        );
        await meetings.regenerateSessionSummary(
          s.id,
          background: true,
          replaceOnFailure: true,
        );
      }
    } finally {
      _catchingUpTranscripts = false;
    }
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

  /// Extensions offered when importing a recording.
  static const importableAudio = [
    'm4a',
    'mp3',
    'aac',
    'wav',
    'mp4',
    'mov',
    'ogg',
    'opus',
    'flac',
    'webm',
    'wma',
    'amr',
    '3gp',
    'caf',
  ];

  /// Picks a recording (a phone memo, a meeting app's recording...) and
  /// transcribes it into a new note, which opens.
  Future<SessionRecord?> pickAndImportRecording() async {
    final picked = await nativePlatform.pickLocalFile(
      title: tx('Import a recording'),
      allowedExtensions: importableAudio,
    );
    if (picked == null || picked.isEmpty) return null;
    message(txf('Importing {0}…', [p.basename(picked)]));
    final session = await importMultiFormatAudioFile(inputPath: picked);
    if (session != null) {
      shell.openNote(session.id);
      message(
        txf('Imported {0}: {1} lines.', [
          p.basename(picked),
          meetings.turnsForSession(session.id).length,
        ]),
      );
    }
    return session;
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

      final res = await OpTrace.run(
        'import',
        'decode',
        (span) async {
          final res = await audioTranscode.importAudioToWav(
            sourcePath: inputPath,
            outputDirectoryPath: outDir.path,
            decoderShimPath: app.nativeFfi.speechShimPath,
          );
          span.attrs['engine'] = res.engine;
          span.attrs['audio_ms'] = res.durationMs;
          return res;
        },
        attrs: {
          'ext': p.extension(inputPath).toLowerCase(),
          'bytes': await File(inputPath).length(),
        },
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
        UsageStats.instance?.count('imports');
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

  /// "Catch me up": the cloud model recaps the last few minutes of the
  /// live note. Throws [CloudAiException] when the model fails.
  Future<LiveCatchUpResult?> catchUp() async {
    final session = activeLiveSession;
    final provider = settingsController.cloudAiFor(session, 'catch_up');
    if (session == null || provider == null || catchingUp) return null;
    await meetings.ensureTurnsLoaded([session.id]);
    final turns = meetings.turnsForSession(session.id);
    if (turns.isEmpty) return null;
    catchingUp = true;
    notifyListeners();
    try {
      final result = await aiRouter.catchUp(
        provider: provider,
        turns: turns,
        userName: settings.userName,
        chinese: settings.uiLocale.startsWith('zh'),
      );
      if (!isDisposed) liveCatchUp = result;
      return result;
    } finally {
      if (!isDisposed) {
        catchingUp = false;
        notifyListeners();
      }
    }
  }

  void initMeetingDetectorLoop() {
    _meetingDetectorTimer?.cancel();
    if (!settings.meetingDetectorEnabled) return;
    if (!meetingDetector.isSupportedPlatform) return;
    app.runStartupTask(pollMeetingDetectorNow);
    _meetingDetectorTimer = Timer.periodic(_meetingPollInterval, (_) {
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
      _callStreaks.clear();
      detectedMeetingApp = null;
      notifyListeners();
    }
  }

  /// Checks whether a meeting app is in a call and updates
  /// [detectedMeetingApp]:
  /// - the app has the microphone for two checks in a row (a device test or
  ///   a voice message is not a call), or
  /// - it plays audio for three in a row: you are muted or only listening.
  ///   A browser's sound counts only during a calendar meeting with a join
  ///   link (otherwise it is a video or music), and chat apps' sound never.
  /// The prompt goes away when the call ends. While VoxBar records a
  /// detected call, the recording stops about a minute after the call ends.
  Future<DetectedMeetingApp?> pollMeetingDetectorNow() async {
    // One check at a time, each a real one: a check that overlapped
    // another would miss a step of the streak.
    while (_meetingPoll != null) {
      await _meetingPoll;
    }
    final poll = _pollMeetingDetector();
    _meetingPoll = poll;
    try {
      return await poll;
    } finally {
      if (identical(_meetingPoll, poll)) _meetingPoll = null;
    }
  }

  Future<DetectedMeetingApp?> _pollMeetingDetector() async {
    final recordingCall = _callRecording;
    if (recordingCall != null &&
        activeLiveSessionId != recordingCall.sessionId) {
      _callRecording = null; // stopped or switched by hand
    }
    if (!settings.meetingDetectorEnabled ||
        (activeLiveSessionId != null && _callRecording == null)) {
      _callStreaks.clear();
      if (detectedMeetingApp != null) {
        detectedMeetingApp = null;
        if (!isDisposed) notifyListeners();
      }
      return null;
    }
    final calls = (await meetingDetector.detectActiveMeetings())
        .where(_countsAsCall)
        .toList();
    if (isDisposed) return null;
    final ids = {for (final c in calls) c.appId};
    _callStreaks.removeWhere((id, _) => !ids.contains(id));
    for (final id in ids) {
      _callStreaks[id] = (_callStreaks[id] ?? 0) + 1;
    }
    // A call that ended can prompt again next time.
    _dismissedMeetingAppIds.removeWhere((id) => !ids.contains(id));

    final recorded = _callRecording;
    if (recorded != null) {
      _callGoneChecks = ids.contains(recorded.appId) ? 0 : _callGoneChecks + 1;
      if (_callGoneChecks >= _callEndedChecks) await _stopEndedCall();
      return null;
    }

    final found = calls
        .where(
          (c) =>
              (_callStreaks[c.appId] ?? 0) >= (c.usingMic ? 2 : 3) &&
              !_dismissedMeetingAppIds.contains(c.appId),
        )
        .firstOrNull;
    if (found?.appId != detectedMeetingApp?.appId) {
      detectedMeetingApp = found;
      notifyListeners();
      if (found != null) _notifyCall(found);
    }
    return found;
  }

  bool _countsAsCall(DetectedMeetingApp call) {
    if (call.usingMic) return true;
    final sig = MeetingDetectorService.signatureFor(call.appId);
    if (sig == null || !sig.playsOtherMedia) return true;
    if (!call.isBrowser) return false;
    final now = DateTime.now();
    return calendar.calendarEvents.any(
      (e) =>
          e.meetingUrl.trim().isNotEmpty &&
          e.occurrenceStatus == 'scheduled' &&
          !now.isBefore(e.startsAt.subtract(const Duration(minutes: 10))) &&
          now.isBefore(e.endsAt),
    );
  }

  /// The call is usually in the meeting app's window, not VoxBar's: tell
  /// the system too.
  void _notifyCall(DetectedMeetingApp call) {
    final name = isZh ? call.nameZh : call.nameEn;
    final event = detectedMeetingEvent?.title;
    unawaited(
      ExternalConnectorsService.sendDesktopNotification(
        isZh ? '通话进行中 · $name' : 'Call in progress · $name',
        event != null
            ? txf('Open VoxBar to take notes for "{0}".', [event])
            : tx('Open VoxBar to take notes for this call.'),
      ),
    );
  }

  Future<void> _stopEndedCall() async {
    final recorded = _callRecording;
    _callRecording = null;
    _callGoneChecks = 0;
    if (recorded == null || activeLiveSessionId != recorded.sessionId) return;
    await stopLiveSession();
    message(
      tx(
        'The call ended, so VoxBar stopped recording and is writing the notes.',
      ),
    );
    unawaited(
      ExternalConnectorsService.sendDesktopNotification(
        tx('Call ended'),
        tx('VoxBar stopped recording and is writing the notes.'),
      ),
    );
  }

  void dismissDetectedMeeting() {
    final current = detectedMeetingApp;
    if (current != null) {
      _dismissedMeetingAppIds.add(current.appId);
    }
    detectedMeetingApp = null;
    notifyListeners();
  }

  /// The calendar event the detected call most likely is: one that is on
  /// (or starts within 10 minutes), preferring one whose join link is for
  /// the same app.
  CalendarEventRecord? get detectedMeetingEvent {
    final call = detectedMeetingApp;
    if (call == null) return null;
    final now = DateTime.now();
    final current =
        calendar.calendarEvents
            .where(
              (e) =>
                  e.occurrenceStatus == 'scheduled' &&
                  !now.isBefore(
                    e.startsAt.subtract(const Duration(minutes: 10)),
                  ) &&
                  now.isBefore(e.endsAt),
            )
            .toList()
          ..sort((a, b) => b.startsAt.compareTo(a.startsAt));
    final hosts =
        MeetingDetectorService.signatureFor(call.appId)?.meetingUrlHosts ??
        const <String>[];
    return current
            .where(
              (e) => hosts.any(
                (h) =>
                    e.meetingUrl.toLowerCase().contains(h) ||
                    e.location.toLowerCase().contains(h),
              ),
            )
            .firstOrNull ??
        current.firstOrNull;
  }

  /// What a new recording captures: the microphone on a phone (it records
  /// the room; it can't record a call it is on, and capturing other apps
  /// asks for screen-recording consent every time) and in pocket mode,
  /// else the chosen default.
  AudioSourceMode get defaultCaptureMode =>
      DeviceKind.isPhone || settings.pocketMode
      ? AudioSourceMode.microphone
      : settings.defaultAudioMode;

  /// Creates a new meeting note (optionally starting live audio capture
  /// immediately) and selects it as the active notepad document.
  Future<SessionRecord> startNewMeetingNote({
    String? title,
    String? folderId,
    String? templateId,
    bool startRecording = true,
    AudioSourceMode? audioMode,
  }) async {
    final now = DateTime.now();
    final isZh = settings.uiLocale.startsWith('zh');
    final fallbackTitle = isZh
        ? '会议笔记 · ${DateFormat('MM/dd HH:mm').format(now)}'
        : 'Meeting · ${DateFormat('MMM d, h:mm a').format(now)}';
    final effectiveTitle = (title != null && title.trim().isNotEmpty)
        ? title.trim()
        : fallbackTitle;
    final effectiveAudioMode = audioMode ?? defaultCaptureMode;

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
      startImmediately: startRecording,
    );
    meetings.selectedSessionId = session.id;
    notifyListeners();
    return session;
  }

  /// Takes notes for the detected call: on the calendar event it matches
  /// (with its attendees and prep), else on a new note named after the app.
  Future<SessionRecord?> startMeetingNoteForDetectedCall() async {
    final call = detectedMeetingApp;
    if (call == null) return null;
    final event = detectedMeetingEvent;
    dismissDetectedMeeting();
    SessionRecord? session;
    if (event != null) {
      session = await calendar.takeNotesForCalendarEvent(event);
      if (session != null && activeLiveSessionId != session.id) {
        await startRecordingOnNote(session.id);
      }
    } else {
      final nowLabel = DateFormat('HH:mm').format(DateTime.now());
      session = await startNewMeetingNote(
        title: '${isZh ? call.nameZh : call.nameEn} · $nowLabel',
        // The others' voices come out of the speakers: record them too,
        // even if you are muted.
        audioMode: audioCapture.capability.supportsSystemAudio
            ? AudioSourceMode.micAndSystem
            : null,
      );
    }
    if (session != null && activeLiveSessionId == session.id) {
      _callRecording = (sessionId: session.id, appId: call.appId);
      _callGoneChecks = 0;
    }
    return session;
  }

  /// True when neither an on-device ASR model/server nor an active cloud STT
  /// provider is ready, so the live caption strip should show a 1-tap setup CTA.
  bool get liveAsrNeedsSetup =>
      !models.modelReadiness.sttReady ||
      liveTranscription.usedFallbackInSession;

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

  /// Interrupted recordings still waiting for the user's decision (not
  /// deferred during this run).
  List<RecoverableSessionCheckpoint> get pendingRecoveries => [
    for (final cp in recoverableSessions)
      if (!_deferredRecoveries.contains(cp.sessionId) &&
          cp.sessionId != activeLiveSessionId &&
          // Nothing was recorded.
          (cp.durationSeconds > 0 || cp.turnCount > 0) &&
          // Stopping normally, not interrupted.
          cp.sessionId != _stoppingSessionId)
        cp,
  ];

  /// The recording being stopped (its checkpoint is cleared at the end).
  String? _stoppingSessionId;

  /// The latest crash checkpoint write of the live recording.
  Future<void>? _checkpointWrite;

  final Set<String> _deferredRecoveries = {};

  /// Sessions a crash or force-quit left recording: everything transcribed
  /// so far is kept, and the session is offered for recovery.
  Future<void> _settleInterruptedRecordings() async {
    for (final session in List<SessionRecord>.from(meetings.sessions)) {
      if (session.id == activeLiveSessionId ||
          (session.status != SessionStatus.recording &&
              session.status != SessionStatus.paused)) {
        continue;
      }
      final settled = session.copyWith(status: SessionStatus.completed);
      await meetings.replaceSession(settled, reindex: false);
      // Closed before anything was recorded (say, at the microphone
      // permission prompt): nothing to recover.
      if (session.durationSeconds == 0 &&
          meetings.turnsForSession(session.id).isEmpty) {
        await clearRecoveryCheckpoint(session.id);
        continue;
      }
      if (!recoverableSessions.any((cp) => cp.sessionId == session.id)) {
        await _saveRecoveryCheckpointForSession(settled);
      }
    }
    notifyListeners();
  }

  /// The interrupted session, recreated from its checkpoint when the crash
  /// happened before the session row was saved.
  Future<SessionRecord?> _interruptedSession(String sessionId) async {
    final existing = meetings.getSessionById(sessionId);
    if (existing != null) return existing;
    final cp = recoverableSessions
        .where((e) => e.sessionId == sessionId)
        .firstOrNull;
    if (cp == null) return null;
    final session = SessionRecord(
      id: cp.sessionId,
      title: cp.title,
      createdAt: cp.savedAt,
      durationSeconds: cp.durationSeconds,
      status: SessionStatus.completed,
      audioMode: AudioSourceMode.values.firstWhere(
        (m) => m.name == cp.audioMode,
        orElse: () => AudioSourceMode.microphone,
      ),
      templateId: AppCatalogs.adaptiveFormatId,
      speakers: const [],
      audioFilePath: (cp.audioPath ?? '').isEmpty ? null : cp.audioPath,
    );
    await db.upsertSession(session);
    meetings.sessions = [session, ...meetings.sessions];
    return session;
  }

  /// Keeps recording an interrupted session.
  Future<void> continueInterruptedSession(String sessionId) async {
    final session = await _interruptedSession(sessionId);
    await clearRecoveryCheckpoint(sessionId);
    if (session != null) await continueSessionRecording(session.id);
  }

  /// Closes an interrupted session with what was recorded; [summarize]
  /// also generates its summary ("Complete") instead of leaving it to
  /// continue later ("Stop for now").
  Future<void> finishInterruptedSession(
    String sessionId, {
    required bool summarize,
  }) async {
    final session = await _interruptedSession(sessionId);
    await clearRecoveryCheckpoint(sessionId);
    if (session == null) return;
    await meetings.replaceSession(
      session.copyWith(status: SessionStatus.completed),
    );
    if (summarize) await meetings.regenerateSessionSummary(session.id);
  }

  /// "Decide later": asks again on the next launch.
  void deferInterruptedSession(String sessionId) {
    _deferredRecoveries.add(sessionId);
    notifyListeners();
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
      templateId: AppCatalogs.adaptiveFormatId,
      audioMode: AudioSourceMode.microphone,
      speakers: [
        SessionSpeaker(
          id: 'sp_me',
          name: meName,
          colorHex: '#D98A1C',
          role: isZh ? '本人' : 'Host',
        ),
      ],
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
}
