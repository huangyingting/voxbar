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
  }

  List<DictationEntry> dictations = [];

  bool isDictating = false;

  String activeDictationRaw = '';

  DateTime? _dictationStartedAt;

  /// The text skill that polishes new dictations; empty keeps them as
  /// spoken.
  String get dictationSkillId => settings.dictationSkillId;

  /// What [skillId] is called; "As spoken" for none.
  String skillLabel(String skillId) {
    if (skillId.isEmpty) return tx('As spoken');
    return tx(automation.skillById(skillId)?.name ?? skillId);
  }

  Future<void> setDictationSkill(String skillId) async {
    settings = settings.copyWith(dictationSkillId: skillId);
    await db.saveSettings(settings);
    notifyListeners();
  }

  Future<String> _polish(String raw, String skillId) async {
    if (skillId.isEmpty) return raw;
    return await automation.runSkillOnText(
          skillId,
          raw,
          feature: 'dictation',
        ) ??
        raw;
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
        micDeviceId: settings.preferredMicDeviceId,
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
    String? skillId,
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
    final effectiveSkill = skillId ?? dictationSkillId;
    isBusy = true;
    notifyListeners();
    try {
      final polished = await _polish(raw, effectiveSkill);
      final dur = _dictationStartedAt != null
          ? max(1, DateTime.now().difference(_dictationStartedAt!).inSeconds)
          : max(2, raw.split(RegExp(r'\s+')).length ~/ 2);
      final entry = DictationEntry(
        id: 'dict_${uuid.v4().substring(0, 8)}',
        rawText: raw,
        polishedText: polished,
        skillId: effectiveSkill,
        language: settings.transcriptionLanguage,
        durationMs: dur * 1000,
        targetApp: targetApp,
        createdAt: DateTime.now(),
      );
      await db.upsertDictation(entry);
      dictations = [entry, ...dictations];
      activeDictationRaw = '';
      _dictationStartedAt = null;
      message(txf('Dictation saved ({0}).', [skillLabel(effectiveSkill)]));
      return entry;
    } on PrivateAiBlockedException catch (e) {
      message(e.toString());
      return null;
    } finally {
      isBusy = false;
      notifyListeners();
    }
  }

  Future<void> repolishDictation(String id, String skillId) async {
    final idx = dictations.indexWhere((d) => d.id == id);
    if (idx < 0) return;
    final entry = dictations[idx];
    isBusy = true;
    notifyListeners();
    try {
      final polished = await _polish(entry.rawText, skillId);
      final updated = entry.copyWith(polishedText: polished, skillId: skillId);
      await db.upsertDictation(updated);
      dictations = [
        for (final d in dictations) d.id == updated.id ? updated : d,
      ];
      message(txf('Re-polished dictation as {0}.', [skillLabel(skillId)]));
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
      title: '${tx('Dictation')} · ${skillLabel(entry.skillId)}',
      templateName: 'Blank note',
      content: entry.displayText,
    );
  }

  Future<void> setDictationLanguage(String languageLock) async {
    settings = settings.copyWith(dictationLanguageLock: languageLock);
    await db.saveSettings(settings);
    notifyListeners();
  }
}
