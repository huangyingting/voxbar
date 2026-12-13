import 'dart:io';

/// Whether VoxBar runs on a phone or a computer, for what only makes sense
/// on one of them (screen size is [Breakpoints]' job: a narrow desktop
/// window is still a computer).
///
/// Phones: recording in the room, meeting reminders, quick start; no tray,
/// hotkeys, call detection or local servers. Computers: the reverse.
class DeviceKind {
  const DeviceKind._();

  /// Pretends to be a phone (true) or a computer (false) in tests and
  /// screenshots.
  static bool? debugIsPhone;

  static bool get isPhone =>
      debugIsPhone ?? (Platform.isAndroid || Platform.isIOS);

  static bool get isComputer => !isPhone;

  /// Pretends to be an iPhone (true) or an Android phone (false).
  static bool? debugIsIOS;

  /// An iPhone: native controls follow iOS (action sheets, Cupertino
  /// switches and segments, the tab bar); other phones follow Material.
  static bool get isIOS => isPhone && (debugIsIOS ?? Platform.isIOS);
}
