import 'package:material_ui/material_ui.dart';

import '../../services/audio_capture_service.dart';
import '../../services/audio_playback_service.dart';
import '../../services/live_transcription_service.dart';
import '../../models/domain_models.dart';

/// State of the active recording that changes many times per second.
///
/// Everything here is exposed through scoped [ValueNotifier]s so meters,
/// captions, and the clock repaint only the widgets showing them, never the
/// whole workspace. Recording lifecycle logic lives in `AppState`.
class LiveCaptureStore {
  /// Audio meters (~5 Hz).
  final ValueNotifier<AudioLevelsSnapshot> levels =
      ValueNotifier<AudioLevelsSnapshot>(
        const AudioLevelsSnapshot(mic: 0.04, system: 0.04),
      );

  /// Rolling live caption while someone is speaking.
  final ValueNotifier<LivePartialTranscript?> partial =
      ValueNotifier<LivePartialTranscript?>(null);

  /// Elapsed seconds of the active recording (1 Hz).
  final ValueNotifier<int> elapsedSeconds = ValueNotifier<int>(0);

  /// Playback position updates (10 Hz) for the transcript scrubber.
  final ValueNotifier<PlaybackStateSnapshot> playback =
      ValueNotifier<PlaybackStateSnapshot>(const PlaybackStateSnapshot());

  double audioLevel = 0.0;
  double micLevel = 0.0;
  double systemLevel = 0.0;
  String audioEngine = 'idle';
  String partialText = '';
  String partialSpeaker = '';
  bool partialIsInterim = false;
  bool isMicMuted = false;
  bool micStreamEnabled = true;
  bool systemStreamEnabled = true;
  InactivityAlert? lastInactivityAlert;
  List<KnowledgeCard> mentionedCards = [];

  /// Clears per-session values when a recording starts.
  void resetForNewSession({required bool mic, required bool system}) {
    isMicMuted = false;
    micStreamEnabled = mic;
    systemStreamEnabled = system;
    lastInactivityAlert = null;
    partialText = '';
    partialSpeaker = '';
    partialIsInterim = false;
    partial.value = null;
    levels.value = const AudioLevelsSnapshot(mic: 0.04, system: 0.04);
    mentionedCards = [];
  }

  void dispose() {
    levels.dispose();
    partial.dispose();
    elapsedSeconds.dispose();
    playback.dispose();
  }
}
