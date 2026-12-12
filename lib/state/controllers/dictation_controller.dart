import 'dart:async';
import 'dart:math';

import '../../models/domain_models.dart';
import '../../services/ai_router_service.dart';
import '../app_state.dart';
import 'workspace_domain.dart';
import '../../l10n/ui_text.dart';

class DictationController extends WorkspaceDomain {
  DictationController(super.app);

  @override
  Future<void> load() async {
    dictations = await db.listDictations();
    activeDictationStyle = settings.dictationStyle;
  }

  List<DictationEntry> dictations = [];

  bool isDictating = false;

  String activeDictationRaw = '';

  DictationStyle activeDictationStyle = DictationStyle.clean;

  DateTime? _dictationStartedAt;

  void setActiveDictationStyle(DictationStyle style) {
    activeDictationStyle = style;
    settings = settings.copyWith(dictationStyle: style);
    db.saveSettings(settings);
    notifyListeners();
  }

  Future<void> startDictation() async {
    if (isDictating) return;
    activeDictationRaw = '';
    _dictationStartedAt = DateTime.now();
    try {
      await audioCapture.startCapture(
        sessionId: 'dict_${uuid.v4().substring(0, 6)}',
        mode: AudioSourceMode.microphone,
        micEnabled: true,
        systemEnabled: false,
        micDeviceId: settings.selectedMicDeviceId,
      );
      isDictating = true;
      notifyListeners();
    } catch (e) {
      isDictating = false;
      _dictationStartedAt = null;
      message(txf('Failed to start dictation microphone: {0}', [e]));
    }
  }

  void appendDictationText(String snippet) {
    if (snippet.trim().isEmpty) return;
    activeDictationRaw = activeDictationRaw.isEmpty
        ? snippet.trim()
        : '$activeDictationRaw ${snippet.trim()}';
    notifyListeners();
  }

  Future<DictationEntry?> stopAndSaveDictation({
    DictationStyle? style,
    String? rawOverride,
    String targetApp = 'VoxBar',
  }) async {
    if (isDictating) {
      await audioCapture.stopCapture();
      isDictating = false;
    }
    final raw = (rawOverride ?? activeDictationRaw).trim();
    if (raw.isEmpty) {
      notifyListeners();
      return null;
    }
    final effectiveStyle = style ?? activeDictationStyle;
    isBusy = true;
    notifyListeners();
    try {
      final polished = await aiRouter.polishDictation(
        rawText: raw,
        style: effectiveStyle,
        settings: settings,
        providers: providers,
      );
      final dur = _dictationStartedAt != null
          ? max(1, DateTime.now().difference(_dictationStartedAt!).inSeconds)
          : max(2, raw.split(RegExp(r'\s+')).length ~/ 2);
      final entry = DictationEntry(
        id: 'dict_${uuid.v4().substring(0, 8)}',
        rawText: raw,
        polishedText: polished,
        style: effectiveStyle,
        language: settings.transcriptionLanguage,
        durationMs: dur * 1000,
        targetApp: targetApp,
        createdAt: DateTime.now(),
      );
      await db.upsertDictation(entry);
      dictations = [entry, ...dictations];
      activeDictationRaw = '';
      _dictationStartedAt = null;
      message(txf('Dictation saved ({0}).', [effectiveStyle.label]));
      return entry;
    } on PrivateAiBlockedException catch (e) {
      message(e.toString());
      return null;
    } finally {
      isBusy = false;
      notifyListeners();
    }
  }

  Future<void> repolishDictation(String id, DictationStyle style) async {
    final idx = dictations.indexWhere((d) => d.id == id);
    if (idx < 0) return;
    final entry = dictations[idx];
    isBusy = true;
    notifyListeners();
    try {
      final polished = await aiRouter.polishDictation(
        rawText: entry.rawText,
        style: style,
        settings: settings,
        providers: providers,
      );
      final updated = entry.copyWith(polishedText: polished, style: style);
      await db.upsertDictation(updated);
      dictations = [
        for (final d in dictations) d.id == updated.id ? updated : d,
      ];
      message(txf('Re-polished dictation as {0}.', [style.label]));
    } on PrivateAiBlockedException catch (e) {
      message(e.toString());
    } finally {
      isBusy = false;
      notifyListeners();
    }
  }

  Future<void> toggleDictationStar(String id) async {
    final idx = dictations.indexWhere((d) => d.id == id);
    if (idx < 0) return;
    final updated = dictations[idx].copyWith(
      isStarred: !dictations[idx].isStarred,
    );
    await db.upsertDictation(updated);
    dictations = [for (final d in dictations) d.id == updated.id ? updated : d];
    notifyListeners();
  }

  Future<void> deleteDictation(String id) async {
    await db.deleteDictation(id);
    dictations = dictations.where((d) => d.id != id).toList();
    notifyListeners();
  }

  Future<NoteRecord?> sendDictationToNote(String id) async {
    final entry = dictations.cast<DictationEntry?>().firstWhere(
      (d) => d?.id == id,
      orElse: () => null,
    );
    if (entry == null) return null;
    return docs.createNote(
      title: 'Dictation · ${entry.style.label}',
      templateName: 'Blank note',
      content: entry.displayText,
    );
  }

  Future<String> pasteDictationIntoActiveWindow({String? text}) async {
    final payload =
        text ?? (dictations.isNotEmpty ? dictations.first.polishedText : '');
    final msg = await nativePlatform.commitDictationText(
      text: payload,
      autoPaste: true,
    );
    message(msg);
    return msg;
  }

  Future<void> updateDictationPreferences({
    DictationStyle? style,
    bool? autoPolish,
    bool? polishOnInsert,
    String? customPolishPrompt,
    String? languageLock,
  }) async {
    settings = settings.copyWith(
      dictationStyle: style ?? settings.dictationStyle,
      dictationAutoPolish: autoPolish ?? settings.dictationAutoPolish,
      dictationPolishOnInsert:
          polishOnInsert ?? settings.dictationPolishOnInsert,
      dictationCustomPolishPrompt:
          customPolishPrompt ?? settings.dictationCustomPolishPrompt,
      dictationLanguageLock: languageLock ?? settings.dictationLanguageLock,
    );
    await db.saveSettings(settings);
    message(tx('Updated dictation polish & language settings.'));
  }
}
