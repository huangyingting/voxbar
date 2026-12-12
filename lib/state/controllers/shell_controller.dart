import 'package:material_ui/material_ui.dart';

/// Top-level places in the app. Each maps to one navigation destination.
enum AppDestination {
  notes,
  tasks,
  calendar,
  ask,
  memory,
  docs,
  dictation,
  workflows,
  settings,
}

/// Settings pages, so other parts of the UI can deep-link ("Set up speech
/// model" → Settings › Speech & models).
enum SettingsCategory {
  general,
  models,
  recording,
  sharing,
  privacy,
  integrations,
  diagnostics,
}

/// UI-only application state: which destination is shown, transient
/// overlays (AI drawer, dictation HUD, floating recording bar), the setup
/// wizard, and the latest status message. Contains no domain data.
class ShellController extends ChangeNotifier {
  AppDestination destination = AppDestination.notes;
  SettingsCategory settingsCategory = SettingsCategory.general;

  /// Note shown in the notes detail pane (`null` = list only on phones, the
  /// most relevant note on wide layouts).
  String? openNoteId;

  /// Latest short status message (shown as a snackbar by the shell).
  String? statusBanner;

  /// Increments on every message so identical consecutive texts still show.
  int statusBannerSerial = 0;

  bool compactBarVisible = false;
  bool globalChatDrawerOpen = false;
  bool dictationOverlayVisible = false;

  /// Whether the first-run setup wizard should be presented.
  bool setupWizardVisible = false;

  void goTo(AppDestination next, {SettingsCategory? settings}) {
    if (destination == next && settings == null) return;
    destination = next;
    if (settings != null) settingsCategory = settings;
    notifyListeners();
  }

  void openNote(String? noteId) {
    if (destination == AppDestination.notes && openNoteId == noteId) return;
    destination = AppDestination.notes;
    openNoteId = noteId;
    notifyListeners();
  }

  void openSettings([SettingsCategory category = SettingsCategory.general]) =>
      goTo(AppDestination.settings, settings: category);

  void setSettingsCategory(SettingsCategory category) {
    if (settingsCategory == category) return;
    settingsCategory = category;
    notifyListeners();
  }

  void showMessage(String message) {
    statusBanner = message;
    statusBannerSerial++;
    notifyListeners();
  }

  void clearMessage() {
    if (statusBanner == null) return;
    statusBanner = null;
    notifyListeners();
  }

  void setCompactBarVisible(bool visible) {
    if (compactBarVisible == visible) return;
    compactBarVisible = visible;
    notifyListeners();
  }

  void toggleGlobalChatDrawer([bool? open]) {
    globalChatDrawerOpen = open ?? !globalChatDrawerOpen;
    notifyListeners();
  }

  void toggleDictationOverlay([bool? visible]) {
    dictationOverlayVisible = visible ?? !dictationOverlayVisible;
    notifyListeners();
  }

  void setSetupWizardVisible(bool visible) {
    if (setupWizardVisible == visible) return;
    setupWizardVisible = visible;
    notifyListeners();
  }
}
